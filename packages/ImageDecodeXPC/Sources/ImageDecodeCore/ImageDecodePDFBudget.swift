import Foundation
import ImageDecodeValidation

extension ImageDecodeWorkingSet {
    static let flateFactor = 1032

    func measure(factor: Int, _ inflate: (_ limit: Int) -> (length: Int, consumed: Int, complete: Bool)) throws -> (length: Int, consumed: Int, complete: Bool) {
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

public final class ImageDecodePDFBudget<Reader: ImageDecodePDFReader> where Reader.Content == Data {
    private typealias Match = ImageDecodePDFPageMatch<Reader>
    private static var flateFactor: Int { ImageDecodeWorkingSet.flateFactor }

    private let reader: Reader
    private let workingSet: ImageDecodeWorkingSet
    private let inputBytes: Int
    private var encodedStreams: [UInt: Data] = [:]
    private var dictionaries = Set<UInt>()
    private var contentDictionaries = Set<UInt>()
    private var contentIdentities = Set<UInt>()
    private var streams = Set<UInt>()
    public private(set) var contentStreams: [Reader.Stream] = []
    private var objects = 0

    public init(reader: Reader, workingSet: ImageDecodeWorkingSet, inputBytes: Int) {
        self.reader = reader
        self.workingSet = workingSet
        self.inputBytes = inputBytes
    }

    public func reserve(structuresOf scan: ImageDecodePDFStreamScan, in data: Data) throws {
        try workingSet.reserve(structuresOf: scan, in: data) { reader.measure(data, offset: $0.start, limit: $1) }
    }

    public func reserve(page: Reader.Dictionary, encodedStreams: [UInt: Data]) throws {
        self.encodedStreams = encodedStreams
        try visit(page, depth: 0, content: false, skipParent: true)
        var ancestor = page
        var inherited = Set<UInt>()
        while inherited.insert(reader.identity(ancestor)).inserted {
            if case let .dictionary(resources)? = reader.value(ancestor, "Resources") {
                try visit(resources, depth: 0, content: false)
                break
            }
            guard inherited.count <= Match.maximumDepth else { throw ImageDecodeWorkingSet.Failure.limit }
            guard case let .dictionary(parent)? = reader.value(ancestor, "Parent") else { break }
            ancestor = parent
        }
    }

    public func reserve(inlineImage stream: Reader.Stream, contentBytes: Int) throws {
        try visit(stream, depth: 0, content: false, inlineBytes: contentBytes)
    }

    private func measure(_ data: Data) throws -> (length: Int, consumed: Int, complete: Bool) {
        try workingSet.measure(factor: 2) { reader.measure(data, offset: 0, limit: $0) }
    }

    private func visit(_ value: Reader.Value?, depth: Int, content: Bool) throws {
        objects += 1
        guard objects <= Match.maximumObjects, depth <= Match.maximumDepth else { throw ImageDecodeWorkingSet.Failure.limit }
        switch value {
        case let .dictionary(dictionary)?: try visit(dictionary, depth: depth, content: content)
        case let .stream(stream)?: try visit(stream, depth: depth, content: content)
        case let .array(list)?:
            let count = reader.count(list)
            guard count <= Match.maximumObjects - objects else { throw ImageDecodeWorkingSet.Failure.limit }
            for index in 0 ..< count { try visit(reader.value(list, index), depth: depth + 1, content: content) }
        case nil, .missing?, .unreadable?: throw ImageDecodeWorkingSet.Failure.limit
        default: break
        }
    }

    private func visit(_ dictionary: Reader.Dictionary, depth: Int, content: Bool, skipParent: Bool = false) throws {
        let identity = reader.identity(dictionary)
        if content {
            guard contentDictionaries.insert(identity).inserted else { return }
            dictionaries.insert(identity)
        } else {
            guard dictionaries.insert(identity).inserted else { return }
        }
        guard depth <= Match.maximumDepth, reader.count(dictionary) <= Match.maximumObjects - objects else { throw ImageDecodeWorkingSet.Failure.limit }
        var failure: Error?
        reader.forEach(dictionary) { key, value in
            guard failure == nil, !(skipParent && key == "Parent") else { return }
            do {
                try visit(value, depth: depth + 1, content: content || key == "Contents" || key == "CharProcs")
            } catch {
                failure = error
            }
        }
        if let failure = failure { throw failure }
    }

    private func visit(_ stream: Reader.Stream, depth: Int, content: Bool, inlineBytes: Int? = nil) throws {
        guard let dictionary = reader.dictionary(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
        let subtype = name(reader.value(dictionary, "Subtype"))
        let image = inlineBytes != nil || subtype == "Image"
        let identity = reader.identity(stream)
        if !image, content || subtype == "Form" || reader.integer(dictionary, "PatternType") == 1 {
            if contentIdentities.insert(identity).inserted { contentStreams.append(stream) }
        }
        if inlineBytes == nil, !streams.insert(identity).inserted { return }
        var rasterBytes = 0
        if image {
            guard let width = integer(dictionary, "Width", alternate: "W"), let height = integer(dictionary, "Height", alternate: "H"),
                  (1 ... 65536).contains(width), (1 ... 65536).contains(height) else { throw ImageDecodeWorkingSet.Failure.limit }
            let depth: Int
            if let value = pair(dictionary, "BitsPerComponent", alternate: "BPC") {
                guard case let .integer(number) = value else { throw ImageDecodeWorkingSet.Failure.limit }
                depth = number
            } else {
                depth = 8
            }
            guard (1 ... 32).contains(depth) else { throw ImageDecodeWorkingSet.Failure.limit }
            rasterBytes = ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: false, bitsPerComponent: depth)
            try workingSet.reserve(rasterBytes)
        }
        let encoded = inlineBytes == nil ? encodedStreams[identity] : nil
        var expanded = inlineBytes ?? encoded?.count ?? inputBytes
        guard expanded >= 0, expanded <= ImageDecodeWorkingSet.maximumBytes / 2 else { throw ImageDecodeWorkingSet.Failure.limit }
        let filters = try self.filters(dictionary)
        for (index, filter) in filters.enumerated() {
            let parameters = try decodeParameters(dictionary, index: index)
            try reservePredictor(parameters)
            let factor: Int
            switch filter {
            case "FlateDecode", "Fl":
                if index == 0, let encoded = encoded, !ImageDecodePDFStreamScan.hidesFilter(in: encoded), case let measured = try measure(encoded), measured.complete {
                    expanded = measured.length + (encoded.count - measured.consumed) * Self.flateFactor
                    factor = 1
                } else {
                    factor = Self.flateFactor
                }
            case "LZWDecode", "LZW": factor = 4096
            case "RunLengthDecode", "RL": factor = 128
            case "ASCIIHexDecode", "AHx", "ASCII85Decode", "A85": factor = 1
            case "DCTDecode", "DCT", "JPXDecode":
                guard image, index == filters.count - 1 else { throw ImageDecodeWorkingSet.Failure.limit }
                factor = 1
            case "CCITTFaxDecode", "CCF":
                guard image, index == filters.count - 1, let parameters = parameters, case .boolean(false)? = reader.value(parameters, "EndOfBlock"),
                      let columns = reader.integer(parameters, "Columns"), let rows = reader.integer(parameters, "Rows"),
                      let width = integer(dictionary, "Width", alternate: "W"), let height = integer(dictionary, "Height", alternate: "H"),
                      columns > 0, rows > 0, columns <= width, rows <= height else { throw ImageDecodeWorkingSet.Failure.limit }
                expanded = max(expanded, rasterBytes)
                factor = 1
            default: throw ImageDecodeWorkingSet.Failure.limit
            }
            guard expanded <= ImageDecodeWorkingSet.maximumBytes / factor else { throw ImageDecodeWorkingSet.Failure.limit }
            expanded *= factor
        }
        guard expanded <= ImageDecodeWorkingSet.maximumBytes / 2 else { throw ImageDecodeWorkingSet.Failure.limit }
        try workingSet.reserve(expanded * 2)
        try visit(dictionary, depth: depth + 1, content: false)
        if image, filters.contains(where: { ["DCTDecode", "DCT", "JPXDecode"].contains($0) }) {
            guard let data = reader.imageContent(stream), let header = ImageDecodePDFImageHeader(data) else { throw ImageDecodeWorkingSet.Failure.limit }
            try workingSet.reserve(max(0, ImageDecodeWorkingSet.rasterBytes(width: header.width, height: header.height, webP: false, bitsPerComponent: header.bitsPerComponent) - rasterBytes))
        }
    }

    private func pair(_ dictionary: Reader.Dictionary, _ key: String, alternate: String) -> Reader.Value? {
        reader.value(dictionary, key) ?? reader.value(dictionary, alternate)
    }

    private func decodeParameters(_ dictionary: Reader.Dictionary, index: Int) throws -> Reader.Dictionary? {
        guard let value = pair(dictionary, "DecodeParms", alternate: "DP") else { return nil }
        switch value {
        case .null, .missing: return nil
        case let .dictionary(parameters) where index == 0: return parameters
        case let .array(list) where reader.count(list) <= 8 && index < reader.count(list):
            switch reader.value(list, index) {
            case .null?: return nil
            case let .dictionary(parameters)?: return parameters
            default: throw ImageDecodeWorkingSet.Failure.limit
            }
        default: throw ImageDecodeWorkingSet.Failure.limit
        }
    }

    private func reservePredictor(_ parameters: Reader.Dictionary?) throws {
        guard let parameters = parameters else { return }
        let predictor = reader.integer(parameters, "Predictor") ?? 1
        guard [1, 2, 10, 11, 12, 13, 14, 15].contains(predictor) else { throw ImageDecodeWorkingSet.Failure.limit }
        let columns = reader.integer(parameters, "Columns") ?? 1
        let colors = reader.integer(parameters, "Colors") ?? 1
        let depth = reader.integer(parameters, "BitsPerComponent") ?? 8
        guard (1 ... 65536).contains(columns), (1 ... 32).contains(colors), [1, 2, 4, 8, 16].contains(depth) else { throw ImageDecodeWorkingSet.Failure.limit }
        if predictor != 1 { try workingSet.reserve(((columns * colors * depth + 7) / 8) * 4) }
    }

    private func integer(_ dictionary: Reader.Dictionary, _ key: String, alternate: String) -> Int? {
        guard case let .integer(value)? = pair(dictionary, key, alternate: alternate) else { return nil }
        return value
    }

    private func name(_ value: Reader.Value?) -> String? {
        guard case let .name(text)? = value else { return nil }
        return reader.bytes(text).map { String(decoding: $0, as: UTF8.self) }
    }

    private func filters(_ dictionary: Reader.Dictionary) throws -> [String] {
        guard let value = pair(dictionary, "Filter", alternate: "F") else { return [] }
        if let name = name(value) { return [name] }
        guard case let .array(names) = value, reader.count(names) <= 8 else { throw ImageDecodeWorkingSet.Failure.limit }
        return try (0 ..< reader.count(names)).map { index in
            guard let name = name(reader.value(names, index)) else { throw ImageDecodeWorkingSet.Failure.limit }
            return name
        }
    }
}
