import BoundedInflate
import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import ImageDecodeValidation
import PlatformServices

struct OpenEXR {
    static let type = "com.ilm.openexr-image"

    private enum Compression: UInt8 {
        case none = 0
        case rle = 1
        case zips = 2
        case zip = 3
        case pxr24 = 5

        var linesPerBlock: Int {
            switch self {
            case .none, .rle, .zips: return 1
            case .zip, .pxr24: return 16
            }
        }
    }

    private enum PixelType: Int32 {
        case uint = 0
        case half = 1
        case float = 2

        var byteSize: Int {
            switch self {
            case .uint, .float: return 4
            case .half: return 2
            }
        }

        var pxr24Size: Int {
            switch self {
            case .uint: return 4
            case .half: return 2
            case .float: return 3
            }
        }
    }

    private struct Channel {
        let name: String
        let pixelType: PixelType
    }

    private struct Box2i {
        let xMin: Int
        let yMin: Int
        let xMax: Int
        let yMax: Int

        var width: Int? {
            let (diff, overflow1) = xMax.subtractingReportingOverflow(xMin)
            guard !overflow1 else { return nil }
            let (result, overflow2) = diff.addingReportingOverflow(1)
            return !overflow2 && result > 0 ? result : nil
        }

        var height: Int? {
            let (diff, overflow1) = yMax.subtractingReportingOverflow(yMin)
            guard !overflow1 else { return nil }
            let (result, overflow2) = diff.addingReportingOverflow(1)
            return !overflow2 && result > 0 ? result : nil
        }
    }

    private struct TileDesc {
        let width: Int
        let height: Int
        let levelMode: UInt8
        let roundingMode: UInt8
    }

    let width: Int
    let height: Int
    let hasAlpha: Bool
    private let data: Data
    private let channels: [Channel]
    private let rIndex: Int?
    private let gIndex: Int?
    private let bIndex: Int?
    private let aIndex: Int?
    private let yIndex: Int?
    private let compression: Compression
    private let dataWindow: Box2i
    private let displayWindow: Box2i
    private let dataWidth: Int
    private let dataHeight: Int
    private let tiles: TileDesc?
    private let offsetTableStart: Int
    private let chunkCount: Int
    private let bytesPerPixel: Int
    private let pxr24BytesPerPixel: Int

