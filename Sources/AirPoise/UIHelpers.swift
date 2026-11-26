import SwiftUI
import AppKit
import Carbon.HIToolbox
import AirPoiseCore

extension View {
    /// Liquid Glass on macOS 26+, material fallback everywhere else.
    @ViewBuilder
    func apGlass(cornerRadius: CGFloat = 16) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    @ViewBuilder
    func apGlassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }

    @ViewBuilder
    func apGlassButton() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self
        }
    }
}

/// System Settings–style sidebar icon: symbol in a colored rounded square.
struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 21, height: 21)
            .background(
                LinearGradient(
                    colors: [color.opacity(0.95), color.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
            )
    }
}

struct ShortcutRecorder: View {
    let shortcut: Keystroke?
    var onRecordingChange: ((Bool) -> Void)? = nil
    let onCapture: (Keystroke) -> Void
    @State private var listening = false
    @State private var modifiers = ""
    @State private var editing = false

    var body: some View {
        HStack {
            Text(listening ? (modifiers.isEmpty ? "Press keys…" : modifiers + " …") : shortcut?.display ?? "No shortcut recorded")
                .font(.headline.monospaced())
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            Button(listening ? "Cancel" : "Record") {
                modifiers = ""
                setListening(!listening)
            }
            Button("Set keys…") { editing = true }
                .disabled(listening)
        }
        .controlSize(.small)
        .background(
            KeyMonitor(
                active: listening,
                onCapture: { keystroke in
                    setListening(false)
                    onCapture(keystroke)
                },
                onModifiers: { modifiers = $0 },
                onCancel: { setListening(false) }
            )
        )
        .sheet(isPresented: $editing) {
            ManualShortcutEditor(shortcut: shortcut) { value in
                onCapture(value)
                editing = false
            }
        }
        .onDisappear { setListening(false) }
    }

    private func setListening(_ active: Bool) {
        guard listening != active else { return }
        listening = active
        onRecordingChange?(active)
    }
}

