import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices

struct RadiancePicture {
    static let type = "public.radiance"
    private static let maximumHeaderBytes = 65536
    private static let maximumHeaderLines = 256
    private static let magicRadiance = Array("#?RADIANCE".utf8)
    private static let magicRGBE = Array("#?RGBE".utf8)
    private static let exponentScale: [Double] = (0 ..< 256).map { $0 == 0 ? 0 : pow(2.0, Double($0 - 136)) }

    let width: Int
    let height: Int
    private let topDown: Bool
    private let leftToRight: Bool
    private let inverseExposure: Double
    private let dataOffset: Int
    private let data: Data

    static func hasHeader(_ data: Data) -> Bool {
        let prefix = Array(data.prefix(12))
        if prefix.starts(with: magicRadiance) {
            return prefix.count > magicRadiance.count && (prefix[magicRadiance.count] == 0x0a || prefix[magicRadiance.count] == 0x0d)
        }
        if prefix.starts(with: magicRGBE) {
            return prefix.count > magicRGBE.count && (prefix[magicRGBE.count] == 0x0a || prefix[magicRGBE.count] == 0x0d)
        }
        return false
    }

    init?(_ data: Data) {
        let header = Array(data.prefix(Self.maximumHeaderBytes))
        guard Self.hasHeader(data) else { return nil }
        var cursor = 0
        func readLine(maxLength: Int) -> String? {
            let start = cursor
            while cursor < header.count && header[cursor] != 0x0a {
                guard cursor - start < maxLength else { return nil }
                cursor += 1
            }
            guard cursor < header.count else { return nil }
            var end = cursor
            if end > start && header[end - 1] == 0x0d { end -= 1 }
            cursor += 1
            return String(bytes: header[start ..< end], encoding: .ascii)
        }
        guard let first = readLine(maxLength: 32), first == "#?RADIANCE" || first == "#?RGBE" else { return nil }
        var hasFormat = false
        var exposure = 1.0
        var lineCount = 0
        var foundBlank = false
        while lineCount < Self.maximumHeaderLines {
            guard let line = readLine(maxLength: 1024) else { return nil }
            lineCount += 1
            if line.isEmpty {
                foundBlank = true
                break
            }
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("FORMAT=") {
                guard line == "FORMAT=32-bit_rle_rgbe" else { return nil }
                hasFormat = true
            } else if line.hasPrefix("EXPOSURE=") {
                guard let value = Double(line.dropFirst("EXPOSURE=".count)), value.isFinite, value > 0 else { return nil }
                let updated = exposure * value
                guard updated.isFinite, updated > 0 else { return nil }
                exposure = updated
            }
        }
        guard foundBlank, hasFormat, let resolution = readLine(maxLength: 128) else { return nil }
        let tokens = resolution.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count == 4, tokens[0] == "-Y" || tokens[0] == "+Y", tokens[2] == "+X" || tokens[2] == "-X",
              let parsedHeight = Int(tokens[1]), let parsedWidth = Int(tokens[3]) else { return nil }
        let (pixelCount, pixelOverflow) = parsedWidth.multipliedReportingOverflow(by: parsedHeight)
        guard !pixelOverflow, ImageDecodeLimits.validSource(width: parsedWidth, height: parsedHeight),
              pixelCount <= PictureDecoder.maximumPixels, cursor < data.count else { return nil }
        width = parsedWidth
        height = parsedHeight
        topDown = tokens[0] == "-Y"
        leftToRight = tokens[2] == "+X"
        inverseExposure = 1.0 / exposure
        dataOffset = cursor
        self.data = data
    }

    func decode(maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        let side = max(width, height)
        let outputWidth = max(1, Int(Int64(width) * Int64(maximum) / Int64(side)))
        let outputHeight = max(1, Int(Int64(height) * Int64(maximum) / Int64(side)))
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
        let (srcBytes, o1) = (width * height).multipliedReportingOverflow(by: 20)
        let (dstBytes, o2) = (outputWidth * outputHeight).multipliedReportingOverflow(by: 4)
        let (lineBytes, o3) = width.multipliedReportingOverflow(by: 4)
        let (t1, o4) = data.count.addingReportingOverflow(srcBytes)
        let (t2, o5) = t1.addingReportingOverflow(dstBytes)
        let (total, o6) = t2.addingReportingOverflow(lineBytes)
        guard !o1, !o2, !o3, !o4, !o5, !o6 else { return nil }
        try workingSet.reserve(total)
        guard let pixels = pixels(isCancelled: isCancelled), !isCancelled() else { return nil }
        return PlatformImage(width: width, height: height, pixels: pixels)?.resized(width: outputWidth, height: outputHeight)
    }

