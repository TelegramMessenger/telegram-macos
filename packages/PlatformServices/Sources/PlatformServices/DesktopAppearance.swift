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
    private let observers = PlatformObserverRegistry<(channel: Channel, handler: () -> Void)>()
    private var lock: NSLock { observers.lock }
    private var state: DesktopAppearanceState<Accent>

    public init(initialState: DesktopAppearanceState<Accent> = DesktopAppearanceState(), deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.state = initialState
        self.deliver = deliver
    }

    public var effectiveAppearance: PlatformAppearance { lock.withLock { state.effectiveAppearance } }
    public var accent: Accent? { lock.withLock { state.accent } }
    public var reduceMotion: Bool { lock.withLock { state.reduceMotion } }
    public var reduceTransparency: Bool { lock.withLock { state.reduceTransparency } }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { observers.register((.appearance, handler)) }
    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { observers.register((.displayOptions, handler)) }
    public func apply(_ next: DesktopAppearanceState<Accent>) { commit(next)?() }

    public func commit(_ next: DesktopAppearanceState<Accent>) -> (() -> Void)? {
        let ids: [UInt64] = lock.withLock {
            let previous = state
            guard next != previous else { return [] }
            state = next
            let notifyAppearance = next.effectiveAppearance != previous.effectiveAppearance || next.accent != previous.accent
            let notifyDisplay = next.reduceMotion != previous.reduceMotion || next.reduceTransparency != previous.reduceTransparency
            return observers.entries.compactMap { id, observer in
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

    private func notify(_ id: UInt64) { lock.withLock { observers.entries[id]?.handler }?() }
}
