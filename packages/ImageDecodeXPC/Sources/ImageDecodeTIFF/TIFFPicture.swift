import Foundation
import ImageDecodeValidation

public struct TIFFPicture {
    private enum Model: Int {
        case white = 0
        case black = 1
        case rgb = 2
        case palette = 3
        case cmyk = 5
        case ycc = 6

        var channels: Int { self == .rgb || self == .ycc ? 3 : self == .cmyk ? 4 : 1 }
    }

    private enum Alpha {
        case associated
        case unassociated
    }

    private static let maximumRawBytes = 512 * 1024 * 1024
    private static let profileBytes = 8 * 1024 * 1024

    public let width: Int
    public let height: Int
    public let orientation: Int
    public let pageCount: Int
    public var hasAlpha: Bool { alpha != nil }
    private let file: TIFFBytes
    private let directory: TIFFDirectory
    private let model: Model
    private let alpha: Alpha?
    private let bits: Int
    private let samples: Int
    private let isPlanar: Bool
    private let compression: TIFFCompression
    private let isPredicted: Bool
    private let isTiled: Bool
    private let cell: (width: Int, height: Int)

    public init?(_ bytes: [UInt8], page: Int) {
        guard let file = TIFFBytes(bytes), let pages = file.directories(), page >= 0, page < pages.count, let directory = TIFFDirectory(file, at: pages.offsets[page]) else { return nil }
        func value(_ tag: TIFFDirectory.Tag, _ standard: Int? = nil) -> Int? { directory.fields[tag] == nil ? standard : directory.value(tag, in: file) }
        guard let width = value(.width), let height = value(.height), ImageDecodeLimits.validSource(width: width, height: height),
              let model = value(.photometric).flatMap(Model.init), let samples = value(.samplesPerPixel, 1), (model.channels ... 8).contains(samples),
              let depths = directory.values(.bitsPerSample, atMost: 8, in: file), let bits = (depths + [1]).first, [1, 2, 4, 8, 16].contains(bits), depths.allSatisfy({ $0 == bits }),
              model != .palette || bits <= 8,
              let formats = directory.values(.sampleFormat, atMost: 8, in: file), formats.allSatisfy({ [1, 2, 4].contains($0) }),
              let compression = value(.compression, 1).flatMap(TIFFCompression.init), let predictor = value(.predictor, 1),
              model != .ycc || compression == .jpeg, !compression.isFax || bits == 1 && samples == 1 && model.rawValue < 2,
              !compression.allowsPredictor || predictor == 1 || predictor == 2 && bits >= 8,
              let planar = value(.planarConfiguration, 1), (1 ... 2).contains(planar),
              let extra = directory.values(.extraSamples, atMost: 8, in: file), extra.isEmpty || extra.count == samples - model.channels else { return nil }
        if compression == .jpeg { guard bits == 8, samples == 1 || samples == 3, samples == model.channels, model != .palette, planar == 1 else { return nil } }
        switch extra.first ?? 0 {
        case 0: alpha = samples - model.channels == 1 ? .unassociated : nil
        case 1: alpha = .associated
        case 2: alpha = .unassociated
        default: return nil
        }
        isTiled = directory.fields[.tileWidth] != nil
        if isTiled {
            guard let tileWidth = value(.tileWidth), let tileHeight = value(.tileHeight), tileWidth > 0, tileHeight > 0, tileWidth % 16 == 0, tileHeight % 16 == 0,
                  ImageDecodeLimits.validSource(width: tileWidth, height: tileHeight) else { return nil }
            cell = (tileWidth, tileHeight)
        } else {
            guard let rows = value(.rowsPerStrip, height), rows > 0 else { return nil }
            cell = (width, min(rows, height))
        }
        guard directory.fields[isTiled ? .tileOffsets : .stripOffsets] != nil else { return nil }
        let turn = value(.orientation, 1) ?? 1
        orientation = (1 ... 8).contains(turn) ? turn : 1
        (self.width, self.height, self.file, self.directory, self.model, self.bits, self.samples, self.compression) = (width, height, file, directory, model, bits, compression == .jpeg ? 4 : samples, compression)
        (pageCount, isPlanar, isPredicted) = (pages.count, planar == 2 && samples > 1, compression.allowsPredictor && predictor == 2)
        guard directory.fields[isTiled ? .tileByteCounts : .stripByteCounts] != nil || hasOneCell else { return nil }
        guard columns * cell.width * bands * cell.height <= 2 * ImageDecodeLimits.maximumSourcePixels, rowBytes * planes * columns * height <= Self.maximumRawBytes, compression == .none || packedBytesFit() else { return nil }
    }

