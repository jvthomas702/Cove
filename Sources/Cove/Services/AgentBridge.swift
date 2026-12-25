import AppKit

/// Translates Claude Code hook payloads and Codex notify payloads into island activity.
@MainActor
final class AgentBridge {
    private let model: IslandModel
    private var claudeRevisions: [String: UUID] = [:]

    init(model: IslandModel) {
        self.model = model
    }

    // MARK: Claude Code
    // Hook events used: UserPromptSubmit (start), PreToolUse (live detail), Notification (needs you),
    // Stop (done), SessionEnd (cleanup). See scripts/install-hooks.sh.

    private var usageReadAt: [String: Date] = [:]

    private func readUsage(_ transcript: String, id: String) {
        let island = model
        DispatchQueue.global(qos: .utility).async {
            guard let usage = TranscriptReader.usage(path: transcript) else { return }
            Task { @MainActor in island.setUsage(id: id, usage) }
        }
    }

    func handleClaude(_ data: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let event = obj["hook_event_name"] as? String ?? ""
        let sessionID = obj["session_id"] as? String ?? "default"
        let cwd = obj["cwd"] as? String ?? ""
        let project = cwd.isEmpty ? "Claude Code" : (cwd as NSString).lastPathComponent
        let id = "claude:\(sessionID)"

        let revision = UUID()
        claudeRevisions[id] = revision
        switch event {
        case "UserPromptSubmit":
            let prompt = (obj["prompt"] as? String ?? "").oneLine(max: 90)
            model.sessionPrompts.notePrompt(obj["prompt"] as? String ?? "", id: id)
            model.agentStarted(
                id: id, agent: .claude, title: project,
                detail: prompt.isEmpty ? "Thinking…" : prompt,
                // A prompt sent from Cove didn't come from the app that happens to be in front.
                ownerApp: model.sessionPrompts.isRunning(id) ? nil : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            )

        case "PreToolUse":
            let tool = obj["tool_name"] as? String ?? "tool"
            let input = obj["tool_input"] as? [String: Any] ?? [:]
            model.noteToolUse(id: id, tool: tool, input: input)
            let detail = model.config.showToolActivity ? Self.describe(tool: tool, input: input) : "Working…"
            model.agentUpdate(id: id, agent: .claude, title: project, detail: detail,
                              phase: model.config.showToolActivity ? tool : "Working")
            // Refresh session usage without changing its attention or completion state.
            if let transcript = obj["transcript_path"] as? String,
               usageReadAt[id].map({ Date().timeIntervalSince($0) > 20 }) ?? true {
                usageReadAt[id] = Date()
                readUsage(transcript, id: id)
            }

        case "PostToolUse":
            // Not installed by default; if present it confirms the same edits (each file counts once).
            model.noteToolUse(id: id, tool: obj["tool_name"] as? String ?? "", input: obj["tool_input"] as? [String: Any] ?? [:])

        case "Notification":
            let message = obj["message"] as? String ?? "Claude needs your attention"
            let type = obj["notification_type"] as? String ?? ""
            let actionable = ["permission_prompt", "worker_permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"]
            // Idle reminders, sign-in notices and finished-agent messages are not requests.
            guard actionable.contains(type) else { return }
            // A permission card already rings once when it arrives.
            guard !model.approvals.contains(where: { $0.sessionID == id }) else { return }
            model.agentAttention(id: id, agent: .claude, title: project, message: message.oneLine(max: 140))

        case "Stop":
            let transcript = obj["transcript_path"] as? String
            // Finish synchronously; late transcript I/O may enrich only this exact completion.
            let reply = obj["last_assistant_message"] as? String
            model.agentFinished(id: id, agent: .claude, title: project, summary: reply?.oneLine(max: 160))
            if let reply { model.sessionPrompts.noteReply(reply, id: id) }
            model.sessionPrompts.turnEnded(id)
            let island = self.model
            DispatchQueue.global(qos: .utility).async {
                // Older Claude Code versions leave the final message out of the hook.
                let text = reply == nil ? transcript.flatMap { TranscriptReader.lastAssistantText(path: $0) } : nil
                let usage = transcript.flatMap { TranscriptReader.usage(path: $0) }
                Task { @MainActor in
                    guard self.claudeRevisions[id] == revision else { return }
                    if let text {
                        island.updateFinishedSummary(id: id, summary: text.oneLine(max: 160))
                        island.sessionPrompts.noteReply(text, id: id)
                    }
                    if let usage { island.setUsage(id: id, usage) }
                }
            }

        case "SessionEnd":
            if let current = model.activity(id), current.isLive {
                model.removeActivity(id)
            }

        default:
            break
        }
        // The hook's session and folder are what `claude --resume` needs to continue from the banner.
        if let target = ResumeTarget(agent: .claude, sessionID: obj["session_id"] as? String, cwd: cwd) {
            model.setResumeTarget(id: id, target)
        }
    }