    private func pixels(isCancelled: () -> Bool) -> PlatformPixels? {
        let bytes = [UInt8](data)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var scanline = [UInt8](repeating: 0, count: width * 4)
        var cursor = dataOffset
        for y in 0 ..< height {
            if isCancelled() { return nil }
            guard Self.readScanline(bytes, cursor: &cursor, width: width, into: &scanline) else { return nil }
            let targetY = topDown ? y : height - 1 - y
            for x in 0 ..< width {
                let targetX = leftToRight ? x : width - 1 - x
                let s = x * 4
                let p = (targetY * width + targetX) * 4
                let e = Int(scanline[s + 3])
                if e == 0 {
                    rgba[p] = 0
                    rgba[p + 1] = 0
                    rgba[p + 2] = 0
                } else {
                    let scale = Self.exponentScale[e] * inverseExposure
                    rgba[p] = Self.sRGBByte(Double(scanline[s]) * scale)
                    rgba[p + 1] = Self.sRGBByte(Double(scanline[s + 1]) * scale)
                    rgba[p + 2] = Self.sRGBByte(Double(scanline[s + 2]) * scale)
                }
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(rgba))
    }

    private static func readScanline(_ bytes: [UInt8], cursor: inout Int, width: Int, into scanline: inout [UInt8]) -> Bool {
        if width >= 8, width <= 0x7fff, bytes.count - cursor >= 4,
           bytes[cursor] == 2, bytes[cursor + 1] == 2, (bytes[cursor + 2] & 0x80) == 0 {
            let encodedWidth = (Int(bytes[cursor + 2]) << 8) | Int(bytes[cursor + 3])
            guard encodedWidth == width else { return false }
            cursor += 4
            for channel in 0 ..< 4 {
                var x = 0
                while x < width {
                    guard cursor < bytes.count else { return false }
                    let count = Int(bytes[cursor])
                    cursor += 1
                    guard count > 0 else { return false }
                    if count > 128 {
                        let run = count - 128
                        guard x + run <= width, cursor < bytes.count else { return false }
                        let value = bytes[cursor]
                        cursor += 1
                        for offset in 0 ..< run { scanline[(x + offset) * 4 + channel] = value }
                        x += run
                    } else {
                        guard x + count <= width, bytes.count - cursor >= count else { return false }
                        for offset in 0 ..< count { scanline[(x + offset) * 4 + channel] = bytes[cursor + offset] }
                        cursor += count
                        x += count
                    }
                }
            }
            return true
        }
        var x = 0
        var rleShift = 0
        while x < width {
            guard bytes.count - cursor >= 4 else { return false }
            let r = bytes[cursor]
            let g = bytes[cursor + 1]
            let b = bytes[cursor + 2]
            let e = bytes[cursor + 3]
            cursor += 4
            if r == 1 && g == 1 && b == 1 {
                guard x > 0, rleShift <= 16 else { return false }
                let repeatCount = Int(e) << rleShift
                guard repeatCount <= width - x else { return false }
                let prev = (x - 1) * 4
                let (pr, pg, pb, pe) = (scanline[prev], scanline[prev + 1], scanline[prev + 2], scanline[prev + 3])
                for offset in 0 ..< repeatCount {
                    let dst = (x + offset) * 4
                    scanline[dst] = pr
                    scanline[dst + 1] = pg
                    scanline[dst + 2] = pb
                    scanline[dst + 3] = pe
                }
                x += repeatCount
                rleShift += 8
            } else {
                let dst = x * 4
                scanline[dst] = r
                scanline[dst + 1] = g
                scanline[dst + 2] = b
                scanline[dst + 3] = e
                x += 1
                rleShift = 0
            }
        }
        return true
    }

    private static func sRGBByte(_ linear: Double) -> UInt8 {
        guard linear.isFinite, linear > 0 else { return 0 }
        if linear >= 1 { return 255 }
        let encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
        return UInt8(max(0, min(255, (encoded * 255).rounded())))
    }
}
