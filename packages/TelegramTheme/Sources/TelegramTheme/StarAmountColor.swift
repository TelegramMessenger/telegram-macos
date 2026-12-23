import Foundation
import Colors

public func getStarAmountColorMapping(value: Int64) -> PlatformColor {
    if value >= 10000 {
        return PlatformColor(rgb: 0x7C8695)
    }
    if value >= 2000 {
        return PlatformColor(rgb: 0xE6514E)
    }
    if value >= 500 {
        return PlatformColor(rgb: 0xEE7E20)
    }
    if value >= 250 {
        return PlatformColor(rgb: 0xE4A20A)
    }
    if value >= 100 {
        return PlatformColor(rgb: 0x5AB03D)
    }
    if value >= 50 {
        return PlatformColor(rgb: 0x3E9CDF)
    }
    return PlatformColor(rgb: 0x985FDC)
}

public enum GiftRibbonPalette {
    public static var chatRed: [PlatformColor] { [color(0xd9433a), color(0xff645b)] }

    public static func collectible(outer: PlatformColor) -> [PlatformColor] {
        return [
            outer.withMultiplied(hue: 0.97, saturation: 1.45, brightness: 0.89),
            outer.withMultiplied(hue: 1.01, saturation: 1.22, brightness: 1.04)
        ]
    }

    private static func color(_ rgb: UInt32) -> PlatformColor {
        return presentation.contentFilter.apply(PlatformColor(red: CGFloat((rgb >> 16) & 0xff) / 255,
                       green: CGFloat((rgb >> 8) & 0xff) / 255,
                       blue: CGFloat(rgb & 0xff) / 255, alpha: 1))
    }

    public static func chatOverlay(isDark: Bool) -> [PlatformColor] {
        return [(isDark ? PlatformColor.white : PlatformColor.black).withAlphaComponent(0.12)]
    }
}
