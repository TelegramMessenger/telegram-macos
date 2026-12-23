import Foundation

public enum PlatformGlassAppearance {
    case automatic, forceLight, forceDark
}

public struct PlatformGlassStyle: Equatable {
    public let cornerRadius: CGFloat
    public let hasShadow: Bool
    public let hasBorder: Bool
    public let tintAlpha: CGFloat
    public let forceAppearance: PlatformGlassAppearance?
    public let customTint: PlatformColor?
    public let forceBlur: Bool
    public let background: PlatformColor
    public let dark: Bool
    public let darkBorder: Bool

    public init(cornerRadius: CGFloat, hasShadow: Bool, hasBorder: Bool, tintAlpha: CGFloat,
                forceAppearance: PlatformGlassAppearance?, customTint: PlatformColor?, forceBlur: Bool,
                background: PlatformColor, dark: Bool, darkBorder: Bool) {
        (self.cornerRadius, self.hasShadow, self.hasBorder) = (cornerRadius, hasShadow, hasBorder)
        (self.tintAlpha, self.forceAppearance, self.customTint) = (tintAlpha, forceAppearance, customTint)
        (self.forceBlur, self.background, self.dark, self.darkBorder) = (forceBlur, background, dark, darkBorder)
    }
}

public protocol PlatformGlassSurface: PlatformRoundedSurface {
    var cornerRadius: CGFloat { get set }
    func stopAnimations()
}

public protocol PlatformGlassGroup: AnyObject {
    var mergesGhosts: Bool { get }
}

public protocol PlatformGlassLens: AnyObject {
    var layer: AnyObject { get }
    func update(frame: CGRect, amount: CGFloat, scale: CGFloat)
}

public protocol PlatformGlassFactory: AnyObject {
    var available: Bool { get }
    var enabled: Bool { get set }
    var blurEnabled: Bool { get set }
    func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface?
    func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup?
    func makeLens(map: AnyObject, mask: AnyObject, blur: CGFloat) -> PlatformGlassLens?
    func beginRecording()
    func endRecording()
}

public extension PlatformGlassFactory {
    func makeLens(map: AnyObject, mask: AnyObject, blur: CGFloat) -> PlatformGlassLens? { nil }
}

public let systemLiquidGlassDidChange = Notification.Name("TGUIKitLiquidGlassDidChange")

public protocol PlatformSurfacePalette: AnyObject {
    var background: PlatformColor { get }
    var appearance: PlatformAppearance { get }
    var isDark: Bool { get }
    var lightBackground: PlatformColor { get }
    var darkBackground: PlatformColor { get }
    var usesPlainMaterial: Bool { get }
}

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
