import Foundation

public enum PlatformColorSpace: Hashable {
    case named(String)
    case profile(Data)

    public static let sRGB = PlatformColorSpace.named("kCGColorSpaceSRGB")
    public static let deviceRGB = PlatformColorSpace.named("kCGColorSpaceDeviceRGB")
    public static let displayP3 = PlatformColorSpace.named("kCGColorSpaceDisplayP3")
}

public struct PlatformColor: Hashable {
    public let space: PlatformColorSpace
    public let components: [CGFloat]

    public init(space: PlatformColorSpace, components: [CGFloat]) {
        (self.space, self.components) = (space, components)
    }

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.init(space: .sRGB, components: [red, green, blue, alpha])
    }

    public var alpha: CGFloat { components.last ?? 0 }
}
