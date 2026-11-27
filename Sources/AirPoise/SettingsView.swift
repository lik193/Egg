import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import AirPoiseCore

enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case general = "General"
    case gestures = "Gestures"
    case customGestures = "Custom Gestures"
    case actions = "Actions"
    case voice = "Voice Commands"
    case dictation = "Dictation"
    case about = "About"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .gestures: return "move.3d"
        case .customGestures: return "waveform.path"
        case .actions: return "bolt.fill"
        case .voice: return "waveform"
        case .dictation: return "text.bubble"
        case .about: return "info.circle"
        }
    }

    var color: Color {
        switch self {
        case .general: return Color(.systemGray)
        case .gestures: return .purple
        case .customGestures: return .indigo
        case .actions: return .orange
        case .voice: return .pink
        case .dictation: return .blue
        case .about: return .teal
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $model.settingsPage) { page in
                Label {
                    Text(page.rawValue)
                } icon: {
                    SettingsIcon(symbol: page.symbol, color: page.color)
                }
                .tag(page)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 148, ideal: 168, max: 200)
        } detail: {
            Group {
                switch model.settingsPage {
                case .general: GeneralSettings()
                case .gestures: GestureSettings()
                case .customGestures: CustomGestureSettings()
                case .actions: BindingsSettings()
                case .voice: VoiceSettings()
                case .dictation: DictationPreferences()
                case .about: AboutSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.settingsPage.rawValue)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 620, idealWidth: 660, minHeight: 460)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Headphones") {
                LabeledContent("Motion sensor") {
                    HStack(spacing: 5) {
                        Circle().fill(model.available ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                        Text(model.available ? "Ready" : "Not available")
                    }
                }
                LabeledContent("Stream") {
                    HStack(spacing: 5) {
                        Circle().fill(model.live != nil ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                        if let pose = model.live {
                            let ear = pose.ear == .left ? "left" : pose.ear == .right ? "right" : "auto"
                            Text(String(format: "%.0f Hz · %@ bud", pose.hz, ear))
                        } else {
                            Text("Idle")
                        }
                    }
                }
                LabeledContent("Supported", value: "AirPods Pro · AirPods 3 / 4 · AirPods Max · Beats Fit Pro")
                LabeledContent("Authorization", value: model.auth.label)
            }

            Section("Permissions") {
                HStack {
                    Label(model.accessibilityTrusted ? "Accessibility allowed" : "Accessibility access is off",
                          systemImage: model.accessibilityTrusted ? "checkmark.shield.fill" : "shield.lefthalf.filled.trianglebadge.exclamationmark")
                    .foregroundStyle(model.accessibilityTrusted ? .green : .orange)
                    Spacer()
                    if !model.accessibilityTrusted {
                        Button("Open System Settings…") { model.openAccessibilitySettings() }
                            .controlSize(.small)
                    }
                }
                if !model.accessibilityTrusted {
                    Text("Enable the copy of AirPoise you’re running under Privacy & Security → Accessibility. If it’s already listed, remove the existing entry and add the current app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Motion & Fitness is requested automatically. If denied: System Settings → Privacy & Security → Motion & Fitness.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Startup") {
                Toggle("Launch at login", isOn: $login)
                    .onChange(of: login) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            login = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section("Accuracy") {
                Toggle("Yaw drift correction", isOn: $model.settings.yawDriftCorrection)
                Text("Headphone yaw drifts slowly (no magnetometer in the buds). While your head is still, AirPoise bleeds yaw back to center; deliberate turns are untouched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Axis fix") {
                Text("Use Calibrate upright in Gestures to align your AirPods. If a direction reads backwards after calibration, flip it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Invert pitch (nod)", isOn: $model.settings.invertPitch)
                Toggle("Invert yaw (look left / right)", isOn: $model.settings.invertYaw)
                Toggle("Invert roll (ear tilt)", isOn: $model.settings.invertRoll)
                Toggle("Invert head-forward", isOn: $model.settings.invertFlexion)
            }
        }
        .formStyle(.grouped)
        .onAppear { login = SMAppService.mainApp.status == .enabled }
        .task {
            while !Task.isCancelled {
                model.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

// MARK: - Gestures

struct GestureSettings: View {
    @EnvironmentObject var model: AppModel
    var g: Binding<GestureConfig> { $model.settings.gesture }

    var body: some View {
        Form {
            Section("Upright reference") {
                LabeledContent(model.settings.uprightReference == nil ? "Automatic reference" : "Upright saved") {
                    if model.isCalibrating {
                        Button("Done") { model.cancelUprightCalibration() }
                    } else {
                        Button(model.settings.uprightReference == nil ? "Calibrate upright" : "Recalibrate upright") {
                            model.startUprightCalibration()
                        }
                        .disabled(!model.canUseLiveMotion)
                    }
                }
                Text(calibrationDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Gesture shortcuts", isOn: g.enabled)
                Text("Start voice, Dictate, and Activate Siri gestures stay available when this is off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Hold your chin up or down briefly for Look up or Look down. For Nod, dip your chin quickly and return to center.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Pause motion shortcut") {
                ShortcutRecorder(shortcut: model.settings.motionPauseShortcut,
                                 onRecordingChange: model.recordGlobalShortcut) {
                    model.setPauseShortcut($0)
                }
                if model.settings.motionPauseShortcut != nil {
                    Button("Clear shortcut") { model.setPauseShortcut(nil) }
                }
                Text(model.pauseShortcutError ?? "Use this keyboard shortcut from any app to pause or resume motion.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Toggle gestures shortcut") {
                ShortcutRecorder(shortcut: model.settings.gestureToggleShortcut,
                                 onRecordingChange: model.recordGlobalShortcut) {
                    model.setGestureShortcut($0)
                }
                if model.settings.gestureToggleShortcut != nil {
                    Button("Clear shortcut") { model.setGestureShortcut(nil) }
                }
                Text(model.gestureShortcutError ?? "Use this keyboard shortcut from any app to turn regular gesture shortcuts on or off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Feel") {
                SliderRow(title: "Sensitivity", value: g.sensitivity, range: 0...1, unit: "", percent: true)
                SliderRow(title: "Cooldown", value: g.cooldown, range: 0.2...2.0, unit: "s", decimals: 2)
                SliderRow(title: "Hold duration", value: g.holdDuration, range: 0.25...1.5, unit: "s", decimals: 2)
                SliderRow(title: "Hold repeat every", value: g.holdRepeatInterval, range: 0.1...1.0, unit: "s", decimals: 2)
            }
            Section {
                Text("Hold-to-repeat only fires for stepping actions (volume, brightness). Other bound actions ignore holds after their first fire.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("The gestures") {
                ForEach(GestureKind.allCases) { kind in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(kind.title)
                            .frame(width: 128, alignment: .leading)
                        Text(kind.hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { model.cancelUprightCalibration() }
    }

    private var calibrationDetail: String {
        if !model.calibrationMessage.isEmpty { return model.calibrationMessage }
        if model.live == nil { return "Connect your AirPods to calibrate." }
        return "Face forward in your usual sitting position, then click Calibrate upright."
    }
}

// MARK: - Actions

struct BindingsSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: GestureKind = .nod

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Gesture", selection: $selected) {
                    ForEach(GestureKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .frame(maxWidth: 260)
                Text(selected.hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if model.checkingGesture {
                        Button("Done") { model.stopGestureCheck() }
                    } else {
                        Button("Detect a gesture") { model.startGestureCheck() }
                            .disabled(!model.canUseLiveMotion)
                    }
                    if model.checkingGesture {
                        Text(model.detectedGesture.map { "Detected \($0.title). Gesture actions are paused." }
                             ?? "Make a gesture to select it. Gesture actions are paused.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)

            Divider()

            if let idx = model.settings.bindings.firstIndex(where: { $0.gesture == selected }) {
                let binding = $model.settings.bindings[idx]
                ActionEditor(action: binding.action, enabled: binding.enabled)
                    .id(binding.wrappedValue.id)
            } else {
                ContentUnavailableView(
                    "No binding for \(selected.title)",
                    systemImage: "bolt.slash",
                    description: Text("Add one to make this gesture do something.")
                )
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    Button("Add binding") {
                        model.settings.bindings.append(GestureBinding(gesture: selected, action: BoundAction()))
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .onReceive(model.$detectedGesture) { kind in
            if let kind { selected = kind }
        }
        .onDisappear { model.stopGestureCheck() }
    }
}

// MARK: - Voice

struct VoiceSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedID: UUID?

    private var selectedIndex: Int? {
        let bindings = model.settings.voiceBindings
        return bindings.firstIndex { $0.id == selectedID } ?? bindings.indices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose Voice commands in the menu bar or use a Start voice gesture. Say the full phrase and pause to run its action.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    if let index = selectedIndex {
                        let currentID = model.settings.voiceBindings[index].id
                        Picker("Phrase", selection: Binding(
                            get: { currentID },
                            set: { selectedID = $0 }
                        )) {
                            ForEach(model.settings.voiceBindings) { binding in
                                Text(binding.phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? "New phrase" : binding.phrase)
                                    .tag(binding.id)
                            }
                        }
                        .frame(maxWidth: 230)
                    }
                    Button {
                        let binding = VoiceBinding()
                        model.settings.voiceBindings.append(binding)
                        selectedID = binding.id
                    } label: {
                        Label("Add phrase", systemImage: "plus")
                    }
                    if let index = selectedIndex {
                        let currentID = model.settings.voiceBindings[index].id
                        Button(role: .destructive) {
                            model.settings.voiceBindings.removeAll { $0.id == currentID }
                            selectedID = nil
                        } label: {
                            Label("Remove phrase", systemImage: "minus")
                        }
                    }
                }
            }
            .padding(16)

            if let index = selectedIndex {
                let binding = $model.settings.voiceBindings[index]
                ActionEditor(action: binding.action, enabled: binding.action.enabled, phrase: binding.phrase)
                    .id(binding.wrappedValue.id)
            } else {
                ContentUnavailableView(
                    "No voice phrases",
                    systemImage: "waveform",
                    description: Text("Add a phrase and choose the action it will run.")
                )
            }
        }
    }
}

// MARK: - Dictation

struct DictationPreferences: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                TextField("Stop phrase", text: $model.settings.dictation.stopPhrase, prompt: Text("Off"))
                    .help("Leave blank to disable the spoken stop phrase.")
                Stepper(value: $model.settings.dictation.pauseLength, in: 0...30, step: 0.5) {
                    LabeledContent("Pause to submit", value: pauseDescription)
                }
                .help("Set to Off to finish with the stop phrase or Insert now.")
            } footer: {
                Text("Focus a text field, then choose Dictate from the menu bar. AirPoise inserts your text when you say the stop phrase, pause for the selected time, or click Insert now.")
            }

            if !model.accessibilityTrusted {
                Section {
                    Button("Open Accessibility settings…") { model.openAccessibilitySettings() }
                } footer: {
                    Text("Allow Accessibility access to insert text into other apps. You can also copy the transcript from the dictation card.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshPermissions() }
    }

    private var pauseDescription: String {
        let seconds = model.settings.dictation.effectivePauseLength
        return seconds == 0 ? "Off" : seconds.formatted(.number.precision(.fractionLength(0...1))) + " s"
    }
}

// MARK: - Action editor

struct ActionEditor: View {
    @EnvironmentObject private var model: AppModel
    @Binding var action: BoundAction
    var enabled: Binding<Bool>
    var phrase: Binding<String>?
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                if let phrase {
                    TextField("Spoken phrase", text: phrase, prompt: Text("Next track"))
                }
                Toggle("Enabled", isOn: enabled)
                Picker("Action type", selection: Binding(get: { action.kind }, set: selectKind)) {
                    ForEach(ActionKind.allCases.filter { phrase == nil || $0 != .listen }) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
            }

            switch action.kind {
            case .none:
                ContentUnavailableView(
                    "Unassigned",
                    systemImage: "circle.slash",
                    description: Text("Pick an action type above.")
                )
                .frame(minHeight: 120)
            case .keystroke:
                Section("Keyboard shortcut") {
                    ShortcutRecorder(shortcut: action.keystroke) { keystroke in
                        action.keystroke = keystroke
                    }
                    Text("Requires Accessibility permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .listen:
                Section("Voice") {
                    Text("Listens for a saved command. Set up phrases in Voice Commands.")
                        .foregroundStyle(.secondary)
                }
            case .dictate:
                Section("Dictation") {
                    Text("Starts dictation in the focused app. Set the stop phrase and pause length in Dictation settings.")
                        .foregroundStyle(.secondary)
                }
            case .siri:
                Section("Siri") {
                    Text("Opens Siri on this Mac. Enable Siri in System Settings.")
                        .foregroundStyle(.secondary)
                }
            case .shortcutApp:
                Section("Shortcuts") {
                    TextField("Shortcut name", text: string($action.shortcutName), prompt: Text("Exact name from the Shortcuts app"))
                }
            case .openURL:
                Section("URL") {
                    TextField("https://…", text: string($action.url))
                        .autocorrectionDisabled()
                }
            case .openApp:
                Section("Application") {
                    HStack {
                        TextField("Path", text: string($action.appPath))
                        Button("Choose…") { pickApp() }.controlSize(.small)
                    }
                }
            case .shell:
                Section("Shell command") {
                    TextField("zsh -lc …", text: string($action.shell), axis: .vertical)
                        .lineLimit(2, reservesSpace: true)
                        .font(.body.monospaced())
                }
            case .appleScript:
                Section("AppleScript") {
                    TextField("tell application …", text: string($action.appleScript), axis: .vertical)
                        .lineLimit(4, reservesSpace: true)
                        .font(.body.monospaced())
                }
            case .notification:
                Section("Notification") {
                    TextField("Body", text: string($action.text))
                }
            case .speak:
                Section("Speak") {
                    TextField("Text to say", text: string($action.text))
                }
            case .pasteText:
                Section("Paste text") {
                    TextField("Text to paste", text: string($action.text), axis: .vertical)
                        .lineLimit(2, reservesSpace: true)
                    Text("Copies the text and sends ⌘V. Requires Accessibility.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .media:
                Section("Media") {
                    Picker("Action", selection: opt($action.media)) {
                        ForEach(MediaVerb.allCases, id: \.self) { Text(verbTitle($0.rawValue)).tag($0) }
                    }
                    if action.media != .mute && action.media != .unmute {
                        Picker("Player", selection: opt($action.mediaPlayer)) {
                            ForEach(MediaPlayer.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Text("Apple Music and Spotify use Automation permission. System media keys use Accessibility.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            case .volume:
                Section("Volume") {
                    Picker("Direction", selection: opt($action.volume)) {
                        ForEach(VolumeVerb.allCases, id: \.self) { Text(verbTitle($0.rawValue)).tag($0) }
                    }
                    if action.volume != .muteToggle {
                        Stepper(value: amount($action, min: 1, max: 50), in: 1...50) {
                            HStack {
                                Text("Change per fire")
                                Spacer()
                                Text("\(min(50, max(1, action.amount)))%")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            case .brightness:
                Section("Brightness") {
                    Picker("Direction", selection: opt($action.brightness)) {
                        ForEach(BrightnessVerb.allCases, id: \.self) { Text(verbTitle($0.rawValue)).tag($0) }
                    }
                    Stepper(value: amount($action, min: 1, max: 16), in: 1...16) {
                        HStack {
                            Text("Steps per fire")
                            Spacer()
                            Text("\(min(16, max(1, action.amount)))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            case .system:
                Section("System action") {
                    Picker("Action", selection: opt($action.system)) {
                        ForEach(SystemVerb.allCases, id: \.self) { Text(verbTitle($0.rawValue)).tag($0) }
                    }
                    if action.system == .switchSpaceLeft || action.system == .switchSpaceRight {
                        Text("Enable the matching desktop shortcut in System Settings → Keyboard → Keyboard Shortcuts → Mission Control. Create a neighboring desktop in Mission Control.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if action.kind != .none {
                Section {
                    TextField("Display name", text: $action.label, prompt: Text("Optional"))
                    Button {
                        testResult = "Running action…"
                        model.runner.run(action) { result in
                            testResult = result.isEmpty ? "Action sent." : result
                        }
                    } label: {
                        Label("Test action", systemImage: "play.fill")
                    }
                    if let testResult {
                        Text(testResult)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func selectKind(_ kind: ActionKind) {
        guard action.kind != kind else { return }
        var updated = action
        updated.kind = kind
        updated.label = ""
        switch kind {
        case .media: updated.media = updated.media ?? .playPause
        case .volume: updated.volume = updated.volume ?? .up
        case .brightness: updated.brightness = updated.brightness ?? .up
        case .system: updated.system = updated.system ?? .missionControl
        default: break
        }
        testResult = nil
        action = updated
    }

    private func verbTitle(_ rawValue: String) -> String {
        switch rawValue {
        case "playPause": return "Play / Pause"
        case "muteToggle": return "Mute / Unmute"
        case "appExpose": return "App Exposé"
        default:
            return rawValue.replacingOccurrences(
                of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression
            ).capitalized
        }
    }

    private func string(_ b: Binding<String?>) -> Binding<String> {
        Binding(get: { b.wrappedValue ?? "" }, set: { b.wrappedValue = $0 })
    }

    private func opt<T: Hashable & CaseIterable>(_ b: Binding<T?>) -> Binding<T> {
        Binding(
            get: { b.wrappedValue ?? T.allCases.first! },
            set: { b.wrappedValue = $0 }
        )
    }

    private func amount(_ action: Binding<BoundAction>, min lo: Int, max hi: Int) -> Binding<Int> {
        Binding(
            get: { Swift.max(lo, Swift.min(hi, action.wrappedValue.amount)) },
            set: { newValue in
                action.wrappedValue.amount = Swift.max(lo, Swift.min(hi, newValue))
            }
        )
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            action.appPath = url.path
        }
    }
}

// MARK: - About

struct AboutSettings: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "airpods.pro")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.tint)
            Text("AirPoise")
                .font(.title.bold())
            Text("AirPods gesture shortcuts, voice commands, and dictation.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("Version 1.0 · macOS 14+")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shared rows

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var unit: String
    var decimals: Int = 0
    var percent: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Slider(value: $value, in: range)
                .frame(maxWidth: 200)
            Text(percent ? String(format: "%.0f%%", value * 100) : String(format: "%.\(decimals)F%@", value, unit))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}
