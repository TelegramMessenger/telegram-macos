import Foundation
import BoundedMemory
import ImageDecodeCore
import ImageDecodeValidation
import PlatformImageMac

final class ImageDecodePDFResources {
    private static let scanners = CallbackContexts<ImageDecodePDFResources>()

    private let reader = ImageDecodePDFPageReader()
    private let budget: ImageDecodePDFBudget<ImageDecodePDFPageReader>
    private let workingSet: ImageDecodeWorkingSet
    private let scan: ImageDecodePDFStreamScan
    private let inputBytes: Int
    private var charge: (CGPDFStreamRef) throws -> Void = { _ in }
    private var failure: Error?

    init(data: Data, workingSet: ImageDecodeWorkingSet) throws {
        inputBytes = data.count
        self.workingSet = workingSet
        budget = ImageDecodePDFBudget(reader: reader, workingSet: workingSet, inputBytes: data.count)
        try workingSet.reserve(data.count * 3)
        guard let scan = ImageDecodePDFStreamScan(data) else { throw ImageDecodeWorkingSet.Failure.limit }
        self.scan = scan
        try budget.reserve(structuresOf: scan, in: data as CFData as Data)
    }

    func reserve(page: CGPDFPage) throws {
        guard let dictionary = page.dictionary else { throw ImageDecodeWorkingSet.Failure.limit }
        try budget.reserve(page: dictionary, encodedStreams: encodedStreams(page) ?? [:])
        guard let table = CGPDFOperatorTableCreate() else { throw ImageDecodeWorkingSet.Failure.limit }
        defer { CGPDFOperatorTableRelease(table) }
        let pageContent = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(pageContent) }
        CGPDFOperatorTableSetCallback(table, "EI") { scanner, info in
            guard let owner = ImageDecodePDFResources.scanners.value(BMContextToken(info)) else { return }
            var stream: CGPDFStreamRef?
            do {
                guard CGPDFScannerPopStream(scanner, &stream), let stream = stream else { throw ImageDecodeWorkingSet.Failure.limit }
                try owner.charge(stream)
            } catch {
                owner.failure = error
                CGPDFScannerStop(scanner)
            }
        }
        let token = Self.scanners.register(self)
        defer { Self.scanners.remove(token) }
        defer { charge = { _ in } }
        func scan(_ content: CGPDFContentStreamRef, charge: @escaping (CGPDFStreamRef) throws -> Void) throws {
            let scanner = CGPDFScannerCreate(content, table, BMContextFromToken(token))
            defer { CGPDFScannerRelease(scanner) }
            self.charge = charge
            guard CGPDFScannerScan(scanner), failure == nil else { throw failure ?? ImageDecodeWorkingSet.Failure.limit }
        }
        var contents = [reader.value(dictionary, "Contents")], images: [UInt: [(contentBytes: Int, cost: Int, header: [[String]])]] = [:]
        if case let .array(list)? = contents[0] { contents = (0 ..< reader.count(list)).map { reader.value(list, $0) } }
        let parts: [UInt] = contents.compactMap { if case let .stream(part)? = $0 { return reader.identity(part) } else { return nil } }
        let pageParts = Set(parts), pageResources = resources(of: dictionary, ancestors: 64)
        for stream in budget.contentStreams {
            guard let dictionary = reader.dictionary(stream), let raw = reader.rawContent(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
            let identity = reader.identity(stream), isPart = pageParts.contains(identity), ownResources = isPart ? pageResources : resources(of: dictionary)
            let runsElsewhere = try budget.groups.contains(identity) || text(reader.value(dictionary, "Subtype")) == ["/Form"] || text(reader.value(dictionary, "PatternType")) == ["1"]
            let hasOneMeaning = !budget.glyphs.contains(identity) && (isPart ? !runsElsewhere : ownResources != nil)
            let content = parts == [identity] ? CGPDFContentStreamRetain(pageContent) : CGPDFContentStreamCreateWithStream(stream, ownResources ?? pageResources ?? dictionary, pageContent)
            defer { CGPDFContentStreamRelease(content) }
            try scan(content) { image in
                let cost = try self.cost(image, contentBytes: raw.count, self.budget, self.workingSet), header = try self.header(image)
                guard hasOneMeaning || !header.prefix(2).contains(where: self.isNamedInResources) else { throw ImageDecodeWorkingSet.Failure.limit }
                if isPart { images[identity, default: []].append((raw.count, cost, header)) }
            }
        }
        guard parts.count > 1, !images.isEmpty else { return }
        var expected = parts.flatMap { images[$0] ?? [] }[...]
        let pageSet = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: ImageDecodeWorkingSet.maximumBytes))
        let pageBudget = ImageDecodePDFBudget(reader: reader, workingSet: pageSet, inputBytes: inputBytes)
        try scan(pageContent) { image in
            guard let part = expected.popFirst(), try self.cost(image, contentBytes: part.contentBytes, pageBudget, pageSet) == part.cost, try self.header(image) == part.header else { throw ImageDecodeWorkingSet.Failure.limit }
        }
        guard expected.isEmpty else { throw ImageDecodeWorkingSet.Failure.limit }
    }

    private func cost(_ inlineImage: CGPDFStreamRef, contentBytes: Int, _ budget: ImageDecodePDFBudget<ImageDecodePDFPageReader>, _ workingSet: ImageDecodeWorkingSet) throws -> Int {
        let before = workingSet.bytes
        try budget.reserve(inlineImage: inlineImage, contentBytes: contentBytes)
        return workingSet.bytes - before
    }

    private func resources(of owner: CGPDFDictionaryRef, ancestors: Int = 0) -> CGPDFDictionaryRef? {
        if case let .dictionary(resources)? = reader.value(owner, "Resources") { return resources }
        guard ancestors > 0, case let .dictionary(parent)? = reader.value(owner, "Parent") else { return nil }
        return resources(of: parent, ancestors: ancestors - 1)
    }

    private func header(_ image: CGPDFStreamRef) throws -> [[String]] {
        let keys = ["ColorSpace", "CS", "Width", "W", "Height", "H", "BitsPerComponent", "BPC", "ImageMask", "IM", "Filter", "F"]
        return try keys.map { key in try text(reader.dictionary(image).flatMap { reader.value($0, key) }) }
    }

    func text(_ value: ImageDecodePDFPageReader.Value?, remainingDepth: Int = 4) throws -> [String] {
        switch value {
        case let .name(name)?: return ["/" + (reader.bytes(name).map { String(decoding: $0, as: UTF8.self) } ?? "")]
        case let .integer(number)?: return ["\(number)"]
        case let .boolean(flag)?: return ["\(flag)"]
        case let .array(list)?:
            guard remainingDepth > 0 else { throw ImageDecodeWorkingSet.Failure.limit }
            return try (0 ..< min(reader.count(list), 8)).flatMap { try text(reader.value(list, $0), remainingDepth: remainingDepth - 1) }
        default: return []
        }
    }

    private func isNamedInResources(_ colorSpace: [String]) -> Bool {
        let isIndexed = colorSpace.count > 1 && ["/I", "/Indexed"].contains(colorSpace[0])
        return colorSpace.dropFirst(isIndexed ? 1 : 0).contains { $0.hasPrefix("/") && !["/G", "/RGB", "/CMYK", "/DeviceGray", "/DeviceRGB", "/DeviceCMYK"].contains($0) }
    }

    private func encodedStreams(_ page: CGPDFPage) -> [UInt: Data]? {
        guard let provider = CGDataProvider(data: scan.hidden as CFData),
              let document = CGPDFDocument(provider), !document.isEncrypted, page.document?.isEncrypted == false,
              let other = document.page(at: page.pageNumber),
              let dictionary = page.dictionary, let otherDictionary = other.dictionary else { return nil }
        return withExtendedLifetime((document, other)) {
            ImageDecodePDFPageMatch(reader: reader, inputBytes: inputBytes).streams(page: dictionary, other: otherDictionary)
        }
    }
}

