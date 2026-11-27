import Carbon.HIToolbox
import AirPoiseCore

/// Registers one app-specific shortcut without monitoring other keystrokes.
@MainActor
final class GlobalHotKey {
    var onRelease: (() -> Void)?

    private let signature: OSType
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var registrationID: UInt32 = 0
    private var keyCode: UInt16?
    private var modifiers: UInt32 = 0

    init(signature: OSType) {
        self.signature = signature
    }

    func configure(_ shortcut: Keystroke?) -> String? {
        guard let shortcut else {
            clear()
            return nil
        }
        guard !shortcut.fn, shortcut.command || shortcut.control || shortcut.option else {
            return "Use Command, Control, or Option with a key. Fn isn’t supported for this shortcut."
        }
        var flags: UInt32 = 0
        if shortcut.command { flags |= UInt32(cmdKey) }
        if shortcut.control { flags |= UInt32(controlKey) }
        if shortcut.option { flags |= UInt32(optionKey) }
        if shortcut.shift { flags |= UInt32(shiftKey) }
        if registration != nil, keyCode == shortcut.keyCode, modifiers == flags { return nil }

        if handler == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let read = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                             EventParamType(typeEventHotKeyID), nil,
                                             MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
                guard read == noErr, hotKey.signature == owner.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let id = hotKey.id
                Task { @MainActor [weak owner] in
                    guard let owner, owner.registration != nil, owner.registrationID == id else { return }
                    owner.onRelease?()
                }
                return noErr
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return "Could not install the global shortcut." }
        }

        let id = registrationID &+ 1
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), flags,
                                         EventHotKeyID(signature: signature, id: id),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &next)
        guard status == noErr, let next else {
            return "That shortcut is unavailable. Choose a different combination."
        }
        clear()
        registration = next
        registrationID = id
        keyCode = shortcut.keyCode
        modifiers = flags
        return nil
    }

    func clear() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
    }

    func stop() {
        clear()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
