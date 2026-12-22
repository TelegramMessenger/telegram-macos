import AppKit
import IOKit.hidsystem
import MacKeyboardLayout
import PlatformServices

extension NSEvent: PlatformInputEvent {
    public var modifiers: PlatformModifierFlags {
        PlatformModifierFlags(rawValue: modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
    }
}

public extension PlatformInput {
    var nativeEvent: NSEvent? { currentEvent as? NSEvent }

    func monitorLocal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> PlatformObservation? {
        monitorLocal(mask: UInt64(mask.rawValue)) { event in
            guard let native = event as? NSEvent else { return event }
            return handler(native)
        }
    }

    func monitorGlobal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) -> PlatformObservation? {
        monitorGlobal(mask: UInt64(mask.rawValue)) { event in
            if let native = event as? NSEvent { handler(native) }
        }
    }
}

extension MacApplication {
    var currentEvent: PlatformInputEvent? { NSApp?.currentEvent }

    func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
        if let native = event as? NSEvent { NSApp?.postEvent(native, atStart: atStart) }
    }

    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
        let token = NSEvent.addLocalMonitorForEvents(matching: .init(rawValue: .init(mask))) { handler($0) as? NSEvent }
        return token.map(EventMonitor.init)
    }

    func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? {
        let token = NSEvent.addGlobalMonitorForEvents(matching: .init(rawValue: .init(mask))) { handler($0) }
        return token.map(EventMonitor.init)
    }

    func latinCharacter(forKeyCode keyCode: UInt16) -> String? { MacLatinCharacter(keyCode) }

    var hasMonitoringPermission: Bool {
        guard #available(macOS 10.15, *) else { return AXIsProcessTrusted() }
        return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    func requestMonitoringPermission() {
        if #available(macOS 10.15, *) {
            DispatchQueue.global(qos: .userInitiated).async { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        } else {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }
}

private final class EventMonitor: PlatformObservation {
    private var token: Any?

    init(_ token: Any) {
        self.token = token
    }

    func cancel() {
        if let token {
            self.token = nil
            NSEvent.removeMonitor(token)
        }
    }

    deinit {
        cancel()
    }
}
