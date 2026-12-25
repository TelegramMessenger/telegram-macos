import Foundation

public protocol PlatformAccentSource: AnyObject {
    var platformAccentColor: PlatformDeviceRGBA? { get }
}

enum PlatformSystemColorValues {
    static func color(_ color: PlatformSystemColor, appearance: PlatformAppearance, accent: PlatformDeviceRGBA?) -> PlatformColor {
        let dark = appearance == .dark
        if color == .selection, let accent { return selection(accent, dark: dark) }
        let value = values(color)
        return rgb(dark ? value.dark : value.light)
    }

    private static func values(_ color: PlatformSystemColor) -> (light: [Int], dark: [Int]) {
        switch color {
        case .red: return ([255, 56, 60], [255, 66, 69])
        case .orange: return ([255, 141, 40], [255, 146, 48])
        case .yellow: return ([255, 204, 0], [255, 214, 0])
        case .green: return ([52, 199, 89], [48, 209, 88])
        case .teal: return ([0, 195, 208], [0, 210, 224])
        case .blue: return ([0, 136, 255], [0, 145, 255])
        case .gray: return ([142, 142, 147], [152, 152, 157])
        case .label: return ([0, 0, 0, 216], [255, 255, 255, 216])
        case .secondaryLabel, .placeholder: return ([0, 0, 0, 127], [255, 255, 255, 140])
        case .link: return ([0, 104, 218], [65, 156, 255])
        case .textBackground: return ([255, 255, 255], [30, 30, 30])
        case .selection: return ([179, 215, 255], [63, 99, 139])
        case .inactiveSelection: return ([220, 220, 220], [70, 70, 70])
        }
    }

    private static func rgb(_ value: [Int]) -> PlatformColor {
        let alpha = value.count > 3 ? value[3] : 255
        return PlatformColor(red: CGFloat(value[0]) / 255, green: CGFloat(value[1]) / 255, blue: CGFloat(value[2]) / 255, alpha: CGFloat(alpha) / 255)
    }

    private static func selection(_ accent: PlatformDeviceRGBA, dark: Bool) -> PlatformColor {
        let share: CGFloat = 76 / 255
        let base: CGFloat = dark ? 90 / 255 : 1
        func mix(_ channel: CGFloat) -> CGFloat { min(max(channel, 0), 1) * share + base * (1 - share) }
        return PlatformColor(red: mix(accent.red), green: mix(accent.green), blue: mix(accent.blue))
    }
}
