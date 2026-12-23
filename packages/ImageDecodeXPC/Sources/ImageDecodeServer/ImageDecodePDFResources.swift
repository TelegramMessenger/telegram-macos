import Foundation
import ImageIO
import BoundedMemory
import ImageDecodeCore
import ImageDecodeNative
import ImageDecodeValidation

final class ImageDecodePDFResources {
    private static let flateFactor = 1032
    private static let parsedObjectFactor = 256
    private static let scanners = CallbackContexts<ImageDecodePDFResources>()

    private let workingSet: ImageDecodeWorkingSet
    private let scan: ImageDecodePDFStreamScan
    private let inputBytes: Int
    private var encodedStreams: [UInt: CFData] = [:]
    private var dictionaries = Set<UInt>()
    private var contentDictionaries = Set<UInt>()
    private var contentIdentities = Set<UInt>()
    private var streams = Set<UInt>()
    private var contentStreams: [CGPDFStreamRef] = []
    private var structureEnd = 0
    private var objects = 0
    private var currentContentBytes = 0
    private var failure: Error?

    init(data: Data, workingSet: ImageDecodeWorkingSet) throws {
        self.inputBytes = data.count
        self.workingSet = workingSet
        try workingSet.reserve(data.count * 3)
        guard let scan = ImageDecodePDFStreamScan(data) else { throw ImageDecodeWorkingSet.Failure.limit }
        self.scan = scan
        for structure in scan.structures { try reserve(structure, of: data as CFData) }
    }

    func reserve(page: CGPDFPage) throws {
        guard let dictionary = page.dictionary else { throw ImageDecodeWorkingSet.Failure.limit }
        encodedStreams = encodedStreams(page) ?? [:]
        try visit(dictionary, depth: 0, content: false, skipParent: true)
        var ancestor = dictionary
        var inherited = Set<UInt>()
        while inherited.insert(UInt(bitPattern: ancestor.rawValue)).inserted {
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(ancestor, "Resources", &resources), let resources = resources {
                try visit(resources, depth: 0, content: false)
                break
            }
            guard inherited.count <= 64 else { throw ImageDecodeWorkingSet.Failure.limit }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(ancestor, "Parent", &parent), let parent = parent else { break }
            ancestor = parent
        }
        guard let table = CGPDFOperatorTableCreate() else { throw ImageDecodeWorkingSet.Failure.limit }
        defer { CGPDFOperatorTableRelease(table) }
        let pageContent = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(pageContent) }
        CGPDFOperatorTableSetCallback(table, "EI") { scanner, info in
            guard let owner = ImageDecodePDFResources.scanners.value(BMContextToken(info)) else { return }
            var stream: CGPDFStreamRef?
            do {
                guard CGPDFScannerPopStream(scanner, &stream), let stream = stream else { throw ImageDecodeWorkingSet.Failure.limit }
                try owner.visit(stream, depth: 0, content: false, inline: true)
            } catch {
                owner.failure = error
                CGPDFScannerStop(scanner)
            }
        }
        let token = Self.scanners.register(self)
        defer { Self.scanners.remove(token) }
        for stream in contentStreams {
            guard let dictionary = CGPDFStreamGetDictionary(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { throw ImageDecodeWorkingSet.Failure.limit }
            currentContentBytes = CFDataGetLength(data)
            let content = CGPDFContentStreamCreateWithStream(stream, dictionary, pageContent)
            defer { CGPDFContentStreamRelease(content) }
            let scanner = CGPDFScannerCreate(content, table, BMContextFromToken(token))
            defer { CGPDFScannerRelease(scanner) }
            guard CGPDFScannerScan(scanner) else { throw failure ?? ImageDecodeWorkingSet.Failure.limit }
            if let failure = failure { throw failure }
        }
    }

    private func encodedStreams(_ page: CGPDFPage) -> [UInt: CFData]? {
        guard let provider = CGDataProvider(data: scan.hidden as CFData),
              let document = CGPDFDocument(provider), !document.isEncrypted, page.document?.isEncrypted == false,
              let other = document.page(at: page.pageNumber),
              let dictionary = page.dictionary, let otherDictionary = other.dictionary else { return nil }
        return withExtendedLifetime((document, other)) {
            ImageDecodePDFPageMatch(reader: ImageDecodePDFPageReader(), inputBytes: inputBytes).streams(page: dictionary, other: otherDictionary)
        }
    }

