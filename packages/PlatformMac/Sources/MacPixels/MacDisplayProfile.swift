import ContentDigest
import CoreGraphics
import Foundation
import PlatformServices

public struct MacDisplayProfile {
    public let native: CGColorSpace
    public let colorSpace: PlatformColorSpace
    public let fingerprint: Data

    #if DEBUG
    public static var testColorSpace: (() -> CGColorSpace)? { didSet { lock.withLock { cached = nil } } }
    #endif
    private static let lock = NSLock()
    private static var cached: MacDisplayProfile?

    public static func current(matching space: CGColorSpace? = nil, fingerprint: Data? = nil, useCached: Bool = false) -> MacDisplayProfile? {
        lock.lock()
        defer { lock.unlock() }
        if let cached, useCached || cached.native == space || cached.fingerprint == fingerprint { return cached }
        #if DEBUG
        let native = testColorSpace?() ?? CGDisplayCopyColorSpace(CGMainDisplayID())
        #else
        let native = CGDisplayCopyColorSpace(CGMainDisplayID())
        #endif
        if let cached, cached.native == native { return cached }
        guard let profile = MacColorSpaces.profile(of: native) else { return nil }
        cached = MacDisplayProfile(native: native, colorSpace: .profile(profile), fingerprint: Data(SHA256Digest.hash(profile)))
        return cached
    }
}
