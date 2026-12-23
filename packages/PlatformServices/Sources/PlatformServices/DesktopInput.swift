import Foundation

public struct DesktopKeyModifiers: OptionSet, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let shift = DesktopKeyModifiers(rawValue: 1 << 0)
    public static let control = DesktopKeyModifiers(rawValue: 1 << 1)
    public static let alt = DesktopKeyModifiers(rawValue: 1 << 2)
    public static let meta = DesktopKeyModifiers(rawValue: 1 << 3)
    public static let extended = DesktopKeyModifiers(rawValue: 1 << 4)

    public var platformFlags: PlatformModifierFlags {
        var flags: PlatformModifierFlags = []
        if contains(.shift) { flags.insert(.shift) }
        if contains(.control) { flags.insert(.control) }
        if contains(.alt) { flags.insert(.option) }
        if contains(.meta) { flags.insert(.command) }
        return flags
    }
}

public final class DesktopInputEvent: PlatformInputEvent {
    public let typeMask: UInt64
    public let kind: PlatformEventKind
    public let timestamp: TimeInterval
    public let hostWindow: PlatformWindow?
    public let clickCount: Int
    public let stage: Int
    public let isARepeat: Bool
    public let characters: String?
    public let charactersIgnoringModifiers: String?
    public let scrollingDeltaX: CGFloat
    public let scrollingDeltaY: CGFloat
    public let hasPreciseScrollingDeltas: Bool
    public let keyCode: UInt32
    public let keyPress: UInt16?
    public let keyModifiers: DesktopKeyModifiers
    public let location: CGPoint
    public let buttonCount: Int
    public let buttonNumber: Int
    public let scrollPhase: PlatformScrollPhase
    public let momentumScrollPhase: PlatformScrollPhase
    public let deltaX: CGFloat
    public let deltaY: CGFloat

    public init(typeMask: UInt64, kind: PlatformEventKind = .other, timestamp: TimeInterval = PlatformClock.now, hostWindow: PlatformWindow? = nil, clickCount: Int = 0, stage: Int = 0, isARepeat: Bool = false, characters: String? = nil, charactersIgnoringModifiers: String? = nil, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, hasPreciseScrollingDeltas: Bool = false, keyCode: UInt32 = 0, keyPress: UInt16? = nil, modifiers: DesktopKeyModifiers = [], location: CGPoint, buttonCount: Int = 0, buttonNumber: Int = 0, scrollPhase: PlatformScrollPhase = .none, momentumScrollPhase: PlatformScrollPhase = .none, deltaX: CGFloat = 0, deltaY: CGFloat = 0) {
        self.typeMask = typeMask
        self.kind = kind
        self.timestamp = timestamp.isFinite ? timestamp : 0
        self.hostWindow = hostWindow
        self.clickCount = max(0, clickCount)
        self.stage = max(0, stage)
        self.isARepeat = isARepeat
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.scrollingDeltaX = scrollingDeltaX.isFinite ? scrollingDeltaX : 0
        self.scrollingDeltaY = scrollingDeltaY.isFinite ? scrollingDeltaY : 0
        self.hasPreciseScrollingDeltas = hasPreciseScrollingDeltas
        self.keyCode = keyCode
        self.keyPress = keyPress
        self.keyModifiers = modifiers
        self.location = CGPoint(x: location.x.isFinite ? location.x : 0, y: location.y.isFinite ? location.y : 0)
        self.buttonCount = max(0, buttonCount)
        self.buttonNumber = max(0, buttonNumber)
        self.scrollPhase = scrollPhase
        self.momentumScrollPhase = momentumScrollPhase
        self.deltaX = deltaX.isFinite ? deltaX : 0
        self.deltaY = deltaY.isFinite ? deltaY : 0
    }

    public var modifiers: PlatformModifierFlags {
        keyModifiers.platformFlags
    }

    public var locationInWindow: CGPoint {
        location
    }

    public func copy(removing modifiers: PlatformModifierFlags) -> PlatformInputEvent? {
        var kept = keyModifiers
        if modifiers.contains(.shift) { kept.remove(.shift) }
        if modifiers.contains(.control) { kept.remove(.control) }
        if modifiers.contains(.option) { kept.remove(.alt) }
        if modifiers.contains(.command) { kept.remove(.meta) }
        return copy(modifiers: kept)
    }

