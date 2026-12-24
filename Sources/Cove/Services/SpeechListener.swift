import AVFoundation
import Speech

/// Turns the microphone into text with Apple's speech recognition, on-device when the Mac supports it.
/// Reports the words as they're recognised and the input level for the waveform.
@MainActor
final class SpeechListener {
    enum Failure: Error, Equatable {
        case microphoneDenied, speechDenied, unavailable, noInput, localRecognitionUnavailable

        var message: String {
            switch self {
            case .microphoneDenied: return "Cove can't use the microphone. Allow it in System Settings → Privacy & Security → Microphone."
            case .speechDenied: return "Cove can't use speech recognition. Allow it in System Settings → Privacy & Security → Speech Recognition."
            case .unavailable: return "Speech recognition isn't available right now."
            case .noInput: return "No microphone found."
            case .localRecognitionUnavailable: return "Hands-free calling needs on-device English speech recognition on this Mac."
            }
        }
    }

    var onTranscript: ((String) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onWake: (() -> Void)?
    var onWakeSessionEnded: (() -> Void)?
    private(set) var transcript = ""
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finish: ((String) -> Void)?
    private var running = false
    private var tapInstalled = false
    private var recognitionID = UUID()
    private var recognitionEnded = false

    /// Asks for the microphone and speech recognition the first time; afterwards it returns at once.
    static func authorize() async -> Failure? {
        let microphone: Bool = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
        }
        guard microphone else { return .microphoneDenied }
        guard !Task.isCancelled else { return .unavailable }
        let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return speech == .authorized ? nil : .speechDenied
    }

    func start(contextualStrings: [String] = SpeechVocabulary.builtIn) throws {
        try start(contextualStrings: contextualStrings, wakeOnly: false)
    }

    func startWakeDetection() throws {
        try start(contextualStrings: ["Hey Astra", "Hey Dot", "Astra", "Dot"], wakeOnly: true)
    }

    private func start(contextualStrings: [String], wakeOnly: Bool) throws {
        cancel()
        let id = recognitionID
        recognitionEnded = false
        let english = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer = wakeOnly ? english : (SFSpeechRecognizer() ?? english),
              recognizer.isAvailable else { throw Failure.unavailable }
        guard !wakeOnly || recognizer.supportsOnDeviceRecognition else { throw Failure.localRecognitionUnavailable }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = !wakeOnly
        request.taskHint = wakeOnly ? .search : .dictation
        request.contextualStrings = contextualStrings
        request.requiresOnDeviceRecognition = wakeOnly || recognizer.supportsOnDeviceRecognition

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: Self.tap(request: request, showLevel: !wakeOnly, level: { [weak self] level in
                             Task { @MainActor in
                                 guard let self, self.recognitionID == id else { return }
                                 self.onLevel?(level)
                             }
                         }))
        tapInstalled = true
        self.request = request
        transcript = ""
        task = recognizer.recognitionTask(with: request, resultHandler: Self.results(wakeOnly: wakeOnly) { [weak self] text, final, failed in
            Task { @MainActor in
                guard let self, self.recognitionID == id else { return }
                if wakeOnly {
                    if text != nil && !failed {
                        self.cancel()
                        self.onWake?()
                    } else if final || failed {
                        self.cancel()
                        self.onWakeSessionEnded?()
                    }
                } else {
                    self.receive(text: text, final: final, failed: failed)
                }
            }
        })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            cancel()
            throw Failure.noInput
        }
        running = true
    }

    /// Stops listening and hands back the words: the final recognition, or what was heard so far if
    /// that doesn't come within a moment.
    func stop(_ done: @escaping (String) -> Void) {
        guard running || task != nil else { done(transcript); return }
        finish = done
        stopAudio()
        request?.endAudio()
        if recognitionEnded { complete(); return }
        let id = recognitionID
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.recognitionID == id else { return }
                self.complete()
            }
        }
    }

    func cancel() {
        recognitionID = UUID()
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        finish = nil
        transcript = ""
        recognitionEnded = false
    }

    private func stopAudio() {
        if running { engine.stop() }
        running = false
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
    }

    private func receive(text: String?, final: Bool, failed: Bool) {
        if let text, !text.isEmpty {
            transcript = SpeechVocabulary.normalize(text)
            onTranscript?(transcript)
        }
        if final || failed { recognitionEnded = true; complete() }
    }

    private func complete() {
        guard let done = finish else { return }
        finish = nil
        recognitionID = UUID()
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        done(transcript)
    }

    // The audio tap and the recognition callback run on background queues. They're built here, outside
    // the main actor, so neither closure is treated as main-actor code.

    nonisolated private static func tap(request: SFSpeechAudioBufferRecognitionRequest, showLevel: Bool,
                                        level: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            if showLevel { level(Self.level(of: buffer)) }
        }
    }

    nonisolated private static func results(wakeOnly: Bool, _ forward: @escaping @Sendable (String?, Bool, Bool) -> Void)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            if wakeOnly {
                // Only the wake signal crosses to the main actor. Never retain ambient speech in transcript.
                let heard = result.map { AstraPhrase.matches($0.bestTranscription.formattedString) } ?? false
                if heard || result?.isFinal == true || error != nil {
                    forward(heard ? "wake" : nil, result?.isFinal ?? false, error != nil)
                }
            } else {
                forward(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
            }
        }
    }

    /// 0…1 from the buffer's loudness: -50 dB and below is silence, 0 dB is full.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let rms = (sum / Float(count)).squareRoot()
        let decibels = 20 * log10(max(rms, 0.000_001))
        return Double(min(max((decibels + 50) / 50, 0), 1))
    }
}