    private func reserve(_ structure: ImageDecodePDFStreamScan.Structure, of data: CFData) throws {
        guard structure.start >= structureEnd else { throw ImageDecodeWorkingSet.Failure.limit }
        switch structure.filter {
        case .none: return
        case .other: throw ImageDecodeWorkingSet.Failure.limit
        case .flate:
            let measured = try measure(data, offset: structure.start, factor: Self.parsedObjectFactor)
            structureEnd = structure.start + measured.consumed
            guard !scan.hides(within: structure.start ..< structureEnd) else { throw ImageDecodeWorkingSet.Failure.limit }
            let expanded = measured.complete ? measured.length : max(measured.length, ImageDecodePDFStreamScan.encodedBytes(structure, in: data as Data) * Self.flateFactor)
            try workingSet.reserve(expanded * Self.parsedObjectFactor + 4096)
        }
    }

    private func measure(_ data: CFData, offset: Int = 0, factor: Int = 2) throws -> (length: Int, consumed: Int, complete: Bool) {
        let limit = workingSet.remainingBytes / factor
        var length = 0, consumed = 0
        let complete = ImageDecodeFlateMeasure(data, offset, limit, &length, &consumed)
        guard !complete || length <= limit else { throw ImageDecodeWorkingSet.Failure.limit }
        return (length, consumed, complete)
    }

    private func visit(_ object: CGPDFObjectRef, depth: Int, content: Bool) throws {
        objects += 1
        guard objects <= 16384, depth <= 64 else { throw ImageDecodeWorkingSet.Failure.limit }
        switch CGPDFObjectGetType(object) {
        case .dictionary:
            var dictionary: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary = dictionary else { throw ImageDecodeWorkingSet.Failure.limit }
            try visit(dictionary, depth: depth, content: content)
        case .stream:
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream = stream else { throw ImageDecodeWorkingSet.Failure.limit }
            try visit(stream, depth: depth, content: content)
        case .array:
            var array: CGPDFArrayRef?
            guard CGPDFObjectGetValue(object, .array, &array), let array = array else { throw ImageDecodeWorkingSet.Failure.limit }
            let count = CGPDFArrayGetCount(array)
            guard count <= 16384 - objects else { throw ImageDecodeWorkingSet.Failure.limit }
            for index in 0 ..< count {
                var value: CGPDFObjectRef?
                guard CGPDFArrayGetObject(array, index, &value), let value = value else { throw ImageDecodeWorkingSet.Failure.limit }
                try visit(value, depth: depth + 1, content: content)
            }
        default:
            break
        }
    }

    private func visit(_ dictionary: CGPDFDictionaryRef, depth: Int, content: Bool, skipParent: Bool = false) throws {
        let identity = UInt(bitPattern: dictionary.rawValue)
        if content {
            guard contentDictionaries.insert(identity).inserted else { return }
            dictionaries.insert(identity)
        } else {
            guard dictionaries.insert(identity).inserted else { return }
        }
        guard depth <= 64, CGPDFDictionaryGetCount(dictionary) <= 16384 - objects else { throw ImageDecodeWorkingSet.Failure.limit }
        ImageDecodePDFDictionaryApply(dictionary) { keyBytes, object in
            guard self.failure == nil else { return }
            let key = String(decoding: keyBytes as Data, as: UTF8.self)
            if skipParent && key == "Parent" { return }
            do {
                try self.visit(object, depth: depth + 1, content: content || key == "Contents" || key == "CharProcs")
            } catch {
                self.failure = error
            }
        }
        if let failure = failure { throw failure }
    }

