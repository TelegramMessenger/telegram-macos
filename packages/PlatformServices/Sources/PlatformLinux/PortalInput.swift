import Foundation
import PlatformServices

public struct LinuxKeyModifiers: OptionSet, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let shift = LinuxKeyModifiers(rawValue: 1 << 0)
    public static let control = LinuxKeyModifiers(rawValue: 1 << 1)
    public static let alt = LinuxKeyModifiers(rawValue: 1 << 2)
    public static let `super` = LinuxKeyModifiers(rawValue: 1 << 3)
    public static let mod5 = LinuxKeyModifiers(rawValue: 1 << 4)

    public var platformFlags: PlatformModifierFlags {
        var flags: PlatformModifierFlags = []
        if contains(.shift) { flags.insert(.shift) }
        if contains(.control) { flags.insert(.control) }
        if contains(.alt) { flags.insert(.option) }
        if contains(.super) { flags.insert(.command) }
        return flags
    }
}

public final class LinuxInputEvent: PlatformInputEvent {
    public let typeMask: UInt64
    public let keyCode: UInt32
    public let xkbModifiers: LinuxKeyModifiers
    public let location: CGPoint
    public let buttonCount: Int

    public init(typeMask: UInt64, keyCode: UInt32 = 0, modifiers: LinuxKeyModifiers = [], location: CGPoint, buttonCount: Int = 0) {
        self.typeMask = typeMask
        self.keyCode = keyCode
        self.xkbModifiers = modifiers
        self.location = CGPoint(x: location.x.isFinite ? location.x : 0, y: location.y.isFinite ? location.y : 0)
        self.buttonCount = max(0, buttonCount)
    }

    public var modifiers: PlatformModifierFlags {
        xkbModifiers.platformFlags
    }

    public var locationInWindow: CGPoint {
        location
    }

    public func copy(typeMask: UInt64? = nil, keyCode: UInt32? = nil, modifiers: LinuxKeyModifiers? = nil, location: CGPoint? = nil, buttonCount: Int? = nil) -> LinuxInputEvent {
        LinuxInputEvent(
            typeMask: typeMask ?? self.typeMask,
            keyCode: keyCode ?? self.keyCode,
            modifiers: modifiers ?? xkbModifiers,
            location: location ?? self.location,
            buttonCount: buttonCount ?? self.buttonCount
        )
    }
}

public protocol LinuxInputHost: AnyObject {
    var currentEvent: LinuxInputEvent? { get }
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    func postEvent(_ event: LinuxInputEvent, atStart: Bool)
}

public final class LinuxInput: PlatformInput {
    private typealias LocalHandler = (PlatformInputEvent) -> PlatformInputEvent?
    private typealias GlobalHandler = (PlatformInputEvent) -> Void

    private let host: LinuxInputHost
    private let lock = NSLock()
    private var localMonitors: [UInt64: (mask: UInt64, handler: LocalHandler)] = [:]
    private var localOrder: [UInt64] = []
    private var globalMonitors: [UInt64: (mask: UInt64, handler: GlobalHandler)] = [:]
    private var globalOrder: [UInt64] = []
    private var nextMonitorID: UInt64 = 1

    public init(host: LinuxInputHost) {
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
        guard let event = event as? LinuxInputEvent else { return }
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

    private func removeMonitorOnCancel<Handler>(id: UInt64, storage: ReferenceWritableKeyPath<LinuxInput, [UInt64: (mask: UInt64, handler: Handler)]>, order: ReferenceWritableKeyPath<LinuxInput, [UInt64]>) -> PlatformObservation {
        PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            self[keyPath: storage][id] = nil
            self[keyPath: order].removeAll { $0 == id }
            self.lock.unlock()
        }
    }

    public func dispatchLocal(_ event: LinuxInputEvent) -> LinuxInputEvent? {
        lock.lock()
        let monitors = localOrder.compactMap { localMonitors[$0] }
        lock.unlock()
        var current: LinuxInputEvent? = event
        for monitor in monitors {
            guard let event = current, event.typeMask & monitor.mask != 0 else { continue }
            guard let replacement = monitor.handler(event) else { return nil }
            current = replacement as? LinuxInputEvent
            if current == nil { return nil }
        }
        return current
    }

    public func dispatchGlobal(_ event: LinuxInputEvent) {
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