    init?(_ data: Data) {
        guard data.count >= 8 else { return nil }
        let base = data.startIndex
        let end = data.endIndex
        func u32(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset <= data.count - 4 else { return nil }
            let i = base + offset
            return UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24
        }
        func i32(_ offset: Int) -> Int32? {
            u32(offset).map { Int32(bitPattern: $0) }
        }
        guard u32(0) == 20_000_630, let versionField = u32(4) else { return nil }
        guard (versionField & 0xff) == 2, (versionField & ~0x6ff) == 0 else { return nil }
        let isTiled = (versionField & 0x200) != 0
        let maxNameLength = (versionField & 0x400) != 0 ? 255 : 31

        func readCString(_ cursor: inout Int, maxLength: Int) -> String? {
            let start = cursor
            while cursor < data.count {
                if data[base + cursor] == 0 {
                    let length = cursor - start
                    cursor += 1
                    guard length > 0, length <= maxLength else { return nil }
                    return String(decoding: data[(base + start) ..< (base + start + length)], as: UTF8.self)
                }
                if cursor - start >= maxLength { return nil }
                cursor += 1
            }
            return nil
        }

        var cursor = 8
        var channels: [Channel]?
        var compression: Compression?
        var dataWindow: Box2i?
        var displayWindow: Box2i?
        var lineOrder: UInt8?
        var tileDesc: TileDesc?
        var attributeCount = 0

        while true {
            guard cursor < data.count else { return nil }
            if data[base + cursor] == 0 {
                cursor += 1
                break
            }
            attributeCount += 1
            guard attributeCount <= 256 else { return nil }
            guard let name = readCString(&cursor, maxLength: maxNameLength),
                  let attrType = readCString(&cursor, maxLength: maxNameLength),
                  let sizeU32 = u32(cursor) else { return nil }
            cursor += 4
            let size = Int(sizeU32)
            guard size >= 0, size <= data.count - cursor else { return nil }
            let attrStart = cursor
            let attrEnd = cursor + size
            cursor = attrEnd

            switch (name, attrType) {
            case ("channels", "chlist"):
                var c = attrStart
                var list: [Channel] = []
                while true {
                    guard c < attrEnd else { return nil }
                    if data[base + c] == 0 {
                        c += 1
                        break
                    }
                    guard list.count < 64 else { return nil }
                    let nameStart = c
                    while c < attrEnd && data[base + c] != 0 { c += 1 }
                    guard c < attrEnd, c > nameStart, c - nameStart <= maxNameLength else { return nil }
                    let chName = String(decoding: data[(base + nameStart) ..< (base + c)], as: UTF8.self)
                    c += 1
                    guard c + 16 <= attrEnd,
                          let rawType = i32(c), let pixelType = PixelType(rawValue: rawType),
                          let xSampling = i32(c + 8), let ySampling = i32(c + 12),
                          xSampling == 1, ySampling == 1 else { return nil }
                    c += 16
                    list.append(Channel(name: chName, pixelType: pixelType))
                }
                guard c == attrEnd, !list.isEmpty else { return nil }
                channels = list
            case ("compression", "compression"):
                guard size == 1, let comp = Compression(rawValue: data[base + attrStart]) else { return nil }
                compression = comp
            case ("dataWindow", "box2i"):
                guard size == 16,
                      let xMin = i32(attrStart), let yMin = i32(attrStart + 4),
                      let xMax = i32(attrStart + 8), let yMax = i32(attrStart + 12) else { return nil }
                dataWindow = Box2i(xMin: Int(xMin), yMin: Int(yMin), xMax: Int(xMax), yMax: Int(yMax))
            case ("displayWindow", "box2i"):
                guard size == 16,
                      let xMin = i32(attrStart), let yMin = i32(attrStart + 4),
                      let xMax = i32(attrStart + 8), let yMax = i32(attrStart + 12) else { return nil }
                displayWindow = Box2i(xMin: Int(xMin), yMin: Int(yMin), xMax: Int(xMax), yMax: Int(yMax))
            case ("lineOrder", "lineOrder"):
                guard size == 1 else { return nil }
                let order = data[base + attrStart]
                guard order <= 2, (order != 2 || isTiled) else { return nil }
                lineOrder = order
            case ("tiles", "tiledesc"):
                guard size == 9,
                      let tw = u32(attrStart), let th = u32(attrStart + 4) else { return nil }
                let modeByte = data[base + attrStart + 8]
                let levelMode = modeByte & 0x0f
                let roundingMode = (modeByte >> 4) & 0x0f
                guard tw > 0, tw <= 8192, th > 0, th <= 8192, levelMode <= 2, roundingMode <= 1 else { return nil }
                tileDesc = TileDesc(width: Int(tw), height: Int(th), levelMode: levelMode, roundingMode: roundingMode)
            default:
                break
            }
        }

        guard let channels, let compression, let dataWindow, let displayWindow, lineOrder != nil,
              isTiled == (tileDesc != nil) else { return nil }
        guard let dataWidth = dataWindow.width, let dataHeight = dataWindow.height,
              let displayWidth = displayWindow.width, let displayHeight = displayWindow.height,
              ImageDecodeLimits.validSource(width: dataWidth, height: dataHeight),
              ImageDecodeLimits.validSource(width: displayWidth, height: displayHeight),
              dataWidth * dataHeight <= PictureDecoder.maximumPixels,
              displayWidth * displayHeight <= PictureDecoder.maximumPixels else { return nil }

        var rIndex: Int?, gIndex: Int?, bIndex: Int?, aIndex: Int?, yIndex: Int?
        var bytesPerPixel = 0
        var pxr24BytesPerPixel = 0
        for (i, ch) in channels.enumerated() {
            bytesPerPixel += ch.pixelType.byteSize
            pxr24BytesPerPixel += ch.pixelType.pxr24Size
            switch ch.name {
            case "R": rIndex = i
            case "G": gIndex = i
            case "B": bIndex = i
            case "A": aIndex = i
            case "Y": yIndex = i
            default: break
            }
        }
        guard bytesPerPixel > 0, bytesPerPixel <= 256,
              (rIndex != nil && gIndex != nil && bIndex != nil) || yIndex != nil else { return nil }

        let chunkCount: Int
        if let tileDesc {
            guard let count = Self.tileChunkCount(width: dataWidth, height: dataHeight, tiles: tileDesc),
                  count > 0, count <= 65536 else { return nil }
            chunkCount = count
        } else {
            let lines = compression.linesPerBlock
            chunkCount = (dataHeight + lines - 1) / lines
            guard chunkCount > 0, chunkCount <= 65536 else { return nil }
        }
        let tableBytes = chunkCount * 8
        guard cursor + tableBytes <= end - base else { return nil }

        self.width = displayWidth
        self.height = displayHeight
        self.hasAlpha = aIndex != nil
        self.data = data
        self.channels = channels
        self.rIndex = rIndex
        self.gIndex = gIndex
        self.bIndex = bIndex
        self.aIndex = aIndex
        self.yIndex = yIndex
        self.compression = compression
        self.dataWindow = dataWindow
        self.displayWindow = displayWindow
        self.dataWidth = dataWidth
        self.dataHeight = dataHeight
        self.tiles = tileDesc
        self.offsetTableStart = cursor
        self.chunkCount = chunkCount
        self.bytesPerPixel = bytesPerPixel
        self.pxr24BytesPerPixel = pxr24BytesPerPixel
    }

