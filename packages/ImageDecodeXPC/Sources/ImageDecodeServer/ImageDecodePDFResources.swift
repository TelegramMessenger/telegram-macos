import CoreGraphics
import Foundation
import ImageIO

final class ImageDecodePDFResources {
    private final class DictionaryVisit {
        let owner: ImageDecodePDFResources
        let depth: Int
        let content: Bool
        let skipParent: Bool

        init(owner: ImageDecodePDFResources, depth: Int, content: Bool, skipParent: Bool) {
            self.owner = owner
            self.depth = depth
            self.content = content
            self.skipParent = skipParent
        }
    }

    private let workingSet: ImageDecodeWorkingSet
    private let data: Data
    private let inputBytes: Int
    private var encodedStreamSizes: [UInt: Int] = [:]
    private var dictionaries = Set<UInt>()
    private var contentDictionaries = Set<UInt>()
    private var contentIdentities = Set<UInt>()
    private var streams = Set<UInt>()
    private var contentStreams: [CGPDFStreamRef] = []
    private var objects = 0
    private var currentContentBytes = 0
    private var failure: Error?

    init(data: Data, workingSet: ImageDecodeWorkingSet) {
        self.data = data
        self.inputBytes = data.count
        self.workingSet = workingSet
    }

    func reserve(page: CGPDFPage) throws {
        guard let dictionary = page.dictionary else { throw ImageDecodeWorkingSet.Failure.limit }
        try workingSet.reserve(inputBytes * 3)
        encodedStreamSizes = ImageDecodePDFEncodedStreams(data: data)?.bounds(page: page) ?? [:]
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
            guard let info = info else { return }
            let owner = Unmanaged<ImageDecodePDFResources>.fromOpaque(info).takeUnretainedValue()
            var stream: CGPDFStreamRef?
            do {
                guard CGPDFScannerPopStream(scanner, &stream), let stream = stream else { throw ImageDecodeWorkingSet.Failure.limit }
                try owner.visit(stream, depth: 0, content: false, inline: true)
            } catch {
                owner.failure = error
                CGPDFScannerStop(scanner)
            }
        }
        for stream in contentStreams {
            guard let dictionary = CGPDFStreamGetDictionary(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { throw ImageDecodeWorkingSet.Failure.limit }
            currentContentBytes = CFDataGetLength(data)
            let content = CGPDFContentStreamCreateWithStream(stream, dictionary, pageContent)
            defer { CGPDFContentStreamRelease(content) }
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
            defer { CGPDFScannerRelease(scanner) }
            guard CGPDFScannerScan(scanner) else { throw failure ?? ImageDecodeWorkingSet.Failure.limit }
            if let failure = failure { throw failure }
        }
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
        let context = DictionaryVisit(owner: self, depth: depth, content: content, skipParent: skipParent)
        CGPDFDictionaryApplyFunction(dictionary, { key, object, info in
            guard let info = info else { return }
            let visit = Unmanaged<DictionaryVisit>.fromOpaque(info).takeUnretainedValue()
            guard visit.owner.failure == nil else { return }
            let key = String(cString: key)
            if visit.skipParent && key == "Parent" { return }
            do {
                try visit.owner.visit(object, depth: visit.depth + 1, content: visit.content || key == "Contents" || key == "CharProcs")
            } catch {
                visit.owner.failure = error
            }
        }, Unmanaged.passUnretained(context).toOpaque())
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
            var expanded = inline ? currentContentBytes : (encodedStreamSizes[identity] ?? inputBytes)
            guard expanded >= 0, expanded <= ImageDecodeWorkingSet.maximumBytes / 2 else { throw ImageDecodeWorkingSet.Failure.limit }
            let filters = try filters(dictionary)
            for (index, filter) in filters.enumerated() {
                let parameters = try decodeParameters(dictionary, index: index)
                try reservePredictor(parameters)
                let factor: Int
                switch filter {
                case "FlateDecode", "Fl": factor = 1032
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
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value = value else { return nil }
        return String(cString: value)
    }

    private func filters(_ dictionary: CGPDFDictionaryRef) throws -> [String] {
        if let name = name(dictionary, "Filter") ?? name(dictionary, "F") { return [name] }
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dictionary, "Filter", &object) || CGPDFDictionaryGetObject(dictionary, "F", &object) else { return [] }
        var array: CGPDFArrayRef?
        guard let object = object, CGPDFObjectGetValue(object, .array, &array), let array = array, CGPDFArrayGetCount(array) <= 8 else { throw ImageDecodeWorkingSet.Failure.limit }
        return try (0 ..< CGPDFArrayGetCount(array)).map { index in
            var value: UnsafePointer<CChar>?
            guard CGPDFArrayGetName(array, index, &value), let value = value else { throw ImageDecodeWorkingSet.Failure.limit }
            return String(cString: value)
        }
    }
}
