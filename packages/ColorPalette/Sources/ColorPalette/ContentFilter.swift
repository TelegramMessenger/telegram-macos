import Foundation
import Colors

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

    private static let divisor: Int32 = 1024

    private func coefficients(channels: [Int]) -> [Int16] {
        let rows = matrix
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                coefficients[source * 4 + destination] = Int16((rows[channels[destination]][channels[source]] * Double(ContentFilter.divisor)).rounded())
            }
        }
        coefficients[15] = Int16(ContentFilter.divisor)
        return coefficients
    }

    public func applyBGRA(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
        guard !isIdentity, width > 0, height > 0 else { return }
        let rowLength = width.multipliedReportingOverflow(by: 4)
        let lastRowStart = (height - 1).multipliedReportingOverflow(by: bytesPerRow)
        guard !rowLength.overflow, !lastRowStart.overflow, bytesPerRow >= rowLength.partialValue else { return }
        let end = lastRowStart.partialValue.addingReportingOverflow(rowLength.partialValue)
        guard !end.overflow, end.partialValue <= pixels.count else { return }
        let weights = coefficients(channels: [2, 1, 0]).map { Int32($0) }
        for row in 0 ..< height {
            var index = row * bytesPerRow
            for _ in 0 ..< width {
                let first = Int32(pixels[index])
                let second = Int32(pixels[index + 1])
                let third = Int32(pixels[index + 2])
                for destination in 0 ..< 3 {
                    let sum = first * weights[destination] + second * weights[4 + destination] + third * weights[8 + destination]
                    pixels[index + destination] = ContentFilter.channel(sum)
                }
                index += 4
            }
        }
    }

    private static func channel(_ sum: Int32) -> UInt8 {
        return UInt8(clamping: (sum + divisor / 2) / divisor)
    }
}

#if canImport(CoreGraphics) && canImport(Accelerate)
import CoreGraphics
import Accelerate

extension ContentFilter {
    public func apply(to image: CGImage) -> CGImage {
        guard !isIdentity, image.width > 0, image.height > 0 else {
            return image
        }
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data else {
            return image
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        applyBGRA(bytes: data, width: image.width, height: image.height, bytesPerRow: context.bytesPerRow)
        return context.makeImage() ?? image
    }

    public func applyBGRA(bytes data: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) {
        apply(data, width: width, height: height, bytesPerRow: bytesPerRow, bitsPerPixel: 32, bitsPerComponent: 8, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    }

    @discardableResult
    public func apply(_ data: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int, bitsPerPixel: Int, bitsPerComponent: Int, bitmapInfo: CGBitmapInfo) -> Bool {
        guard bitsPerPixel == 32, bitsPerComponent == 8, !bitmapInfo.contains(.floatComponents) else {
            return false
        }
        let alpha = CGImageAlphaInfo(rawValue: bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue) ?? .none
        let littleEndian = bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue == CGBitmapInfo.byteOrder32Little.rawValue
        let alphaFirst = alpha == .premultipliedFirst || alpha == .first || alpha == .noneSkipFirst
        let alphaLast = alpha == .premultipliedLast || alpha == .last || alpha == .noneSkipLast
        let channels: [Int]
        if littleEndian && alphaFirst {
            channels = [2, 1, 0]
        } else if !littleEndian && alphaLast {
            channels = [0, 1, 2]
        } else {
            return false
        }
        guard !isIdentity, width > 0, height > 0, bytesPerRow >= width * 4 else {
            return true
        }
        let coefficients = self.coefficients(channels: channels)
        var buffer = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        let flags = width * height > 256 * 256 ? vImage_Flags(kvImageNoFlags) : vImage_Flags(kvImageDoNotTile)
        vImageMatrixMultiply_ARGB8888(&buffer, &buffer, coefficients, ContentFilter.divisor, nil, nil, flags)
        return true
    }
}
#endif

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
