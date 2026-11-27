import AppKit
import AVFoundation
@preconcurrency import Speech
import SwiftUI
import AirPoiseCore

private final class SpeechAudioInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var audibleAt: ContinuousClock.Instant?

    var lastAudibleAt: ContinuousClock.Instant? { lock.withLock { audibleAt } }

    func use(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock { self.request = request }
    }

    func append(_ buffer: AVAudioPCMBuffer, isAudible: Bool) {
        lock.withLock {
            if isAudible { audibleAt = .now }
            request?.append(buffer)
        }
    }
}

@MainActor
final class VoiceCapture: ObservableObject {
    enum Phase { case idle, starting, listening, finishing, result }
    enum Mode { case commands([VoiceBinding]), dictation(DictationSettings) }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var transcript = ""
    @Published private(set) var level: Double = 0
    @Published private(set) var status = ""
    @Published private(set) var commandMode = false
    @Published private(set) var canCopy = false

    var onAction: ((BoundAction, @escaping (String) -> Void) -> Void)?
    var onDictation: ((String, ActionRunner.DictationTarget?) async -> String)?
    var onDismiss: (() -> Void)?

    var isBusy: Bool { phase == .starting || phase == .listening || phase == .finishing }

    private var session = UUID()
    private var mode: Mode?
    private var target: ActionRunner.DictationTarget?
    private var stopPhraseDetected = false
    private var dictationTranscript = DictationTranscript()
    private var retriedEmptyFinal = false
    private var engine: AVAudioEngine?
    private var audioInput: SpeechAudioInput?
    private var audioConfigurationObserver: NSObjectProtocol?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionID = UUID()
    private var recognitionStartedAt = ContinuousClock.now
    private var lastActivity: ContinuousClock.Instant?
    private var timeout: Task<Void, Never>?
    private var finalization: Task<Void, Never>?
    private var dictation: Task<Void, Never>?