    private func visit(_ stream: CGPDFStreamRef, depth: Int, content: Bool, inline: Bool = false) throws {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
        let subtype = name(dictionary, "Subtype")
        let image = inline || subtype == "Image"
        let identity = UInt(bitPattern: stream.rawValue)
        if !image, content || subtype == "Form" || integer(dictionary, "PatternType") == 1 {
            if contentIdentities.insert(identity).inserted { contentStreams.append(stream) }
        }
        if !inline, !streams.insert(identity).inserted { return }
        var rasterBytes = 0
        if image {
            guard let width = integer(dictionary, "Width", alternate: "W"), let height = integer(dictionary, "Height", alternate: "H"),
                  (1 ... 65536).contains(width), (1 ... 65536).contains(height) else { throw ImageDecodeWorkingSet.Failure.limit }
            let depth = integer(dictionary, "BitsPerComponent", alternate: "BPC") ?? 8
            guard (1 ... 32).contains(depth) else { throw ImageDecodeWorkingSet.Failure.limit }
            rasterBytes = ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: false, bitsPerComponent: depth)
            try workingSet.reserve(rasterBytes)
        }
        do {
            let encoded = inline ? nil : encodedStreams[identity]
            var expanded = inline ? currentContentBytes : (encoded.map(CFDataGetLength) ?? inputBytes)
            guard expanded >= 0, expanded <= ImageDecodeWorkingSet.maximumBytes / 2 else { throw ImageDecodeWorkingSet.Failure.limit }
            let filters = try filters(dictionary)
            for (index, filter) in filters.enumerated() {
                let parameters = try decodeParameters(dictionary, index: index)
                try reservePredictor(parameters)
                let factor: Int
                switch filter {
                case "FlateDecode", "Fl":
                    if index == 0, let encoded = encoded, !ImageDecodePDFStreamScan.hidesFilter(in: encoded as Data), case let measured = try measure(encoded), measured.complete {
                        expanded = measured.length + (CFDataGetLength(encoded) - measured.consumed) * Self.flateFactor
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
                    var endOfBlock: CGPDFBoolean = 1
                    guard image, index == filters.count - 1, let parameters = parameters,
                          CGPDFDictionaryGetBoolean(parameters, "EndOfBlock", &endOfBlock), endOfBlock == 0,
                          let columns = integer(parameters, "Columns"), let rows = integer(parameters, "Rows"),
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
        }
        try visit(dictionary, depth: depth + 1, content: false)
        if image {
            let filterNames = try filters(dictionary)
            if filterNames.contains(where: { ["DCTDecode", "DCT", "JPXDecode"].contains($0) }) {
                var format = CGPDFDataFormat.raw
                guard let data = CGPDFStreamCopyData(stream, &format), format != .raw,
                      let source = CGImageSourceCreateWithData(data, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                      let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
                      (1 ... 65536).contains(width), (1 ... 65536).contains(height) else { throw ImageDecodeWorkingSet.Failure.limit }
                let depth = (properties[kCGImagePropertyDepth as String] as? Int) ?? 16
                guard (1 ... 32).contains(depth) else { throw ImageDecodeWorkingSet.Failure.limit }
                try workingSet.reserve(max(0, ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: false, bitsPerComponent: depth) - rasterBytes))
            }
        }
    }

    private func decodeParameters(_ dictionary: CGPDFDictionaryRef, index: Int) throws -> CGPDFDictionaryRef? {
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dictionary, "DecodeParms", &object) || CGPDFDictionaryGetObject(dictionary, "DP", &object), let object = object else { return nil }
        if CGPDFObjectGetType(object) == .null { return nil }
        var parameters: CGPDFDictionaryRef?
        if CGPDFObjectGetValue(object, .dictionary, &parameters) {
            guard index == 0 else { throw ImageDecodeWorkingSet.Failure.limit }
            return parameters
        }
        var array: CGPDFArrayRef?
        guard CGPDFObjectGetValue(object, .array, &array), let array = array, CGPDFArrayGetCount(array) <= 8,
              index < CGPDFArrayGetCount(array) else { throw ImageDecodeWorkingSet.Failure.limit }
        var value: CGPDFObjectRef?
        guard CGPDFArrayGetObject(array, index, &value), let value = value else { throw ImageDecodeWorkingSet.Failure.limit }
        if CGPDFObjectGetType(value) == .null { return nil }
        guard CGPDFObjectGetValue(value, .dictionary, &parameters) else { throw ImageDecodeWorkingSet.Failure.limit }
        return parameters
    }

    private func reservePredictor(_ parameters: CGPDFDictionaryRef?) throws {
        guard let parameters = parameters else { return }
        let predictor = integer(parameters, "Predictor") ?? 1
        guard [1, 2, 10, 11, 12, 13, 14, 15].contains(predictor) else { throw ImageDecodeWorkingSet.Failure.limit }
        let columns = integer(parameters, "Columns") ?? 1
        let colors = integer(parameters, "Colors") ?? 1
        let depth = integer(parameters, "BitsPerComponent") ?? 8
        guard (1 ... 65536).contains(columns), (1 ... 32).contains(colors), [1, 2, 4, 8, 16].contains(depth) else { throw ImageDecodeWorkingSet.Failure.limit }
        if predictor != 1 { try workingSet.reserve(((columns * colors * depth + 7) / 8) * 4) }
    }

    private func integer(_ dictionary: CGPDFDictionaryRef, _ key: String, alternate: String? = nil) -> Int? {
        var value: CGPDFInteger = 0
        if CGPDFDictionaryGetInteger(dictionary, key, &value) { return value }
        if let alternate = alternate, CGPDFDictionaryGetInteger(dictionary, alternate, &value) { return value }
        return nil
    }

    private func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        guard let value = ImageDecodePDFDictionaryCopyName(dictionary, key) else { return nil }
        return String(decoding: value as Data, as: UTF8.self)
    }

