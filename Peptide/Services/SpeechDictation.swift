import AVFoundation
import Speech

/// Live speech-to-text for the "type or dictate" fields: one tap on a
/// microphone instead of finding the keyboard's own dictation key. Words
/// land in the field as they are heard, after whatever was already typed,
/// so speaking and typing mix freely. Listens until tapped again, the
/// sheet closes, or the recogniser's own time limit ends it.
@MainActor
@Observable
final class SpeechDictation {
    enum State: Equatable {
        case idle
        /// Asking for permission or warming up the microphone.
        case starting
        case listening
        /// Microphone or speech recognition is off for Atlas in Settings.
        case denied
        /// No recogniser for this language, no microphone input, or offline.
        case unavailable
    }

    private(set) var state: State = .idle

    /// Made on start, not with the sheet: SwiftUI evaluates a `@State`
    /// initial value on every rebuild of the view.
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Identifies the running session, so a late callback from a stopped
    /// one cannot stop or write over the next.
    private var session = UUID()

    /// Starts listening in `locale`. Each partial transcript is passed to
    /// `onText` joined onto `prefix`, the text the field held before.
    func start(locale: Locale, prefix: String, onText: @escaping @MainActor (String) -> Void) async {
        guard state != .listening, state != .starting else { return }
        state = .starting
        guard await Self.authorised() else {
            state = .denied
            return
        }
        guard state == .starting else { return }
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            state = .unavailable
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        let engine = AVAudioEngine()
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            guard Self.installTap(on: engine.inputNode, feeding: request) else {
                throw CocoaError(.featureUnsupported)
            }
            engine.prepare()
            try engine.start()
        } catch {
            AppLog.diagnostics.error("Dictation could not start: \(error.localizedDescription, privacy: .public)")
            engine.inputNode.removeTap(onBus: 0)
            Self.releaseAudioSession()
            state = .unavailable
            return
        }

        let current = UUID()
        session = current
        self.engine = engine
        self.recognizer = recognizer
        self.request = request
        state = .listening
        let lead = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Self.recognise(request, with: recognizer) { [weak self] heard, isFinal in
            guard let self, self.session == current else { return }
            if let heard { onText(Self.joined(lead, heard)) }
            if isFinal { self.stop() }
        }
    }

    func stop() {
        guard state == .listening || state == .starting else { return }
        session = UUID()
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        engine = nil
        recognizer = nil
        request = nil
        task = nil
        Self.releaseAudioSession()
        state = .idle
    }

    /// Typed text first, then what was said, with one space between.
    nonisolated static func joined(_ typed: String, _ heard: String) -> String {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return heard }
        if heard.isEmpty { return typed }
        return typed + " " + heard
    }

    /// Back to the app's normal audio, so video and sounds play again.
    private static func releaseAudioSession() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(.ambient)
    }

    /// Speech answers on its own queue, so nothing here is main-actor bound.
    nonisolated private static func authorised() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// The tap runs on the audio thread, so it is built outside the main
    /// actor and only touches the request, which takes buffers from any
    /// thread. No input route (a call, a simulator) gives an empty format,
    /// which `installTap` would raise on, so that is refused here.
    nonisolated private static func installTap(
        on input: AVAudioInputNode,
        feeding request: SFSpeechAudioBufferRecognitionRequest
    ) -> Bool {
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        return true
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
