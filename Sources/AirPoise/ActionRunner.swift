import Foundation
import AppKit
import AVFoundation
import AudioToolbox
import CoreAudio
import ApplicationServices
import Carbon.HIToolbox
import UserNotifications
import AirPoiseCore

@MainActor
final class ActionRunner {
    struct DictationTarget {
        fileprivate let application: NSRunningApplication
        fileprivate let focusedElement: AXUIElement?
    }

    private let speech = AVSpeechSynthesizer()
    private var dictationClipboard: (items: [NSPasteboardItem], changeCount: Int)?
    var onResult: ((String) -> Void)?
    var onListen: (() -> Void)?
    var onStartDictation: (() -> String)?
    var onToggleMotionPause: (() -> Void)?

    func run(_ action: BoundAction, completion: ((String) -> Void)? = nil) {
        Task {
            let result = action.enabled ? await self.execute(action) : "Action is disabled."
            self.onResult?(result)
            completion?(result)
        }
    }

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        stopSpeaking()
        speech.speak(utterance)
    }

    func stopSpeaking() {
        speech.stopSpeaking(at: .immediate)
    }

    private func needAccessibility() -> Bool { !CGPreflightPostEventAccess() }

    private let accessibilityMessage = "Allow AirPoise under System Settings → Privacy & Security → Accessibility."

    static func captureDictationTarget(_ application: NSRunningApplication?) -> DictationTarget? {
        guard let application, !application.isTerminated, application != NSRunningApplication.current else { return nil }
        let focus = NSWorkspace.shared.frontmostApplication == application ? focusedElement(in: application) : nil
        return DictationTarget(application: application, focusedElement: focus)
    }

    func pasteDictation(_ text: String, into target: DictationTarget?) async -> String {
        guard !needAccessibility() else { return "Dictation paste needs Accessibility permission." }
        guard let target, !target.application.isTerminated else {
            return "No app is available for the dictated text."
        }
        let application = target.application
        if NSWorkspace.shared.frontmostApplication == NSRunningApplication.current {
            guard application.activate() else { return "Could not focus the dictation app." }
            // An activation request can take a moment to reach the WindowServer.
            for _ in 0..<10 {
                if let frontmost = NSWorkspace.shared.frontmostApplication, frontmost != NSRunningApplication.current {
                    break
                }
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return "Dictation paste was canceled." }
            }
        }
        guard NSWorkspace.shared.frontmostApplication == application else {
            return "The dictation app is no longer in front."
        }
        guard !Task.isCancelled else { return "Dictation paste was canceled." }
        return paste(text, into: application.processIdentifier) {
            let current = Self.focusedElement(in: application)
            if let original = target.focusedElement {
                guard let current, CFEqual(original, current) else {
                    return "The focused field changed while dictating."
                }
            }
            if let current, !Self.acceptsDictation(current) {
                return "Place the cursor in an editable text field before dictating."
            }
            return nil
        }
    }

    private static func focusedElement(in application: NSRunningApplication) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let element = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = value as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.15)
        return focused
    }

    private static func acceptsDictation(_ element: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
           subrole as? String == kAXSecureTextFieldSubrole { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        // Some editors expose custom accessibility elements. Reject only known non-text controls.
        switch role as? String {
        case kAXApplicationRole, kAXWindowRole, kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole,
             kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuRole, kAXMenuItemRole, kAXStaticTextRole:
            return false
        default:
            return true
        }
    }

    private func paste(_ text: String, into pid: pid_t, validateFocus: (() -> String?)? = nil) -> String {
        let board = NSPasteboard.general
        let originalChangeCount = board.changeCount
        var items: [NSPasteboardItem] = []
        if let previous = dictationClipboard, previous.changeCount == originalChangeCount {
            items = previous.items
        } else {
            for item in board.pasteboardItems ?? [] {
                let copy = NSPasteboardItem()
                for type in item.types {
                    // AppKit can advertise synthesized formats it cannot materialize.
                    guard let data = item.data(forType: type) else { continue }
                    guard copy.setData(data, forType: type) else {
                        return "Could not preserve the current clipboard."
                    }
                }
                guard !copy.types.isEmpty else { return "Could not preserve the current clipboard." }
                items.append(copy)
            }
        }
        if let note = validateFocus?() { return note }
        guard board.changeCount == originalChangeCount else { return "The clipboard changed during dictation paste." }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return "The dictation app is no longer in front."
        }
        board.clearContents()
        let written = board.setString(text, forType: .string)
        let changeCount = board.changeCount
        dictationClipboard = (items, changeCount)

        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            restoreClipboard(changeCount: changeCount)
            return "The dictation app is no longer in front."
        }
        if written, postKeystroke(Self.pasteShortcut, target: pid) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.restoreClipboard(changeCount: changeCount)
            }
            return ""
        }
        restoreClipboard(changeCount: changeCount)
        return "Could not paste the dictated text."
    }

    private func restoreClipboard(changeCount: Int) {
        guard let snapshot = dictationClipboard, snapshot.changeCount == changeCount else { return }
        dictationClipboard = nil
        let board = NSPasteboard.general
        guard board.changeCount == changeCount else { return }
        board.clearContents()
        if !snapshot.items.isEmpty { board.writeObjects(snapshot.items) }
    }

    private static let pasteShortcut = Keystroke(keyCode: UInt16(kVK_ANSI_V), command: true, display: "⌘V")

    /// Fires the action; returns "" on success or a short reason otherwise.
    private func execute(_ action: BoundAction) async -> String {
        switch action.kind {
        case .none:
            return "Nothing bound."

        case .keystroke:
            guard let ks = action.keystroke else { return "No keystroke recorded — record one in Settings." }
            guard !needAccessibility() else { return accessibilityMessage }
            return postKeystroke(ks) ? "" : "Could not send the keyboard shortcut."

        case .shortcutApp:
            guard let name = action.shortcutName, !name.isEmpty else { return "No Shortcuts name set." }
            return await launch("/usr/bin/shortcuts", ["run", name], name: "Shortcuts")

        case .openURL:
            guard let url = Self.actionURL(action.url) else { return "Enter a valid web address or app URL." }
            do {
                _ = try await NSWorkspace.shared.open(url, configuration: .init())
                return ""
            } catch {
                return "Could not open the URL. \(error.localizedDescription)"
            }

        case .openApp:
            guard let path = action.appPath, !path.isEmpty else { return "No app chosen." }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                return ""
            } catch {
                return "Could not open the selected app. \(error.localizedDescription)"
            }

        case .shell:
            guard let cmd = action.shell, !cmd.isEmpty else { return "Empty shell command." }
            return await launch("/bin/zsh", ["-lc", cmd], name: "Shell command")

        case .appleScript:
            guard let src = action.appleScript, !src.isEmpty else { return "Empty AppleScript." }
            return runScript(src, name: "AppleScript")

        case .notification:
            let content = UNMutableNotificationContent()
            content.title = action.label.isEmpty ? "AirPoise" : action.label
            content.body = action.text ?? ""
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            let center = UNUserNotificationCenter.current()
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    return "Enable AirPoise notifications in System Settings."
                }
                try await center.add(request)
                return ""
            } catch {
                return "Could not send the notification."
            }

        case .speak:
            let text = (action.text ?? action.label).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "Enter text to speak." }
            speak(text)
            return ""

        case .listen:
            guard let onListen else { return "Voice is unavailable." }
            onListen()
            return ""

        case .dictate:
            return onStartDictation?() ?? "Dictation is unavailable."

        case .siri:
            guard let launcher = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.siri.launcher")
                    ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Siri") else {
                return "Siri is unavailable on this Mac."
            }
            stopSpeaking()
            do {
                _ = try await NSWorkspace.shared.openApplication(at: launcher, configuration: .init())
                return ""
            } catch {
                return "Could not open Siri. \(error.localizedDescription)"
            }

        case .media:
            return runMedia(action.media ?? .playPause, player: action.mediaPlayer ?? .automatic)

        case .volume:
            return runVolume(action.volume ?? .up, amount: action.amount)

        case .brightness:
            guard !needAccessibility() else { return accessibilityMessage }
            let steps = Swift.max(1, Swift.min(16, action.amount))
            let key = action.brightness == .down ? NX_KEYTYPE_BRIGHTNESS_DOWN : NX_KEYTYPE_BRIGHTNESS_UP
            for step in 0..<steps {
                if step > 0 { try? await Task.sleep(for: .milliseconds(25)) }
                guard postMediaKey(key) else { return "Could not send the brightness key." }
            }
            return ""

        case .system:
            return await runSystem(action.system ?? .missionControl)

        case .pasteText:
            guard let text = action.text, !text.isEmpty else { return "No paste text set." }
            guard !needAccessibility() else { return accessibilityMessage }
            guard let target = NSWorkspace.shared.frontmostApplication else {
                return "No focused app to paste into."
            }
            return paste(text, into: target.processIdentifier)
        }
    }

    static func actionURL(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        let explicit = URL(string: value)
        let scheme = explicit?.scheme?.lowercased()
        // Foundation reads the host as a scheme in an address like example.com:8080.
        let startsWithPort = value.split(separator: ":", maxSplits: 1).dropFirst().first?.first?.isNumber == true
        let hostWithPort = startsWithPort && (scheme == "localhost" || scheme?.contains(".") == true)
        if let explicit, let scheme, !hostWithPort {
            if scheme == "http" || scheme == "https" {
                guard let host = explicit.host(percentEncoded: false), !host.isEmpty,
                      !host.contains(where: \.isWhitespace) else { return nil }
            }
            return explicit
        }
        let address = value.hasPrefix("//") ? "https:" + value : "https://" + value
        guard let url = URL(string: address), let host = url.host(percentEncoded: false),
              !host.contains(where: \.isWhitespace), url.user == nil,
              host.contains(".") || host.lowercased() == "localhost" || host.contains(":") else { return nil }
        return url
    }

    // MARK: - Keystrokes / system

    private func runSystem(_ verb: SystemVerb) async -> String {
        func key(_ msg: String, _ code: Int, control: Bool = false, command: Bool = false, shift: Bool = false) -> String {
            guard !needAccessibility() else { return accessibilityMessage }
            let posted = postKeystroke(Keystroke(
                keyCode: UInt16(code),
                shift: shift, control: control, command: command,
                display: msg
            ))
            return posted ? "" : "Could not send the system shortcut."
        }

        switch verb {
        case .toggleMotionPause:
            guard let onToggleMotionPause else { return "Motion controls are unavailable." }
            onToggleMotionPause()
            return ""
        case .missionControl:
            return key("⌃↑", kVK_UpArrow, control: true)
        case .appExpose:
            return key("⌃↓", kVK_DownArrow, control: true)
        case .showDesktop:
            return key("F11", kVK_F11)
        case .notificationCenter:
            guard !needAccessibility() else { return accessibilityMessage }
            return runScript("""
                tell application "System Events"
                    if exists application process "NotificationCenter" then
                        set targetProcess to application process "NotificationCenter"
                    else
                        set targetProcess to application process "ControlCenter"
                    end if
                    click (first menu bar item of menu bar 1 of targetProcess whose description contains "Notification Center")
                end tell
                """, name: "Notification Center")
        case .launchpad:
            let path = if FileManager.default.fileExists(atPath: "/System/Applications/Apps.app") {
                "/System/Applications/Apps.app"
            } else {
                "/System/Applications/Launchpad.app"
            }
            return NSWorkspace.shared.open(URL(fileURLWithPath: path)) ? "" : "Could not open the app launcher."
        case .spotlight:
            return key("⌘Space", kVK_Space, command: true)
        case .screenshot:
            return key("⇧⌘3", kVK_ANSI_3, command: true, shift: true)
        case .screenshotSelection:
            return key("⇧⌘4", kVK_ANSI_4, command: true, shift: true)
        case .lockScreen:
            return key("⌃⌘Q", kVK_ANSI_Q, control: true, command: true)
        case .sleepDisplay:
            return await launch("/usr/bin/pmset", ["displaysleepnow"], name: "Sleep display")
        case .emptyTrash:
            return runScript("tell application \"Finder\" to empty the trash", name: "Finder")
        case .switchSpaceLeft:
            return switchSpace(left: true)
        case .switchSpaceRight:
            return switchSpace(left: false)
        }
    }

    private func switchSpace(left: Bool) -> String {
        guard !needAccessibility() else { return accessibilityMessage }
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        let preferences = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: [String: Any]]
        // Mission Control’s Move left/right a space entries. Missing entries
        // and enabled entries without a value use the system's default chords.
        let shortcut = preferences?[left ? "79" : "81"]
        let direction = left ? "left" : "right"
        guard shortcut?["enabled"] as? Bool != false else {
            return "Enable ‘Move \(direction) a space’ in System Settings → Keyboard → Keyboard Shortcuts → Mission Control."
        }
        var keyCode = UInt16(left ? kVK_LeftArrow : kVK_RightArrow)
        var flags: CGEventFlags = .maskControl
        if let value = shortcut?["value"] as? [String: Any] {
            guard let parameters = value["parameters"] as? [UInt64], parameters.count == 3,
                  let configuredKey = UInt16(exactly: parameters[1]), configuredKey != UInt16.max else {
                return "Set a keyboard shortcut for ‘Move \(direction) a space’ in Mission Control shortcuts."
            }
            keyCode = configuredKey
            flags = CGEventFlags(rawValue: parameters[2])
        }
        return postKey(keyCode, flags: flags) ? "" : "Could not send the Spaces shortcut."
    }

    private func postKeystroke(_ ks: Keystroke, target: pid_t? = nil) -> Bool {
        var flags = CGEventFlags()
        if ks.shift { flags.insert(.maskShift) }
        if ks.control { flags.insert(.maskControl) }
        if ks.option { flags.insert(.maskAlternate) }
        if ks.command { flags.insert(.maskCommand) }
        if ks.fn { flags.insert(.maskSecondaryFn) }
        return postKey(ks.keyCode, flags: flags, target: target)
    }

    private func postKey(_ keyCode: UInt16, flags: CGEventFlags, target: pid_t? = nil) -> Bool {
        var flags = flags
        switch Int(keyCode) {
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            // Match the flags macOS adds to hardware arrow events so WindowServer
            // recognizes Mission Control shortcuts before they reach the app.
            flags.formUnion([.maskNumericPad, .maskSecondaryFn])
        default:
            break
        }
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            if let target { event.postToPid(target) }
            else { event.post(tap: .cghidEventTap) }
        }
        return true
    }

    // MARK: - Media/brightness keys

    private func runMedia(_ verb: MediaVerb, player selected: MediaPlayer) -> String {
        if verb == .mute || verb == .unmute {
            return runVolume(.muteToggle, amount: 0, muted: verb == .mute)
        }

        let players: [(MediaPlayer, String)] = [(.music, "com.apple.Music"), (.spotify, "com.spotify.client")]
        var player = selected
        if player == .automatic {
            let running = NSWorkspace.shared.runningApplications
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            player = players.first { $0.1 == frontmost }?.0
                ?? players.first { entry in running.contains { $0.bundleIdentifier == entry.1 } }?.0
                ?? .systemKeys
        }

        let command: String
        let key: Int32
        switch verb {
        case .playPause: command = "playpause"; key = NX_KEYTYPE_PLAY
        case .next: command = "next track"; key = NX_KEYTYPE_NEXT
        case .previous: command = "previous track"; key = NX_KEYTYPE_PREVIOUS
        case .mute, .unmute: return ""
        }
        if let (_, identifier) = players.first(where: { $0.0 == player }) {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil else {
                return "\(player.title) is unavailable on this Mac."
            }
            return runScript("tell application id \"\(identifier)\" to \(command)", name: player.title) {
                selected == .automatic && !self.needAccessibility() && self.postMediaKey(key)
            }
        }
        guard !needAccessibility() else { return accessibilityMessage }
        return postMediaKey(key) ? "" : "Could not send the media key."
    }

    private func postMediaKey(_ key: Int32) -> Bool {
        func event(down: Bool) -> CGEvent? {
            let state = down ? 0x0A00 : 0x0B00
            return NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: (Int(key) << 16) | state, data2: -1
            )?.cgEvent
        }
        guard let down = event(down: true), let up = event(down: false) else { return false }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func runScript(_ source: String, name: String, onDenied: (() -> Bool)? = nil) -> String {
        guard let script = NSAppleScript(source: source) else { return "Could not load \(name) script." }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if error?[NSAppleScript.errorNumber] as? Int == -1743 {
            return onDenied?() == true ? "" : "Allow AirPoise to control \(name) in System Settings → Privacy & Security → Automation."
        }
        return error.map { "\(name): \($0[NSAppleScript.errorMessage] ?? "Script failed.")" } ?? ""
    }

    // MARK: - Output volume

    private func runVolume(_ verb: VolumeVerb, amount: Int, muted: Bool? = nil) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return "No audio output device is available." }

        if verb == .muteToggle {
            let changed = updateOutputProperty(device, kAudioDevicePropertyMute, value: UInt32(0)) { (muted ?? ($0 == 0)) ? 1 : 0 }
            return changed ? "" : "Could not toggle mute for the current audio output."
        }

        let step = Float32(max(1, min(50, amount))) / 100
        let delta = verb == .down ? -step : step
        let adjust: (Float32) -> Float32 = { max(0, min(1, $0 + delta)) }
        // The virtual main control preserves channel balance when an audio
        // device provides separate per-channel controls.
        let adjusted = updateOutputProperty(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, value: Float32(0), adjust)
            || updateOutputProperty(device, kAudioDevicePropertyVolumeScalar, value: Float32(0), adjust)
        guard adjusted else { return "Could not change volume for the current audio output." }
        _ = updateOutputProperty(device, kAudioDevicePropertyMute, value: UInt32(0)) { _ in 0 }
        return ""
    }

    private func updateOutputProperty<Value: Equatable>(
        _ device: AudioDeviceID, _ selector: AudioObjectPropertySelector,
        value: Value, _ update: (Value) -> Value
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
              settable.boolValue else { return false }
        var current = value
        var size = UInt32(MemoryLayout<Value>.size)
        let read = withUnsafeMutablePointer(to: &current) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard read == noErr, size == UInt32(MemoryLayout<Value>.size) else { return false }
        let next = update(current)
        if next == current { return true }
        return withUnsafePointer(to: next) {
            AudioObjectSetPropertyData(device, &address, 0, nil, size, $0) == noErr
        }
    }

    private func launch(_ path: String, _ args: [String], name: String) async -> String {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { completed in
                let status = completed.terminationStatus
                continuation.resume(returning: status == 0 ? "" : "\(name) exited with status \(status).")
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: "Could not start \(name): \(error.localizedDescription)")
            }
        }
    }
}

// Media key usages (public NX constants via system-defined event subtype 8).
private let NX_KEYTYPE_BRIGHTNESS_UP: Int32 = 2
private let NX_KEYTYPE_BRIGHTNESS_DOWN: Int32 = 3
private let NX_KEYTYPE_PLAY: Int32 = 16
private let NX_KEYTYPE_NEXT: Int32 = 17
private let NX_KEYTYPE_PREVIOUS: Int32 = 18
