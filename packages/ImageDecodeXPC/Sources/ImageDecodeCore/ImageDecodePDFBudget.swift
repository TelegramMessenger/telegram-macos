import Foundation
import ImageDecodeValidation
import TelegramRust

extension ImageDecodeWorkingSet {
    static let flateFactor = 1032

    @usableFromInline func measure(factor: Int, _ inflate: (_ limit: Int) -> (length: Int, consumed: Int, complete: Bool)) throws -> (length: Int, consumed: Int, complete: Bool) {
        let limit = remainingBytes / factor, measured = inflate(limit)
        guard !measured.complete || measured.length <= limit else { throw Failure.limit }
        return measured
    }

    public func reserve(structuresOf scan: ImageDecodePDFStreamScan, in data: Data, inflate: (_ structure: ImageDecodePDFStreamScan.Structure, _ limit: Int) -> (length: Int, consumed: Int, complete: Bool)) throws {
        let parsedObjectFactor = 256
        var structureEnd = 0
        for structure in scan.structures {
            guard structure.start >= structureEnd else { throw Failure.limit }
            switch structure.filter {
            case .none: continue
            case .other: throw Failure.limit
            case .flate:
                let measured = try measure(factor: parsedObjectFactor) { inflate(structure, $0) }
                structureEnd = structure.start + measured.consumed
                guard !scan.hides(within: structure.start ..< structureEnd) else { throw Failure.limit }
                let expanded = measured.complete ? measured.length : max(measured.length, ImageDecodePDFStreamScan.encodedBytes(structure, in: data) * Self.flateFactor)
                try reserve(expanded * parsedObjectFactor + 4096)
            }
        }
    }
}

@usableFromInline let streamKeys = [("Width", "W"), ("Height", "H"), ("BitsPerComponent", "BPC"), ("Filter", "F"), ("DecodeParms", "DP")]
@usableFromInline let parameterKeys = ["Predictor", "Columns", "Colors", "BitsPerComponent", "Rows", "EndOfBlock"]

public final class ImageDecodePDFBudget<Reader: ImageDecodePDFReader> where Reader.Content == Data {
    @usableFromInline let reader: Reader
    @usableFromInline let workingSet: ImageDecodeWorkingSet
    @usableFromInline let session: UInt64
    @usableFromInline var encodedStreams: [UInt: Data] = [:]
    @usableFromInline var opened: [Reader.Value] = []
    @usableFromInline var content: [Reader.Stream] = []
    public var contentStreams: [Reader.Stream] { content }
    public var glyphs = Set<UInt>(), groups = Set<UInt>()
    @usableFromInline var glyphLists = Set<UInt>()

    @inlinable public init(reader: Reader, workingSet: ImageDecodeWorkingSet, inputBytes: Int) {
        self.reader = reader
        self.workingSet = workingSet
        session = telegram_images_pdf_budget_open(UInt64(inputBytes), [], 0).object ?? 0
    }

    @inlinable deinit { _ = loom_bridge_free(session) }

    @inlinable public func reserve(structuresOf scan: ImageDecodePDFStreamScan, in data: Data) throws {
        try workingSet.reserve(structuresOf: scan, in: data) { reader.measure(data, offset: $0.start, limit: $1) }
    }

    @inlinable public func reserve(page: Reader.Dictionary, encodedStreams: [UInt: Data]) throws {
        self.encodedStreams = encodedStreams
        try run([.dictionary(page)])
    }

    @inlinable public func reserve(inlineImage stream: Reader.Stream, contentBytes: Int) throws {
        try run([.stream(stream), .integer(contentBytes)])
    }

    @inlinable func run(_ start: [Reader.Value]) throws {
        opened = []
        var message: [UInt8] = [1], asks = [UInt8](repeating: 0, count: 128)
        for value in start { append(value, to: &message) }
        while telegram_images_pdf_budget_step(session, message, message.count, &asks, asks.count) == TELEGRAM_RUST_DONE {
            message.removeAll(keepingCapacity: true)
            message.append(0)
            for offset in stride(from: 0, to: asks.count, by: 16) where asks[offset] != 0 {
                let argument = ImageDecodeBytes.i64(asks, offset + 8)
                switch asks[offset] {
                case 1: return
                case 2: try workingSet.reserve(argument)
                default: try answer(asks[offset], from: ImageDecodeBytes.i64(asks, offset) >> 8, opened.indices.contains(argument) ? opened[argument] : .missing, &message)
                }
            }
        }
        throw ImageDecodeWorkingSet.Failure.limit
    }

