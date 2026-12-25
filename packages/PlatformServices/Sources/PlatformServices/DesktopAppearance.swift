import Foundation

public struct DesktopAppearanceState<Accent: Equatable>: Equatable {
    public var effectiveAppearance: PlatformAppearance
    public var accent: Accent?
    public var reduceMotion: Bool
    public var reduceTransparency: Bool

    public init(effectiveAppearance: PlatformAppearance = .light, accent: Accent? = nil, reduceMotion: Bool = false, reduceTransparency: Bool = false) {
        self.effectiveAppearance = effectiveAppearance
        self.accent = accent
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
    }
}

open class DesktopAppearance<Accent: Equatable>: PlatformAppearanceSource {
    private enum Channel { case appearance, displayOptions }

    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var state: DesktopAppearanceState<Accent>
    private var observers: [UInt64: (channel: Channel, handler: () -> Void)] = [:]
    private var lastObserverID: UInt64 = 0

    public init(initialState: DesktopAppearanceState<Accent> = DesktopAppearanceState(), deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.state = initialState
        self.deliver = deliver
    }

    public var effectiveAppearance: PlatformAppearance { lock.withLock { state.effectiveAppearance } }
    public var accent: Accent? { lock.withLock { state.accent } }
    public var reduceMotion: Bool { lock.withLock { state.reduceMotion } }
    public var reduceTransparency: Bool { lock.withLock { state.reduceTransparency } }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { register(channel: .appearance, handler: handler) }
    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { register(channel: .displayOptions, handler: handler) }
    public func apply(_ next: DesktopAppearanceState<Accent>) { commit(next)?() }

    public func commit(_ next: DesktopAppearanceState<Accent>) -> (() -> Void)? {
        let ids: [UInt64] = lock.withLock {
            let previous = state
            guard next != previous else { return [] }
            state = next
            let notifyAppearance = next.effectiveAppearance != previous.effectiveAppearance || next.accent != previous.accent
            let notifyDisplay = next.reduceMotion != previous.reduceMotion || next.reduceTransparency != previous.reduceTransparency
            return observers.compactMap { id, observer in
                (observer.channel == .appearance && notifyAppearance) || (observer.channel == .displayOptions && notifyDisplay) ? id : nil
            }.sorted()
        }
        guard !ids.isEmpty else { return nil }
        return { [weak self] in
            self?.deliver { [weak self] in
                for id in ids { self?.notify(id) }
            }
        }
    }

    private func register(channel: Channel, handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            lastObserverID &+= 1
            if lastObserverID == 0 { lastObserverID = 1 }
            observers[lastObserverID] = (channel, handler)
            return lastObserverID
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    private func remove(_ id: UInt64) {
        let removed = lock.withLock { observers.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }

    private func notify(_ id: UInt64) { lock.withLock { observers[id]?.handler }?() }
}
