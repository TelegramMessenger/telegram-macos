import Foundation
import PlatformServices

public struct WindowsKeyModifiers: OptionSet, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let shift = WindowsKeyModifiers(rawValue: 1 << 0)
    public static let control = WindowsKeyModifiers(rawValue: 1 << 1)
    public static let alt = WindowsKeyModifiers(rawValue: 1 << 2)
    public static let windows = WindowsKeyModifiers(rawValue: 1 << 3)
    public static let extended = WindowsKeyModifiers(rawValue: 1 << 4)

    public var platformFlags: PlatformModifierFlags {
        var flags: PlatformModifierFlags = []
        if contains(.shift) { flags.insert(.shift) }
        if contains(.control) { flags.insert(.control) }
        if contains(.alt) { flags.insert(.option) }
        if contains(.windows) { flags.insert(.command) }
        return flags
    }
}

public final class WindowsInputEvent: PlatformInputEvent {
    public let typeMask: UInt64
    public let keyCode: UInt32
    public let windowsModifiers: WindowsKeyModifiers
    public let location: CGPoint
    public let buttonCount: Int

    public init(typeMask: UInt64, keyCode: UInt32 = 0, modifiers: WindowsKeyModifiers = [], location: CGPoint, buttonCount: Int = 0) {
        self.typeMask = typeMask
        self.keyCode = keyCode
        self.windowsModifiers = modifiers
        self.location = CGPoint(x: location.x.isFinite ? location.x : 0, y: location.y.isFinite ? location.y : 0)
        self.buttonCount = max(0, buttonCount)
    }

    public var modifiers: PlatformModifierFlags {
        windowsModifiers.platformFlags
    }

    public var locationInWindow: CGPoint {
        location
    }

    public func copy(typeMask: UInt64? = nil, keyCode: UInt32? = nil, modifiers: WindowsKeyModifiers? = nil, location: CGPoint? = nil, buttonCount: Int? = nil) -> WindowsInputEvent {
        WindowsInputEvent(
            typeMask: typeMask ?? self.typeMask,
            keyCode: keyCode ?? self.keyCode,
            modifiers: modifiers ?? windowsModifiers,
            location: location ?? self.location,
            buttonCount: buttonCount ?? self.buttonCount
        )
    }
}

public protocol WindowsInputHost: AnyObject {
    var currentEvent: WindowsInputEvent? { get }
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    func postEvent(_ event: WindowsInputEvent, atStart: Bool)
}

public final class WindowsInput: PlatformInput {
    private typealias LocalHandler = (PlatformInputEvent) -> PlatformInputEvent?
    private typealias GlobalHandler = (PlatformInputEvent) -> Void

    private let host: WindowsInputHost
    private let lock = NSLock()
    private var localMonitors: [UInt64: (mask: UInt64, handler: LocalHandler)] = [:]
    private var localOrder: [UInt64] = []
    private var globalMonitors: [UInt64: (mask: UInt64, handler: GlobalHandler)] = [:]
    private var globalOrder: [UInt64] = []
    private var nextMonitorID: UInt64 = 1

    public init(host: WindowsInputHost) {
        self.host = host
    }

    public var currentEvent: PlatformInputEvent? {
        host.currentEvent
    }

    public var mouseLocation: CGPoint {
        let location = host.mouseLocation
        return CGPoint(x: location.x.isFinite ? location.x : 0, y: location.y.isFinite ? location.y : 0)
    }

    public var pressedMouseButtons: Int {
        max(0, host.pressedMouseButtons)
    }

    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
        guard let event = event as? WindowsInputEvent else { return }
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

    private func removeMonitorOnCancel<Handler>(id: UInt64, storage: ReferenceWritableKeyPath<WindowsInput, [UInt64: (mask: UInt64, handler: Handler)]>, order: ReferenceWritableKeyPath<WindowsInput, [UInt64]>) -> PlatformObservation {
        PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            self[keyPath: storage][id] = nil
            self[keyPath: order].removeAll { $0 == id }
            self.lock.unlock()
        }
    }

    public func dispatchLocal(_ event: WindowsInputEvent) -> WindowsInputEvent? {
        lock.lock()
        let monitors = localOrder.compactMap { localMonitors[$0] }
        lock.unlock()
        var current: WindowsInputEvent? = event
        for monitor in monitors {
            guard let event = current, event.typeMask & monitor.mask != 0 else { continue }
            guard let replacement = monitor.handler(event) else { return nil }
            current = replacement as? WindowsInputEvent
            if current == nil { return nil }
        }
        return current
    }

    public func dispatchGlobal(_ event: WindowsInputEvent) {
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