private struct ManualShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var keyCode: UInt16
    @State private var command: Bool
    @State private var control: Bool
    @State private var option: Bool
    @State private var shift: Bool
    @State private var fn: Bool
    let onSave: (Keystroke) -> Void

    init(shortcut: Keystroke?, onSave: @escaping (Keystroke) -> Void) {
        _keyCode = State(initialValue: shortcut?.keyCode ?? UInt16(kVK_ANSI_4))
        _command = State(initialValue: shortcut?.command ?? false)
        _control = State(initialValue: shortcut?.control ?? false)
        _option = State(initialValue: shortcut?.option ?? false)
        _shift = State(initialValue: shortcut?.shift ?? false)
        _fn = State(initialValue: shortcut?.fn ?? false)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set keyboard shortcut").font(.headline)
            Text("Choose the keys directly if macOS reserves the combination.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Toggle("⌃", isOn: $control).accessibilityLabel("Control")
                Toggle("⌥", isOn: $option).accessibilityLabel("Option")
                Toggle("⇧", isOn: $shift).accessibilityLabel("Shift")
                Toggle("⌘", isOn: $command).accessibilityLabel("Command")
                Toggle("Fn", isOn: $fn)
            }
            Picker("Key", selection: $keyCode) {
                if !Self.keys.contains(where: { $0.code == keyCode }) {
                    Text("Key \(keyCode)").tag(keyCode)
                }
                ForEach(Self.keys, id: \.code) { key in Text(key.title).tag(key.code) }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let title = Self.keys.first { $0.code == keyCode }?.title ?? "Key \(keyCode)"
                    var flags: NSEvent.ModifierFlags = []
                    if control { flags.insert(.control) }
                    if option { flags.insert(.option) }
                    if shift { flags.insert(.shift) }
                    if command { flags.insert(.command) }
                    if fn { flags.insert(.function) }
                    onSave(makeShortcut(keyCode, title: title, flags: flags))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 350)
    }

    private static let keys: [(code: UInt16, title: String)] = [
        (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"), (kVK_ANSI_4, "4"),
        (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"),
        (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
        (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"),
        (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"),
        (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
        (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"), (kVK_ANSI_Z, "Z"),
        (kVK_Space, "Space"), (kVK_Tab, "⇥"), (kVK_Return, "↩"), (kVK_Escape, "Esc"), (kVK_Delete, "⌫"),
        (kVK_LeftArrow, "←"), (kVK_RightArrow, "→"), (kVK_UpArrow, "↑"), (kVK_DownArrow, "↓")
    ].map { (UInt16($0.0), $0.1) }
}

private func shortcutModifiers(_ flags: NSEvent.ModifierFlags) -> String {
    let names: [(NSEvent.ModifierFlags, String)] = [
        (.function, "Fn "), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")
    ]
    return names.compactMap { flags.contains($0.0) ? $0.1 : nil }.joined()
}

private func makeShortcut(_ code: UInt16, title: String, flags: NSEvent.ModifierFlags) -> Keystroke {
    Keystroke(
        keyCode: code, shift: flags.contains(.shift), control: flags.contains(.control),
        option: flags.contains(.option), command: flags.contains(.command),
        fn: flags.contains(.function), display: shortcutModifiers(flags) + title
    )
}

private struct KeyMonitor: NSViewRepresentable {
    let active: Bool
    let onCapture: (Keystroke) -> Void
    let onModifiers: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyMonitorView {
        KeyMonitorView()
    }

    func updateNSView(_ view: KeyMonitorView, context: Context) {
        view.configure(active: active, onCapture: onCapture, onModifiers: onModifiers, onCancel: onCancel)
    }

    static func dismantleNSView(_ view: KeyMonitorView, coordinator: ()) {
        view.stop()
    }
}

private final class KeyMonitorView: NSView {
    private var monitor: Any?
    private var active = false
    private var onCapture: ((Keystroke) -> Void)?
    private var onModifiers: ((String) -> Void)?
    private var onCancel: (() -> Void)?

    func configure(active: Bool, onCapture: @escaping (Keystroke) -> Void, onModifiers: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.active = active
        self.onCapture = onCapture
        self.onModifiers = onModifiers
        self.onCancel = onCancel
        if active {
            startIfReady()
        } else {
            stop()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if active { startIfReady() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { stop() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func startIfReady() {
        guard monitor == nil, let window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.window, self.window?.isKeyWindow == true else { return event }
            if event.type == .flagsChanged {
                self.onModifiers?(shortcutModifiers(event.modifierFlags))
                return event
            }
            guard event.type == .keyDown else {
                if !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.cancel() }
                return event
            }
            if !event.isARepeat { self.capture(event) }
            return nil
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(cancel), name: NSWindow.didResignKeyNotification, object: window
        )
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    }

    @objc private func cancel() {
        active = false
        stop()
        onCancel?()
    }

    private func capture(_ event: NSEvent) {
        var flags = event.modifierFlags
        // AppKit sets Fn for navigation keys even when the user did not hold Fn.
        if let value = event.charactersIgnoringModifiers?.unicodeScalars.first?.value,
           (0xF700...0xF8FF).contains(value) {
            flags.remove(.function)
        }
        if event.keyCode == UInt16(kVK_Escape), shortcutModifiers(flags).isEmpty {
            cancel()
            return
        }
        active = false
        stop()
        onCapture?(makeShortcut(event.keyCode, title: keyTitle(event), flags: flags))
    }

    private func keyTitle(_ event: NSEvent) -> String {
        switch Int(event.keyCode) {
        case kVK_Escape: return "Esc"
        case kVK_Space: return "Space"
        case kVK_Return, kVK_ANSI_KeypadEnter: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "Page Up"
        case kVK_PageDown: return "Page Down"
        default:
            guard let characters = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers, !characters.isEmpty else {
                return "Key \(event.keyCode)"
            }
            if let code = characters.unicodeScalars.first?.value, (0xF704...0xF726).contains(code) {
                return "F\(code - 0xF704 + 1)"
            }
            return characters.uppercased()
        }
    }
}