    func start(mode: Mode, target: ActionRunner.DictationTarget? = nil) {
        guard !isBusy else { return }
        close()
        switch mode {
        case .commands(let bindings):
            commandMode = true
            let assigned = bindings.filter(\.isAssigned)
            guard !assigned.isEmpty else {
                showResult("Add and enable a command in AirPoise Settings → Voice Commands.")
                return
            }
            self.mode = .commands(assigned)
        case .dictation:
            commandMode = false
            self.mode = mode
            self.target = target
        }
        let id = session
        status = "Preparing microphone…"
        phase = .starting

        Task {
            let speechAccess = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard session == id else { return }
            guard speechAccess == .authorized else {
                showResult("Allow AirPoise in System Settings → Privacy & Security → Speech Recognition.")
                return
            }
            let microphoneAccess = await AVCaptureDevice.requestAccess(for: .audio)
            guard session == id else { return }
            guard microphoneAccess else {
                showResult("Allow AirPoise in System Settings → Privacy & Security → Microphone.")
                return
            }
            beginListening(session: id)
        }
    }

    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        status = "Finishing…"
        removeAudioTap()
        request?.endAudio()
        recognition?.finish()
        timeout?.cancel()
        let id = session
        finalization = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, session == id else { return }
            complete(canRunCommand: true)
        }
    }

    func close() {
        session = UUID()
        dictation?.cancel()
        dictation = nil
        stopRecognition()
        target = nil
        mode = nil
        stopPhraseDetected = false
        dictationTranscript = DictationTranscript()
        retriedEmptyFinal = false
        phase = .idle
        transcript = ""
        canCopy = false
        onDismiss?()
    }

    func copyText() {
        guard canCopy else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript, forType: .string)
        close()
    }

    private func beginListening(session id: UUID, retryMicrophone: Bool = true) {
        guard let mode else { return }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            showResult("On-device speech recognition is unavailable for your current language.")
            return
        }
        guard recognizer.isAvailable else {
            showResult("Speech recognition is temporarily unavailable. Try again in a moment.")
            return
        }
        switch mode {
        case .commands:
            status = "Say a saved phrase, then pause."
        case .dictation(let settings):
            let phrase = settings.stopPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let pause = settings.effectivePauseLength
            if !settings.hasStopPhrase {
                status = pause > 0 ? "Pause for \(pause.formatted()) seconds to insert." : "Click Insert now when you’re ready."
            } else if pause > 0 {
                status = "Say “\(phrase)” or pause for \(pause.formatted()) seconds."
            } else {
                status = "Say “\(phrase)” to insert."
            }
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            showResult("No microphone input is available.")
            return
        }

        let audioInput = SpeechAudioInput()
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { @Sendable [weak self] buffer, _ in
            let level = Self.measureLevel(buffer)
            // Record activity before queuing UI work so a buffer that arrives
            // near the pause deadline can keep the session open.
            audioInput.append(buffer, isAudible: level >= 0.18)
            Task { @MainActor in
                guard let self, self.session == id, self.phase == .listening else { return }
                self.level = level
            }
        }
        self.engine = engine
        self.audioInput = audioInput
        self.recognizer = recognizer
        audioConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.session == id, self.phase == .listening,
                      self.engine?.isRunning == false else { return }
                if retryMicrophone, self.transcript.isEmpty, self.lastActivity == nil,
                   self.audioInput?.lastAudibleAt == nil {
                    self.stopRecognition()
                    let nextSession = UUID()
                    self.session = nextSession
                    self.beginListening(session: nextSession, retryMicrophone: false)
                } else {
                    self.showResult("The microphone input changed. Start again.",
                                    canCopy: !self.commandMode && !self.transcript.isEmpty)
                }
            }
        }

        startRecognition(using: recognizer, mode: mode, session: id)
        do {
            try engine.start()
        } catch {
            showResult("Couldn’t start the microphone. Check your sound input and try again.")
            return
        }
        phase = .listening
        watchInactivity(session: id)
    }

    private func startRecognition(using recognizer: SFSpeechRecognizer, mode: Mode, session id: UUID) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        switch mode {
        case .commands(let bindings):
            request.contextualStrings = bindings.map(\.phrase)
        case .dictation(let settings):
            request.taskHint = .dictation
            if settings.hasStopPhrase { request.contextualStrings = [settings.stopPhrase] }
        }

        let taskID = UUID()
        recognitionID = taskID
        recognitionStartedAt = .now
        audioInput?.use(request)
        recognition?.cancel()
        self.request = request
        recognition = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let transcription = result?.bestTranscription
            let text = transcription?.formattedString
            let timing = transcription.flatMap(Self.transcriptionTiming)
            let final = result?.isFinal == true
            let failed = error != nil
            let failure = error as NSError?
            // Speech reports a request with no recognized speech as terminal.
            // In dictation, a quiet stretch is governed by the user's pause.
            let noSpeech = failure?.domain == "kAFAssistantErrorDomain" && failure?.code == 1110
            Task { @MainActor in
                self?.receive(text: text, timing: timing, final: final, failed: failed,
                              noSpeech: noSpeech, session: id, taskID: taskID)
            }
        }
    }

    private func watchInactivity(session id: UUID) {
        guard let mode else { return }
        let maximum: Duration
        let pauseLength: Duration?
        switch mode {
        case .commands:
            maximum = .seconds(50)
            pauseLength = .seconds(1)
        case .dictation(let settings):
            // Complete before the system speech recognition request's one-minute limit.
            maximum = .seconds(58)
            let configured = settings.effectivePauseLength
            pauseLength = configured > 0 ? .seconds(configured) : nil
        }
        let started = ContinuousClock.now
        timeout = Task {
            var warnedAboutLimit = false
            while !Task.isCancelled, session == id, phase == .listening {
                let latest = [lastActivity, audioInput?.lastAudibleAt].compactMap { $0 }.max()
                let now = ContinuousClock.now
                let elapsed = now - started
                let silence = latest.map { now - $0 }
                if !commandMode, let silence, silence >= .milliseconds(500) {
                    dictationTranscript.markPause()
                }
                let inactive: Bool
                if let pauseLength, let silence {
                    inactive = silence >= pauseLength
                } else {
                    inactive = commandMode && elapsed >= .seconds(8)
                }
                if inactive || elapsed >= maximum {
                    finish()
                    return
                }
                if !commandMode && elapsed >= maximum - .seconds(8) && !warnedAboutLimit {
                    status = "Finishing at about one minute. You can start another dictation."
                    warnedAboutLimit = true
                }
                try? await Task.sleep(for: .milliseconds(75))
            }
        }
    }

    private func receive(text: String?, timing: ClosedRange<TimeInterval>?, final: Bool, failed: Bool,
                         noSpeech: Bool, session id: UUID, taskID: UUID) {
        guard session == id, recognitionID == taskID, request != nil,
              phase == .listening || phase == .finishing else { return }
        if let text {
            if case .dictation(let settings) = mode {
                var candidate = dictationTranscript
                candidate.update(text, timing: timing)
                let combined = candidate.text
                if let content = settings.textBeforeStopPhrase(in: combined) {
                    dictationTranscript = candidate
                    stopPhraseDetected = true
                    transcript = content
                    if !final && !failed { finish() }
                } else if !stopPhraseDetected {
                    dictationTranscript = candidate
                    updateTranscript(combined, final: final)
                }
            } else if final || !text.isEmpty {
                updateTranscript(text, final: final)
            }
        }
        if (final && !failed || noSpeech), phase == .listening, !stopPhraseDetected,
           let mode, case .dictation = mode, let recognizer {
            let instantEmpty = (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                && ContinuousClock.now - recognitionStartedAt < .milliseconds(400)
            if instantEmpty && retriedEmptyFinal {
                showInterruptedDictation()
                return
            }
            retriedEmptyFinal = instantEmpty
            // An OS speech endpoint can finish a request before our configured pause.
            // Keep capturing into a fresh request and preserve the accumulated text.
            dictationTranscript.beginNextRequest()
            startRecognition(using: recognizer, mode: mode, session: id)
            return
        }
        if failed, phase == .listening, !commandMode, !transcript.isEmpty, !stopPhraseDetected {
            showInterruptedDictation()
            return
        }
        if final || failed {
            // Finish or silence permits an exact-phrase fallback if Speech stops
            // without a final result. An interruption while listening cannot run it.
            complete(canRunCommand: final || phase == .finishing)
        }
    }

    private func updateTranscript(_ text: String, final: Bool) {
        guard text != transcript else { return }
        transcript = text
        if phase == .listening && (!final || lastActivity == nil) { lastActivity = .now }
    }

    nonisolated private static func transcriptionTiming(_ transcription: SFTranscription) -> ClosedRange<TimeInterval>? {
        let timed = transcription.segments.filter { $0.duration > 0 && $0.timestamp.isFinite }
        guard let first = timed.first, let last = timed.last else { return nil }
        let end = last.timestamp + last.duration
        guard end.isFinite, end >= first.timestamp else { return nil }
        return first.timestamp...end
    }

    private func showInterruptedDictation() {
        if transcript.isEmpty {
            showResult("Speech recognition stopped. Start dictation again.")
        } else {
            showResult("Speech recognition stopped. Your dictation is ready to copy.", canCopy: true)
        }
    }

    private func complete(canRunCommand: Bool) {
        stopRecognition()
        guard !transcript.isEmpty else {
            if stopPhraseDetected {
                showResult("No text dictated.")
            } else {
                showResult(canRunCommand ? "No speech recognized." : "Speech recognition stopped. Try again.")
            }
            return
        }

        if case .commands(let commands) = mode {
            guard canRunCommand else {
                showResult("Speech recognition stopped before the phrase was complete. Try again.")
                return
            }
            let matches = commands.filter { $0.matches(transcript) }
            guard let command = matches.first else {
                showResult("No saved voice phrase matched.")
                return
            }
            guard matches.count == 1 else {
                showResult("More than one saved phrase matches. Edit the phrases in Voice settings.")
                return
            }
            guard let onAction else {
                showResult("Voice actions are unavailable.")
                return
            }
            let id = session
            showResult("Running action…")
            onAction(command.action) { [weak self] note in
                guard let self, self.session == id else { return }
                if note.isEmpty { self.close() } else { self.status = note }
            }
            return
        }

        phase = .finishing
        status = "Inserting text…"
        let id = session
        let text = transcript
        let destination = target
        dictation = Task {
            let note = await onDictation?(text, destination) ?? "Dictation is ready to copy."
            guard !Task.isCancelled, session == id else { return }
            dictation = nil
            if note.isEmpty {
                close()
            } else {
                showResult(note, canCopy: true)
            }
        }
    }

    private func showResult(_ message: String, canCopy: Bool = false) {
        stopRecognition()
        target = nil
        mode = nil
        self.canCopy = canCopy
        status = message
        phase = .result
    }

    private func stopRecognition() {
        timeout?.cancel()
        finalization?.cancel()
        let wasRecording = engine != nil
        removeAudioTap()
        if wasRecording { request?.endAudio() }
        request = nil
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        lastActivity = nil
    }

    private func removeAudioTap() {
        if let audioConfigurationObserver {
            NotificationCenter.default.removeObserver(audioConfigurationObserver)
            self.audioConfigurationObserver = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioInput?.use(nil)
        audioInput = nil
        engine = nil
        level = 0
    }

    nonisolated private static func measureLevel(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var energy: Float = 0
        var count: Float = 0
        for frame in stride(from: 0, to: Int(buffer.frameLength), by: 8) {
            let sample = samples[frame * buffer.stride]
            energy += sample * sample
            count += 1
        }
        return min(1, Double(sqrt(energy / count)) * 12)
    }
}

struct VoiceCard: View {
    @ObservedObject var capture: VoiceCapture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                waveform
                VStack(alignment: .leading, spacing: 3) {
                    Text(capture.commandMode ? "Voice command" : "Dictation")
                        .font(.system(size: 13, weight: .semibold))
                    Text(capture.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if !capture.transcript.isEmpty {
                Text(capture.transcript)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                switch capture.phase {
                case .starting, .finishing:
                    Button("Cancel") { capture.close() }
                case .listening:
                    Button("Cancel") { capture.close() }
                    Button(capture.commandMode ? "Finish" : "Insert now") { capture.finish() }
                        .buttonStyle(.borderedProminent)
                case .result:
                    Button("Close") { capture.close() }
                    if capture.canCopy {
                        Button("Copy text") { capture.copyText() }
                            .buttonStyle(.borderedProminent)
                    }
                default:
                    EmptyView()
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .apGlass(cornerRadius: 18)
        .padding(6)
    }

    private var waveform: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: capture.phase != .listening || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<9) { bar in
                    let envelope = 1 - Double(abs(bar - 4)) / 6
                    let motion = reduceMotion ? 0.7 : 0.7 + 0.3 * sin(time * 14 + Double(bar) * 0.9)
                    let height = 3 + envelope * motion * (capture.phase == .listening ? 6 + 25 * capture.level : 3)
                    Capsule()
                        .fill(LinearGradient(colors: [.cyan, .blue, .purple], startPoint: .top, endPoint: .bottom))
                        .frame(width: 3, height: height)
                }
            }
            .frame(width: 48, height: 33)
        }
        .accessibilityHidden(true)
    }
}