    private func filters(_ dictionary: CGPDFDictionaryRef) throws -> [String] {
        if let name = name(dictionary, "Filter") ?? name(dictionary, "F") { return [name] }
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dictionary, "Filter", &object) || CGPDFDictionaryGetObject(dictionary, "F", &object) else { return [] }
        var array: CGPDFArrayRef?
        guard let object = object, CGPDFObjectGetValue(object, .array, &array), let array = array, CGPDFArrayGetCount(array) <= 8 else { throw ImageDecodeWorkingSet.Failure.limit }
        return try (0 ..< CGPDFArrayGetCount(array)).map { index in
            guard let value = ImageDecodePDFArrayCopyName(array, index) else { throw ImageDecodeWorkingSet.Failure.limit }
            return String(decoding: value as Data, as: UTF8.self)
        }
    }
}

struct ImageDecodePDFPageReader: ImageDecodePDFReader {
    typealias Value = ImageDecodePDFValue<CGPDFDictionaryRef, CGPDFArrayRef, CGPDFStreamRef>

    func identity(_ dictionary: CGPDFDictionaryRef) -> UInt { UInt(bitPattern: dictionary.rawValue) }
    func identity(_ stream: CGPDFStreamRef) -> UInt { UInt(bitPattern: stream.rawValue) }
    func count(_ dictionary: CGPDFDictionaryRef) -> Int { CGPDFDictionaryGetCount(dictionary) }
    func count(_ list: CGPDFArrayRef) -> Int { CGPDFArrayGetCount(list) }
    func dictionary(_ stream: CGPDFStreamRef) -> CGPDFDictionaryRef? { CGPDFStreamGetDictionary(stream) }

    func forEach(_ dictionary: CGPDFDictionaryRef, _ body: (String, Value?) -> Void) {
        ImageDecodePDFDictionaryApply(dictionary) { key, object in body(String(decoding: key as Data, as: UTF8.self), value(object)) }
    }

    func value(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Value? {
        var object: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(dictionary, key, &object) ? object.flatMap(value) : nil
    }

    func value(_ list: CGPDFArrayRef, _ index: Int) -> Value? {
        var object: CGPDFObjectRef?
        return CGPDFArrayGetObject(list, index, &object) ? object.flatMap(value) : nil
    }

    func integer(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Int? {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(dictionary, key, &value) ? value : nil
    }

    func rawContent(_ stream: CGPDFStreamRef) -> (content: CFData, count: Int)? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { return nil }
        return (data, CFDataGetLength(data))
    }

    private func value(_ object: CGPDFObjectRef) -> Value? {
        switch CGPDFObjectGetType(object) {
        case .dictionary:
            var value: CGPDFDictionaryRef?
            return CGPDFObjectGetValue(object, .dictionary, &value) ? value.map(Value.dictionary) : nil
        case .array:
            var value: CGPDFArrayRef?
            return CGPDFObjectGetValue(object, .array, &value) ? value.map(Value.array) : nil
        case .stream:
            var value: CGPDFStreamRef?
            return CGPDFObjectGetValue(object, .stream, &value) ? value.map(Value.stream) : nil
        case .name:
            return ImageDecodePDFObjectCopyName(object).map { .name($0 as Data) }
        case .string:
            var value: CGPDFStringRef?
            guard CGPDFObjectGetValue(object, .string, &value), let value = value else { return nil }
            return ImageDecodePDFStringCopyBytes(value).map { .string($0 as Data) }
        case .integer:
            var value: CGPDFInteger = 0
            return CGPDFObjectGetValue(object, .integer, &value) ? .integer(value) : nil
        case .real:
            var value: CGPDFReal = 0
            return CGPDFObjectGetValue(object, .real, &value) ? .real(Double(value)) : nil
        case .boolean:
            var value: CGPDFBoolean = 0
            return CGPDFObjectGetValue(object, .boolean, &value) ? .boolean(value != 0) : nil
        case .null:
            return .null
        @unknown default:
            return nil
        }
    }
}
