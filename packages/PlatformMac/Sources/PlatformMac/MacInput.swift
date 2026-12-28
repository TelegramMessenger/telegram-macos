import AppKit
import IOKit.hidsystem
import MacKeyboardLayout
import PlatformMacSystem
import PlatformServices

extension NSEvent: PlatformInputEvent {
    public var kind: PlatformEventKind { eventKinds[type] ?? .other }
    public var hostWindow: PlatformWindow? { window }
    public func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? {
        guard !modifiers.isDisjoint(with: removed) else { return self }
        guard [.mouseDown, .mouseDragged, .mouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp].contains(kind) else { return nil }
        return NSEvent.mouseEvent(with: type, location: locationInWindow, modifierFlags: modifierFlags.subtracting(ModifierFlags(rawValue: removed.rawValue)),
                                  timestamp: timestamp, windowNumber: windowNumber, context: nil, eventNumber: eventNumber, clickCount: clickCount, pressure: pressure)
    }
    public var keyPress: UInt16? { type == .keyDown || type == .keyUp ? keyCode : nil }
    public var modifiers: PlatformModifierFlags {
        PlatformModifierFlags(rawValue: modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
    }
    public var scrollPhase: PlatformScrollPhase { hasGesturePhase ? PlatformScrollPhase(phase) : .none }
    public var momentumScrollPhase: PlatformScrollPhase { hasGesturePhase ? PlatformScrollPhase(momentumPhase) : .none }
    public var isFromHardware: Bool { cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0 }
    private var hasGesturePhase: Bool { [.scrollWheel, .magnify, .rotate, .swipe].contains(type) }
    public var displayLocation: CGPoint? { cgEvent?.location }

    public func moved(to point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifierFlags, timestamp: timestamp, windowNumber: window.windowNumber,
                           context: nil, eventNumber: eventNumber, clickCount: clickCount, pressure: pressure)
    }

    public func replayed(as kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        NSEvent.EventType(kind).flatMap {
            NSEvent.mouseEvent(with: $0, location: point, modifierFlags: modifierFlags, timestamp: PlatformClock.now, windowNumber: window.windowNumber,
                               context: nil, eventNumber: eventNumber, clickCount: max(1, clickCount), pressure: 1)
        }
    }
}

public extension PlatformInputEvent {
    var nativeEvent: NSEvent? { self as? NSEvent }
}

public protocol MacWidgetSurface: PlatformWidgetSurface {
    var window: NSWindow? { get }
    var onWindowWillChange: ((NSWindow?) -> Void)? { get set }
    func routeCapturedPointer(_ event: NSEvent) -> Bool
    func capturesGesture(_ event: NSEvent) -> Bool
    func deliverCapturedGesture(_ event: NSEvent)
    func routeGameKey(_ event: NSEvent, down: Bool)
}

public extension MacWidgetSurface {
    func acceptsWidgetInput(_ event: PlatformInputEvent) -> Bool { window?.firstResponder === self && event.nativeEvent != nil }

    func resignWidgetFocus() {
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    func onWidgetWindowChange(_ leave: (() -> Void)?) {
        onWindowWillChange = leave.map { action in { _ in action() } }
    }

    func routeWidgetPointer(_ event: PlatformInputEvent) -> Bool { event.nativeEvent.map(routeCapturedPointer) ?? false }
    func capturesWidgetGesture(_ event: PlatformInputEvent) -> Bool { event.nativeEvent.map(capturesGesture) ?? false }
    func deliverWidgetGesture(_ event: PlatformInputEvent) { event.nativeEvent.map(deliverCapturedGesture) }
    func routeWidgetKey(_ event: PlatformInputEvent, down: Bool) { event.nativeEvent.map { routeGameKey($0, down: down) } }
}

private let eventKinds: [NSEvent.EventType: PlatformEventKind] = [
    .leftMouseDown: .mouseDown, .leftMouseDragged: .mouseDragged, .leftMouseUp: .mouseUp, .rightMouseDown: .rightMouseDown,
    .rightMouseDragged: .rightMouseDragged, .rightMouseUp: .rightMouseUp, .otherMouseDown: .otherMouseDown, .otherMouseDragged: .otherMouseDragged, .otherMouseUp: .otherMouseUp, .mouseMoved: .mouseMoved, .mouseEntered: .mouseEntered,
    .mouseExited: .mouseExited, .pressure: .pressure, .scrollWheel: .scroll, .swipe: .swipe, .magnify: .magnify, .rotate: .rotate, .keyDown: .keyDown, .keyUp: .keyUp, .flagsChanged: .modifiersChanged
]

public extension NSEvent.EventType {
    init?(_ kind: PlatformEventKind) {
        guard let type = eventKinds.first(where: { $0.value == kind })?.key else { return nil }
        self = type
    }
}

public extension PlatformScrollPhase {
    init(_ phase: NSEvent.Phase) {
        switch phase {
        case []: self = .none
        case .mayBegin: self = .mayBegin
        case .began: self = .began
        case .ended: self = .ended
        case .cancelled: self = .cancelled
        default: self = .active
        }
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
    var keyboardLanguages: [String] { MacSystem.keyboardLanguages() }
    var typingLanguages: [String] { MacSystem.typingLanguages() }
    var keyboardLanguage: String? { MacSystem.keyboardLanguage() }
    var keyboardSelectionDidChange: Notification.Name { NSTextInputContext.keyboardSelectionDidChangeNotification }
    var idleTime: TimeInterval { MacSystem.idleTime() }
    var interactionIdleTime: TimeInterval {
        let kinds: [CGEventType] = [.scrollWheel, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDragged, .keyDown]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .greatestFiniteMagnitude
    }

    var hardwareClickOrKeyIdleTime: TimeInterval {
        let kinds: [CGEventType] = [.leftMouseUp, .keyDown, .rightMouseUp, .otherMouseUp]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }

    var currentEvent: PlatformInputEvent? { NSApp?.currentEvent }

    func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        guard let type = NSEvent.EventType(kind) else { return nil }
        if window.windowNumber <= 0 { return DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, hostWindow: window, clickCount: 1, location: point) }
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: PlatformClock.now, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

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