struct ImageDecodePDFPageReader: ImageDecodePDFReader {
    typealias Value = ImageDecodePDFValue<CGPDFDictionaryRef, CGPDFArrayRef, CGPDFStreamRef, CGPDFObjectRef>

    func identity(_ dictionary: CGPDFDictionaryRef) -> UInt { UInt(bitPattern: dictionary.rawValue) }
    func identity(_ stream: CGPDFStreamRef) -> UInt { UInt(bitPattern: stream.rawValue) }
    func count(_ dictionary: CGPDFDictionaryRef) -> Int { CGPDFDictionaryGetCount(dictionary) }
    func count(_ list: CGPDFArrayRef) -> Int { CGPDFArrayGetCount(list) }
    func dictionary(_ stream: CGPDFStreamRef) -> CGPDFDictionaryRef? { CGPDFStreamGetDictionary(stream) }

    func forEach(_ dictionary: CGPDFDictionaryRef, _ body: (String, Value?) -> Void) {
        ImageDecodePDFDictionaryApply(dictionary) { key, object in body(String(decoding: key as Data, as: UTF8.self), value(object) ?? .unreadable) }
    }

    func value(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Value? {
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dictionary, key, &object) else { return nil }
        return object.map { value($0) ?? .unreadable } ?? .missing
    }

    func value(_ list: CGPDFArrayRef, _ index: Int) -> Value? {
        var object: CGPDFObjectRef?
        return CGPDFArrayGetObject(list, index, &object) ? object.flatMap(value) ?? .unreadable : nil
    }

    func integer(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Int? {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(dictionary, key, &value) ? value : nil
    }

    func bytes(_ text: CGPDFObjectRef) -> Data? {
        if let name = ImageDecodePDFObjectCopyName(text) { return name as Data }
        var value: CGPDFStringRef?
        return CGPDFObjectGetValue(text, .string, &value) ? value.flatMap { ImageDecodePDFStringCopyBytes($0) as Data? } : nil
    }

    func rawContent(_ stream: CGPDFStreamRef) -> (content: Data, count: Int)? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { return nil }
        return (data as Data, CFDataGetLength(data))
    }

    func imageContent(_ stream: CGPDFStreamRef) -> Data? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), format != .raw else { return nil }
        return data as Data
    }

    func measure(_ content: Data, offset: Int, limit: Int) -> (length: Int, consumed: Int, complete: Bool) {
        var length = 0, consumed = 0
        let complete = ImageDecodeFlateMeasure(content as CFData, offset, limit, &length, &consumed)
        return (length, consumed, complete)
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
            return .name(object)
        case .string:
            return .string(object)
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
