import Foundation
import PlatformServices

public enum TelegramIconsDisplay {
    static var redraw: (AnyObject, PlatformColorSpace) -> AnyObject? = { Platform.current.displayImage($0, in: $1) }
    private static let lock = NSLock()
    private static var colorSpace: PlatformColorSpace?

    public static func setColorSpace(_ value: PlatformColorSpace?) {
        lock.withLock { colorSpace = value }
    }

    static func prepare(_ image: AnyObject) -> AnyObject {
        guard let target = lock.withLock({ colorSpace }) else { return image }
        return redraw(image, target) ?? image
    }
}