    @inlinable func answer(_ ask: UInt8, from start: Int, _ value: Reader.Value, _ message: inout [UInt8]) throws {
        switch (ask, value) {
        case let (3, .stream(stream)): content.append(stream)
        case let (4, .dictionary(dictionary)):
            reader.forEach(dictionary) { key, value in
                let isContent = isContent(key, of: dictionary)
                if key == "G", isContent, case let .stream(group) = value { groups.insert(reader.identity(group)) }
                if key == "CharProcs", case let .dictionary(list) = value, glyphLists.insert(reader.identity(list)).inserted {
                    reader.forEach(list) { if case let .stream(glyph) = $1 { glyphs.insert(reader.identity(glyph)) } }
                }
                append(value, key: isContent ? 1 : key == "Parent" ? 2 : 0, to: &message)
            }
        case let (5, .array(list)), let (6, .array(list)):
            for index in (start ..< reader.count(list)).prefix(256) { append(reader.value(list, index), names: ask == 6, to: &message) }
        case let (7, .stream(stream)):
            guard let dictionary = reader.dictionary(stream) else { return }
            append(.dictionary(dictionary), to: &message)
            append(encodedStreams[reader.identity(stream)].map { .integer($0.count) }, to: &message)
            for key in ["Subtype", "PatternType"] { append(reader.value(dictionary, key), names: key == "Subtype", to: &message) }
            for (key, alternate) in streamKeys { append(reader.value(dictionary, key) ?? reader.value(dictionary, alternate), names: key == "Filter", to: &message) }
        case let (8, .dictionary(dictionary)):
            for key in parameterKeys { append(reader.value(dictionary, key), to: &message) }
        case let (9, .dictionary(dictionary)):
            for key in ["Resources", "Parent"] { append(reader.value(dictionary, key), to: &message) }
        case let (10, .stream(stream)):
            guard let encoded = encodedStreams[reader.identity(stream)], !ImageDecodePDFStreamScan.hidesFilter(in: encoded) else { return }
            let measured = try workingSet.measure(factor: 2) { reader.measure(encoded, offset: 0, limit: $0) }
            if measured.complete { for number in [measured.length, measured.consumed] { append(.integer(number), to: &message) } }
        case let (11, .stream(stream)):
            guard let header = reader.imageContent(stream).flatMap(ImageDecodePDFImageHeader.init) else { return }
            for number in [header.width, header.height, header.bitsPerComponent] { append(.integer(number), to: &message) }
        default: throw ImageDecodeWorkingSet.Failure.limit
        }
    }

    @inlinable func isContent(_ key: String, of dictionary: Reader.Dictionary) -> Bool {
        if key == "G", case .name? = reader.value(dictionary, "S") { return true }
        return key == "Contents" || key == "CharProcs"
    }

    @inlinable func append(_ value: Reader.Value?, key: UInt8 = 0, names: Bool = false, to message: inout [UInt8]) {
        message.append(key)
        switch value {
        case nil: message.append(0)
        case .missing?: message.append(1)
        case .unreadable?: message.append(2)
        case .null?: message.append(3)
        case .string?, .real?: message.append(4)
        case let .boolean(flag)?: message.append(flag ? 6 : 5)
        case let .integer(number)?: message.append(7, number)
        case let .name(text)?:
            guard names else { return message.append(4) }
            guard let bytes = reader.bytes(text) else { return message.append(2) }
            message.append(8, bytes.count)
            message += bytes
        case let .dictionary(dictionary)?: message.append(9, Int(bitPattern: reader.identity(dictionary)), reader.count(dictionary), open(.dictionary(dictionary)))
        case let .array(list)?: message.append(10, 0, reader.count(list), open(.array(list)))
        case let .stream(stream)?: message.append(11, Int(bitPattern: reader.identity(stream)), 0, open(.stream(stream)))
        }
    }

    @inlinable func open(_ value: Reader.Value) -> Int {
        opened.append(value)
        return opened.count - 1
    }
}

extension [UInt8] {
    @usableFromInline mutating func append(_ kind: UInt8, _ number: Int) {
        append(kind)
        for shift in stride(from: 0, to: 64, by: 8) { append(UInt8(truncatingIfNeeded: number >> shift)) }
    }

    @usableFromInline mutating func append(_ kind: UInt8, _ identity: Int, _ count: Int, _ handle: Int) {
        append(kind, identity)
        for number in [count, handle] { for shift in stride(from: 0, to: 64, by: 8) { append(UInt8(truncatingIfNeeded: number >> shift)) } }
    }
}
