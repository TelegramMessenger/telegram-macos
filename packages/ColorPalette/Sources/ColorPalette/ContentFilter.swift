import Foundation
import Colors
import PlatformServices
import TelegramRust

public struct ContentFilter: Hashable, Codable {
    public let saturation: Double
    public let tint: UInt32?

    public init(saturation: Double = 1, tint: UInt32? = nil) {
        self.saturation = max(0, min(1, saturation))
        self.tint = tint
    }

    private enum CodingKeys: String, CodingKey { case saturation, tint }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        let tint = try container.decodeIfPresent(Int64.self, forKey: .tint).map { UInt32(truncatingIfNeeded: $0) }
        self.init(saturation: saturation, tint: tint)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(saturation, forKey: .saturation)
        if let tint {
            try container.encode(Int64(tint), forKey: .tint)
        }
    }

    public static let none = ContentFilter()
    public static let monochrome = ContentFilter(saturation: 0)
    private static let currentLock = NSLock()
    private static var currentValue = ContentFilter.none
    public static var current: ContentFilter {
        get { currentLock.lock(); defer { currentLock.unlock() }; return currentValue }
        set { currentLock.lock(); currentValue = newValue; currentLock.unlock() }
    }
    public var isIdentity: Bool { saturation >= 1 && tint == nil }

    public func marking(_ frames: String) -> String { isIdentity ? frames : "\(frames)~\(saturation)~" + (tint.map(String.init) ?? "") }

    public static func marked(_ key: String) -> (frames: String, filter: ContentFilter) {
        let parts = key.components(separatedBy: "~")
        guard parts.count == 3, let saturation = Double(parts[1]) else { return (key, .none) }
        return (parts[0], ContentFilter(saturation: saturation, tint: UInt32(parts[2])))
    }

    @inline(__always)
    private func scalarMatrix() -> (Double, Double, Double, Double, Double, Double, Double, Double, Double) {
        let s = saturation, inv = 1 - s
        let c0 = inv * 0.299, c1 = inv * 0.587, c2 = inv * 0.114
        var r00 = s + c0, r01 = c1, r02 = c2
        var r10 = c0, r11 = s + c1, r12 = c2
        var r20 = c0, r21 = c1, r22 = s + c2
        if let tint {
            let s0 = Double((tint >> 16) & 0xff) / 255
            let s1 = Double((tint >> 8) & 0xff) / 255
            let s2 = Double(tint & 0xff) / 255
            r00 *= s0; r01 *= s0; r02 *= s0
            r10 *= s1; r11 *= s1; r12 *= s1
            r20 *= s2; r21 *= s2; r22 *= s2
        }
        return (r00, r01, r02, r10, r11, r12, r20, r21, r22)
    }

    public var matrix: [[Double]] {
        let (r00, r01, r02, r10, r11, r12, r20, r21, r22) = scalarMatrix()
        return [[r00, r01, r02], [r10, r11, r12], [r20, r21, r22]]
    }

    public var flatMatrix: [Double]? {
        guard !isIdentity else { return nil }
        let (r00, r01, r02, r10, r11, r12, r20, r21, r22) = scalarMatrix()
        return [r00, r01, r02, r10, r11, r12, r20, r21, r22]
    }

    public func apply(_ color: PlatformColor) -> PlatformColor {
        guard !isIdentity else { return color }
        let color = color.sRGB
        let r = Double(color.redComponent), g = Double(color.greenComponent), b = Double(color.blueComponent)
        let (r00, r01, r02, r10, r11, r12, r20, r21, r22) = scalarMatrix()
        let outR = min(1, max(0, r00 * r + r01 * g + r02 * b))
        let outG = min(1, max(0, r10 * r + r11 * g + r12 * b))
        let outB = min(1, max(0, r20 * r + r21 * g + r22 * b))
        return PlatformColor(red: CGFloat(outR), green: CGFloat(outG), blue: CGFloat(outB), alpha: color.alpha)
    }

    public func apply(rgb: UInt32) -> UInt32 {
        guard !isIdentity else { return rgb }
        let r = Double((rgb >> 16) & 0xff) / 255
        let g = Double((rgb >> 8) & 0xff) / 255
        let b = Double(rgb & 0xff) / 255
        let (r00, r01, r02, r10, r11, r12, r20, r21, r22) = scalarMatrix()
        let outR = UInt32(min(255, max(0, ((r00 * r + r01 * g + r02 * b) * 255).rounded())))
        let outG = UInt32(min(255, max(0, ((r10 * r + r11 * g + r12 * b) * 255).rounded())))
        let outB = UInt32(min(255, max(0, ((r20 * r + r21 * g + r22 * b) * 255).rounded())))
        return (outR << 16) | (outG << 8) | outB
    }

    private var colorMatrix: PlatformColorMatrix { PlatformColorMatrix(rows: matrix) }

    @discardableResult
    public func apply(toNative bitmap: AnyObject) -> Bool {
        return isIdentity || Platform.current.multiplyColors(of: bitmap, by: colorMatrix)
    }

    public func applyBGRA(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
        guard !isIdentity, width > 0, height > 0 else { return }
        let rowLength = width.multipliedReportingOverflow(by: 4)
        let lastRowStart = (height - 1).multipliedReportingOverflow(by: bytesPerRow)
        guard !rowLength.overflow, !lastRowStart.overflow, bytesPerRow >= rowLength.partialValue else { return }
        let end = lastRowStart.partialValue.addingReportingOverflow(rowLength.partialValue)
        guard !end.overflow, end.partialValue <= pixels.count else { return }
        var args = SIMD8<UInt64>(
            saturation.bitPattern,
            tint == nil ? 0 : 1,
            UInt64(tint ?? 0),
            UInt64(width),
            UInt64(height),
            UInt64(bytesPerRow),
            0,
            0
        )
        guard let req = telegram_theme_filter_open(0, &args, 48).object else { return }
        defer { _ = loom_bridge_free(req) }
        var output = [UInt8](repeating: 0, count: pixels.count)
        if telegram_theme_filter_bgra(req, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE {
            pixels = output
        }
    }
}

public enum ThemeFontFamily: String, CaseIterable {
    case system
    case rounded
    case serif
    case monospaced
    case helveticaNeue
    case avenirNext
    case openSans
}

public extension PeerNameColors.Colors {
    func filtered(_ filter: ContentFilter) -> PeerNameColors.Colors {
        guard !filter.isIdentity else {
            return self
        }
        return PeerNameColors.Colors(main: filter.apply(main), secondary: secondary.map { filter.apply($0) }, tertiary: tertiary.map { filter.apply($0) })
    }
}