    func decode(maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        let side = max(width, height)
        let outputWidth = max(1, width * maximum / side), outputHeight = max(1, height * maximum / side)
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
        let blockWidth = tiles.map { min($0.width, dataWidth) } ?? dataWidth
        let blockHeight = tiles.map { min($0.height, dataHeight) } ?? min(compression.linesPerBlock, dataHeight)
        let (maxBlockBytes, blockOverflow) = (blockWidth * blockHeight).multipliedReportingOverflow(by: bytesPerPixel)
        guard !blockOverflow, maxBlockBytes <= ImageDecodeLimits.maximumOutputBytes else { return nil }
        try workingSet.reserve(data.count + width * height * 8 + outputWidth * outputHeight * 4 + maxBlockBytes * 2)
        guard let pixels = decodePixels(isCancelled: isCancelled), !isCancelled() else { return nil }
        return PlatformImage(width: width, height: height, pixels: pixels)?.resized(width: outputWidth, height: outputHeight)
    }

    private func decodePixels(isCancelled: () -> Bool) -> PlatformPixels? {
        let bytes = [UInt8](data)
        let tableEnd = offsetTableStart + chunkCount * 8
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        if !hasAlpha {
            for p in stride(from: 3, to: rgba.count, by: 4) { rgba[p] = 255 }
        }
        if let tileDesc = tiles {
            let tilesX = (dataWidth + tileDesc.width - 1) / tileDesc.width
            let tilesY = (dataHeight + tileDesc.height - 1) / tileDesc.height
            var seen = [Bool](repeating: false, count: tilesX * tilesY)
            for idx in 0 ..< chunkCount {
                if isCancelled() { return nil }
                guard let offset = readU64(bytes, at: offsetTableStart + idx * 8),
                      offset >= tableEnd, offset <= bytes.count - 20 else { return nil }
                let dx = Int(readI32(bytes, at: offset))
                let dy = Int(readI32(bytes, at: offset + 4))
                let lx = Int(readI32(bytes, at: offset + 8))
                let ly = Int(readI32(bytes, at: offset + 12))
                let packedSize = Int(readI32(bytes, at: offset + 16))
                guard packedSize >= 0, offset + 20 + packedSize <= bytes.count else { return nil }
                if lx != 0 || ly != 0 { continue }
                guard dx >= 0, dx < tilesX, dy >= 0, dy < tilesY else { return nil }
                let tileSlot = dy * tilesX + dx
                if seen[tileSlot] { return nil }
                seen[tileSlot] = true
                let tx = dx * tileDesc.width
                let ty = dy * tileDesc.height
                let tw = min(tileDesc.width, dataWidth - tx)
                let th = min(tileDesc.height, dataHeight - ty)
                let payload = (offset + 20) ..< (offset + 20 + packedSize)
                guard let raw = decompressBlock(bytes, range: payload, width: tw, lines: th, isCancelled: isCancelled) else { return nil }
                writeBlock(raw, width: tw, lines: th, dataOriginX: dataWindow.xMin + tx, dataOriginY: dataWindow.yMin + ty, into: &rgba)
            }
            guard seen.allSatisfy({ $0 }) else { return nil }
        } else {
            let linesPerBlock = compression.linesPerBlock
            var seen = [Bool](repeating: false, count: chunkCount)
            for idx in 0 ..< chunkCount {
                if isCancelled() { return nil }
                guard let offset = readU64(bytes, at: offsetTableStart + idx * 8),
                      offset >= tableEnd, offset <= bytes.count - 8 else { return nil }
                let y = Int(readI32(bytes, at: offset))
                let packedSize = Int(readI32(bytes, at: offset + 4))
                guard packedSize >= 0, offset + 8 + packedSize <= bytes.count else { return nil }
                let relY = y - dataWindow.yMin
                guard relY >= 0, relY < dataHeight, relY.isMultiple(of: linesPerBlock) else { return nil }
                let blockSlot = relY / linesPerBlock
                guard blockSlot < chunkCount, !seen[blockSlot] else { return nil }
                seen[blockSlot] = true
                let blockLines = min(linesPerBlock, dataHeight - relY)
                let payload = (offset + 8) ..< (offset + 8 + packedSize)
                guard let raw = decompressBlock(bytes, range: payload, width: dataWidth, lines: blockLines, isCancelled: isCancelled) else { return nil }
                writeBlock(raw, width: dataWidth, lines: blockLines, dataOriginX: dataWindow.xMin, dataOriginY: y, into: &rgba)
            }
            guard seen.allSatisfy({ $0 }) else { return nil }
        }
        return PlatformPixels(premultipliedRGBA: Data(rgba))
    }

