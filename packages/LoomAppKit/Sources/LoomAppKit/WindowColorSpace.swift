import AppKit

public enum WindowColorSpace {
    public static let defaultsKey = "TGWindowsUseSRGB"

    public static let usesSRGB: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: defaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: defaultsKey)
    }()

    public static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static let deviceRGB: CGColorSpace = CGColorSpaceCreateDeviceRGB()

    static func apply(to window: NSWindow) {
        if usesSRGB {
            window.colorSpace = .sRGB
        }
    }

    public static func retagged(_ image: CGImage) -> CGImage {
        guard usesSRGB, let colorSpace = image.colorSpace, CFEqual(colorSpace, deviceRGB) else {
            return image
        }
        return image.copy(colorSpace: sRGB) ?? image
    }
}
