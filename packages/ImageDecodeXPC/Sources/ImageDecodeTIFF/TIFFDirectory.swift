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
    let range: Range<Int>

    init?(_ bytes: TIFFBytes, at offset: Int, room: Int = .max) {
        let word = bytes.offsetSize, countSize = bytes.isBigTIFF ? 8 : 2, entrySize = 4 + word * 2
        let available = min(room, bytes.bytes.count - offset)
        guard offset >= bytes.headerSize, available >= countSize + word,
              let count = bytes.integer(at: offset, size: countSize),
              count <= (available - countSize - word) / entrySize else { return nil }
        let start = offset + countSize, end = start + count * entrySize
        guard let next = bytes.integer(at: end, size: word) else { return nil }
        self.next = next
        range = offset ..< end + word
        for entry in stride(from: start, to: end, by: entrySize) {
            guard let number = bytes.integer(at: entry, size: 2), let tag = Tag(rawValue: number), fields[tag] == nil,
                  let type = bytes.integer(at: entry + 2, size: 2) else { continue }
            let size: Int
            switch tag {
            case .xResolution, .yResolution, .ycbcrCoefficients, .referenceBlackWhite:
                guard type == 5 else { continue }
                size = 8
            default:
                switch type {
                case 1, 7: size = 1
                case 3: size = 2
                case 4: size = 4
                case 16 where bytes.isBigTIFF: size = 8
                default: continue
                }
            }
            let slot = entry + 4 + word
            guard let count = bytes.integer(at: entry + 4, size: word),
                  let address = count <= word / size ? slot : bytes.integer(at: slot, size: word) else { return nil }
            if bytes.isBigTIFF {
                guard address <= bytes.bytes.count, count <= (bytes.bytes.count - address) / size else { return nil }
            }
            fields[tag] = Field(offset: address, count: count, size: size)
        }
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
    let offsetSize: Int
    var isBigTIFF: Bool { offsetSize == 8 }
    var headerSize: Int { offsetSize * 2 }

    static func offsetSize<Bytes: Collection>(in bytes: Bytes) -> Int? where Bytes.Element == UInt8 {
        if bytes.starts(with: [0x49, 0x49, 42, 0]) || bytes.starts(with: [0x4d, 0x4d, 0, 42]) { return 4 }
        if bytes.starts(with: [0x49, 0x49, 43, 0, 8, 0, 0, 0]) || bytes.starts(with: [0x4d, 0x4d, 0, 43, 0, 8, 0, 0]) { return 8 }
        return nil
    }

    init?(_ bytes: [UInt8], allowBigTIFF: Bool = false) {
        guard let size = Self.offsetSize(in: bytes), allowBigTIFF || size == 4, bytes.count >= size * 2 else { return nil }
        (self.bytes, isLittleEndian, offsetSize) = (bytes, bytes[0] == 0x49, size)
    }

    func integer(at offset: Int, size: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - size else { return nil }
        let value = (0 ..< size).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[isLittleEndian ? offset + size - 1 - $1 : offset + $1]) }
        return Int(exactly: value)
    }

    func directories() -> [Int]? {
        guard let first = integer(at: offsetSize, size: offsetSize), first != 0 else { return nil }
        var offsets: [Int] = [], visited = Set<Int>(), room = bytes.count, next = first
        while next != 0 {
            guard visited.count < ImageDecodeLimits.maximumFrames, visited.insert(next).inserted,
                  let directory = TIFFDirectory(self, at: next, room: room) else { return nil }
            room -= directory.range.count
            if (directory.value(.subfileType, in: self) ?? 0) & 5 == 0 { offsets.append(next) }
            next = directory.next
        }
        return offsets.isEmpty ? [first] : offsets
    }
}
