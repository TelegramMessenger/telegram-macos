import CoreGraphics
import Foundation
@_exported import PlatformColorMac
import PlatformServices

public enum MacColorSpaces {
    private static let lock = NSLock()
    private static var recent: [(profile: Data, native: CGColorSpace)] = []

    static func keep(_ native: CGColorSpace, profile: Data) {
        lock.withLock {
            recent.removeAll { $0.profile == profile }
            recent.append((profile, native))
            if recent.count > 8 { recent.removeFirst() }
        }
    }

    public static func profile(of native: CGColorSpace) -> Data? {
        guard let profile = native.copyICCData() as Data? else { return nil }
        keep(native, profile: profile)
        return profile
    }

    public static func native(_ space: PlatformColorSpace) -> CGColorSpace? {
        guard case let .profile(profile) = space else { return space.cgColorSpace }
        if let known = lock.withLock({ recent.last { $0.profile == profile }?.native }) { return known }
        let native = space.cgColorSpace
        if let native { keep(native, profile: profile) }
        return native
    }

    public static func isRGB(_ space: PlatformColorSpace) -> Bool {
        native(space).map { $0.model == .rgb && $0.numberOfComponents == 3 } ?? false
    }
}
