import AppKit
import Carbon.HIToolbox

/// Registers a system-wide Carbon hotkey. Carbon hotkeys work while AgentPing
/// is in the background and need no Accessibility or Automation permission.
final class HotKeyManager {
    static let shared = HotKeyManager()

    /// Default shortcut: ⌃⌥A.
    static let keyCode = UInt32(kVK_ANSI_A)
    static let modifiers = UInt32(controlKey | optionKey)
    static let shortcutLabel = "⌃⌥A"

    /// 'APGK'
    fileprivate static let signature: OSType = 0x4150474B

    var onHotKey: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var enabled = false

    private init() {}

    /// Idempotent: registers or unregisters the shortcut as `enabled` changes.
    func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled {
            register()
        } else {
            unregister()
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
                return
            }
        }

        let id = EventHotKeyID(signature: Self.signature, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            Self.keyCode,
            Self.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
            Log.write("hotkey: registered \(Self.shortcutLabel)")
        } else {
            Log.write("hotkey: RegisterEventHotKey failed (\(status)) — shortcut may be in use")
        }
    }

    private func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
            Log.write("hotkey: unregistered")
        }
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
