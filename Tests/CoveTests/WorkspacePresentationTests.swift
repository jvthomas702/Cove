import XCTest
@testable import Cove

final class WorkspacePresentationTests: XCTestCase {
    func testWakeDetectionAndCallAccessAreIndependent() {
        let listening = DotPresentation(state: .listening, hasAccess: false)
        XCTAssertEqual(listening.status, "Listening")
        XCTAssertEqual(listening.action, "Open Dot")
        XCTAssertTrue(listening.needsSetup)
        XCTAssertTrue(listening.hint.contains("Accessibility"))

        let off = DotPresentation(state: .off, hasAccess: true)
        XCTAssertEqual(off.status, "Hands-free off")
        XCTAssertEqual(off.action, "Call Dot")
        XCTAssertFalse(off.needsSetup)
    }

    func testDotSetupKeepsTheSpecificWakeFailureVisible() {
        let blocked = DotPresentation(state: .blocked("Microphone unavailable"), hasAccess: true)
        XCTAssertEqual(blocked.hint, "Microphone unavailable")
        XCTAssertTrue(blocked.needsSetup)
        XCTAssertEqual(DotPresentation(state: .opening, hasAccess: true).action, "Opening…")
    }

    func testSessionDetailsAreHiddenOnlyWhenTheyRepeatThePhase() {
        var task = Activity(id: "codex:1", agent: .codex, title: "Project", detail: "Codex · Running a command",
                            state: .running, startedAt: Date(), updatedAt: Date(), phase: "Running a command")
        XCTAssertTrue(task.isPhaseOnly)
        XCTAssertEqual(task.compactPhase, "Running")
        XCTAssertEqual(task.headerStatus, "Live")
        task.detail = "Running a command in the current project"
        XCTAssertFalse(task.isPhaseOnly)
        XCTAssertEqual(task.headerStatus, "Running a command")
        task.state = .failed
        task.phase = nil
        XCTAssertEqual(task.headerStatus, "Failed")
    }
}
