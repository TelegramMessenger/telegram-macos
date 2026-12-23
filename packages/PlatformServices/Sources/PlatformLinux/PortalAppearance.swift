import Foundation
import PlatformServices

public struct PortalRGB: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct PortalAppearanceSnapshot: Equatable, Sendable {
    public var colorScheme: Int?
    public var accentColor: PortalRGB?
    public var enableAnimations: Bool?

    public init(colorScheme: Int? = nil, accentColor: PortalRGB? = nil, enableAnimations: Bool? = nil) {
        self.colorScheme = colorScheme
        self.accentColor = accentColor
        self.enableAnimations = enableAnimations
    }
}

public enum PortalAppearanceSignal: Equatable, Sendable {
    case changed
    case invalidated
}

public protocol PortalAppearanceBus: AnyObject {
    func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void)
    func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation
}

public final class PortalAppearance: PlatformAppearanceSource {
    private struct Observer {
        let handler: () -> Void
    }

    private let bus: PortalAppearanceBus
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var observation: PlatformObservation?
    private var generation = 0
    private var appearance: PlatformAppearance = .light
    private var accentColor: PortalRGB?
    private var animationsEnabled = true
    private var appearanceObservers: [UInt64: Observer] = [:]
    private var displayObserver: [UInt64: Observer] = [:]
    private var lastObserverID: UInt64 = 0

    public init(bus: PortalAppearanceBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.deliver = deliver
        observation = bus.observe { [weak self] _ in self?.refresh() }
        refresh()
    }

    deinit {
        observation?.cancel()
    }

    public var effectiveAppearance: PlatformAppearance {
        lock.lock()
        defer { lock.unlock() }
        return appearance
    }

    public var accentColorValue: PortalRGB? {
        lock.lock()
        defer { lock.unlock() }
        return accentColor
    }

    public var platformAccentColor: PlatformDeviceRGBA? {
        guard let color = accentColorValue else { return nil }
        return (red: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: 1)
    }

    public var reduceMotion: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !animationsEnabled
    }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        addObserver(handler, to: \.appearanceObservers)
    }

    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        addObserver(handler, to: \.displayObserver)
    }

    private func addObserver(_ handler: @escaping () -> Void, to keyPath: ReferenceWritableKeyPath<PortalAppearance, [UInt64: Observer]>) -> PlatformObservation {
        let id = lock.withLock {
            lastObserverID += 1
            self[keyPath: keyPath][lastObserverID] = Observer(handler: handler)
            return lastObserverID
        }
        return PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            let removed = self.lock.withLock { self[keyPath: keyPath].removeValue(forKey: id) }
            withExtendedLifetime(removed) {}
        }
    }

    private func refresh() {
        lock.lock()
        generation += 1
        let current = generation
        lock.unlock()
        bus.read { [weak self] snapshot in
            self?.apply(snapshot, generation: current)
        }
    }

    private func apply(_ snapshot: PortalAppearanceSnapshot?, generation current: Int) {
        var appearanceIDs: [UInt64] = []
        var displayIDs: [UInt64] = []

        lock.lock()
        guard generation == current else {
            lock.unlock()
            return
        }
        let previousAppearance = appearance
        let previousAccent = accentColor
        let previousAnimations = animationsEnabled

        if let snapshot = snapshot {
            switch snapshot.colorScheme {
            case 1?: appearance = .dark
            case nil, 0?, 2?: appearance = .light
            default: break
            }
            if let accent = snapshot.accentColor {
                let components = [accent.red, accent.green, accent.blue]
                if components.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) {
                    accentColor = accent
                }
            } else {
                accentColor = nil
            }
            if let enabled = snapshot.enableAnimations {
                animationsEnabled = enabled
            } else {
                animationsEnabled = true
            }
        } else {
            appearance = .light
            accentColor = nil
            animationsEnabled = true
        }

        if appearance != previousAppearance || accentColor != previousAccent {
            appearanceIDs = appearanceObservers.keys.sorted()
        }
        if animationsEnabled != previousAnimations {
            displayIDs = displayObserver.keys.sorted()
        }
        lock.unlock()

        if appearanceIDs.isEmpty && displayIDs.isEmpty {
            return
        }
        deliver { [weak self] in
            guard let self = self else { return }
            for id in appearanceIDs {
                let handler = self.handler(for: id, keyPath: \.appearanceObservers)
                handler?()
            }
            for id in displayIDs {
                let handler = self.handler(for: id, keyPath: \.displayObserver)
                handler?()
            }
        }
    }

    private func handler(for id: UInt64, keyPath: KeyPath<PortalAppearance, [UInt64: Observer]>) -> (() -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return self[keyPath: keyPath][id]?.handler
    }
}
