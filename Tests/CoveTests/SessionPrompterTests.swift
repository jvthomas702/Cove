import XCTest
@testable import Cove

@MainActor final class SessionPrompterTests: XCTestCase {
    private let session = "4f1c2b9e-7d3a-4c55-9e0b-2a6f8d1c3e77"
    private var id: String { "claude:\(session)" }

    private final class FakeRun: PromptRun {
        let arguments: [String]
        let folder: URL
        let prompt: String
        let onEvent: @Sendable (ClaudeStreamEvent) -> Void
        let onExit: @Sendable (Int32, String) -> Void
        var cancelled = false
        init(_ arguments: [String], _ folder: URL, _ prompt: String, _ onEvent: @escaping @Sendable (ClaudeStreamEvent) -> Void,
             _ onExit: @escaping @Sendable (Int32, String) -> Void) {
            self.arguments = arguments; self.folder = folder; self.prompt = prompt; self.onEvent = onEvent; self.onExit = onExit
        }
        func cancel() { cancelled = true }
        func answer(_ text: String) {
            onEvent(.text(text))
            onEvent(.result(text: text, sessionID: nil, isError: false, denied: []))
            onExit(0, "")
        }
    }

    private var runs: [FakeRun] = []

    private func makeModel(open: Set<String>? = []) -> IslandModel {
        var config = CoveConfig(); config.sounds = false; config.calendar = false
        let recap = FileManager.default.temporaryDirectory.appendingPathComponent("cove-prompt-\(UUID().uuidString).json")
        let model = IslandModel(config: config, recapStore: AgentRecapStore(url: recap))
        runs = []
        model.sessionPrompts.resolveExecutable = { URL(fileURLWithPath: "/usr/bin/true") }
        model.sessionPrompts.openSessions = { _ in open }
        model.sessionPrompts.startRun = { [unowned self] _, arguments, folder, prompt, onEvent, onExit in
            let run = FakeRun(arguments, folder, prompt, onEvent, onExit)
            self.runs.append(run)
            return run
        }
        return model
    }

    private func hook(_ model: IslandModel, _ event: String, _ extra: [String: Any] = [:]) throws {
        var payload: [String: Any] = ["hook_event_name": event, "session_id": session, "cwd": "/tmp"]
        payload.merge(extra) { $1 }
        AgentBridge(model: model).handleClaude(try JSONSerialization.data(withJSONObject: payload))
    }

    private func finishedSession(_ model: IslandModel) throws {
        try hook(model, "UserPromptSubmit", ["prompt": "Fix the login bug"])
        try hook(model, "Stop", ["last_assistant_message": "Fixed in auth.swift."])
        model.selectAIActivity(try XCTUnwrap(model.activity(id)))
    }

