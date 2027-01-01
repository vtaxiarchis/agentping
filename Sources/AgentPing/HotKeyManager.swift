import AgentPingCore
import AppKit
import Carbon.HIToolbox

/// Registers a system-wide Carbon hotkey. Carbon hotkeys work while AgentPing
/// is in the background and need no Accessibility or Automation permission.
final class HotKeyManager {
    static let shared = HotKeyManager()

    /// Default shortcut: ⌃⌥A.
    static let defaultShortcut = HotKeyShortcut.default

    /// 'APGK'
    fileprivate static let signature: OSType = 0x4150474B

    /// Called whenever registration succeeds or fails, so Settings can warn
    /// about a shortcut collision instead of failing silently.
    var onRegistrationChange: ((Bool) -> Void)?
    private(set) var registrationFailed = false

    var onHotKey: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var enabled = false
    private var shortcut: HotKeyShortcut = .default

    private init() {}

    /// Idempotent: registers or unregisters the shortcut as `enabled` or
    /// `shortcut` changes.
    func setEnabled(_ enabled: Bool, shortcut: HotKeyShortcut = Settings.shared.hotKeyShortcut) {
        let shortcutChanged = shortcut != self.shortcut
        if enabled && hotKeyRef != nil && !shortcutChanged { return }
        if !enabled && hotKeyRef == nil && !self.enabled { return }

        if hotKeyRef != nil {
            unregister()
        }
        self.enabled = enabled
        self.shortcut = shortcut
        if enabled {
            register()
        } else {
            setRegistrationFailed(false)
        }
    }

    private func register() {
        guard hotKeyRef == nil else { return }

        if handlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                hotKeyEventHandler,
                1,
                &eventType,
                nil,
                &handlerRef
            )
            if status != noErr {
                Log.write("hotkey: InstallEventHandler failed (\(status))")
                setRegistrationFailed(true)
                return
            }
        }

        let id = EventHotKeyID(signature: Self.signature, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
            setRegistrationFailed(false)
            Log.write("hotkey: registered \(shortcut.label)")
        } else {
            setRegistrationFailed(true)
            Log.write("hotkey: RegisterEventHotKey failed (\(status)) for \(shortcut.label) — shortcut may be in use")
        }
    }

    private func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
            Log.write("hotkey: unregistered")
        }
    }

    private func setRegistrationFailed(_ failed: Bool) {
        guard registrationFailed != failed else { return }
        registrationFailed = failed
        onRegistrationChange?(failed)
    }

    fileprivate func handleHotKey() {
        onHotKey?()
    }
}

private func hotKeyEventHandler(_ callRef: EventHandlerCallRef?,
                                _ event: EventRef?,
                                _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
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
    guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
        return OSStatus(eventNotHandledErr)
    }
    DispatchQueue.main.async {
        HotKeyManager.shared.handleHotKey()
    }
    return noErr
}
