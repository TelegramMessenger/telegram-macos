import Foundation
import ImageDecodeValidation
import PictureCompression

public protocol RowPicture {
    var width: Int { get }
    var height: Int { get }
    var orientation: Int { get }
    var hasAlpha: Bool { get }
    var bufferBytes: Int { get }
    var correctedSize: (width: Double, height: Double)? { get }
}

public extension RowPicture {
    var correctedSize: (width: Double, height: Double)? { nil }
}

public struct TIFFPicture: RowPicture {
    private enum Model: Int {
        case white = 0
        case black = 1
        case rgb = 2
        case palette = 3
        case cmyk = 5
        case ycc = 6
        case cieLab = 8
        case iccLab = 9

        var isLab: Bool { self == .cieLab || self == .iccLab }
        var channels: Int { self == .rgb || self == .ycc || isLab ? 3 : self == .cmyk ? 4 : 1 }
    }

    private enum Alpha {
        case associated
        case unassociated
    }

    static let maximumRawBytes = 512 * 1024 * 1024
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
    private let isFloat: Bool
    private let isPlanar: Bool
    private let compression: TIFFCompression
    private let predictor: Int
    private let isTiled: Bool
    private let cell: (width: Int, height: Int)
    private let ycbcr: TIFFYCbCr?

    public static func matches(_ data: Data) -> Bool { TIFFBytes.offsetSize(in: data) != nil }

    public init?(_ bytes: [UInt8], page: Int) {
        guard let file = TIFFBytes(bytes, allowBigTIFF: true), let pages = file.directories(), page >= 0, page < pages.count, let directory = TIFFDirectory(file, at: pages[page]) else { return nil }
        func value(_ tag: TIFFDirectory.Tag, _ standard: Int? = nil) -> Int? { directory.fields[tag] == nil ? standard : directory.value(tag, in: file) }
        guard let width = value(.width), let height = value(.height), ImageDecodeLimits.validSource(width: width, height: height),
              let model = value(.photometric).flatMap(Model.init), let samples = value(.samplesPerPixel, 1), (model.channels ... 8).contains(samples),
              let depths = directory.values(.bitsPerSample, atMost: 8, in: file), let bits = (depths + [1]).first, [1, 2, 4, 8, 12, 16, 32].contains(bits), depths.allSatisfy({ $0 == bits }),
              model != .palette || bits <= 8,
              let formats = directory.values(.sampleFormat, atMost: 8, in: file),
              let compression = value(.compression, 1).flatMap(TIFFCompression.init), let rawPredictor = value(.predictor, 1),
              !model.isLab || bits >= 8 && samples == 3 && compression != .jpeg,
              !compression.isFax || bits == 1 && samples == 1 && model.rawValue < 2,
              let planar = value(.planarConfiguration, 1), (1 ... 2).contains(planar),
              let extra = directory.values(.extraSamples, atMost: 8, in: file), extra.isEmpty || extra.count == samples - model.channels else { return nil }
        let isFloat = formats.first == 3
        if isFloat || bits == 32 {
            guard formats.allSatisfy({ isFloat ? $0 == 3 : ($0 == 1 || $0 == 4) }), bits == 16 || bits == 32,
                  model != .palette, model != .ycc, !model.isLab, compression != .jpeg, !compression.isFax else { return nil }
        } else if bits == 12 {
            guard model == .white || model == .black || model == .rgb, samples == model.channels,
                  formats.allSatisfy({ $0 == 1 }), rawPredictor == 1 else { return nil }
        } else {
            guard formats.allSatisfy({ [1, 2, 4].contains($0) }) else { return nil }
        }
        var ycbcr: TIFFYCbCr?
        if model == .ycc {
            if compression == .jpeg {
                guard bits == 8, samples == 3, planar == 1 else { return nil }
            } else {
                guard !compression.isFax, bits == 8, samples == 3, extra.isEmpty, let ycc = TIFFYCbCr(directory: directory, file: file) else { return nil }
                ycbcr = ycc
            }
        }
        if compression == .jpeg { guard bits == 8, samples == 1 || samples == 3, samples == model.channels, model != .palette, planar == 1 else { return nil } }
        let isPlanar = planar == 2 && samples > 1
        if compression.allowsPredictor {
            switch rawPredictor {
            case 1: break
            case 2: guard !isFloat, bits >= 8, ycbcr == nil || isPlanar || (ycbcr?.subX == 1 && ycbcr?.subY == 1) else { return nil }
            case 3: guard isFloat else { return nil }
            default: return nil
            }
        }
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
        if let ycc = ycbcr, !isTiled, (height + cell.height - 1) / cell.height > 1 { guard cell.height % ycc.subY == 0 else { return nil } }
        guard directory.fields[isTiled ? .tileOffsets : .stripOffsets] != nil else { return nil }
        let turn = value(.orientation, 1) ?? 1
        orientation = (1 ... 8).contains(turn) ? turn : 1
        (self.width, self.height, self.file, self.directory, self.model, self.bits, self.samples, self.compression) = (width, height, file, directory, model, bits, compression == .jpeg ? 4 : samples, compression)
        (pageCount, self.isFloat, self.isPlanar, self.predictor, self.ycbcr) = (pages.count, isFloat, isPlanar, compression.allowsPredictor ? rawPredictor : 1, ycbcr)
        guard directory.fields[isTiled ? .tileByteCounts : .stripByteCounts] != nil || hasOneCell else { return nil }
        let totalRows = isTiled ? bands * cell.height : height
        let rawBytes = max(rowBytes * planes * columns * totalRows, ycbcr.map { ycc in
            let tail = isTiled ? cell.height : height - (bands - 1) * cell.height
            return columns * ((bands - 1) * ycc.totalCellBytes(cellWidth: cell.width, cellRows: cell.height, isPlanar: isPlanar)
                + ycc.totalCellBytes(cellWidth: cell.width, cellRows: tail, isPlanar: isPlanar))
        } ?? 0)
        guard columns * cell.width * bands * cell.height <= 2 * ImageDecodeLimits.maximumSourcePixels,
              rawBytes <= Self.maximumRawBytes,
              packedBytesFit() else { return nil }
    }

