import Foundation
import AppKit
import ApplicationServices
import CoreMotion
import Combine
import SwiftUI
import AirPoiseCore

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let motion = HeadMotionService()
    let pose = PoseEstimator()
    let gestures = GestureEngine()
    let runner = ActionRunner()
    let voice = VoiceCapture()

    @Published var settings: AppSettings {
        didSet { persistSettings() }
    }
    @Published var connected = false
    @Published var available = false
    @Published var auth: CMAuthorizationStatus = .notDetermined
    @Published var live: HeadPose?
    @Published var lastActionNote: String = ""
    @Published var paused = false
    @Published private(set) var pauseShortcutError: String?
    @Published private(set) var gestureShortcutError: String?
    @Published private(set) var switchingAirPods = false
    @Published var accessibilityTrusted = false
    @Published var settingsPage: SettingsPage = .general
    @Published private(set) var calibrationMessage = ""
    @Published private(set) var checkingGesture = false
    @Published private(set) var detectedGesture: GestureKind?
    @Published private(set) var trainingID: UUID?
    @Published private(set) var trainingMessage = ""

    private var lastSampleHost: Date?
    private var lastStreamID: UUID?
    private let recentMotion = RingBuffer<HeadSample>(capacity: 24)
    private var uprightCalibration: UprightCalibration?
    private var calibrationTimeout: Task<Void, Never>?
    private var settingsWindow: NSWindow?
    private let overlays = OverlayController()
    private let pauseHotKey = GlobalHotKey(signature: 0x41504F49) // APOI
    private let gestureHotKey = GlobalHotKey(signature: 0x41504753) // APGS
    private let airPodsAudio = AirPodsAudioSwitch()
    private var exampleCapture = GestureExampleCapture()
    private var customGestures: [CustomGesture] = []
    private var trainingExamples: [GestureExample] = []
    private var trainingTimeout: Task<Void, Never>?
    private var pendingGestures: [GestureEvent] = []
    private var lastCustomAt: TimeInterval = -.infinity

    var motionStatus: String {
        if paused { return "Motion paused" }
        if auth == .denied || auth == .restricted { return "Motion permission needed" }
        if live != nil { return "Head motion active" }
        return connected ? "Waiting for motion data" : "Waiting for AirPods"
    }

    var isCalibrating: Bool { uprightCalibration != nil }
    var canUseLiveMotion: Bool {
        guard let lastSampleHost else { return false }
        return live != nil && Date().timeIntervalSince(lastSampleHost) < 2.2 && !voice.isBusy
    }

    private init() {
        let loaded = Store.loadSettings()
        settings = loaded
        if let upright = loaded.uprightReference { pose.restore(frame: upright) }
        motion.onSample = { [weak self] sample in
            Task { @MainActor in self?.handle(sample) }
        }
        motion.onConnection = { [weak self] ok in
            Task { @MainActor in
                self?.connected = ok
                if !ok {
                    self?.live = nil
                    self?.recentMotion.clear()
                    self?.resetRecognition()
                    self?.cancelUprightCalibration()
                    self?.stopGestureCheck()
                    self?.cancelGestureTraining(message: "Motion disconnected. Reconnect your AirPods and try again.")
                }
            }
        }
        motion.onAvailability = { [weak self] ok in
            Task { @MainActor in self?.available = ok }
        }
        motion.onAuthorization = { [weak self] status in
            Task { @MainActor in self?.auth = status }
        }
        gestures.onGesture = { [weak self] event in
            self?.receiveGesture(event)
        }
        refreshPermissions()
        applySettings()
    }

    func start() {
        motion.start()
        refreshPermissions()
        runner.onResult = { [weak self] note in
            Task { @MainActor in
                if !note.isEmpty { self?.lastActionNote = note }
            }
        }
        runner.onListen = { [weak self] in self?.startVoice() }
        runner.onStartDictation = { [weak self] in
            guard let self else { return "Dictation is unavailable." }
            guard !self.voice.isBusy else { return "Finish the current voice session first." }
            let target = ActionRunner.captureDictationTarget(NSWorkspace.shared.frontmostApplication)
            self.startDictation(target: target)
            return ""
        }
        runner.onToggleMotionPause = { [weak self] in self?.togglePause() }
        pauseHotKey.onRelease = { [weak self] in self?.togglePause() }
        pauseShortcutError = pauseHotKey.configure(settings.motionPauseShortcut)
        gestureHotKey.onRelease = { [weak self] in self?.toggleGestures() }
        gestureShortcutError = gestureHotKey.configure(settings.gestureToggleShortcut)
        voice.onAction = { [weak self] action, completion in
            guard let self else {
                completion("AirPoise could not run the action.")
                return
            }
            self.lastActionNote = "Voice → \(action.summary)"
            self.runner.run(action, completion: completion)
        }
        voice.onDictation = { [weak self] text, target in
            await self?.runner.pasteDictation(text, into: target) ?? "Dictation is ready to copy."
        }
        voice.onDismiss = { [weak self] in self?.overlays.hideVoice() }
    }

    func stop() {
        pauseHotKey.stop()
        gestureHotKey.stop()
        voice.close()
        cancelUprightCalibration()
        stopGestureCheck()
        motion.stop()
        Store.saveSettings(settings)
    }

    private func applySettings() {
        let kinds = checkingGesture
            ? Set(GestureKind.allCases)
            : Set(settings.activeGestureBindings.map(\.gesture))
        let custom = settings.activeCustomGestures
        var config = settings.gesture
        config.enabled = !kinds.isEmpty
        if gestures.config != config || paused != settings.globalPause
            || pose.config.invertPitch != settings.invertPitch || pose.config.invertYaw != settings.invertYaw
            || pose.config.invertRoll != settings.invertRoll || pose.config.invertFlexion != settings.invertFlexion
            || gestures.activeKinds != kinds || customGestures != custom {
            resetRecognition()
        }
        pose.config.invertPitch = settings.invertPitch
        pose.config.invertYaw = settings.invertYaw
        pose.config.invertRoll = settings.invertRoll
        pose.config.invertFlexion = settings.invertFlexion
        pose.config.invertLateral = settings.invertLateral
        pose.config.yawDriftCorrection = settings.yawDriftCorrection
        gestures.config = config
        gestures.activeKinds = kinds
        customGestures = custom
        paused = settings.globalPause
    }

    func refreshPermissions() {
        let trusted = CGPreflightPostEventAccess()
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }
        let status = motion.authorizationStatus
        if auth != status { auth = status }
        let motionAvailable = motion.isAvailable
        if available != motionAvailable { available = motionAvailable }
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    func handle(_ sample: HeadSample) {
        // A disconnected or restarted stream can have a new attitude origin.
        if let last = lastSampleHost, live == nil || sample.streamID != lastStreamID
            || sample.hostTime.timeIntervalSince(last) > 2.2 {
            pose.recaptureAttitude(from: sample)
            recentMotion.clear()
            resetRecognition()
            cancelUprightCalibration()
        }
        lastSampleHost = sample.hostTime
        lastStreamID = sample.streamID
        let previousEarSwitches = pose.earSwitchCount
        let p = pose.process(sample)
        if pose.earSwitchCount != previousEarSwitches {
            recentMotion.clear()
            resetRecognition()
            cancelUprightCalibration()
            cancelGestureTraining(message: "The motion sensor switched ears. Record again to use one ear consistently.")
        }
        recentMotion.push(sample)
        live = p

        if isCalibrating {
            captureUprightSample(sample)
        } else if checkingGesture {
            if !voice.isBusy { gestures.process(p) }
        } else if trainingID != nil {
            captureTrainingSample(sample)
        } else if !voice.isBusy, !recognizeCustomGesture(sample) {
            gestures.process(p)
        }
    }

    func togglePause() {
        settings.globalPause.toggle()
        lastActionNote = settings.globalPause ? "Motion paused" : "Motion resumed"
    }

    func setPauseShortcut(_ shortcut: Keystroke?) {
        pauseShortcutError = pauseHotKey.configure(shortcut)
        if pauseShortcutError == nil { settings.motionPauseShortcut = shortcut }
    }

    func setGestureShortcut(_ shortcut: Keystroke?) {
        gestureShortcutError = gestureHotKey.configure(shortcut)
        if gestureShortcutError == nil { settings.gestureToggleShortcut = shortcut }
    }

    func recordGlobalShortcut(_ recording: Bool) {
        if recording {
            pauseHotKey.clear()
            gestureHotKey.clear()
        } else {
            _ = pauseHotKey.configure(settings.motionPauseShortcut)
            _ = gestureHotKey.configure(settings.gestureToggleShortcut)
        }
    }

    func useAirPodsOnMac() {
        guard !switchingAirPods, !voice.isBusy else { return }
        switchingAirPods = true
        lastActionNote = "Checking AirPods audio…"
        Task {
            lastActionNote = await airPodsAudio.useAirPodsOnMac()
            switchingAirPods = false
        }
    }

    func toggleGestures() {
        settings.gesture.enabled.toggle()
        lastActionNote = settings.gesture.enabled ? "Gestures on" : "Gestures off"
    }

    func startVoice() {
        startVoiceSession(.commands(settings.activeVoiceBindings))
    }

    func startDictation(target: ActionRunner.DictationTarget?) {
        startVoiceSession(.dictation(settings.dictation), target: target)
    }

    private func startVoiceSession(_ mode: VoiceCapture.Mode, target: ActionRunner.DictationTarget? = nil) {
        guard !voice.isBusy else { return }
        runner.stopSpeaking()
        cancelUprightCalibration()
        stopGestureCheck()
        cancelGestureTraining()
        resetRecognition()
        voice.start(mode: mode, target: target)
        overlays.showVoice(voice)
    }

    func openSettings(page: SettingsPage? = nil) {
        if let page { settingsPage = page }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(self))
            let win = NSWindow(contentViewController: host)
            win.title = "AirPoise Settings"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.setContentSize(NSSize(width: 660, height: 480))
            win.toolbarStyle = .unified
            win.center()
            win.isReleasedWhenClosed = false
            win.identifier = NSUserInterfaceItemIdentifier("airpoise.settings")
            settingsWindow = win
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.cancelUprightCalibration()
                    self?.stopGestureCheck()
                    self?.cancelGestureTraining()
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func startUprightCalibration() {
        guard canUseLiveMotion, !isCalibrating else { return }
        guard let calibration = UprightCalibration(recent: recentMotion.values, previous: settings.uprightReference),
              Date().timeIntervalSince(calibration.center.hostTime) < 0.75 else {
            calibrationMessage = "Waiting for fresh AirPods motion. Face forward and try again."
            return
        }
        stopGestureCheck()
        cancelGestureTraining()
        resetRecognition()
        uprightCalibration = calibration
        pose.calibrate(from: calibration.center, frame: calibration.upright)
        settings.uprightReference = calibration.upright
        live = pose.process(calibration.center)
        calibrationMessage = "Upright saved. Slightly raise your chin with your ears level to align Look and Tilt, or click Done."
        calibrationTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            self?.cancelUprightCalibration()
        }
    }

    func cancelUprightCalibration() {
        guard let calibration = uprightCalibration else { return }
        uprightCalibration = nil
        calibrationTimeout?.cancel()
        calibrationTimeout = nil
        calibrationMessage = calibration.directionSaved ? "Upright and direction saved." : "Upright position saved."
        resetRecognition()
    }

    func startGestureCheck() {
        guard canUseLiveMotion, !isCalibrating else { return }
        cancelGestureTraining()
        resetRecognition()
        detectedGesture = nil
        checkingGesture = true
        applySettings()
    }

    func stopGestureCheck() {
        guard checkingGesture else { return }
        checkingGesture = false
        detectedGesture = nil
        applySettings()
    }

    func trainGesture(_ id: UUID) {
        guard canUseLiveMotion, !isCalibrating else {
            trainingMessage = "Connect motion-capable AirPods and finish any voice session before recording."
            return
        }
        stopGestureCheck()
        cancelGestureTraining()
        resetRecognition()
        trainingID = id
        trainingMessage = "Example 1 of 3. Hold still, make the movement once, then hold still again."
        trainingTimeout = Task {
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, trainingID == id else { return }
            cancelGestureTraining(message: "Recording timed out. Try a movement that turns or tilts the headphones.")
        }
    }

    func cancelGestureTraining(message: String = "") {
        guard trainingID != nil else { return }
        trainingTimeout?.cancel()
        trainingID = nil
        trainingExamples.removeAll()
        trainingMessage = message
        resetRecognition()
    }

    func clearGestureTrainingStatus() {
        cancelGestureTraining()
        trainingMessage = ""
    }

    // MARK: - private

    private func captureUprightSample(_ sample: HeadSample) {
        guard let update = uprightCalibration?.process(sample) else { return }
        switch update {
        case .directionSaved(let frame):
            guard let center = uprightCalibration?.center else { return }
            pose.calibrate(from: center, frame: frame)
            settings.uprightReference = frame
            live = pose.process(sample)
            calibrationMessage = "Look and Tilt aligned. Face forward to resume."
        case .returnedToCenter:
            cancelUprightCalibration()
        }
    }

    private func resetRecognition() {
        gestures.reset()
        exampleCapture = GestureExampleCapture()
        pendingGestures.removeAll()
        lastCustomAt = -.infinity
    }

    private func captureTrainingSample(_ sample: HeadSample) {
        let wasCapturing = exampleCapture.isCapturing
        if let example = exampleCapture.process(sample) {
            acceptExample(example)
        } else if wasCapturing != exampleCapture.isCapturing {
            let number = trainingExamples.count + 1
            trainingMessage = exampleCapture.isCapturing
                ? "Recording example \(number) of 3. Hold still after the movement."
                : "Example \(number) was too small or interrupted. Hold still and try again."
        }
    }

    private func acceptExample(_ example: GestureExample) {
        guard let id = trainingID,
              let index = settings.customGestures.firstIndex(where: { $0.id == id }) else {
            cancelGestureTraining()
            return
        }
        let number = trainingExamples.count + 1
        guard trainingExamples.allSatisfy({ $0.resembles(example) }) else {
            trainingMessage = "Example \(number) was different. Repeat the same direction and speed."
            return
        }
        trainingExamples.append(example)
        if trainingExamples.count == 3 {
            settings.customGestures[index].examples = trainingExamples
            cancelGestureTraining(message: "Gesture recorded.")
        } else {
            trainingMessage = "Example \(number) saved. Repeat the same movement for example \(number + 1)."
        }
    }

    /// Defer built-in actions while a custom movement could still match.
    private func recognizeCustomGesture(_ sample: HeadSample) -> Bool {
        guard !customGestures.isEmpty else { return false }
        if let example = exampleCapture.process(sample) {
            let matches = customGestures.compactMap { gesture in
                gesture.matchScore(for: example).map { (gesture, $0) }
            }.sorted { $0.1 < $1.1 }
            if let best = matches.first, matches.count == 1 || matches[1].1 - best.1 >= 0.12 {
                pendingGestures.removeAll()
                gestures.reset()
                if sample.time - lastCustomAt >= settings.gesture.cooldown {
                    lastCustomAt = sample.time
                    performGesture(best.0.title, action: best.0.action)
                }
                return true
            }
        }
        if !exampleCapture.isCapturing, !pendingGestures.isEmpty {
            let events = pendingGestures
            pendingGestures.removeAll()
            for event in events { handleGesture(event) }
        }
        return false
    }

    private func receiveGesture(_ event: GestureEvent) {
        if checkingGesture {
            if !event.repeated { detectedGesture = event.kind }
            return
        }
        if exampleCapture.isCapturing {
            pendingGestures.append(event)
        } else {
            handleGesture(event)
        }
    }

    private func handleGesture(_ event: GestureEvent) {
        guard !voice.isBusy,
              let bind = settings.activeGestureBindings.first(where: { $0.gesture == event.kind }) else { return }

        if event.repeated {
            switch bind.action.kind {
            case .volume where bind.action.volume != .muteToggle, .brightness:
                runner.run(bind.action)
            default:
                break
            }
            return
        }
        performGesture(event.kind.title, action: bind.action)
    }

    private func performGesture(_ title: String, action: BoundAction) {
        if action.kind != .listen && action.kind != .dictate { overlays.flashGesture(title) }
        lastActionNote = "\(title) → \(action.summary)"
        runner.run(action)
    }

    private func persistSettings() {
        Store.saveSettings(settings)
        applySettings()
    }
}

extension CMAuthorizationStatus {
    var label: String {
        switch self {
        case .authorized: return "Motion allowed"
        case .denied: return "Motion denied"
        case .restricted: return "Motion restricted"
        case .notDetermined: return "Motion not asked"
        @unknown default: return "Motion unknown"
        }
    }
}
