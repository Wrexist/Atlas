import AVFoundation
import Speech

/// Live speech-to-text for the "type or dictate" fields: one tap on a
/// microphone instead of finding the keyboard's own dictation key. Words
/// land in the field as they are heard, after whatever was already typed,
/// so speaking and typing mix freely. Stops by itself after a pause.
@MainActor
@Observable
final class SpeechDictation {
    enum State: Equatable {
        case idle
        case listening
        /// Microphone or speech recognition is off for Atlas in Settings.
        case denied
        /// No recogniser for this language, or it is offline right now.
        case unavailable
    }

    private(set) var state: State = .idle

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    /// Starts listening in `locale`. Each partial transcript is passed to
    /// `onText` joined onto `prefix`, the text the field held before.
    func start(locale: Locale, prefix: String, onText: @escaping @MainActor (String) -> Void) async {
        guard state != .listening else { return }
        guard await Self.authorised() else {
            state = .denied
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            state = .unavailable
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            Self.installTap(on: engine.inputNode, feeding: request)
            engine.prepare()
            try engine.start()
        } catch {
            AppLog.diagnostics.error("Dictation could not start: \(error.localizedDescription, privacy: .public)")
            tearDown()
            state = .unavailable
            return
        }

        self.request = request
        state = .listening
        let lead = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Self.recognise(request, with: recognizer) { [weak self] heard, isFinal in
            if let heard {
                onText(Self.joined(lead, heard))
            }
            if isFinal { self?.stop() }
        }
    }

    func stop() {
        guard state == .listening else { return }
        tearDown()
        state = .idle
    }

    /// Typed text first, then what was said, with one space between.
    nonisolated static func joined(_ typed: String, _ heard: String) -> String {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return heard }
        if heard.isEmpty { return typed }
        return typed + " " + heard
    }

    private func tearDown() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func authorised() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// The tap runs on the audio thread, so it is built outside the main
    /// actor and only touches the request, which takes buffers from any thread.
    nonisolated private static func installTap(on input: AVAudioInputNode, feeding request: SFSpeechAudioBufferRecognitionRequest) {
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    /// Results arrive on a background queue; only the text and whether it
    /// is final cross back to the main actor.
    nonisolated private static func recognise(
        _ request: SFSpeechAudioBufferRecognitionRequest,
        with recognizer: SFSpeechRecognizer,
        update: @escaping @MainActor (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let heard = result?.bestTranscription.formattedString
            let isFinal = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in update(heard, isFinal) }
        }
    }
}