    private func decompressBlock(_ bytes: [UInt8], range: Range<Int>, width: Int, lines: Int, isCancelled: () -> Bool) -> [UInt8]? {
        let rawSize = width * lines * bytesPerPixel
        switch compression {
        case .none:
            guard range.count == rawSize else { return nil }
            return Array(bytes[range])
        case .rle:
            if range.count == rawSize { return Array(bytes[range]) }
            guard var unpacked = Self.unpackRLE(bytes, range: range, expectedCount: rawSize, isCancelled: isCancelled) else { return nil }
            Self.unpredict(&unpacked)
            return Self.deinterleave(unpacked)
        case .zips, .zip:
            if range.count == rawSize { return Array(bytes[range]) }
            guard var unpacked = BoundedInflate.decompress(bytes, in: range, format: .zlib, maximumOutputSize: rawSize),
                  unpacked.count == rawSize else { return nil }
            Self.unpredict(&unpacked)
            return Self.deinterleave(unpacked)
        case .pxr24:
            let packedRawSize = width * lines * pxr24BytesPerPixel
            let source: [UInt8]
            if range.count == packedRawSize {
                source = Array(bytes[range])
            } else {
                guard let inflated = BoundedInflate.decompress(bytes, in: range, format: .zlib, maximumOutputSize: packedRawSize),
                      inflated.count == packedRawSize else { return nil }
                source = inflated
            }
            return unpackPXR24(source, width: width, lines: lines, isCancelled: isCancelled)
        }
    }