    nonisolated static func describe(tool: String, input: [String: Any]) -> String {
        func file(_ key: String = "file_path") -> String {
            ((input[key] as? String).map { ($0 as NSString).lastPathComponent }) ?? "a file"
        }
        switch tool {
        case "Bash":
            if let command = input["command"] as? String { return "$ " + command.oneLine(max: 70) }
            return "Running a command"
        case "Edit", "MultiEdit": return "Editing \(file())"
        case "Write": return "Writing \(file())"
        case "Read": return "Reading \(file())"
        case "NotebookEdit": return "Editing \(file("notebook_path"))"
        case "Grep", "Glob": return "Searching the code"
        case "WebSearch": return "Searching the web"
        case "WebFetch": return "Reading a web page"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Updating the plan"
        default:
            if tool.hasPrefix("mcp__") {
                let name = tool.components(separatedBy: "__").last ?? tool
                return "Using \(name.replacingOccurrences(of: "_", with: " "))"
            }
            return "Using \(tool)"
        }
    }

    // MARK: Permission prompts (PermissionRequest hook)
    // cove-claude-permission posts the hook JSON here and waits. We answer with Claude Code's
    // hookSpecificOutput JSON (allow / deny), or an empty body to fall back to the normal terminal prompt.

    func handlePermission(_ exchange: HTTPExchange) {
        guard let obj = (try? JSONSerialization.jsonObject(with: exchange.body)) as? [String: Any] else {
            exchange.respond(200, "")
            return
        }
        let sessionID = obj["session_id"] as? String ?? "default"
        let cwd = obj["cwd"] as? String ?? ""
        let project = cwd.isEmpty ? "Claude Code" : (cwd as NSString).lastPathComponent
        let tool = obj["tool_name"] as? String ?? "tool"
        let input = obj["tool_input"] as? [String: Any] ?? [:]
        let suggestions = obj["permission_suggestions"] as? [Any]
        let activityID = "claude:\(sessionID)"

        guard model.shouldRouteApproval(activityID: activityID) else {
            exchange.respond(200, "") // terminal handles it as usual
            return
        }

        let (action, preview) = Self.describePermission(tool: tool, input: input)
        let request = ApprovalRequest(
            sessionID: activityID,
            project: project,
            tool: tool,
            action: action,
            preview: preview,
            canAlwaysAllow: !(suggestions?.isEmpty ?? true),
            expiresAt: Date().addingTimeInterval(model.config.approvalTimeout)
        )
        let island = self.model
        exchange.onClientGone = { island.cancelApproval(request.id) }
        island.requestApproval(request) { decision in
            exchange.respond(200, Self.permissionResponse(decision, suggestions: suggestions))
        }
    }

