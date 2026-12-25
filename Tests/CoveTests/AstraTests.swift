import XCTest
@testable import Cove

final class DotRoutingTests: XCTestCase {
    func testOnlyRecentWholeWakeWordsTrigger() {
        for phrase in ["Hey Astra", "HEY, ASTRA!", "Hey  Astra?", "a previous sentence. Hey Astra",
                       "Hey Dot", "HEY, DOT!", "Hey—Dot", "something else. hey dot."] {
            XCTAssertTrue(AstraPhrase.matches(phrase), phrase)
        }
        for phrase in ["Astra", "they astra", "Hey Astral", "Hey Ashley", "hey a star",
                       "Hey Astra was yesterday", "Hey", "Astra Hey", "Hey Siri", "Hey Astro",
                       "Dot", "they dot", "Hey Dottie", "Hey dots", "Hey Dot com", "Hey Doc"] {
            XCTAssertFalse(AstraPhrase.matches(phrase), phrase)
        }
    }

    func testOldConfigurationsNeverEnableAmbientListening() throws {
        var config = try JSONDecoder().decode(CoveConfig.self, from: Data(#"{"voiceAssistant":true}"#.utf8))
        XCTAssertFalse(config.heyAstra)
        config.heyAstra = true
        config.voiceAssistant = false
        let saved = try JSONDecoder().decode(CoveConfig.self, from: JSONEncoder().encode(config))
        XCTAssertTrue(saved.heyAstra)
        XCTAssertFalse(saved.voiceAssistant)
    }

    func testOnlyDotCallButtonIsEligible() {
        XCTAssertEqual(DotCall.destination.absoluteString, "codex://dots")
        XCTAssertEqual(DotCall.control(label: "Start call", enabled: true), .start)
        XCTAssertTrue(DotCall.isButton("AXCheckBox"))
        XCTAssertTrue(DotCall.isButton("AXButton"))
        XCTAssertFalse(DotCall.isButton("AXStaticText"))
        XCTAssertEqual(DotCall.control(label: "Start call", enabled: true, pressed: true), .disabled)
        XCTAssertEqual(DotCall.control(label: "Start call", enabled: false), .disabled)
        XCTAssertEqual(DotCall.control(label: "Hang up", enabled: true), .active)
        XCTAssertEqual(DotCall.control(label: "Call in progress", enabled: false), .active)
        for other in ["Start voice chat", "Call", "Allow", "Call +1234567", "Start call recording", "Send message"] {
            XCTAssertEqual(DotCall.control(label: other, enabled: true), .ignore)
        }
        XCTAssertTrue(DotCall.isAppPage(URL(string: "app://-/index.html")!))
        XCTAssertTrue(DotCall.isAppPage(URL(string: "https://chatgpt.com/dots/home")!))
        XCTAssertFalse(DotCall.isAppPage(URL(string: "https://example.org/dots")!))
        XCTAssertFalse(DotCall.isAppPage(URL(string: "https://chatgpt.com/dots-fake")!))
        XCTAssertFalse(DotCall.permitsStart(page: nil, classes: []))
        let header = ["conversation-header-control"]
        XCTAssertTrue(DotCall.permitsStart(page: nil, classes: header))
        XCTAssertFalse(DotCall.permitsStart(page: URL(string: "https://example.org/dots"), classes: header))
    }

    @MainActor func testCallRequiresConfirmationAndNeverPressesTwice() async {
        var time: TimeInterval = 0
        var checks = [Bool]()
        let result = await DotCall.handoff(scan: { canPress, _ in
            checks.append(canPress)
            if checks.count == 1 { return .pressed }
            return checks.count == 3 ? .active : .waiting(.missingButton)
        }, now: { time }, pause: { time += 1 })
        XCTAssertEqual(result, .active)
        XCTAssertEqual(checks, [true, false, false])
        var presses = 0
        let timeout = await DotCall.handoff(scan: { canPress, _ in
            if canPress { presses += 1; return .pressed }
            return .waiting(.missingButton)
        }, now: { time }, pause: { time += 1 })
        XCTAssertEqual(timeout, .unconfirmed)
        XCTAssertEqual(presses, 1)
        let active = await DotCall.handoff(scan: { _, _ in .active })
        XCTAssertEqual(active, .alreadyActive)
        let failed = await DotCall.handoff(scan: { _, _ in .failed })
        XCTAssertEqual(failed, .pressFailed)
    }
}

@MainActor private final class TestWakeListener: WakeListener {
    var onWake: (() -> Void)?
    var onWakeSessionEnded: (() -> Void)?
    var running = false
    var error: SpeechListener.Failure?
    func startWakeDetection() throws {
        if let error { throw error }
        running = true
    }
    func cancel() { running = false }
}

@MainActor final class AstraTests: XCTestCase {
    private func makeAstra(_ listener: TestWakeListener) -> Astra {
        let astra = Astra(listener: listener)
        astra.screenLocked = { false }
        astra.authorize = { nil }
        astra.call = { XCTFail("Unexpected call"); return .unavailable }
        return astra
    }

    private func waitFor(_ state: Astra.State, in astra: Astra) async {
        for _ in 0..<100 where astra.state != state { await Task.yield() }
        XCTAssertEqual(astra.state, state)
    }

    func testOneWakeReleasesMicrophoneBeforeCallAndIgnoresStaleResults() async {
        let listener = TestWakeListener()
        let astra = makeAstra(listener)
        var calls = 0
        astra.call = {
            XCTAssertFalse(listener.running)
            calls += 1
            return .active
        }
        astra.setEnabled(true)
        await waitFor(.listening, in: astra)
        XCTAssertTrue(listener.running)
        let stale = listener.onWake
        listener.onWake?()
        XCTAssertFalse(listener.running)
        stale?()
        astra.callDot()
        await waitFor(.waiting, in: astra)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(astra.lastResult, .active)
        astra.setMicrophoneBusy(true)
        XCTAssertEqual(astra.state, .paused)
        astra.setMicrophoneBusy(false)
        XCTAssertEqual(astra.state, .listening)
        stale?()
        XCTAssertEqual(astra.state, .listening)
        astra.setEnabled(false)
        XCTAssertFalse(listener.running)
    }

    func testBusyMicClaudeAndLockAllPauseAndResume() async {
        let listener = TestWakeListener()
        let astra = makeAstra(listener)
        astra.setMicrophoneBusy(true)
        astra.setEnabled(true)
        XCTAssertEqual(astra.state, .paused)
        astra.setMicrophoneBusy(false)
        await waitFor(.listening, in: astra)
        let stale = listener.onWake
        astra.setClaudeBusy(true)
        XCTAssertFalse(listener.running)
        astra.setPaused(.locked, true)
        astra.setPaused(.sleep, true)
        astra.setClaudeBusy(false)
        astra.setPaused(.sleep, false)
        XCTAssertFalse(listener.running)
        stale?()
        astra.callDot()
        XCTAssertEqual(astra.state, .paused)
        astra.setPaused(.locked, false)
        XCTAssertTrue(listener.running)
        astra.screenLocked = { true }
        listener.onWake?()
        XCTAssertEqual(astra.state, .paused)
        astra.setEnabled(false)
        XCTAssertEqual(astra.state, .off)
        XCTAssertFalse(listener.running)
    }

    func testPermissionDenialAndUnsupportedDeviceNeverStartRecording() async {
        let listener = TestWakeListener()
        let astra = makeAstra(listener)
        astra.authorize = { .microphoneDenied }
        astra.setEnabled(true)
        await waitFor(.blocked(SpeechListener.Failure.microphoneDenied.message), in: astra)
        XCTAssertFalse(listener.running)
        astra.authorize = { nil }
        listener.error = .localRecognitionUnavailable
        astra.setEnabled(true)
        await waitFor(.blocked(SpeechListener.Failure.localRecognitionUnavailable.message), in: astra)
        XCTAssertFalse(listener.running)
    }

    func testDisablingWhileAuthorizingOrRetryingCancelsPendingWork() async {
        let listener = TestWakeListener()
        let astra = makeAstra(listener)
        astra.setEnabled(true)
        astra.setEnabled(false)
        await Task.yield()
        XCTAssertFalse(listener.running)
        astra.setEnabled(true)
        await waitFor(.listening, in: astra)
        let stale = listener.onWake
        listener.onWakeSessionEnded?()
        XCTAssertEqual(astra.state, .retrying)
        XCTAssertFalse(listener.running)
        astra.setEnabled(false)
        stale?()
        XCTAssertEqual(astra.state, .off)
    }

    func testManualButtonDoesNotEnableWakeOrRequestMicrophone() async {
        let listener = TestWakeListener()
        let astra = makeAstra(listener)
        astra.authorize = { XCTFail("Unexpected permission request"); return nil }
        astra.call = { .needsAccess }
        astra.callDot()
        await waitFor(.off, in: astra)
        XCTAssertEqual(astra.lastResult, .needsAccess)
        XCTAssertFalse(listener.running)
    }
}
