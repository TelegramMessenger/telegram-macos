import Foundation
import BoundedMemory
import ImageDecodeCore
import ImageDecodeValidation
import PlatformImageMac

final class ImageDecodePDFResources {
    private static let scanners = CallbackContexts<ImageDecodePDFResources>()

    private let reader = ImageDecodePDFPageReader()
    private let budget: ImageDecodePDFBudget<ImageDecodePDFPageReader>
    private let scan: ImageDecodePDFStreamScan
    private let inputBytes: Int
    private var currentContentBytes = 0
    private var failure: Error?

    init(data: Data, workingSet: ImageDecodeWorkingSet) throws {
        inputBytes = data.count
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
                try owner.budget.reserve(inlineImage: stream, contentBytes: owner.currentContentBytes)
            } catch {
                owner.failure = error
                CGPDFScannerStop(scanner)
            }
        }
        let token = Self.scanners.register(self)
        defer { Self.scanners.remove(token) }
        for stream in budget.contentStreams {
            guard let dictionary = reader.dictionary(stream), let raw = reader.rawContent(stream) else { throw ImageDecodeWorkingSet.Failure.limit }
            currentContentBytes = raw.count
            let content = CGPDFContentStreamCreateWithStream(stream, dictionary, pageContent)
            defer { CGPDFContentStreamRelease(content) }
            let scanner = CGPDFScannerCreate(content, table, BMContextFromToken(token))
            defer { CGPDFScannerRelease(scanner) }
            guard CGPDFScannerScan(scanner) else { throw failure ?? ImageDecodeWorkingSet.Failure.limit }
            if let failure = failure { throw failure }
        }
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
