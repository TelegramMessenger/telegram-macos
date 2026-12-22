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
    public static let win = WindowsKeyModifiers(rawValue: 1 << 3)
    public static let extended = WindowsKeyModifiers(rawValue: 1 << 4)

    public var platformFlags: PlatformModifierFlags {
        var flags: PlatformModifierFlags = []
        if contains(.shift) { flags.insert(.shift) }
        if contains(.control) { flags.insert(.control) }
        if contains(.alt) { flags.insert(.option) }
        if contains(.win) { flags.insert(.command) }
        if contains(.extended) { flags.insert(.function) }
        return flags
    }
}

public final class WindowsInputEvent: PlatformInputEvent {
    public let mask: UInt64
    public let modifiers: PlatformModifierFlags
    public let locationInWindow: CGPoint

    public init(
        mask: UInt64 = 0,
        modifiers: PlatformModifierFlags = [],
        locationInWindow: CGPoint = .zero
    ) {
        self.mask = mask
        self.modifiers = modifiers
        self.locationInWindow = CGPoint(
            x: locationInWindow.x.isFinite ? locationInWindow.x : 0,
            y: locationInWindow.y.isFinite ? locationInWindow.y : 0
        )
    }

    public convenience init(
        mask: UInt64 = 0,
        windowsModifiers: WindowsKeyModifiers,
        locationInWindow: CGPoint = .zero
    ) {
        self.init(mask: mask, modifiers: windowsModifiers.platformFlags, locationInWindow: locationInWindow)
    }
}

public protocol WindowsInputHost: AnyObject {
    var currentEvent: PlatformInputEvent? { get }
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    func postEvent(_ event: PlatformInputEvent, atStart: Bool)
}

public final class WindowsInput: PlatformInput {
    private struct LocalMonitor {
        let mask: UInt64
        let handler: (PlatformInputEvent) -> PlatformInputEvent?
    }

    private struct GlobalMonitor {
        let mask: UInt64
        let handler: (PlatformInputEvent) -> Void
    }

    private let host: WindowsInputHost
    private let lock = NSLock()
    private var nextID: UInt64 = 1
    private var localMonitors: [UInt64: LocalMonitor] = [:]
    private var globalMonitors: [UInt64: GlobalMonitor] = [:]

    public init(host: WindowsInputHost) {
        self.host = host
    }

    public var currentEvent: PlatformInputEvent? {
        host.currentEvent
    }

    public var mouseLocation: CGPoint {
        let point = host.mouseLocation
        return CGPoint(x: point.x.isFinite ? point.x : 0, y: point.y.isFinite ? point.y : 0)
    }

    public var pressedMouseButtons: Int {
        max(0, host.pressedMouseButtons)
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

    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
        host.postEvent(event, atStart: atStart)
    }

    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
        guard mask != 0 else { return nil }
        let id: UInt64
        lock.lock()
        id = allocateIDLocked()
        localMonitors[id] = LocalMonitor(mask: mask, handler: handler)
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeLocal(id: id)
        }
    }

    public func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? {
        guard mask != 0 else { return nil }
        let id: UInt64
        lock.lock()
        id = allocateIDLocked()
        globalMonitors[id] = GlobalMonitor(mask: mask, handler: handler)
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeGlobal(id: id)
        }
    }

    public func dispatchLocal(_ event: PlatformInputEvent, mask: UInt64) -> PlatformInputEvent? {
        guard mask != 0 else { return event }
        let snapshot: [(UInt64, (PlatformInputEvent) -> PlatformInputEvent?)]
        lock.lock()
        snapshot = localMonitors.keys.sorted().compactMap { id in
            guard let entry = localMonitors[id], (entry.mask & mask) != 0 else { return nil }
            return (id, entry.handler)
        }
        lock.unlock()

        var current: PlatformInputEvent? = event
        for (_, handler) in snapshot {
            guard let active = current else { return nil }
            current = handler(active)
        }
        return current
    }

    public func dispatchGlobal(_ event: PlatformInputEvent, mask: UInt64) {
        guard mask != 0 else { return }
        let snapshot: [(PlatformInputEvent) -> Void]
        lock.lock()
        snapshot = globalMonitors.keys.sorted().compactMap { id in
            guard let entry = globalMonitors[id], (entry.mask & mask) != 0 else { return nil }
            return entry.handler
        }
        lock.unlock()
        for handler in snapshot {
            handler(event)
        }
    }

    private func allocateIDLocked() -> UInt64 {
        let id = nextID
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        return id
    }

    private func removeLocal(id: UInt64) {
        lock.lock()
        localMonitors.removeValue(forKey: id)
        lock.unlock()
    }

    private func removeGlobal(id: UInt64) {
        lock.lock()
        globalMonitors.removeValue(forKey: id)
        lock.unlock()
    }
}
