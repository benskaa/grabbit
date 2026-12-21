import Carbon

/// One global hotkey. Registering a new shortcut replaces the old one.
enum Hotkey {
    private static var ref: EventHotKeyRef?
    private static var current: Shortcut?
    private static var installed = false
    static var onPress: () -> Void = {}

    /// Returns noErr, or the error from macOS (for example when another app owns the shortcut).
    @discardableResult
    static func register(_ shortcut: Shortcut) -> OSStatus {
        // Registering the shortcut Grabbit already holds fails as "already used". It isn't, by anyone else.
        if ref != nil, current?.keyCode == shortcut.keyCode, current?.modifiers == shortcut.modifiers {
            return noErr
        }
        if !installed {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                Hotkey.onPress()
                return noErr
            }, 1, &event, nil, nil)
            if status != noErr { return status }
            installed = true
        }
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                         EventHotKeyID(signature: 0x47524142, id: 1),
                                         GetApplicationEventTarget(), 0, &next)
        if status == noErr {
            if let old = ref { UnregisterEventHotKey(old) }
            ref = next
            current = shortcut
        }
        return status
    }
}
