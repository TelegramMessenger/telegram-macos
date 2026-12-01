import Foundation
import ImageIO

private var imageFormatsRestricted = false

public extension LockdownMode {
    static let allowedImageTypes: [String] = ["public.jpeg", "public.png", "com.compuserve.gif", "public.heic", "public.heif", "org.webmproject.webp", "public.tiff", "com.apple.icns"]

    @discardableResult
    static func restrictImageFormats() -> Bool {
        guard effectiveRule(for: .rareImageFormats) != .allow, !imageFormatsRestricted else {
            return imageFormatsRestricted
        }
        if #available(macOS 14.2, *) {
            imageFormatsRestricted = CGImageSourceSetAllowableTypes(allowedImageTypes as CFArray) == noErr
        }
        return imageFormatsRestricted
    }
}