    private func unpackPXR24(_ source: [UInt8], width: Int, lines: Int, isCancelled: () -> Bool) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: width * lines * bytesPerPixel)
        var src = 0
        var dst = 0
        for _ in 0 ..< lines {
            if isCancelled() { return nil }
            for ch in channels {
                switch ch.pixelType {
                case .half:
                    let hiBase = src
                    let loBase = src + width
                    guard loBase + width <= source.count else { return nil }
                    var pixel: UInt32 = 0
                    for x in 0 ..< width {
                        let diff = UInt32(source[hiBase + x]) << 8 | UInt32(source[loBase + x])
                        pixel = pixel &+ diff
                        output[dst] = UInt8(truncatingIfNeeded: pixel)
                        output[dst + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
                        dst += 2
                    }
                    src += width * 2
                case .float:
                    let b3Base = src
                    let b2Base = src + width
                    let b1Base = src + width * 2
                    guard b1Base + width <= source.count else { return nil }
                    var pixel: UInt32 = 0
                    for x in 0 ..< width {
                        let diff = UInt32(source[b3Base + x]) << 16 | UInt32(source[b2Base + x]) << 8 | UInt32(source[b1Base + x])
                        pixel = pixel &+ diff
                        let full = pixel << 8
                        output[dst] = UInt8(truncatingIfNeeded: full)
                        output[dst + 1] = UInt8(truncatingIfNeeded: full >> 8)
                        output[dst + 2] = UInt8(truncatingIfNeeded: full >> 16)
                        output[dst + 3] = UInt8(truncatingIfNeeded: full >> 24)
                        dst += 4
                    }
                    src += width * 3
                case .uint:
                    let b3Base = src
                    let b2Base = src + width
                    let b1Base = src + width * 2
                    let b0Base = src + width * 3
                    guard b0Base + width <= source.count else { return nil }
                    var pixel: UInt32 = 0
                    for x in 0 ..< width {
                        let diff = UInt32(source[b3Base + x]) << 24 | UInt32(source[b2Base + x]) << 16 | UInt32(source[b1Base + x]) << 8 | UInt32(source[b0Base + x])
                        pixel = pixel &+ diff
                        output[dst] = UInt8(truncatingIfNeeded: pixel)
                        output[dst + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
                        output[dst + 2] = UInt8(truncatingIfNeeded: pixel >> 16)
                        output[dst + 3] = UInt8(truncatingIfNeeded: pixel >> 24)
                        dst += 4
                    }
                    src += width * 4
                }
            }
        }
        return src == source.count ? output : nil
    }

    private func writeBlock(_ raw: [UInt8], width blockWidth: Int, lines: Int, dataOriginX: Int, dataOriginY: Int, into rgba: inout [UInt8]) {
        let rowStride = blockWidth * bytesPerPixel
        var channelOffsets = [Int](repeating: 0, count: channels.count)
        var running = 0
        for (i, ch) in channels.enumerated() {
            channelOffsets[i] = running
            running += blockWidth * ch.pixelType.byteSize
        }
        for localY in 0 ..< lines {
            let canvasY = dataOriginY + localY - displayWindow.yMin
            if canvasY < 0 || canvasY >= height { continue }
            let lineBase = localY * rowStride
            let canvasRowBase = canvasY * width
            for localX in 0 ..< blockWidth {
                let canvasX = dataOriginX + localX - displayWindow.xMin
                if canvasX < 0 || canvasX >= width { continue }
                let rawR: Float
                let rawG: Float
                let rawB: Float
                if let rIdx = rIndex, let gIdx = gIndex, let bIdx = bIndex {
                    rawR = sampleChannel(raw, lineBase: lineBase, offset: channelOffsets[rIdx], pixelType: channels[rIdx].pixelType, x: localX)
                    rawG = sampleChannel(raw, lineBase: lineBase, offset: channelOffsets[gIdx], pixelType: channels[gIdx].pixelType, x: localX)
                    rawB = sampleChannel(raw, lineBase: lineBase, offset: channelOffsets[bIdx], pixelType: channels[bIdx].pixelType, x: localX)
                } else if let yIdx = yIndex {
                    let yVal = sampleChannel(raw, lineBase: lineBase, offset: channelOffsets[yIdx], pixelType: channels[yIdx].pixelType, x: localX)
                    (rawR, rawG, rawB) = (yVal, yVal, yVal)
                } else {
                    continue
                }
                let p = (canvasRowBase + canvasX) * 4
                if let aIdx = aIndex {
                    let rawA = sampleChannel(raw, lineBase: lineBase, offset: channelOffsets[aIdx], pixelType: channels[aIdx].pixelType, x: localX)
                    let alpha = (rawA.isNaN || rawA <= 0) ? 0.0 : min(1.0, Double(rawA))
                    if alpha == 0 {
                        rgba[p] = 0
                        rgba[p + 1] = 0
                        rgba[p + 2] = 0
                        rgba[p + 3] = 0
                    } else {
                        let aByte = UInt8(min(255, Int((alpha * 255.0 + 0.5).rounded(.down))))
                        let invA = 1.0 / alpha
                        let rOut = Self.linearToSRGB(Double(rawR) * invA) * alpha
                        let gOut = Self.linearToSRGB(Double(rawG) * invA) * alpha
                        let bOut = Self.linearToSRGB(Double(rawB) * invA) * alpha
                        rgba[p] = min(aByte, UInt8(min(255, Int((rOut * 255.0 + 0.5).rounded(.down)))))
                        rgba[p + 1] = min(aByte, UInt8(min(255, Int((gOut * 255.0 + 0.5).rounded(.down)))))
                        rgba[p + 2] = min(aByte, UInt8(min(255, Int((bOut * 255.0 + 0.5).rounded(.down)))))
                        rgba[p + 3] = aByte
                    }
                } else {
                    rgba[p] = UInt8(min(255, Int((Self.linearToSRGB(Double(rawR)) * 255.0 + 0.5).rounded(.down))))
                    rgba[p + 1] = UInt8(min(255, Int((Self.linearToSRGB(Double(rawG)) * 255.0 + 0.5).rounded(.down))))
                    rgba[p + 2] = UInt8(min(255, Int((Self.linearToSRGB(Double(rawB)) * 255.0 + 0.5).rounded(.down))))
                    rgba[p + 3] = 255
                }
            }
        }
    }

    private func sampleChannel(_ raw: [UInt8], lineBase: Int, offset: Int, pixelType: PixelType, x: Int) -> Float {
        let i = lineBase + offset + x * pixelType.byteSize
        switch pixelType {
        case .half:
            let bits = UInt16(raw[i]) | UInt16(raw[i + 1]) << 8
            return Self.halfToFloat(bits)
        case .float:
            let bits = UInt32(raw[i]) | UInt32(raw[i + 1]) << 8 | UInt32(raw[i + 2]) << 16 | UInt32(raw[i + 3]) << 24
            return Float(bitPattern: bits)
        case .uint:
            let bits = UInt32(raw[i]) | UInt32(raw[i + 1]) << 8 | UInt32(raw[i + 2]) << 16 | UInt32(raw[i + 3]) << 24
            return Float(bits) / Float(UInt32.max)
        }
    }

    private static func halfToFloat(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exp = Int((bits >> 10) & 0x1f)
        let mant = UInt32(bits & 0x03ff)
        if exp == 0 {
            if mant == 0 { return Float(bitPattern: sign) }
            var m = mant
            var e = -14
            while (m & 0x0400) == 0 {
                m <<= 1
                e -= 1
            }
            let fExp = UInt32(e + 127) << 23
            let fMant = (m & 0x03ff) << 13
            return Float(bitPattern: sign | fExp | fMant)
        }
        if exp == 31 {
            let fMant = mant << 13
            return Float(bitPattern: sign | 0x7f80_0000 | fMant)
        }
        let fExp = UInt32(exp - 15 + 127) << 23
        return Float(bitPattern: sign | fExp | (mant << 13))
    }

    private static func linearToSRGB(_ value: Double) -> Double {
        if value.isNaN || value <= 0 { return 0 }
        if value >= 1 { return 1 }
        return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1.0 / 2.4) - 0.055
    }

    private static func unpackRLE(_ bytes: [UInt8], range: Range<Int>, expectedCount: Int, isCancelled: () -> Bool) -> [UInt8]? {
        var out = [UInt8]()
        out.reserveCapacity(expectedCount)
        var cursor = range.lowerBound
        while cursor < range.upperBound {
            if isCancelled() { return nil }
            let count = Int(Int8(bitPattern: bytes[cursor]))
            cursor += 1
            if count < 0 {
                let length = -count
                guard length <= expectedCount - out.count, cursor + length <= range.upperBound else { return nil }
                out.append(contentsOf: bytes[cursor ..< cursor + length])
                cursor += length
            } else {
                let length = count + 1
                guard length <= expectedCount - out.count, cursor < range.upperBound else { return nil }
                out.append(contentsOf: repeatElement(bytes[cursor], count: length))
                cursor += 1
            }
        }
        return out.count == expectedCount ? out : nil
    }

    private static func unpredict(_ bytes: inout [UInt8]) {
        guard bytes.count > 1 else { return }
        for i in 1 ..< bytes.count {
            let value = Int(bytes[i - 1]) + Int(bytes[i]) - 128
            bytes[i] = UInt8(truncatingIfNeeded: value)
        }
    }

    private static func deinterleave(_ bytes: [UInt8]) -> [UInt8] {
        let count = bytes.count
        var out = [UInt8](repeating: 0, count: count)
        var t1 = 0
        var t2 = (count + 1) / 2
        var s = 0
        while true {
            if s < count { out[s] = bytes[t1]; t1 += 1; s += 1 } else { break }
            if s < count { out[s] = bytes[t2]; t2 += 1; s += 1 } else { break }
        }
        return out
    }

    private static func levelSize(_ dimension: Int, level: Int, roundingMode: UInt8) -> Int {
        if level == 0 { return dimension }
        let shift = min(level, 30)
        if roundingMode == 0 {
            return max(1, dimension >> shift)
        }
        let step = 1 << shift
        return max(1, (dimension + step - 1) / step)
    }

    private static func numLevels(_ dimension: Int, roundingMode: UInt8) -> Int {
        var size = dimension
        var count = 1
        while size > 1 {
            size = roundingMode == 0 ? (size >> 1) : ((size + 1) >> 1)
            count += 1
        }
        return count
    }

    private static func tileChunkCount(width: Int, height: Int, tiles: TileDesc) -> Int? {
        switch tiles.levelMode {
        case 0:
            let nx = (width + tiles.width - 1) / tiles.width
            let ny = (height + tiles.height - 1) / tiles.height
            let (total, overflow) = nx.multipliedReportingOverflow(by: ny)
            return overflow ? nil : total
        case 1:
            let levels = numLevels(max(width, height), roundingMode: tiles.roundingMode)
            var total = 0
            for l in 0 ..< levels {
                let lw = levelSize(width, level: l, roundingMode: tiles.roundingMode)
                let lh = levelSize(height, level: l, roundingMode: tiles.roundingMode)
                let nx = (lw + tiles.width - 1) / tiles.width
                let ny = (lh + tiles.height - 1) / tiles.height
                let (prod, ov1) = nx.multipliedReportingOverflow(by: ny)
                if ov1 { return nil }
                let (sum, ov2) = total.addingReportingOverflow(prod)
                if ov2 || sum > 65536 { return nil }
                total = sum
            }
            return total
        case 2:
            let xLevels = numLevels(width, roundingMode: tiles.roundingMode)
            let yLevels = numLevels(height, roundingMode: tiles.roundingMode)
            var total = 0
            for ly in 0 ..< yLevels {
                let lh = levelSize(height, level: ly, roundingMode: tiles.roundingMode)
                let ny = (lh + tiles.height - 1) / tiles.height
                for lx in 0 ..< xLevels {
                    let lw = levelSize(width, level: lx, roundingMode: tiles.roundingMode)
                    let nx = (lw + tiles.width - 1) / tiles.width
                    let (prod, ov1) = nx.multipliedReportingOverflow(by: ny)
                    if ov1 { return nil }
                    let (sum, ov2) = total.addingReportingOverflow(prod)
                    if ov2 || sum > 65536 { return nil }
                    total = sum
                }
            }
            return total
        default:
            return nil
        }
    }

    private func readI32(_ bytes: [UInt8], at i: Int) -> Int32 {
        let u = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
        return Int32(bitPattern: u)
    }

    private func readU64(_ bytes: [UInt8], at i: Int) -> Int? {
        let lo = UInt64(bytes[i]) | UInt64(bytes[i + 1]) << 8 | UInt64(bytes[i + 2]) << 16 | UInt64(bytes[i + 3]) << 24
        let hi = UInt64(bytes[i + 4]) | UInt64(bytes[i + 5]) << 8 | UInt64(bytes[i + 6]) << 16 | UInt64(bytes[i + 7]) << 24
        let value = lo | (hi << 32)
        return value <= UInt64(Int.max) ? Int(value) : nil
    }
}
