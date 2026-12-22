import Foundation
import PlatformServices

public struct WindowsColorChannels: Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(abgr: UInt32) {
        let a = (abgr >> 24) & 0xff
        guard a > 0 else { return nil }
        let b = (abgr >> 16) & 0xff
        let g = (abgr >> 8) & 0xff
        let r = abgr & 0xff
        self.init(
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            alpha: Double(a) / 255.0
        )
    }

    public init?(argb: UInt32) {
        let a = (argb >> 24) & 0xff
        guard a > 0 else { return nil }
        let r = (argb >> 16) & 0xff
        let g = (argb >> 8) & 0xff
        let b = argb & 0xff
        self.init(
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            alpha: Double(a) / 255.0
        )
    }

    public var platformRGBA: PlatformDeviceRGBA {
        (red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

public struct WindowsSystemSettingsSnapshot: Equatable {
    public var appsUseLightTheme: UInt32?
    public var accentColorABGR: UInt32?
    public var colorizationColorARGB: UInt32?
    public var clientAreaAnimation: Bool?
    public var enableTransparency: UInt32?

    public init(
        appsUseLightTheme: UInt32? = nil,
        accentColorABGR: UInt32? = nil,
        colorizationColorARGB: UInt32? = nil,
        clientAreaAnimation: Bool? = nil,
        enableTransparency: UInt32? = nil
    ) {
        self.appsUseLightTheme = appsUseLightTheme
        self.accentColorABGR = accentColorABGR
        self.colorizationColorARGB = colorizationColorARGB
        self.clientAreaAnimation = clientAreaAnimation
        self.enableTransparency = enableTransparency
    }
}

public struct WindowsAppearanceState: Equatable {
    public let effectiveAppearance: PlatformAppearance
    public let accentColor: WindowsColorChannels?
    public let reduceMotion: Bool
    public let reduceTransparency: Bool

    public init(_ snapshot: WindowsSystemSettingsSnapshot) {
        if snapshot.appsUseLightTheme == 0 {
            effectiveAppearance = .dark
        } else {
            effectiveAppearance = .light
        }
        accentColor = snapshot.accentColorABGR.flatMap(WindowsColorChannels.init(abgr:))
            ?? snapshot.colorizationColorARGB.flatMap(WindowsColorChannels.init(argb:))
        reduceMotion = snapshot.clientAreaAnimation == false
        reduceTransparency = snapshot.enableTransparency == 0
    }

    func appearanceDiffers(from other: WindowsAppearanceState) -> Bool {
        effectiveAppearance != other.effectiveAppearance || accentColor != other.accentColor
    }

    func displayOptionsDiffer(from other: WindowsAppearanceState) -> Bool {
        reduceMotion != other.reduceMotion || reduceTransparency != other.reduceTransparency
    }
}

public protocol WindowsSettingsSource: AnyObject {
    func currentSettings() -> WindowsSystemSettingsSnapshot
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsAppearanceCenter {
    private enum Channel {
        case appearance
        case displayOptions
    }

    private struct Observer {
        let channel: Channel
        let handler: () -> Void
    }

    private let source: WindowsSettingsSource
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var state: WindowsAppearanceState
    private var observers: [UInt64: Observer] = [:]
    private var lastID: UInt64 = 0
    private var observation: PlatformObservation?

    public init(
        source: WindowsSettingsSource,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.source = source
        self.deliver = deliver
        self.state = WindowsAppearanceState(WindowsSystemSettingsSnapshot())
        self.observation = source.observeChanges { [weak self] in
            self?.refresh()
        }
        self.refresh()
    }

    deinit {
        observation?.cancel()
    }

    public var effectiveAppearance: PlatformAppearance {
        lock.withLock { state.effectiveAppearance }
    }

    public var accentChannels: WindowsColorChannels? {
        lock.withLock { state.accentColor }
    }

    public var accentColor: PlatformDeviceRGBA? {
        lock.withLock { state.accentColor?.platformRGBA }
    }

    public var reduceMotion: Bool {
        lock.withLock { state.reduceMotion }
    }

    public var reduceTransparency: Bool {
        lock.withLock { state.reduceTransparency }
    }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        register(channel: .appearance, handler: handler)
    }

    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        register(channel: .displayOptions, handler: handler)
    }

    public func refresh() {
        let next = WindowsAppearanceState(source.currentSettings())
        let ids: [UInt64] = lock.withLock {
            let previous = state
            guard next != previous else { return [] }
            state = next
            let notifyAppearance = next.appearanceDiffers(from: previous)
            let notifyDisplay = next.displayOptionsDiffer(from: previous)
            return observers.compactMap { id, observer in
                switch observer.channel {
                case .appearance where notifyAppearance:
                    return id
                case .displayOptions where notifyDisplay:
                    return id
                default:
                    return nil
                }
            }.sorted()
        }
        guard !ids.isEmpty else { return }
        deliver { [weak self] in
            ids.forEach { self?.notify($0) }
        }
    }

    private func register(channel: Channel, handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            lastID += 1
            observers[lastID] = Observer(channel: channel, handler: handler)
            return lastID
        }
        return PlatformBlockObservation { [weak self] in
            self?.remove(id)
        }
    }

    private func remove(_ id: UInt64) {
        _ = lock.withLock { observers.removeValue(forKey: id) }
    }

    private func notify(_ id: UInt64) {
        lock.withLock { observers[id]?.handler }?()
    }
}
