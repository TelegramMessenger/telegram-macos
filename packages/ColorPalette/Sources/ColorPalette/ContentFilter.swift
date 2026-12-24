import Foundation
import Colors
import PlatformServices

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
    private static let luma: [Double] = [0.299, 0.587, 0.114]

    public var matrix: [[Double]] {
        let s = saturation
        let w = ContentFilter.luma
        var rows: [[Double]] = (0 ..< 3).map { output in
            (0 ..< 3).map { input in
                (output == input ? s : 0) + (1 - s) * w[input]
            }
        }
        if let tint {
            let scale = [Double((tint >> 16) & 0xff) / 255, Double((tint >> 8) & 0xff) / 255, Double(tint & 0xff) / 255]
            rows = rows.enumerated().map { index, row in row.map { $0 * scale[index] } }
        }
        return rows
    }

    public var flatMatrix: [Double]? { isIdentity ? nil : matrix.flatMap { $0 } }
    public func apply(_ color: PlatformColor) -> PlatformColor {
        guard !isIdentity else { return color }
        let color = color.sRGB
        let input = [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
        let output = matrix.map { row in min(1, max(0, zip(row, input).reduce(0) { $0 + $1.0 * $1.1 })) }
        return PlatformColor(red: CGFloat(output[0]), green: CGFloat(output[1]), blue: CGFloat(output[2]), alpha: color.alpha)
    }
    public func apply(rgb: UInt32) -> UInt32 {
        guard !isIdentity else { return rgb }
        let input = [Double((rgb >> 16) & 0xff) / 255, Double((rgb >> 8) & 0xff) / 255, Double(rgb & 0xff) / 255]
        let output = matrix.map { row in UInt32(min(255, max(0, (zip(row, input).reduce(0) { $0 + $1.0 * $1.1 } * 255).rounded()))) }
        return (output[0] << 16) | (output[1] << 8) | output[2]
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
        let weights = colorMatrix.coefficients(channels: [2, 1, 0]).map { UInt64($0) }
        func packed(_ first: UInt64, _ second: UInt64, _ third: UInt64) -> UInt64 { first | second << 21 | third << 42 }
        func channel(_ sums: UInt64) -> UInt8 { UInt8(min(255, (sums & 0x1F_FFFF) / UInt64(PlatformColorMatrix.divisor))) }
        let first = packed(weights[0], weights[1], weights[2]), second = packed(weights[4], weights[5], weights[6]), third = packed(weights[8], weights[9], weights[10])
        let half = UInt64(PlatformColorMatrix.divisor / 2), halves = packed(half, half, half)
        var last: (UInt8, UInt8, UInt8) = (0, 0, 0), mixed = last
        for row in 0 ..< height {
            let start = row * bytesPerRow
            for column in 0 ..< width {
                let index = start &+ column &* 4
                let source = (pixels[index], pixels[index + 1], pixels[index + 2])
                guard source.0 | source.1 | source.2 != 0 else { continue }
                if source != last {
                    let sums = first &* UInt64(source.0) &+ second &* UInt64(source.1) &+ third &* UInt64(source.2) &+ halves
                    (last, mixed) = (source, (channel(sums), channel(sums >> 21), channel(sums >> 42)))
                }
                (pixels[index], pixels[index + 1], pixels[index + 2]) = mixed
            }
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