    private var rowBytes: Int { (cell.width * (isPlanar ? 1 : samples) * bits + 7) / 8 }
    private var columns: Int { (width + cell.width - 1) / cell.width }
    private var bands: Int { (height + cell.height - 1) / cell.height }
    private var planes: Int { isPlanar ? model.channels : 1 }

    private var hasOneCell: Bool { columns * bands * (isPlanar ? samples : 1) == 1 }

    private var isReversed: Bool { directory.value(.fillOrder, in: file) == 2 }

    public var correctedSize: (width: Double, height: Double)? {
        let isMetric = directory.value(.resolutionUnit, in: file) == 3
        guard var x = directory.ratio(.xResolution, in: file), var y = directory.ratio(.yResolution, in: file) else { return nil }
        if isMetric { (x, y) = ((x * 2.54).rounded(), (y * 2.54).rounded()) }
        guard x >= 1, y >= 1, x != y else { return nil }
        let side = Double(max(width, height)), stretched = Double(height) * x / y, scale = side / max(Double(width), stretched)
        return (Double(width) * scale, stretched * scale)
    }

    public var bufferBytes: Int {
        let copies: Int
        switch compression {
        case .none: copies = isReversed ? 1 : 0
        case .lzw, .packBits: copies = 1
        case .ccittRLE, .group3, .group4, .ccittRLEW, .deflate, .oldDeflate: copies = 3
        case .jpeg: copies = 5
        }
        let spare = compression.isDeflate ? 2 * TIFFCompression.spareBytes * planes * columns : 0, source = compression != .none && (isReversed || compression == .jpeg) ? file.bytes.count : 0
        let profile = directory.range(.profile, in: file).map { $0.count + Self.profileBytes } ?? 0
        return rowBytes * cell.height * planes * columns * copies + spare + source + profile + (width + cell.width) * 64
    }

    private func packedBytesFit() -> Bool {
        var room = file.bytes.count
        for index in 0 ..< columns * bands * (isPlanar ? samples : 1) {
            room -= packed(index).count
            if room < 0 { return false }
        }
        return true
    }