    private var rowBytes: Int { (cell.width * (isPlanar && ycbcr == nil ? 1 : samples) * bits + 7) / 8 }
    private var columns: Int { (width + cell.width - 1) / cell.width }
    private var bands: Int { (height + cell.height - 1) / cell.height }
    private var planes: Int { isPlanar && ycbcr == nil ? model.channels : 1 }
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
        case .packBits: copies = 1
        case .lzw: copies = 2
        case .ccittRLE, .group3, .group4, .ccittRLEW, .deflate, .oldDeflate: copies = 3
        case .jpeg: copies = 5
        }
        let spare = compression.isDeflate ? 2 * TIFFCompression.spareBytes * (isPlanar ? model.channels : 1) * columns : 0
        let source = compression != .none && (isReversed || compression == .jpeg) ? file.bytes.count : 0
        let profile = directory.range(.profile, in: file).map { $0.count + Self.profileBytes } ?? 0
        let rawBand = ycbcr.map { $0.totalCellBytes(cellWidth: cell.width, cellRows: cell.height, isPlanar: isPlanar) * columns } ?? rowBytes * planes * cell.height * columns
        let expandedBand = ycbcr != nil ? rowBytes * cell.height * columns : 0
        return rawBand * copies + expandedBand + spare + source + profile + (width + cell.width) * 64 + (predictor == 3 ? rowBytes : 0)
    }

    private func packedBytesFit() -> Bool {
        if compression == .none && !file.isBigTIFF { return true }
        var room = file.bytes.count
        for index in 0 ..< columns * bands * (isPlanar ? samples : 1) {
            let range = packed(index, rawBytes: rowBytes * cell.height)
            if file.isBigTIFF && range.isEmpty { return false }
            room -= range.count
            if room < 0 { return false }
        }
        return true
    }

    private func packed(_ index: Int, rawBytes: Int) -> Range<Int> {
        let end = file.bytes.count
        guard let offset = directory.value(isTiled ? .tileOffsets : .stripOffsets, at: index, in: file), offset < end else { return end ..< end }
        if compression == .none && !file.isBigTIFF { return offset ..< offset + min(rawBytes, end - offset) }
        var count = directory.value(isTiled ? .tileByteCounts : .stripByteCounts, at: index, in: file) ?? 0
        if file.isBigTIFF {
            guard offset >= file.headerSize, count > 0, count <= end - offset,
                  !directory.range.overlaps(offset ..< offset + count) else { return end ..< end }
        } else if count == 0, hasOneCell {
            count = max(0, end - file.headerSize - directory.range.count)
        }
        return offset ..< offset + min(count, end - offset)
    }

    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isTurned: Bool, isCancelled: () -> Bool, jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8]? {
        let side = max(width, height)
        guard (1 ... side).contains(targetWidth), (1 ... side).contains(targetHeight), let painter = painter() else { return nil }
        let reduced = (width: min(width, targetWidth), height: min(height, targetHeight))
        var scaler = TIFFScaler(from: (width, height), to: reduced)
        let isDirect = ycbcr != nil || !isPlanar && (bits == 8 || bits < 8 && samples == 1)
        let isPredicted = ycbcr == nil && predictor > 1
        var line = [UInt8](repeating: 0, count: rowBytes), scratch = predictor == 3 ? [UInt8](repeating: 0, count: rowBytes) : []
        var values = isDirect ? [] : [UInt16](repeating: 0, count: cell.width * samples), row = [UInt8](repeating: 0, count: width * 4)
        let reversed = isReversed ? (0 ... 255).map { value in (0 ..< 8).reduce(UInt8(0)) { $0 << 1 | UInt8(value >> $1 & 1) } } : []
        var isBlank = false
        func cellData(band: Int, column: Int, plane: Int, size: Int) -> (bytes: [UInt8], range: Range<Int>)? {
            if isCancelled() { return nil }
            let range = packed((plane * bands + band) * columns + column, rawBytes: size)
            if compression == .none, reversed.isEmpty { return (file.bytes, range) }
            let bytes = expanded(range, size: size, reversed: reversed, isCancelled: isCancelled, jpeg: jpeg)
            return isCancelled() ? nil : (bytes, 0 ..< bytes.count)
        }
        for band in 0 ..< bands {
            let visibleRows = min(cell.height, height - band * cell.height)
            var cells: [(bytes: [UInt8], range: Range<Int>)] = []
            for column in 0 ..< columns {
                if let ycbcr {
                    let rows = isTiled ? cell.height : visibleRows
                    var loaded: [(bytes: [UInt8], range: Range<Int>)] = []
                    for plane in 0 ..< (isPlanar ? 3 : 1) {
                        guard let data = cellData(band: band, column: column, plane: plane, size: ycbcr.cellBytes(cellWidth: cell.width, cellRows: rows, plane: plane, isPlanar: isPlanar)) else { return nil }
                        loaded.append(data)
                    }
                    let bytes = ycbcr.expand(loaded, cellWidth: cell.width, cellRows: rows, isPlanar: isPlanar, isPredicted: predictor == 2)
                    cells.append((bytes, 0 ..< bytes.count))
                } else {
                    for plane in 0 ..< planes {
                        guard let data = cellData(band: band, column: column, plane: plane, size: rowBytes * cell.height) else { return nil }
                        cells.append(data)
                    }
                }
            }
            for y in 0 ..< visibleRows {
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
                        if isPredicted {
                            Self.undoPrediction(&line, scratch: &scratch, bits: bits, step: isPlanar ? 1 : samples, floatingPoint: predictor == 3, littleEndian: file.isLittleEndian)
                        }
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
        return isTurned ? TIFFScaler.turned(pixels, width: targetWidth, height: targetHeight, orientation: orientation) : pixels
    }

    private func expanded(_ range: Range<Int>, size: Int, reversed: [UInt8], isCancelled: () -> Bool, jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8] {
        guard !range.isEmpty else { return [] }
        if compression == .jpeg { return joined(range, jpeg) ?? [] }
        let source = reversed.isEmpty ? file.bytes : file.bytes[range].map { reversed[Int($0)] }, range = reversed.isEmpty ? range : 0 ..< range.count
        if compression == .none { return source }
        guard compression.isFax else { return compression.expanded(source, in: range, size: size, isCancelled: isCancelled) }
        var fax = FaxReader(source, in: range, width: cell.width)
        let layout: FaxReader.Layout = compression == .group4 ? .compared : compression == .group3 ? .lines(isCompared: (directory.value(.faxOptions, in: file) ?? 0) & 1 != 0) : .plain
        return fax.rows(cell.height, layout, alignment: compression == .ccittRLEW ? 16 : compression == .ccittRLE ? 8 : 1, isCancelled: isCancelled)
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

    static func undoBytes(_ bytes: inout [UInt8], count: Int, step: Int) {
        guard step < count else { return }
        for index in step ..< count { bytes[index] &+= bytes[index - step] }
    }

    static func undoPrediction(_ line: inout [UInt8], scratch: inout [UInt8], bits: Int, step: Int, floatingPoint: Bool, littleEndian: Bool) {
        if floatingPoint {
            let bytesPerSample = bits / 8
            guard line.count % bytesPerSample == 0 else { return }
            Self.undoBytes(&line, count: line.count, step: step)
            let count = line.count / bytesPerSample
            for plane in 0 ..< bytesPerSample {
                let base = plane * count, offset = littleEndian ? bytesPerSample - 1 - plane : plane
                for sample in 0 ..< count { scratch[sample * bytesPerSample + offset] = line[base + sample] }
            }
            swap(&line, &scratch)
        } else if bits == 8 {
            Self.undoBytes(&line, count: line.count, step: step)
        } else if bits == 16 {
            let low = littleEndian ? 0 : 1
            for index in stride(from: step * 2, to: line.count - 1, by: 2) {
                let sum = UInt16(line[index + low]) + UInt16(line[index - step * 2 + low])
                line[index + low] = UInt8(truncatingIfNeeded: sum)
                line[index + 1 - low] = line[index + 1 - low] &+ line[index - step * 2 + 1 - low] &+ UInt8(sum >> 8)
            }
        } else if bits == 32 {
            let strideBytes = step * 4
            guard strideBytes < line.count else { return }
            for index in stride(from: strideBytes, to: line.count - 3, by: 4) {
                let sum = TIFFFloat.readUInt32(line, at: index - strideBytes, isLittleEndian: littleEndian)
                    &+ TIFFFloat.readUInt32(line, at: index, isLittleEndian: littleEndian)
                for byte in 0 ..< 4 { line[index + (littleEndian ? byte : 3 - byte)] = UInt8(truncatingIfNeeded: sum >> (byte * 8)) }
            }
        }
    }

    private func unpack(_ line: [UInt8], count: Int, plane: Int, into values: inout [UInt16]) {
        let step = isPlanar ? samples : 1, total = isPlanar ? count : count * samples
        switch bits {
        case 8:
            for index in 0 ..< total { values[plane + index * step] = UInt16(line[index]) }
        case 12:
            for index in 0 ..< total {
                let offset = index * 3 / 2
                let pair = UInt16(line[offset]) << 8 | UInt16(line[offset + 1])
                values[plane + index * step] = index.isMultiple(of: 2) ? pair >> 4 : pair & 0x0fff
            }
        case 16:
            let low = file.isLittleEndian ? 0 : 1
            for index in 0 ..< total {
                let raw = UInt16(line[index * 2 + 1 - low]) << 8 | UInt16(line[index * 2 + low])
                values[plane + index * step] = isFloat ? TIFFFloat.uint16(TIFFFloat.halfToFloat(raw)) : raw
            }
        case 32:
            for index in 0 ..< total {
                let raw = TIFFFloat.readUInt32(line, at: index * 4, isLittleEndian: file.isLittleEndian)
                values[plane + index * step] = isFloat ? TIFFFloat.uint16(Float(bitPattern: raw)) : TIFFFloat.uint16(raw)
            }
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
        let levels = 1 << min(bits, 16), range = directory.range(.profile, in: file)
        func profile(_ levels: Int, keepsStandard: Bool = false) -> TIFFProfile? { range.flatMap { TIFFProfile(file.bytes[$0], levels: levels, keepsStandard: keepsStandard) } }
        let highest = levels - 1, scale = (0 ..< levels).map { level -> UInt8 in UInt8((level * 510 + highest) / (2 * highest)) }
        let blend: TIFFPainter.Blend = isPlanar || alpha == nil ? .opaque : alpha == .associated ? .associated : .unassociated
        let colors: TIFFPainter.Colors
        switch model {
        case .white, .black:
            let grayProfile = profile(levels).flatMap { $0.channels == 1 ? $0 : nil }
            if let grayProfile, blend == .associated {
                colors = .profile(grayProfile)
            } else {
                let tones = grayProfile.map { profile in (0 ..< levels).map { profile.grayColor($0) } } ?? scale.map { SIMD3(repeating: $0) }
                colors = .table(model == .white && (samples == 1 || compression == .jpeg) ? tones.reversed() : tones)
            }
        case .palette:
            guard let map = directory.values(.colorMap, atMost: 3 * levels, in: file), map.count == 3 * levels, map.allSatisfy({ $0 <= 65535 }) else { return nil }
            let profile = profile(65536).flatMap { $0.channels == 3 ? $0 : nil }
            colors = .table((0 ..< levels).map { index in
                let (red, green, blue) = (map[index], map[index + levels], map[index + 2 * levels])
                return profile?.color(red, green, blue) ?? SIMD3(UInt8((red + 128) / 257), UInt8((green + 128) / 257), UInt8((blue + 128) / 257))
            })
        case .rgb:
            colors = profile(levels, keepsStandard: isFloat).flatMap { $0.channels == 3 ? .profile($0) : nil } ?? (isFloat ? .linear : .rgb)
        case .ycc:
            colors = profile(levels).flatMap { $0.channels == 3 ? .profile($0) : nil } ?? .rgb
        case .cmyk: colors = .cmyk(range.flatMap { TIFFCMYK(file.bytes[$0], levels: levels) })
        case .cieLab, .iccLab: colors = .lab(TIFFLab(levels: levels, encoding: model == .cieLab ? .cie : .icc))
        }
        return TIFFPainter(colors: colors, blend: blend, samples: samples, channels: model.channels, scale: scale)
    }
}
