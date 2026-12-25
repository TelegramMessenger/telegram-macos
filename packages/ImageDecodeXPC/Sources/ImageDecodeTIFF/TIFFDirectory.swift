import ImageDecodeValidation

struct TIFFDirectory {
    enum Tag: Int {
        case subfileType = 254
        case width = 256
        case height = 257
        case bitsPerSample = 258
        case compression = 259
        case photometric = 262
        case fillOrder = 266
        case stripOffsets = 273
        case orientation = 274
        case samplesPerPixel = 277
        case rowsPerStrip = 278
        case stripByteCounts = 279
        case xResolution = 282
        case yResolution = 283
        case planarConfiguration = 284
        case faxOptions = 292
        case resolutionUnit = 296
        case predictor = 317
        case colorMap = 320
        case tileWidth = 322
        case tileHeight = 323
        case tileOffsets = 324
        case tileByteCounts = 325
        case extraSamples = 338
        case sampleFormat = 339
        case jpegTables = 347
        case ycbcrCoefficients = 529
        case ycbcrSubSampling = 530
        case referenceBlackWhite = 532
        case profile = 34675
    }

    struct Field {
        let offset: Int
        let count: Int
        let size: Int
    }

    private(set) var fields: [Tag: Field] = [:]
    let next: Int
    let size: Int

    init?(_ bytes: TIFFBytes, at offset: Int) {
        guard let count = bytes.integer(at: offset, size: 2), let next = bytes.integer(at: offset + 2 + count * 12, size: 4) else { return nil }
        (self.next, size) = (next, 6 + count * 12)
        for entry in stride(from: offset + 2, to: offset + 2 + count * 12, by: 12) {
            guard let number = bytes.integer(at: entry, size: 2), let tag = Tag(rawValue: number), fields[tag] == nil, let type = bytes.integer(at: entry + 2, size: 2),
                  let size = (tag == .xResolution || tag == .yResolution || tag == .ycbcrCoefficients || tag == .referenceBlackWhite ? [5: 8] : [1: 1, 3: 2, 4: 4, 7: 1])[type], let count = bytes.integer(at: entry + 4, size: 4),
                  let start = count <= 4 / size ? entry + 8 : bytes.integer(at: entry + 8, size: 4) else { continue }
            fields[tag] = Field(offset: start, count: count, size: size)
        }
    }

    static func size(_ bytes: TIFFBytes, at offset: Int) -> Int? {
        bytes.integer(at: offset, size: 2).map { 6 + $0 * 12 }
    }

    func value(_ tag: Tag, at index: Int = 0, in bytes: TIFFBytes) -> Int? {
        guard let field = fields[tag], index < field.count else { return nil }
        return bytes.integer(at: field.offset + index * field.size, size: field.size)
    }

    func ratio(_ tag: Tag, in bytes: TIFFBytes) -> Double? {
        guard let field = fields[tag], field.count > 0, let value = bytes.integer(at: field.offset, size: 4), let divisor = bytes.integer(at: field.offset + 4, size: 4), divisor > 0 else { return nil }
        return Double(value) / Double(divisor)
    }

    func ratios(_ tag: Tag, count: Int, in bytes: TIFFBytes) -> [Double]? {
        guard let field = fields[tag], field.count == count, field.size == 8 else { return nil }
        var result: [Double] = []
        result.reserveCapacity(count)
        for index in 0 ..< count {
            let base = field.offset + index * 8
            guard let value = bytes.integer(at: base, size: 4), let divisor = bytes.integer(at: base + 4, size: 4), divisor > 0 else { return nil }
            result.append(Double(value) / Double(divisor))
        }
        return result
    }

    func range(_ tag: Tag, in bytes: TIFFBytes) -> Range<Int>? {
        guard let field = fields[tag], field.size == 1, field.offset <= bytes.bytes.count - field.count else { return nil }
        return field.offset ..< field.offset + field.count
    }

    func values(_ tag: Tag, atMost limit: Int, in bytes: TIFFBytes) -> [Int]? {
        guard let field = fields[tag] else { return [] }
        let values = (0 ..< min(field.count, limit)).compactMap { value(tag, at: $0, in: bytes) }
        return values.count == field.count ? values : nil
    }
}

struct TIFFBytes {
    let bytes: [UInt8]
    let isLittleEndian: Bool

    init?(_ bytes: [UInt8]) {
        guard bytes.count >= 8, bytes.starts(with: [0x49, 0x49, 42, 0]) || bytes.starts(with: [0x4d, 0x4d, 0, 42]) else { return nil }
        (self.bytes, isLittleEndian) = (bytes, bytes[0] == 0x49)
    }

    func integer(at offset: Int, size: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - size else { return nil }
        return (0 ..< size).reduce(0) { $0 << 8 | Int(bytes[isLittleEndian ? offset + size - 1 - $1 : offset + $1]) }
    }

    func directories() -> (offsets: [Int], count: Int)? {
        var offsets: [Int] = [], skipped = 0, room = bytes.count, next = integer(at: 4, size: 4) ?? 0
        while next != 0 {
            guard offsets.count < ImageDecodeLimits.maximumFrames, let size = TIFFDirectory.size(self, at: next), size <= room, let directory = TIFFDirectory(self, at: next) else { return nil }
            room -= size
            offsets.append(next)
            if (directory.value(.subfileType, in: self) ?? 0) & 5 != 0 { skipped += 1 }
            next = directory.next
        }
        return offsets.isEmpty ? nil : (offsets, max(1, offsets.count - skipped))
    }
}
