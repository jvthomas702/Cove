import AppKit
import Combine

enum AstraPhrase {
    // Apple's partial results accumulate across utterances. Only match the newest words.
    static func matches(_ text: String) -> Bool {
        text.range(of: #"(?i)\bhey[\s,–—-]+(?:astra|dot)[\s.!?,]*$"#, options: .regularExpression) != nil
    }
}

@MainActor
protocol WakeListener: AnyObject {
    var onWake: (() -> Void)? { get set }
    var onWakeSessionEnded: (() -> Void)? { get set }
    func startWakeDetection() throws
    func cancel()
}

extension SpeechListener: WakeListener {}

/// Cove owns the microphone only until the wake phrase. ChatGPT owns the call, its
/// audio, and any permissions for work performed by the user's Dot.
@MainActor
final class Astra: ObservableObject {
    enum State: Equatable {
        case off, authorizing, listening, paused, opening, waiting, retrying, blocked(String)

        var label: String {
            switch self {
            case .off: return "Hands-free listening is off"
            case .authorizing: return "Waiting for microphone and speech access"
            case .listening: return "Listening for “Hey Astra” or “Hey Dot” on this Mac"
            case .paused: return "Paused while the Mac or microphone is busy"
            case .opening: return "Opening your Dot…"
            case .waiting: return "Waiting for the microphone"
            case .retrying: return "Restarting on-device recognition…"
            case .blocked(let message): return message
            }
        }
    }

    @Published private(set) var state: State = .off {
        didSet { if state != oldValue { onState?(state) } }
    }
    @Published private(set) var lastResult: DotCall.Result?
    var onState: ((State) -> Void)?
    var onResult: ((DotCall.Result) -> Void)?
    var authorize: () async -> SpeechListener.Failure? = SpeechListener.authorize
    var call: () async -> DotCall.Result = DotCall.start
    var screenLocked: () -> Bool = { SystemState.screenLocked }

    private let listener: WakeListener
    private var enabled = false
    private var authorized = false
    enum PauseReason { case sleep, inactive, locked }
    private var pauses: Set<PauseReason> = []
    private var microphoneBusy = false
    private var claudeBusy = false
    private var work: Task<Void, Never>?
    private var generation = UUID()
    private var restartDelay = 1
    private var canListen: Bool { enabled && pauses.isEmpty && !microphoneBusy && !claudeBusy && !screenLocked() }

    init(listener: WakeListener? = nil) {
        self.listener = listener ?? SpeechListener()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        authorized = false
        restartDelay = 1
        lastResult = nil
        refresh()
    }

    func setPaused(_ reason: PauseReason, _ value: Bool) {
        if value { pauses.insert(reason) } else { pauses.remove(reason) }
        refresh()
    }

    func setMicrophoneBusy(_ value: Bool) {
        guard microphoneBusy != value else { return }
        microphoneBusy = value
        // The press may have just succeeded. Let the handoff complete.
        if state != .opening { refresh() }
    }

    func setClaudeBusy(_ value: Bool) {
        guard claudeBusy != value else { return }
        claudeBusy = value
        refresh()
    }

    private func invalidate() {
        generation = UUID()
        work?.cancel()
        work = nil
        listener.cancel()
        listener.onWake = nil
        listener.onWakeSessionEnded = nil
    }

    private func refresh() {
        invalidate()
        guard enabled else { state = .off; return }
        guard canListen else { state = .paused; return }
        let id = generation
        if !authorized {
            state = .authorizing
            work = Task { [weak self, authorize] in
                guard !Task.isCancelled else { return }
                let failure = await authorize()
                guard let self, self.generation == id else { return }
                if let failure { self.state = .blocked(failure.message); return }
                self.authorized = true
                self.refresh()
            }
            return
        }

        listener.onWake = { [weak self] in
            guard let self, self.generation == id, self.state == .listening else { return }
            guard self.canListen else { self.refresh(); return }
            self.callDot()
        }
        let started = ProcessInfo.processInfo.systemUptime
        listener.onWakeSessionEnded = { [weak self] in
            guard let self, self.generation == id else { return }
            if ProcessInfo.processInfo.systemUptime - started > 4 { self.restartDelay = 1 }
            self.retry()
        }
        do {
            try listener.startWakeDetection()
            state = .listening
            // Rotate before the recognizer's time limit, even if there have been no words.
            schedule(after: 50)
        } catch SpeechListener.Failure.localRecognitionUnavailable {
            state = .blocked(SpeechListener.Failure.localRecognitionUnavailable.message)
        } catch {
            retry()
        }
    }

    private func retry() {
        invalidate()
        state = .retrying
        schedule(after: restartDelay)
        restartDelay = min(30, restartDelay * 2)
    }

    private func schedule(after seconds: Int) {
        let id = generation
        work = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.generation == id, !Task.isCancelled else { return }
            self.refresh()
        }
    }

    /// Also available as an explicit button, without turning on ambient listening.
    func callDot() {
        guard state != .opening, pauses.isEmpty, !screenLocked(), !claudeBusy else { return }
        invalidate()
        let id = generation
        state = .opening
        lastResult = nil
        work = Task { [weak self, call] in
            guard !Task.isCancelled else { return }
            let result = await call()
            guard let self, self.generation == id else { return }
            self.lastResult = result
            self.onResult?(result)
            guard self.enabled else { self.state = .off; return }
            self.state = .waiting
            self.schedule(after: 10)
        }
    }
}
