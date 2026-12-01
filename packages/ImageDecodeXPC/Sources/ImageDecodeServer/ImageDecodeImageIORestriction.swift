import Foundation
import ImageIO
import ImageDecodeTransport

enum ImageDecodeImageIORestriction {
    private static let lock = NSLock()
    private static var applied = false

    static func apply(_ requested: Bool) -> Bool {
        guard requested else { return true }
        lock.lock()
        defer { lock.unlock() }
        if !applied, #available(macOS 14.2, *) {
            applied = CGImageSourceSetAllowableTypes(ImageDecodeImageIOPolicy.allowedTypes as CFArray) == noErr
        }
        return applied
    }
}
