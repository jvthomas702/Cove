import Combine
import Foundation

/// One message of a session's conversation, as the AI tab shows it.
struct ChatTurn: Identifiable, Equatable {
    enum Role { case you, agent }
    let id = UUID()
    var role: Role
    var text: String

    static func == (a: ChatTurn, b: ChatTurn) -> Bool { a.id == b.id && a.role == b.role && a.text == b.text }
}

/// A `claude -p` in progress that can be stopped.
protocol PromptRun: AnyObject { func cancel() }
extension ClaudeRun: PromptRun {}

/// The `claude` command lines behind the AI tab's prompt box. The prompt itself always goes on stdin.
enum SessionCommand {
    static let stream = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages"]

    /// The next prompt of an existing conversation. With `copyID`, Claude continues a copy that starts
    /// with the whole conversation, for a session some terminal still has open: two processes writing
    /// one transcript can lose messages.
    static func resume(_ sessionID: String, copyID: String?) -> [String] {
        var arguments = stream + ["--resume", sessionID]
        if let copyID { arguments += ["--fork-session", "--session-id", copyID] }
        return arguments
    }

    static func start(_ sessionID: String) -> [String] { stream + ["--session-id", sessionID] }

    /// Session ids in `claude agents --json` (every session with a running process), or nil when the
    /// output isn't that list, as with an older Claude Code.
    static func openSessions(in data: Data) -> Set<String>? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return Set(list.compactMap { $0["sessionId"] as? String })
    }
}

/// Sends what you type in the AI tab to a Claude Code session on this Mac and streams the answer back.
/// The prompt continues the session's own conversation (`claude -p --resume`), so Claude has the
/// original request and everything since. Permission prompts still come to the notch through Cove's hook.
@MainActor final class SessionPrompter: ObservableObject {
    @Published var prompt = ""
    /// Activity id → what was said, oldest first. Kept in memory only.
    @Published private(set) var conversations: [String: [ChatTurn]] = [:]
    /// Prompts waiting for the session's current turn to end.
    @Published private(set) var queued: [String: String] = [:]
    @Published private(set) var running: Set<String> = []
    @Published private(set) var status = ""

    weak var model: IslandModel?
    var resolveExecutable: () -> URL? = { AgentLauncher.findExecutable(.claude) }
    /// Sessions some process has open right now; nil when Claude Code can't say.
    var openSessions: (URL) async -> Set<String>? = SessionPrompter.readOpenSessions
    var startRun: (URL, [String], URL, String, @escaping @Sendable (ClaudeStreamEvent) -> Void,
                   @escaping @Sendable (Int32, String) -> Void) throws -> PromptRun = {
        try ClaudeRun(executable: $0, arguments: $1, folder: $2, prompt: $3, onEvent: $4, onExit: $5)
    }
    var makeSessionID: () -> String = { UUID().uuidString.lowercased() }

    static let maxTurns = 24
    static let maxTurnLength = 8000

    private var runs: [String: PromptRun] = [:]
    /// Sessions Cove started itself, so no terminal has them open.
    private var owned: Set<String> = []
    private var stopped: Set<String> = []
    private var answered: Set<String> = []
    private var streaming: Set<String> = []
    /// The prompt each run was given, to put back if Claude never took it.
    private var sent: [String: String] = [:]

