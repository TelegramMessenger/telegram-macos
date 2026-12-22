import Foundation

public struct PlatformGlassColor: Equatable {
    public let red, green, blue, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public enum PlatformGlassAppearance {
    case automatic, forceLight, forceDark
}

public struct PlatformGlassStyle: Equatable {
    public let cornerRadius: CGFloat
    public let hasShadow: Bool
    public let hasBorder: Bool
    public let tintAlpha: CGFloat
    public let forceAppearance: PlatformGlassAppearance?
    public let customTint: PlatformGlassColor?
    public let forceBlur: Bool
    public let background: PlatformGlassColor
    public let dark: Bool
    public let darkBorder: Bool

    public init(cornerRadius: CGFloat, hasShadow: Bool, hasBorder: Bool, tintAlpha: CGFloat,
                forceAppearance: PlatformGlassAppearance?, customTint: PlatformGlassColor?, forceBlur: Bool,
                background: PlatformGlassColor, dark: Bool, darkBorder: Bool) {
        self.cornerRadius = cornerRadius
        self.hasShadow = hasShadow
        self.hasBorder = hasBorder
        self.tintAlpha = tintAlpha
        self.forceAppearance = forceAppearance
        self.customTint = customTint
        self.forceBlur = forceBlur
        self.background = background
        self.dark = dark
        self.darkBorder = darkBorder
    }
}

public protocol PlatformGlassSurface: PlatformRoundedSurface {
    var cornerRadius: CGFloat { get set }
    func stopAnimations()
}

public protocol PlatformGlassGroup: AnyObject {
    var mergesGhosts: Bool { get }
}

public protocol PlatformGlassFactory: AnyObject {
    var available: Bool { get }
    var enabled: Bool { get set }
    var blurEnabled: Bool { get set }
    func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface?
    func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup?
    func beginRecording()
    func endRecording()
}

public let systemLiquidGlassDidChange = Notification.Name("TGUIKitLiquidGlassDidChange")

public protocol PlatformVisualSettings {}

public extension PlatformVisualSettings {
    static var liquidGlassAvailable: Bool { Platform.current.glass.available }
    static var liquidGlass: Bool {
        get { Platform.current.glass.enabled }
        set { Platform.current.glass.enabled = newValue }
    }
    static var blurEnabled: Bool {
        get { Platform.current.glass.blurEnabled }
        set { Platform.current.glass.blurEnabled = newValue }
    }
}

public protocol PlatformRoundedSurface: AnyObject {
    var cornerRadius: CGFloat { get }
}