    nonisolated static func permissionResponse(_ decision: ApprovalDecision, suggestions: [Any]?) -> String {
        var body: [String: Any]
        switch decision {
        case .ask:
            return ""
        case .allow:
            body = ["behavior": "allow"]
        case .allowAlways:
            body = ["behavior": "allow"]
            if let suggestions, !suggestions.isEmpty { body["updatedPermissions"] = suggestions }
        case .deny:
            body = ["behavior": "deny", "message": "Denied from the notch (Cove)."]
        }
        let output: [String: Any] = [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": body] as [String: Any]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: output),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// Turns the tool call into a short verb phrase plus a few preview lines (command, diff, file head…).
    nonisolated static func describePermission(tool: String, input: [String: Any]) -> (String, ApprovalPreview) {
        var lines: [(String, ApprovalPreview.Style)] = []
        var isTruncated = false
        func file(_ key: String = "file_path") -> String {
            ((input[key] as? String).map { ($0 as NSString).lastPathComponent }) ?? "a file"
        }
        func addBlock(_ text: String?, style: ApprovalPreview.Style, prefix: String = "", limit: Int) {
            guard let text, !text.isEmpty else { return }
            let all = text.components(separatedBy: "\n")
            for line in all.prefix(limit) { lines.append((prefix + line, style)) }
            if all.count > limit {
                isTruncated = true
                lines.append(("  … \(all.count - limit) more lines", .meta))
            }
        }

        let action: String
        switch tool {
        case "Bash":
            action = "run a command"
            if let description = input["description"] as? String, !description.isEmpty { lines.append((description, .meta)) }
            addBlock(input["command"] as? String, style: .code, prefix: "$ ", limit: 6)
        case "Edit":
            action = "edit \(file())"
            addBlock(input["old_string"] as? String, style: .removed, prefix: "- ", limit: 4)
            addBlock(input["new_string"] as? String, style: .added, prefix: "+ ", limit: 4)
        case "MultiEdit":
            action = "edit \(file())"
            let edits = input["edits"] as? [[String: Any]] ?? []
            if let first = edits.first {
                addBlock(first["old_string"] as? String, style: .removed, prefix: "- ", limit: 3)
                addBlock(first["new_string"] as? String, style: .added, prefix: "+ ", limit: 3)
            }
            if edits.count > 1 {
                isTruncated = true
                lines.append(("+ \(edits.count - 1) more edits", .meta))
            }
        case "Write":
            action = FileManager.default.fileExists(atPath: input["file_path"] as? String ?? "") ? "overwrite \(file())" : "create \(file())"
            addBlock(input["content"] as? String, style: .added, prefix: "+ ", limit: 6)
        case "NotebookEdit":
            action = "edit \(file("notebook_path"))"
            addBlock(input["new_source"] as? String, style: .added, prefix: "+ ", limit: 6)
        case "Read":
            action = "read \(file())"
            addBlock(input["file_path"] as? String, style: .code, limit: 1)
        case "WebFetch":
            action = "open a web page"
            addBlock(input["url"] as? String, style: .code, limit: 1)
            if let prompt = input["prompt"] as? String {
                if prompt.count > 140 { isTruncated = true }
                addBlock(prompt.oneLine(max: 140), style: .meta, limit: 1)
            }
        case "WebSearch":
            action = "search the web"
            addBlock(input["query"] as? String, style: .code, limit: 1)
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.components(separatedBy: "__")
                let server = parts.count > 1 ? parts[1] : "MCP"
                action = "use \(parts.last ?? tool) (\(server))"
            } else {
                action = "use \(tool)"
            }
            if let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8) {
                addBlock(json.oneLine(max: 300), style: .code, limit: 1)
            }
        }

        let trimmed = lines.prefix(9).enumerated().map { index, entry in
            let shortened = entry.0.count > 180
            if shortened { isTruncated = true }
            let text = shortened ? String(entry.0.prefix(179)) + "…" : entry.0
            return ApprovalPreview.Line(id: index, text: text, style: entry.1)
        }
        return (action, ApprovalPreview(lines: trimmed, isTruncated: isTruncated || lines.count > 9))
    }

    // MARK: Codex
    // Codex runs `notify = [...]` from ~/.codex/config.toml with the event JSON as its last argument.

    func handleCodex(_ data: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        guard (obj["type"] as? String) == "agent-turn-complete" else { return }
        let cwd = obj["cwd"] as? String ?? ""
        let project = cwd.isEmpty ? "Codex" : (cwd as NSString).lastPathComponent
        let thread = obj["thread-id"] as? String ?? obj["turn-id"] as? String ?? "codex"
        let summary = (obj["last-assistant-message"] as? String)?.oneLine(max: 160)
        guard !model.codexChats.hasLiveState(thread) else { return }
        model.agentFinished(id: "codex:\(thread)", agent: .codex, title: project, summary: summary)
        // Codex CLI thread ids are session ids: `codex resume <id>` continues the conversation.
        if let target = ResumeTarget(agent: .codex, sessionID: obj["thread-id"] as? String, cwd: cwd) {
            model.setResumeTarget(id: "codex:\(thread)", target)
        }
    }
}

/// Signals for "is the person actually at the Mac right now?"
enum SystemState {
    static var screenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Seconds since the last keyboard or mouse input.
    static var idleSeconds: Double {
        let kinds: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }
}

/// Pulls the last thing Claude said out of the session transcript (JSONL) for the "done" banner.
enum TranscriptReader {
    /// Tokens used across the session. A response can span several transcript lines that repeat
    /// the same message id, so each id counts once (its last line).
    static func usage(path: String) -> TokenUsage? {
        guard let data = FileManager.default.contents(atPath: path),
              let text = String(data: data, encoding: .utf8) else { return nil }
        var byMessage: [String: TokenUsage] = [:]
        var anonymous = TokenUsage(input: 0, output: 0)
        for line in text.split(separator: "\n") where line.contains("\"usage\"") {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { continue }
            func n(_ key: String) -> Int { usage[key] as? Int ?? 0 }
            let entry = TokenUsage(
                input: n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens"),
                output: n("output_tokens")
            )
            if let id = message["id"] as? String {
                byMessage[id] = entry
            } else {
                anonymous.input += entry.input
                anonymous.output += entry.output
            }
        }
        let total = byMessage.values.reduce(anonymous) { TokenUsage(input: $0.input + $1.input, output: $0.output + $1.output) }
        return total.total > 0 ? total : nil
    }

    static func lastAssistantText(path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 256 * 1024
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }

        for line in text.split(separator: "\n").reversed() {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            let texts = content.compactMap { part -> String? in
                (part["type"] as? String) == "text" ? part["text"] as? String : nil
            }
            let joined = texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return joined }
        }
        return nil
    }
}