    public static func mask(for kind: PlatformEventKind) -> UInt64 {
        let type: UInt64
        switch kind {
        case .mouseDown: type = 1
        case .mouseUp: type = 2
        case .rightMouseDown: type = 3
        case .rightMouseUp: type = 4
        case .mouseMoved: type = 5
        case .mouseDragged: type = 6
        case .rightMouseDragged: type = 7
        case .mouseEntered: type = 8
        case .mouseExited: type = 9
        case .keyDown: type = 10
        case .keyUp: type = 11
        case .modifiersChanged: type = 12
        case .rotate: type = 18
        case .scroll: type = 22
        case .otherMouseDown: type = 25
        case .otherMouseUp: type = 26
        case .otherMouseDragged: type = 27
        case .magnify: type = 30
        case .swipe: type = 31
        case .pressure: type = 34
        case .other: return 0
        }
        return 1 << type
    }

    public func copy(typeMask: UInt64? = nil, kind: PlatformEventKind? = nil, timestamp: TimeInterval? = nil, hostWindow: PlatformWindow? = nil, clickCount: Int? = nil, stage: Int? = nil, isARepeat: Bool? = nil, characters: String? = nil, charactersIgnoringModifiers: String? = nil, scrollingDeltaX: CGFloat? = nil, scrollingDeltaY: CGFloat? = nil, hasPreciseScrollingDeltas: Bool? = nil, keyCode: UInt32? = nil, keyPress: UInt16? = nil, modifiers: DesktopKeyModifiers? = nil, location: CGPoint? = nil, buttonCount: Int? = nil, buttonNumber: Int? = nil, scrollPhase: PlatformScrollPhase? = nil, momentumScrollPhase: PlatformScrollPhase? = nil, deltaX: CGFloat? = nil, deltaY: CGFloat? = nil) -> DesktopInputEvent {
        DesktopInputEvent(
            typeMask: typeMask ?? self.typeMask,
            kind: kind ?? self.kind,
            timestamp: timestamp ?? self.timestamp,
            hostWindow: hostWindow ?? self.hostWindow,
            clickCount: clickCount ?? self.clickCount,
            stage: stage ?? self.stage,
            isARepeat: isARepeat ?? self.isARepeat,
            characters: characters ?? self.characters,
            charactersIgnoringModifiers: charactersIgnoringModifiers ?? self.charactersIgnoringModifiers,
            scrollingDeltaX: scrollingDeltaX ?? self.scrollingDeltaX,
            scrollingDeltaY: scrollingDeltaY ?? self.scrollingDeltaY,
            hasPreciseScrollingDeltas: hasPreciseScrollingDeltas ?? self.hasPreciseScrollingDeltas,
            keyCode: keyCode ?? self.keyCode,
            keyPress: keyPress ?? self.keyPress,
            modifiers: modifiers ?? keyModifiers,
            location: location ?? self.location,
            buttonCount: buttonCount ?? self.buttonCount,
            buttonNumber: buttonNumber ?? self.buttonNumber,
            scrollPhase: scrollPhase ?? self.scrollPhase,
            momentumScrollPhase: momentumScrollPhase ?? self.momentumScrollPhase,
            deltaX: deltaX ?? self.deltaX,
            deltaY: deltaY ?? self.deltaY
        )
    }
}

public protocol DesktopInputHost: AnyObject {
    var currentEvent: DesktopInputEvent? { get }
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    var keyboardLanguages: [String] { get }
    var keyboardLanguage: String? { get }
    var keyboardSelectionDidChange: Notification.Name { get }
    var idleTime: TimeInterval { get }
    func postEvent(_ event: DesktopInputEvent, atStart: Bool)
}

public protocol DesktopShortcutMonitor: AnyObject {
    func monitorShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation?
}

public final class DesktopInput: PlatformInput {
    private typealias LocalHandler = (PlatformInputEvent) -> PlatformInputEvent?
    private typealias GlobalHandler = (PlatformInputEvent) -> Void

    private let host: DesktopInputHost
    private let shortcuts: DesktopShortcutMonitor?
    private let lock = NSLock()
    private var localMonitors: [UInt64: (mask: UInt64, handler: LocalHandler)] = [:]
    private var localOrder: [UInt64] = []
    private var globalMonitors: [UInt64: (mask: UInt64, handler: GlobalHandler)] = [:]
    private var globalOrder: [UInt64] = []
    private var lastHardwareClickOrKey: TimeInterval?
    private var nextMonitorID: UInt64 = 1