    private func wait(_ message: String = "timed out", until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), message)
    }

    func testCommandLines() {
        XCTAssertEqual(SessionCommand.resume("abc", copyID: nil), SessionCommand.stream + ["--resume", "abc"])
        XCTAssertEqual(SessionCommand.resume("abc", copyID: "new"),
                       SessionCommand.stream + ["--resume", "abc", "--fork-session", "--session-id", "new"])
        XCTAssertEqual(SessionCommand.start("new"), SessionCommand.stream + ["--session-id", "new"])
        XCTAssertEqual(SessionCommand.openSessions(in: Data(#"[{"pid":1,"sessionId":"a","status":"idle"},{"pid":2}]"#.utf8)), ["a"])
        XCTAssertEqual(SessionCommand.openSessions(in: Data("[]".utf8)), [])
        XCTAssertNil(SessionCommand.openSessions(in: Data("error: unknown option '--json'".utf8)))
    }

    func testHooksBuildTheConversationFromTheOriginalPrompt() throws {
        let model = makeModel()
        try hook(model, "UserPromptSubmit", ["prompt": "Fix the login bug"])
        try hook(model, "UserPromptSubmit", ["prompt": "<task-notification>done</task-notification>"])
        try hook(model, "Stop", ["last_assistant_message": "Fixed in auth.swift."])
        XCTAssertEqual(model.sessionPrompts.conversations[id]?.map(\.text), ["Fix the login bug", "Fixed in auth.swift."])
        XCTAssertEqual(model.sessionPrompts.conversations[id]?.map(\.role), [.you, .agent])
        XCTAssertEqual(model.sessionTitle(try XCTUnwrap(model.activity(id))), "Fix the login bug")
    }

    func testPromptContinuesTheSelectedSessionAndStreamsTheAnswer() async throws {
        let model = makeModel()
        try finishedSession(model)
        XCTAssertEqual(model.composeTarget, .session)
        model.sessionPrompts.prompt = "  Add a test  "
        model.sendToSelectedSession()
        XCTAssertEqual(model.sessionPrompts.prompt, "")
        try await wait { !runs.isEmpty }
        XCTAssertEqual(runs[0].arguments, SessionCommand.resume(session, copyID: nil))
        XCTAssertEqual(runs[0].prompt, "Add a test")
        XCTAssertEqual(runs[0].folder.path, "/tmp")
        XCTAssertEqual(model.activity(id)?.state, .running)
        // Cove's own hook reports the same prompt; it must not show twice.
        try hook(model, "UserPromptSubmit", ["prompt": "Add a test"])
        runs[0].onEvent(.text("Added "))
        runs[0].onEvent(.text("one."))
        try await wait { model.sessionPrompts.conversations[id]?.last?.text == "Added one." }
        runs[0].onEvent(.result(text: "Added one.", sessionID: nil, isError: false, denied: []))
        runs[0].onExit(0, "")
        try await wait { !model.sessionPrompts.isRunning(id) }
        XCTAssertEqual(model.sessionPrompts.conversations[id]?.map(\.text), ["Fix the login bug", "Fixed in auth.swift.", "Add a test", "Added one."])
        XCTAssertEqual(model.activity(id)?.state, .done)
    }

    func testSessionStillOpenInATerminalContinuesInACopy() async throws {
        for open in [Set([session]), nil] as [Set<String>?] {
            let model = makeModel(open: open)
            model.sessionPrompts.makeSessionID = { "0a0a0a0a-1111-4111-8111-222222222222" }
            try finishedSession(model)
            model.sessionPrompts.prompt = "Add a test"
            model.sendToSelectedSession()
            try await wait { !runs.isEmpty }
            let copy = "claude:0a0a0a0a-1111-4111-8111-222222222222"
            XCTAssertEqual(runs[0].arguments, SessionCommand.resume(session, copyID: "0a0a0a0a-1111-4111-8111-222222222222"))
            XCTAssertEqual(model.selectedAIActivity?.id, copy)
            XCTAssertEqual(model.composeTarget, .session)
            XCTAssertEqual(model.sessionPrompts.conversations[copy]?.map(\.text), ["Fix the login bug", "Fixed in auth.swift.", "Add a test"])
            XCTAssertEqual(model.sessionPrompts.conversations[id]?.count, 2)
            XCTAssertTrue(model.shouldRouteApproval(activityID: copy))
            runs[0].answer("Done.")
            try await wait { !model.sessionPrompts.isRunning(copy) }
        }
    }

    func testPromptWaitsForAWorkingSession() async throws {
        let model = makeModel()
        try finishedSession(model)
        try hook(model, "UserPromptSubmit", ["prompt": "Now refactor"])
        model.sessionPrompts.prompt = "Then add docs"
        model.sendToSelectedSession()
        XCTAssertEqual(model.sessionPrompts.queued[id], "Then add docs")
        XCTAssertTrue(runs.isEmpty)
        model.sessionPrompts.unqueue(id)
        XCTAssertEqual(model.sessionPrompts.prompt, "Then add docs")
        model.sendToSelectedSession()
        try hook(model, "Stop", ["last_assistant_message": "Refactored."])
        try await wait { !runs.isEmpty }
        XCTAssertEqual(runs[0].prompt, "Then add docs")
        XCTAssertNil(model.sessionPrompts.queued[id])
    }

    func testFailureAndStopKeepYourWords() async throws {
        let model = makeModel()
        try finishedSession(model)
        model.sessionPrompts.prompt = "Add a test"
        model.sendToSelectedSession()
        try await wait { !runs.isEmpty }
        runs[0].onExit(1, "Error: not signed in\n")
        try await wait { !model.sessionPrompts.isRunning(id) }
        XCTAssertEqual(model.sessionPrompts.prompt, "Add a test")
        XCTAssertEqual(model.sessionPrompts.status, "Error: not signed in")
        XCTAssertEqual(model.activity(id)?.state, .failed)
        XCTAssertEqual(model.sessionPrompts.conversations[id]?.count, 2)

        model.sendToSelectedSession()
        try await wait { runs.count == 2 }
        model.sessionPrompts.stop(id)
        XCTAssertTrue(runs[1].cancelled)
        runs[1].onExit(130, "")
        try await wait { !model.sessionPrompts.isRunning(id) }
        XCTAssertEqual(model.sessionPrompts.status, "Stopped.")
        XCTAssertEqual(model.sessionPrompts.prompt, "")
        XCTAssertEqual(model.activity(id)?.isLive, false)
    }

    func testNewClaudeTaskRunsHereAndTheBoxFollowsIt() async throws {
        let model = makeModel()
        model.sessionPrompts.makeSessionID = { [session] in session }
        XCTAssertEqual(model.composeTarget, .newTask)
        model.agentLauncher.folder = FileManager.default.temporaryDirectory
        model.agentLauncher.prompt = "Explain this project"
        model.startTask()
        XCTAssertEqual(runs.first?.arguments, SessionCommand.start(session))
        XCTAssertEqual(model.agentLauncher.prompt, "")
        XCTAssertEqual(model.selectedAIActivity?.id, id)
        XCTAssertEqual(model.composeTarget, .session)
        runs[0].answer("It’s a notch app.")
        try await wait { !model.sessionPrompts.isRunning(id) }
        XCTAssertEqual(model.sessionPrompts.conversations[id]?.map(\.text), ["Explain this project", "It’s a notch app."])
    }

    func testADraftNeverMovesToAnotherSessionOnItsOwn() throws {
        let model = makeModel()
        try finishedSession(model)
        model.sessionPrompts.prompt = "Half a tho"
        model.holdComposer()
        // Another session gets busy and would sort first.
        let other = "claude:99999999-7d3a-4c55-9e0b-2a6f8d1c3e77"
        model.agentStarted(id: other, agent: .claude, title: "Other", detail: "", ownerApp: nil)
        model.aimComposerIfIdle()
        XCTAssertEqual(model.selectedAIActivity?.id, id)
        model.removeActivity(id)
        model.sendToSelectedSession()
        XCTAssertTrue(runs.isEmpty)
        XCTAssertEqual(model.sessionPrompts.prompt, "Half a tho")
        // Picking a new task takes the draft along.
        model.chooseComposer(.newTask, agent: .codex)
        XCTAssertEqual(model.agentLauncher.prompt, "Half a tho")
        XCTAssertEqual(model.sessionPrompts.prompt, "")
    }

    func testOpeningASessionInTerminalSendsNothing() throws {
        let target = try XCTUnwrap(ResumeTarget(agent: .claude, sessionID: session, cwd: "/tmp"))
        let script = try ResumeCommand.prepareOpen(target, executable: URL(fileURLWithPath: "/usr/bin/true"))
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        let source = try String(contentsOf: script, encoding: .utf8)
        XCTAssertTrue(source.contains("cd -- '/tmp' && exec '/usr/bin/true' --resume '\(session)'\n"))
    }
}
