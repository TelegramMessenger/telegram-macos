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
    private enum Channel { case appearance, displayOptions }

    private let source: WindowsSettingsSource
    private let deliver: (@escaping () -> Void) -> Void
    private let observers = DesktopObservers<WindowsAppearanceState, Channel>(WindowsAppearanceState(WindowsSystemSettingsSnapshot()))
    private var observation: PlatformObservation?

    public init(
        source: WindowsSettingsSource,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.source = source
        self.deliver = deliver
        self.observation = source.observeChanges { [weak self] in
            self?.refresh()
        }
        self.refresh()
    }

    deinit {
        observation?.cancel()
    }

    public var effectiveAppearance: PlatformAppearance { observers.read { $0.effectiveAppearance } }
    public var accentColor: PlatformDeviceRGBA? { observers.read { $0.accentColor?.platformRGBA } }
    public var reduceMotion: Bool { observers.read { $0.reduceMotion } }
    public var reduceTransparency: Bool { observers.read { $0.reduceTransparency } }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { observers.observe(.appearance, handler) }
    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { observers.observe(.displayOptions, handler) }

    public func refresh() {
        let next = WindowsAppearanceState(source.currentSettings())
        let ids = observers.change { state -> [Channel] in
            let previous = state
            state = next
            return (next.appearanceDiffers(from: previous) ? [.appearance] : []) + (next.displayOptionsDiffer(from: previous) ? [.displayOptions] : [])
        }.sorted()
        guard !ids.isEmpty else { return }
        deliver { [weak observers] in observers?.notify(ids) }
    }
}