    public init(host: DesktopInputHost, shortcuts: DesktopShortcutMonitor? = nil) {
        self.host = host
        self.shortcuts = shortcuts
    }

    public var hasMonitoringPermission: Bool { shortcuts != nil }

    public func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? {
        shortcuts?.monitorShortcuts(handler)
    }

    public var keyboardLanguages: [String] {
        host.keyboardLanguages
    }

    public var keyboardLanguage: String? {
        host.keyboardLanguage
    }

    public var keyboardSelectionDidChange: Notification.Name {
        host.keyboardSelectionDidChange
    }

    public var idleTime: TimeInterval {
        let idleTime = host.idleTime
        return idleTime.isFinite ? max(0, idleTime) : 0
    }

    public var currentEvent: PlatformInputEvent? {
        host.currentEvent
    }

    public func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, timestamp: PlatformClock.now, hostWindow: window, clickCount: 1, location: point)
    }

    public var mouseLocation: CGPoint {
        let location = host.mouseLocation
        return CGPoint(x: location.x.isFinite ? location.x : 0, y: location.y.isFinite ? location.y : 0)
    }

    public var pressedMouseButtons: Int {
        max(0, host.pressedMouseButtons)
    }

    public func latinCharacter(forKeyCode keyCode: UInt16) -> String? {
        DesktopKeyCharacters.latin(keyCode, layouts: (host as? DesktopKeyLayoutHost)?.keyLayouts ?? [])
    }

    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
        guard let event = event as? DesktopInputEvent else { return }
        host.postEvent(event, atStart: atStart)
    }

    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
        guard mask != 0 else { return nil }
        lock.lock()
        let id = claimMonitorID()
        localMonitors[id] = (mask, handler)
        localOrder.append(id)
        lock.unlock()
        return removeMonitorOnCancel(id: id, storage: \.localMonitors, order: \.localOrder)
    }

    public func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? {
        guard mask != 0 else { return nil }
        lock.lock()
        let id = claimMonitorID()
        globalMonitors[id] = (mask, handler)
        globalOrder.append(id)
        lock.unlock()
        return removeMonitorOnCancel(id: id, storage: \.globalMonitors, order: \.globalOrder)
    }

    private func claimMonitorID() -> UInt64 {
        let id = nextMonitorID
        nextMonitorID &+= 1
        if nextMonitorID == 0 { nextMonitorID = 1 }
        return id
    }

    private func removeMonitorOnCancel<Handler>(id: UInt64, storage: ReferenceWritableKeyPath<DesktopInput, [UInt64: (mask: UInt64, handler: Handler)]>, order: ReferenceWritableKeyPath<DesktopInput, [UInt64]>) -> PlatformObservation {
        PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let removed = self[keyPath: storage].removeValue(forKey: id)
            self[keyPath: order].removeAll { $0 == id }
            self.lock.unlock()
            withExtendedLifetime(removed) {}
        }
    }

    public var hardwareClickOrKeyIdleTime: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return lastHardwareClickOrKey.map { max(0, PlatformClock.now - $0) } ?? .infinity
    }

    public func dispatchLocal(_ event: DesktopInputEvent, isHardware: Bool = false) -> DesktopInputEvent? {
        lock.lock()
        if isHardware, [.mouseUp, .rightMouseUp, .otherMouseUp, .keyDown].contains(event.kind) {
            lastHardwareClickOrKey = max(lastHardwareClickOrKey ?? 0, min(event.timestamp, PlatformClock.now))
        }
        let monitors = localOrder.compactMap { localMonitors[$0] }
        lock.unlock()
        var current: DesktopInputEvent? = event
        for monitor in monitors {
            guard let event = current, event.typeMask & monitor.mask != 0 else { continue }
            guard let replacement = monitor.handler(event) else { return nil }
            current = replacement as? DesktopInputEvent
            if current == nil { return nil }
        }
        return current
    }

    public func dispatchGlobal(_ event: DesktopInputEvent) {
        lock.lock()
        let monitors = globalOrder.compactMap { globalMonitors[$0] }
        lock.unlock()
        for monitor in monitors where event.typeMask & monitor.mask != 0 {
            monitor.handler(event)
        }
    }

    public var localMonitorCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return localMonitors.count
    }

    public var globalMonitorCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return globalMonitors.count
    }
}
