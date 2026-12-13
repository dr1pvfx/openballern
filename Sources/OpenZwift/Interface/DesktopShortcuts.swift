import Carbon.HIToolbox
import Foundation

/// Two scoped hot keys for the desktop HUD. The application target receives
/// Carbon hot-key presses only. Ordinary keyboard events never enter this path.
@MainActor
final class DesktopShortcuts {
    private(set) var returnRegistered = false
    private(set) var endRegistered = false

    // Opaque Carbon handles can be transferred back to the main actor during
    // deinit. All operations on the handles run exclusively on that actor.
    private struct Registration: @unchecked Sendable {
        var handler: EventHandlerRef?
        var refs = [EventHotKeyRef]()

        @MainActor func remove() {
            for ref in refs { UnregisterEventHotKey(ref) }
            if let handler { RemoveEventHandler(handler) }
        }
    }

    private static let signature: OSType = 0x4F5A4844 // OZHD
    private static weak var owner: DesktopShortcuts?
    private static var nextID: UInt32 = 0
    private var bindings: [UInt32: @MainActor () -> Void] = [:]
    private var registration = Registration()

    init() {}

    func register(onReturn: @escaping @MainActor () -> Void, onEnd: (@MainActor () -> Void)?) {
        unregister()
        guard Self.owner == nil, let target = GetApplicationEventTarget() else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, Self.pressed, 1, &type, nil, &registration.handler)
        guard status == noErr else { return }
        Self.owner = self
        returnRegistered = reserve(kVK_ANSI_O, target: target, action: onReturn)
        if let onEnd { endRegistered = reserve(kVK_ANSI_E, target: target, action: onEnd) }
        if bindings.isEmpty { unregister() }
    }

    private func reserve(_ code: Int, target: EventTargetRef, action: @escaping @MainActor () -> Void) -> Bool {
        // Fresh IDs prevent an event left in the queue from firing in a later ride.
        Self.nextID &+= 1
        let key = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), modifiers, key, target, UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return false }
        registration.refs.append(ref)
        bindings[key.id] = action
        return true
    }

    private static let pressed: EventHandlerUPP = { _, event, _ in
        var key = EventHotKeyID()
        guard let event, Thread.isMainThread,
              GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr
        else { return OSStatus(eventNotHandledErr) }
        return MainActor.assumeIsolated {
            guard key.signature == DesktopShortcuts.signature,
                  let action = DesktopShortcuts.owner?.bindings[key.id]
            else { return OSStatus(eventNotHandledErr) }
            action()
            return noErr
        }
    }

    func unregister() {
        if Self.owner === self { Self.owner = nil }
        returnRegistered = false
        endRegistered = false
        bindings.removeAll()
        registration.remove()
        registration = Registration()
    }

    deinit {
        // Normal teardown is synchronous in unregister(). The weak callback
        // target is already inert if an owner goes away without unregistering.
        let saved = registration
        guard saved.handler != nil else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { saved.remove() }
        } else {
            DispatchQueue.main.async { saved.remove() }
        }
    }
}
