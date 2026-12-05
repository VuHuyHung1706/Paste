import Foundation
import Carbon

enum HotkeyAction: UInt32 {
    case activateDrawer = 1
    case togglePasteStack = 2
    case togglePlainText = 3
    /// Plain ⌘V, only registered while the Paste Stack is open and has items
    case stackPaste = 4
}

/// Manages system-wide Carbon global hotkeys cleanly without needing Input Monitoring permission.
final class HotkeyManager {
    static let shared = HotkeyManager()

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var callbacks: [UInt32: () -> Void] = [:]

    private init() {
        installHandler()
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData, let event else { return noErr }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr {
                    DispatchQueue.main.async {
                        manager.callbacks[hotKeyID.id]?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    func register(action: HotkeyAction, spec: ShortcutSpec, handler: @escaping () -> Void) {
        unregister(action: action)
        callbacks[action.rawValue] = handler

        let hotKeyID = EventHotKeyID(signature: 0x50464C57, id: action.rawValue) // 'PFLW'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            spec.keyCode,
            spec.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[action.rawValue] = ref
        }
    }

    func unregister(action: HotkeyAction) {
        if let ref = hotKeyRefs.removeValue(forKey: action.rawValue) {
            UnregisterEventHotKey(ref)
        }
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
