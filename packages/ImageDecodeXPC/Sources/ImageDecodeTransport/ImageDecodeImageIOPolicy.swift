import Foundation

public enum ImageDecodeImageIOPolicy {
    public static let allowedTypes = ["public.jpeg", "public.png", "com.compuserve.gif", "public.heic", "public.heif", "org.webmproject.webp", "public.tiff", "com.apple.icns"]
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