    private func packed(_ index: Int) -> Range<Int> {
        let end = file.bytes.count
        guard let offset = directory.value(isTiled ? .tileOffsets : .stripOffsets, at: index, in: file), offset < end else { return end ..< end }
        var count = compression == .none ? rowBytes * cell.height : directory.value(isTiled ? .tileByteCounts : .stripByteCounts, at: index, in: file) ?? 0
        if count == 0, hasOneCell { count = max(0, end - 8 - directory.size) }
        return offset ..< offset + min(count, end - offset)
    }

    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isTurned: Bool, isCancelled: () -> Bool, jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8]? {
        let side = max(width, height)
        guard (1 ... side).contains(targetWidth), (1 ... side).contains(targetHeight), let painter = painter() else { return nil }
        let reduced = (width: min(width, targetWidth), height: min(height, targetHeight))
        var scaler = TIFFScaler(from: (width, height), to: reduced)
        var line = [UInt8](repeating: 0, count: rowBytes), values = [UInt16](repeating: 0, count: cell.width * samples), row = [UInt8](repeating: 0, count: width * 4)
        let reversed = isReversed ? (0 ... 255).map { value in (0 ..< 8).reduce(UInt8(0)) { $0 << 1 | UInt8(value >> $1 & 1) } } : []
        let isDirect = !isPlanar && (bits == 8 || bits < 8 && samples == 1)
        var isBlank = false
        for band in 0 ..< bands {
            var cells: [(bytes: [UInt8], range: Range<Int>)] = []
            for column in 0 ..< columns {
                for plane in 0 ..< planes {
                    if isCancelled() { return nil }
                    let range = packed((plane * bands + band) * columns + column)
                    if compression == .none, reversed.isEmpty {
                        cells.append((file.bytes, range))
                    } else {
                        let bytes = expanded(range, reversed: reversed, isCancelled: isCancelled, jpeg: jpeg)
                        if isCancelled() { return nil }
                        cells.append((bytes, 0 ..< bytes.count))
                    }
                }
            }
            for y in 0 ..< min(cell.height, height - band * cell.height) {
                if y & 63 == 0, isCancelled() { return nil }
                let wasBlank = isBlank
                isBlank = cells.allSatisfy { $0.range.count <= y * rowBytes }
                if isBlank, wasBlank {
                    scaler.append(row)
                    continue
                }
                for column in 0 ..< columns {
                    let start = column * cell.width, count = min(cell.width, width - start)
                    for plane in 0 ..< planes {
                        let (bytes, range) = cells[column * planes + plane], from = min(range.upperBound, range.lowerBound + y * rowBytes), length = min(rowBytes, range.upperBound - from)
                        if isDirect, !isPredicted, length == rowBytes {
                            painter.paint(bytes, from: from, bits: bits, count: count, into: &row, at: start * 4)
                            continue
                        }
                        line.replaceSubrange(0 ..< length, with: bytes[from ..< from + length])
                        for index in length ..< rowBytes { line[index] = 0 }
                        if isPredicted { undoPrediction(&line) }
                        if isDirect {
                            painter.paint(line, from: 0, bits: bits, count: count, into: &row, at: start * 4)
                        } else {
                            unpack(line, count: count, plane: plane, into: &values)
                        }
                    }
                    if !isDirect { painter.paint(values, count: count, into: &row, at: start * 4) }
                }
                scaler.append(row)
            }
        }
        let pixels = scaler.enlarged(to: (targetWidth, targetHeight))
        return isTurned ? turned(pixels, width: targetWidth, height: targetHeight) : pixels
    }

    private func expanded(_ range: Range<Int>, reversed: [UInt8], isCancelled: () -> Bool, jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8] {
        guard !range.isEmpty else { return [] }
        if compression == .jpeg { return joined(range, jpeg) ?? [] }
        let source = reversed.isEmpty ? file.bytes : file.bytes[range].map { reversed[Int($0)] }, range = reversed.isEmpty ? range : 0 ..< range.count
        if compression == .none { return source }
        guard compression.isFax else { return compression.expanded(source, in: range, size: rowBytes * cell.height, isCancelled: isCancelled) }
        var fax = TIFFFax(source, in: range, width: cell.width)
        return fax.rows(cell.height, compression: compression, isCompared: (directory.value(.faxOptions, in: file) ?? 0) & 1 != 0, isCancelled: isCancelled)
    }

    private func joined(_ range: Range<Int>, _ jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8]? {
        guard range.count > 4, file.bytes[range].starts(with: [0xff, 0xd8]) else { return nil }
        let marker: [UInt8] = [0xff, 0xd8, 0xff, 0xee, 0, 14, 0x41, 0x64, 0x6f, 0x62, 0x65, 0, 100, 0, 0, 0, 0, model == .ycc ? 1 : 0]
        let tables = directory.range(.jpegTables, in: file).map { file.bytes[$0.prefix(4096)].dropFirst(2).dropLast(2) } ?? []
        var picture = marker
        picture += tables
        picture += file.bytes[range.dropFirst(2)]
        guard let header = ImageDecodeFileHeader(Data(picture)), header.width == cell.width, header.height <= cell.height else { return nil }
        header.hideBlocks(in: &picture, exceptFirstEXIF: false)
        return jpeg(picture, header.width, header.height)
    }

    private func undoPrediction(_ line: inout [UInt8]) {
        let step = isPlanar ? 1 : samples
        if bits == 8 {
            guard step < line.count else { return }
            for channel in 0 ..< step {
                var sum: UInt8 = 0
                for index in stride(from: channel, to: line.count, by: step) {
                    sum &+= line[index]
                    line[index] = sum
                }
            }
        } else {
            let low = file.isLittleEndian ? 0 : 1
            for index in stride(from: step * 2, to: line.count - 1, by: 2) {
                let sum = UInt16(line[index + low]) + UInt16(line[index - step * 2 + low])
                line[index + low] = UInt8(truncatingIfNeeded: sum)
                line[index + 1 - low] = line[index + 1 - low] &+ line[index - step * 2 + 1 - low] &+ UInt8(sum >> 8)
            }
        }
    }

    private func unpack(_ line: [UInt8], count: Int, plane: Int, into values: inout [UInt16]) {
        let step = isPlanar ? samples : 1, total = isPlanar ? count : count * samples
        switch bits {
        case 8:
            for index in 0 ..< total { values[plane + index * step] = UInt16(line[index]) }
        case 16:
            let low = file.isLittleEndian ? 0 : 1
            for index in 0 ..< total { values[plane + index * step] = UInt16(line[index * 2 + 1 - low]) << 8 | UInt16(line[index * 2 + low]) }
        default:
            let mask = UInt8(1 << bits - 1), highest = 8 - bits
            var place = 0, shift = highest
            for index in 0 ..< total {
                values[plane + index * step] = UInt16(line[place] >> UInt8(truncatingIfNeeded: shift) & mask)
                if shift == 0 { (place, shift) = (place + 1, highest) } else { shift -= bits }
            }
        }
    }

    private func painter() -> TIFFPainter? {
        let levels = 1 << bits, range = directory.range(.profile, in: file)
        func profile(_ levels: Int) -> TIFFProfile? { range.flatMap { TIFFProfile(file.bytes[$0], levels: levels) } }
        let highest = levels - 1, scale = (0 ..< levels).map { level -> UInt8 in UInt8((level * 510 + highest) / (2 * highest)) }
        let blend: TIFFPainter.Blend = isPlanar || alpha == nil ? .opaque : alpha == .associated ? .associated : .unassociated
        let colors: TIFFPainter.Colors
        switch model {
        case .white, .black:
            let profile = profile(levels), tones = profile?.channels == 1 ? (0 ..< levels).map { profile?.gray($0) ?? 0 } : scale
            colors = .table((model == .white && (samples == 1 || compression == .jpeg) ? tones.reversed() : tones).map { SIMD3(repeating: $0) })
        case .palette:
            guard let map = directory.values(.colorMap, atMost: 3 * levels, in: file), map.count == 3 * levels, map.allSatisfy({ $0 <= 65535 }) else { return nil }
            let profile = profile(65536).flatMap { $0.channels == 3 ? $0 : nil }
            colors = .table((0 ..< levels).map { index in
                let (red, green, blue) = (map[index], map[index + levels], map[index + 2 * levels])
                return profile?.color(red, green, blue) ?? SIMD3(UInt8((red + 128) / 257), UInt8((green + 128) / 257), UInt8((blue + 128) / 257))
            })
        case .rgb, .ycc: colors = profile(levels).flatMap { $0.channels == 3 ? .profile($0) : nil } ?? .rgb
        case .cmyk: colors = .cmyk
        }
        return TIFFPainter(colors: colors, blend: blend, samples: samples, channels: model.channels, scale: scale)
    }

    private func turned(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8] {
        guard orientation > 1 else { return pixels }
        let swaps = orientation > 4, size = swaps ? (height, width) : (width, height)
        let mirrorsX = [2, 3, 7, 8].contains(orientation), mirrorsY = [3, 4, 6, 7].contains(orientation)
        var result: [UInt8] = []
        result.reserveCapacity(pixels.count)
        for y in 0 ..< size.1 {
            for x in 0 ..< size.0 {
                let column = swaps ? y : x, line = swaps ? x : y
                let start = ((mirrorsY ? height - 1 - line : line) * width + (mirrorsX ? width - 1 - column : column)) * 4
                for channel in 0 ..< 4 { result.append(pixels[start + channel]) }
            }
        }
        return result
    }
}
