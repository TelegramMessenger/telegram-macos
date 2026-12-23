import Foundation

public struct DesktopDisplayColor: Equatable {
    public let headroom: CGFloat
    public let space: PlatformColorSpace?

    private init(headroom: CGFloat, space: PlatformColorSpace?) {
        (self.headroom, self.space) = (headroom, space)
    }

    public static let unknown = DesktopDisplayColor(headroom: 1, space: nil)

    public static func standard(profile: Data?) -> DesktopDisplayColor {
        DesktopDisplayColor(headroom: 1, space: profile.flatMap { isDisplayProfile($0) ? .profile(Data($0)) : nil })
    }

    public static func composited(peakLuminance: Double, whiteLuminance: Double) -> DesktopDisplayColor {
        let isKnown = peakLuminance.isFinite && whiteLuminance.isFinite && whiteLuminance > 0
        return DesktopDisplayColor(headroom: isKnown ? CGFloat(max(1, min(peakLuminance, 10_000) / whiteLuminance)) : 1, space: .sRGB)
    }

    private static func isDisplayProfile(_ data: Data) -> Bool {
        let header = [UInt8](data.prefix(128))
        guard header.count == 128 else { return false }
        let size = header[0..<4].reduce(0) { $0 << 8 | Int($1) }
        return size >= 128 && size <= data.count && header[16..<20].elementsEqual("RGB ".utf8) && header[36..<40].elementsEqual("acsp".utf8)
    }
}
