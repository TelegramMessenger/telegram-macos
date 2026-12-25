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
        let (m00, m01, m02, m10, m11, m12, m20, m21, m22) = scalarMatrix()
        let divisor = Double(PlatformColorMatrix.divisor)
        let wBB = UInt64(Int16((m22 * divisor).rounded()))
        let wBG = UInt64(Int16((m12 * divisor).rounded()))
        let wBR = UInt64(Int16((m02 * divisor).rounded()))
        let wGB = UInt64(Int16((m21 * divisor).rounded()))
        let wGG = UInt64(Int16((m11 * divisor).rounded()))
        let wGR = UInt64(Int16((m01 * divisor).rounded()))
        let wRB = UInt64(Int16((m20 * divisor).rounded()))
        let wRG = UInt64(Int16((m10 * divisor).rounded()))
        let wRR = UInt64(Int16((m00 * divisor).rounded()))
        let packed = bytesPerRow == rowLength.partialValue
        let rowCount = packed ? 1 : height
        let rowWidth = packed ? width * height : width
        let first = wBB | (wBG << 21) | (wBR << 42)
        let second = wGB | (wGG << 21) | (wGR << 42)
        let third = wRB | (wRG << 21) | (wRR << 42)
        let halves: UInt64 = 512 | (512 << 21) | (512 << 42)
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var span = pixels.mutableSpan
            if bytesPerRow & 3 == 0 && span.count & 3 == 0 {
                let isMono = wBB == wBG && wBG == wBR && wGB == wGG && wGG == wGR && wRB == wRG && wRG == wRR
                let isDiag = !isMono && wBG == 0 && wBR == 0 && wGB == 0 && wGR == 0 && wRB == 0 && wRG == 0
                var bytes = span.mutableBytes
                var words = MutableSpan<UInt32>(mutating: &bytes)
                let rowWords = bytesPerRow >> 2
                if isMono {
                    Self.applyMonoAligned(&words, rowCount: rowCount, rowWidth: rowWidth, rowWords: rowWords,
                                          wB: UInt32(wBB), wG: UInt32(wGB), wR: UInt32(wRB))
                } else if isDiag {
                    Self.applyDiagAligned(&words, rowCount: rowCount, rowWidth: rowWidth, rowWords: rowWords,
                                          wB: UInt32(wBB), wG: UInt32(wGG), wR: UInt32(wRR))
                } else {
                    Self.applyMatrixAligned(&words, rowCount: rowCount, rowWidth: rowWidth, rowWords: rowWords,
                                            wBB: UInt32(wBB), wBG: UInt32(wBG), wBR: UInt32(wBR),
                                            wGB: UInt32(wGB), wGG: UInt32(wGG), wGR: UInt32(wGR),
                                            wRB: UInt32(wRB), wRG: UInt32(wRG), wRR: UInt32(wRR))
                }
            } else {
                Self.applyPackedSpan(&span, rowCount: rowCount, rowWidth: rowWidth, bytesPerRow: bytesPerRow,
                                     first: first, second: second, third: third, halves: halves)
            }
            return
        }
        #endif
        Self.applyPackedBytes(&pixels, rowCount: rowCount, rowWidth: rowWidth, bytesPerRow: bytesPerRow,
                              first: first, second: second, third: third, halves: halves)
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private static func applyMonoAligned(_ words: inout MutableSpan<UInt32>, rowCount: Int, rowWidth: Int, rowWords: Int, wB: UInt32, wG: UInt32, wR: UInt32) {
        let maskFF = SIMD4<UInt32>(repeating: 0xff)
        let maskA = SIMD4<UInt32>(repeating: 0xff00_0000)
        let half = SIMD4<UInt32>(repeating: 512)
        let mulB = SIMD4<UInt32>(repeating: wB)
        let mulG = SIMD4<UInt32>(repeating: wG)
        let mulR = SIMD4<UInt32>(repeating: wR)
        let fastEnd = rowWidth & ~3
        for row in 0 ..< rowCount {
            let base = row &* rowWords
            var col = 0
            while col < fastEnd {
                let i = base &+ col
                let p0 = words[i], p1 = words[i &+ 1], p2 = words[i &+ 2], p3 = words[i &+ 3]
                if ((p0 | p1 | p2 | p3) & 0x00ff_ffff) != 0 {
                    let p = SIMD4<UInt32>(p0, p1, p2, p3)
                    let b = p & maskFF
                    let g = (p &>> 8) & maskFF
                    let r = (p &>> 16) & maskFF
                    let y = (b &* mulB &+ g &* mulG &+ r &* mulR &+ half) &>> 10
                    let out = (p & maskA) | y | (y &<< 8) | (y &<< 16)
                    words[i] = out[0]; words[i &+ 1] = out[1]; words[i &+ 2] = out[2]; words[i &+ 3] = out[3]
                }
                col &+= 4
            }
            while col < rowWidth {
                let i = base &+ col
                let p = words[i]
                let y = ((p & 0xff) &* wB &+ ((p &>> 8) & 0xff) &* wG &+ ((p &>> 16) & 0xff) &* wR &+ 512) &>> 10
                words[i] = (p & 0xff00_0000) | y | (y &<< 8) | (y &<< 16)
                col &+= 1
            }
        }
    }

    @available(macOS 26.0, *)
    private static func applyDiagAligned(_ words: inout MutableSpan<UInt32>, rowCount: Int, rowWidth: Int, rowWords: Int, wB: UInt32, wG: UInt32, wR: UInt32) {
        let maskFF = SIMD4<UInt32>(repeating: 0xff)
        let maskA = SIMD4<UInt32>(repeating: 0xff00_0000)
        let half = SIMD4<UInt32>(repeating: 512)
        let mulB = SIMD4<UInt32>(repeating: wB)
        let mulG = SIMD4<UInt32>(repeating: wG)
        let mulR = SIMD4<UInt32>(repeating: wR)
        let fastEnd = rowWidth & ~3
        for row in 0 ..< rowCount {
            let base = row &* rowWords
            var col = 0
            while col < fastEnd {
                let i = base &+ col
                let p0 = words[i], p1 = words[i &+ 1], p2 = words[i &+ 2], p3 = words[i &+ 3]
                if ((p0 | p1 | p2 | p3) & 0x00ff_ffff) != 0 {
                    let p = SIMD4<UInt32>(p0, p1, p2, p3)
                    let ob = ((p & maskFF) &* mulB &+ half) &>> 10
                    let og = (((p &>> 8) & maskFF) &* mulG &+ half) &>> 10
                    let or = (((p &>> 16) & maskFF) &* mulR &+ half) &>> 10
                    let out = (p & maskA) | ob | (og &<< 8) | (or &<< 16)
                    words[i] = out[0]; words[i &+ 1] = out[1]; words[i &+ 2] = out[2]; words[i &+ 3] = out[3]
                }
                col &+= 4
            }
            while col < rowWidth {
                let i = base &+ col
                let p = words[i]
                let ob = ((p & 0xff) &* wB &+ 512) &>> 10
                let og = (((p &>> 8) & 0xff) &* wG &+ 512) &>> 10
                let or = (((p &>> 16) & 0xff) &* wR &+ 512) &>> 10
                words[i] = (p & 0xff00_0000) | ob | (og &<< 8) | (or &<< 16)
                col &+= 1
            }
        }
    }

    @available(macOS 26.0, *)
    private static func applyMatrixAligned(_ words: inout MutableSpan<UInt32>, rowCount: Int, rowWidth: Int, rowWords: Int,
                                           wBB: UInt32, wBG: UInt32, wBR: UInt32, wGB: UInt32, wGG: UInt32, wGR: UInt32, wRB: UInt32, wRG: UInt32, wRR: UInt32) {
        let maskFF = SIMD4<UInt32>(repeating: 0xff)
        let maskA = SIMD4<UInt32>(repeating: 0xff00_0000)
        let half = SIMD4<UInt32>(repeating: 512)
        let mBB = SIMD4<UInt32>(repeating: wBB), mBG = SIMD4<UInt32>(repeating: wBG), mBR = SIMD4<UInt32>(repeating: wBR)
        let mGB = SIMD4<UInt32>(repeating: wGB), mGG = SIMD4<UInt32>(repeating: wGG), mGR = SIMD4<UInt32>(repeating: wGR)
        let mRB = SIMD4<UInt32>(repeating: wRB), mRG = SIMD4<UInt32>(repeating: wRG), mRR = SIMD4<UInt32>(repeating: wRR)
        let fastEnd = rowWidth & ~3
        for row in 0 ..< rowCount {
            let base = row &* rowWords
            var col = 0
            while col < fastEnd {
                let i = base &+ col
                let p0 = words[i], p1 = words[i &+ 1], p2 = words[i &+ 2], p3 = words[i &+ 3]
                if ((p0 | p1 | p2 | p3) & 0x00ff_ffff) != 0 {
                    let p = SIMD4<UInt32>(p0, p1, p2, p3)
                    let b = p & maskFF
                    let g = (p &>> 8) & maskFF
                    let r = (p &>> 16) & maskFF
                    let ob = (b &* mBB &+ g &* mGB &+ r &* mRB &+ half) &>> 10
                    let og = (b &* mBG &+ g &* mGG &+ r &* mRG &+ half) &>> 10
                    let or = (b &* mBR &+ g &* mGR &+ r &* mRR &+ half) &>> 10
                    let out = (p & maskA) | ob | (og &<< 8) | (or &<< 16)
                    words[i] = out[0]; words[i &+ 1] = out[1]; words[i &+ 2] = out[2]; words[i &+ 3] = out[3]
                }
                col &+= 4
            }
            while col < rowWidth {
                let i = base &+ col
                let p = words[i]
                let b = p & 0xff, g = (p &>> 8) & 0xff, r = (p &>> 16) & 0xff
                let ob = (b &* wBB &+ g &* wGB &+ r &* wRB &+ 512) &>> 10
                let og = (b &* wBG &+ g &* wGG &+ r &* wRG &+ 512) &>> 10
                let or = (b &* wBR &+ g &* wGR &+ r &* wRR &+ 512) &>> 10
                words[i] = (p & 0xff00_0000) | ob | (og &<< 8) | (or &<< 16)
                col &+= 1
            }
        }
    }

    @available(macOS 26.0, *)
    private static func applyPackedSpan(_ span: inout MutableSpan<UInt8>, rowCount: Int, rowWidth: Int, bytesPerRow: Int,
                                        first: UInt64, second: UInt64, third: UInt64, halves: UInt64) {
        for row in 0 ..< rowCount {
            var i = row &* bytesPerRow
            let rowEnd = i &+ rowWidth &* 4
            while i < rowEnd {
                let b = span[i], g = span[i &+ 1], r = span[i &+ 2]
                if (b | g | r) != 0 {
                    let s = first &* UInt64(b) &+ second &* UInt64(g) &+ third &* UInt64(r) &+ halves
                    span[i] = UInt8(truncatingIfNeeded: s &>> 10)
                    span[i &+ 1] = UInt8(truncatingIfNeeded: s &>> 31)
                    span[i &+ 2] = UInt8(truncatingIfNeeded: s &>> 52)
                }
                i &+= 4
            }
        }
    }
    #endif

    private static func applyPackedBytes(_ pixels: inout [UInt8], rowCount: Int, rowWidth: Int, bytesPerRow: Int,
                                         first: UInt64, second: UInt64, third: UInt64, halves: UInt64) {
        for row in 0 ..< rowCount {
            var i = row &* bytesPerRow
            let rowEnd = i &+ rowWidth &* 4
            while i < rowEnd {
                let b = pixels[i], g = pixels[i &+ 1], r = pixels[i &+ 2]
                if (b | g | r) != 0 {
                    let s = first &* UInt64(b) &+ second &* UInt64(g) &+ third &* UInt64(r) &+ halves
                    pixels[i] = UInt8(truncatingIfNeeded: s &>> 10)
                    pixels[i &+ 1] = UInt8(truncatingIfNeeded: s &>> 31)
                    pixels[i &+ 2] = UInt8(truncatingIfNeeded: s &>> 52)
                }
                i &+= 4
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