    func isRunning(_ id: String) -> Bool { running.contains(id) }
    func isOwned(_ id: String) -> Bool { owned.contains(id) }
    var hasDraft: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !prompt.contains("\0") }

    func say(_ text: String) { status = text }

    // MARK: Sending

    /// Sends the draft to the activity's session, or queues it while that session is working.
    func send(to id: String) {
        guard hasDraft else { return }
        guard let activity = model?.activity(id), let target = activity.resume, target.agent == .claude else {
            status = "This session can’t take a prompt from here."
            return
        }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard resolveExecutable() != nil else { status = Self.missingCLI; return }
        prompt = ""
        if activity.isLive || isRunning(id) {
            queued[id] = [queued[id], text].compactMap { $0 }.joined(separator: "\n\n")
            status = "Queued. It goes out when this turn ends."
        } else {
            deliver(text, to: id, target: target)
        }
    }

    /// Starts a new Claude Code session in `folder`. Returns its activity id, or nil (with a status).
    @discardableResult
    func start(_ text: String, in folder: URL) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\0") else { return nil }
        guard let executable = resolveExecutable() else { status = Self.missingCLI; return nil }
        let session = makeSessionID()
        let id = "claude:\(session)"
        guard let target = ResumeTarget(agent: .claude, sessionID: session, cwd: folder.path) else { return nil }
        owned.insert(id)
        running.insert(id)
        run(text, id: id, target: target, title: folder.lastPathComponent, executable: executable, arguments: SessionCommand.start(session))
        return id
    }

    func sendQueuedNow(_ id: String) {
        guard !isRunning(id), let text = queued.removeValue(forKey: id) else { return }
        guard let target = model?.activity(id)?.resume else { restore(text); return }
        deliver(text, to: id, target: target)
    }

    /// Takes a queued prompt back into the box.
    func unqueue(_ id: String) {
        guard let text = queued.removeValue(forKey: id) else { return }
        restore(text)
        status = ""
    }

    func stop(_ id: String) {
        guard let run = runs[id] else { return }
        stopped.insert(id)
        run.cancel()
    }

    private func deliver(_ text: String, to id: String, target: ResumeTarget) {
        guard !isRunning(id) else { queued[id] = text; return }
        guard let executable = resolveExecutable() else { restore(text); status = Self.missingCLI; return }
        running.insert(id)
        status = "Sending…"
        let openSessions = self.openSessions
        Task { [weak self] in
            let open = await openSessions(executable)
            guard let self else { return }
            let title = self.model?.activity(id)?.title ?? (target.cwd as NSString).lastPathComponent
            guard open.map({ $0.contains(target.sessionID) }) ?? !self.owned.contains(id) else {
                self.owned.insert(id)
                self.run(text, id: id, target: target, title: title, executable: executable,
                         arguments: SessionCommand.resume(target.sessionID, copyID: nil))
                return
            }
            let copy = self.makeSessionID()
            guard let copyTarget = ResumeTarget(agent: .claude, sessionID: copy, cwd: target.cwd) else {
                self.running.remove(id); self.restore(text); return
            }
            let copyID = "claude:\(copy)"
            self.running.remove(id)
            self.running.insert(copyID)
            self.owned.insert(copyID)
            self.conversations[copyID] = self.conversations[id]
            // Follow the conversation into the copy only if you're still looking at the original.
            let follow = self.model?.selectedAIActivity?.id == id
            self.run(text, id: copyID, target: copyTarget, title: title, executable: executable,
                     arguments: SessionCommand.resume(target.sessionID, copyID: copy))
            if follow { self.model?.followSession(copyID) }
            if self.isRunning(copyID) {
                self.status = "Still open in your terminal, so this continues in a copy here."
            }
        }
    }

    private func run(_ text: String, id: String, target: ResumeTarget, title: String, executable: URL, arguments: [String]) {
        append(ChatTurn(role: .you, text: text), to: id)
        model?.agentStarted(id: id, agent: .claude, title: title, detail: text.oneLine(max: 90), ownerApp: nil)
        model?.setResumeTarget(id: id, target)
        status = ""
        sent[id] = text
        answered.remove(id)
        streaming.remove(id)
        do {
            runs[id] = try startRun(
                executable, arguments, URL(fileURLWithPath: target.cwd), text,
                // The main queue keeps these in order, so the answer always lands before the exit.
                { [weak self] event in DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(event, id: id) } } },
                { [weak self] code, errors in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.exited(code, errors: errors, id: id) } }
                })
        } catch {
            running.remove(id)
            fail("Couldn’t start Claude Code: \(error.localizedDescription)", id: id)
        }
    }

    private func receive(_ event: ClaudeStreamEvent, id: String) {
        guard isRunning(id) else { return }
        switch event {
        case .session:
            break
        case .text(let piece):
            if streaming.contains(id), var turns = conversations[id], let last = turns.indices.last, turns[last].role == .agent {
                turns[last].text = String((turns[last].text + piece).prefix(Self.maxTurnLength))
                conversations[id] = turns
            } else {
                streaming.insert(id)
                append(ChatTurn(role: .agent, text: piece), to: id)
            }
        case .tool:
            // Text after a tool is a new message. The hooks report the tool itself.
            streaming.remove(id)
        case .result(let text, _, let isError, let denied):
            answered.insert(id)
            streaming.remove(id)
            let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if isError {
                if !stopped.contains(id) { fail(answer.isEmpty ? "Claude Code couldn’t answer." : answer, id: id) }
                return
            }
            if !answer.isEmpty {
                if var turns = conversations[id], let last = turns.indices.last, turns[last].role == .agent {
                    turns[last].text = String(answer.prefix(Self.maxTurnLength))
                    conversations[id] = turns
                } else {
                    append(ChatTurn(role: .agent, text: answer), to: id)
                }
            }
            finish(id, summary: answer, failed: false)
            if !denied.isEmpty {
                let tools = Array(Set(denied)).sorted().joined(separator: ", ")
                status = "Claude wasn’t allowed to use \(tools). Continue in Terminal to allow it."
            }
        }
    }

    private func exited(_ code: Int32, errors: String, id: String) {
        runs[id] = nil
        guard running.remove(id) != nil else { return }
        if stopped.remove(id) != nil {
            finish(id, summary: "Stopped", failed: false)
            status = "Stopped."
        } else if !answered.contains(id) {
            let line = errors.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            fail(line ?? "Claude Code stopped (exit \(code)).", id: id)
        }
        sent[id] = nil
        turnEnded(id)
    }

    private func finish(_ id: String, summary: String, failed: Bool) {
        // The Stop hook usually got here first.
        guard let activity = model?.activity(id), activity.isLive else { return }
        model?.agentFinished(id: id, agent: .claude, title: activity.title, summary: summary.oneLine(max: 160), failed: failed)
    }

    private func fail(_ message: String, id: String) {
        finish(id, summary: message, failed: true)
        // Nothing came back, so the prompt never took: offer it again instead of leaving it in the conversation.
        if let text = sent.removeValue(forKey: id), conversations[id]?.last?.role == .you {
            conversations[id]?.removeLast()
            restore(text)
        }
        status = message.oneLine(max: 160)
    }

    /// Puts a prompt that didn't go out back in the box, before anything typed since.
    private func restore(_ text: String) {
        prompt = hasDraft ? text + "\n\n" + prompt : text
    }

    // MARK: What the hooks report

    /// The session finished a turn: send what was waiting for it.
    func turnEnded(_ id: String) {
        guard !isRunning(id), queued[id] != nil else { return }
        sendQueuedNow(id)
    }

    /// A prompt typed in the session's own terminal.
    func notePrompt(_ text: String, id: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Cove already shows its own prompts; tagged text is Claude Code talking to itself.
        guard !isRunning(id), !text.isEmpty, !text.hasPrefix("<") else { return }
        owned.remove(id)   // some terminal has it now
        append(ChatTurn(role: .you, text: text), to: id)
    }

    /// The final message of a turn that ran in the session's own terminal.
    func noteReply(_ text: String, id: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRunning(id), !text.isEmpty, conversations[id]?.last?.text != text else { return }
        append(ChatTurn(role: .agent, text: text), to: id)
    }

    private func append(_ turn: ChatTurn, to id: String) {
        var turn = turn
        turn.text = String(turn.text.prefix(Self.maxTurnLength))
        var turns = conversations[id] ?? []
        turns.append(turn)
        // The original prompt always stays: it says what the session is about.
        if turns.count > Self.maxTurns { turns.removeSubrange(1...(turns.count - Self.maxTurns)) }
        conversations[id] = turns
    }

    /// Drops everything about sessions that are gone from the island.
    func keep(only ids: Set<String>) {
        let known = Set(conversations.keys).union(queued.keys).union(owned)
        for id in known where !ids.contains(id) && !isRunning(id) {
            conversations[id] = nil
            owned.remove(id)
            if let text = queued.removeValue(forKey: id) {
                restore(text)
                status = "That session ended before your prompt went out. It’s back in the box."
            }
        }
    }

    private static let missingCLI = "Install Claude Code and run `claude auth login` in Terminal first."

    /// `claude agents --json`, given five seconds.
    nonisolated static func readOpenSessions(_ executable: URL) async -> Set<String>? {
        await Task.detached(priority: .userInitiated) { () -> Set<String>? in
            let process = Process()
            process.executableURL = executable
            process.arguments = ["agents", "--json"]
            process.environment = ClaudeCLI.environment()
            let output = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            return process.terminationStatus == 0 ? SessionCommand.openSessions(in: data) : nil
        }.value
    }
}
