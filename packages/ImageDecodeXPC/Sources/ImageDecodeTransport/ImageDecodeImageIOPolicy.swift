import Foundation
import PlatformServices

public enum ImageDecodeImageIOPolicy {
    public static let allowedTypes = ImageFormatRestriction.allowedTypes
    private static let lock = NSLock()
    private static var restricted = false

    public static var formatsRestricted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return restricted
    }

    public static func restrictFormats() {
        lock.lock()
        restricted = true
        lock.unlock()
    }
}
