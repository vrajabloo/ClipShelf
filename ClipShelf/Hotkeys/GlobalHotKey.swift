import AppKit
import Carbon.HIToolbox

/// A system-wide keyboard shortcut. The shortcut is registered for as long as
/// the object lives.
///
/// Carbon's hot-key API is still the way to do this: it needs no privacy
/// permission and it consumes the keystroke, so the frontmost app does not
/// also receive it. Use from the main thread.
final class GlobalHotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextIdentifier: UInt32 = 1
    private static var eventHandler: EventHandlerRef?
    /// "CLSH"
    private static let signature: OSType = 0x434C_5348

    private let identifier: UInt32
    private var reference: EventHotKeyRef?

    /// Returns `nil` if the system refuses the shortcut, typically because
    /// another app has already registered it exclusively.
    init?(combo: KeyCombo, handler: @escaping () -> Void) {
        Self.installEventHandlerIfNeeded()

        identifier = Self.nextIdentifier
        Self.nextIdentifier += 1

        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: identifier),
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            Log.app.error("Could not register the global shortcut (status \(status))")
            return nil
        }
        self.reference = reference
        Self.handlers[identifier] = handler
    }

    deinit {
        if let reference {
            UnregisterEventHotKey(reference)
        }
        Self.handlers[identifier] = nil
    }

    private static func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, _ -> OSStatus in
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
                guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                GlobalHotKey.handlers[hotKeyID.id]?()
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandler
        )
    }
}
