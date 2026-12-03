import CoreGraphics
import Foundation

final class ImageDecodePDFEncodedStreams {
    private final class DictionaryPair {
        let owner: ImageDecodePDFEncodedStreams
        let other: CGPDFDictionaryRef
        let depth: Int
        let skipParent: Bool

        init(owner: ImageDecodePDFEncodedStreams, other: CGPDFDictionaryRef, depth: Int, skipParent: Bool) {
            self.owner = owner
            self.other = other
            self.depth = depth
            self.skipParent = skipParent
        }
    }

    private let document: CGPDFDocument
    private let inputBytes: Int
    private var identities: [UInt: UInt] = [:]
    private var reverseIdentities: [UInt: UInt] = [:]
    private var sizes: [UInt: Int] = [:]
    private var objects = 0
    private var copiedBytes = 0
    private var valid = true

    init?(data: Data) {
        guard let renamed = Self.renamed(data), renamed != data,
              let provider = CGDataProvider(data: renamed as CFData),
              let document = CGPDFDocument(provider), !document.isEncrypted else { return nil }
        self.document = document
        self.inputBytes = data.count
    }

    func bounds(page: CGPDFPage) -> [UInt: Int]? {
        guard page.document?.isEncrypted == false,
              let other = document.page(at: page.pageNumber),
              let dictionary = page.dictionary, let otherDictionary = other.dictionary,
              pair(dictionary, otherDictionary, depth: 0, skipParent: true) else { return nil }
        var ancestor = dictionary
        var otherAncestor = otherDictionary
        var inherited = Set<UInt>()
        while inherited.insert(UInt(bitPattern: ancestor.rawValue)).inserted {
            guard inherited.count <= 64 else { return nil }
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(ancestor, "Resources", &resources), let resources = resources {
                var otherResources: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(otherAncestor, "Resources", &otherResources), let otherResources = otherResources,
                      pair(resources, otherResources, depth: 0) else { return nil }
                break
            }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(ancestor, "Parent", &parent), let parent = parent else { break }
            var otherParent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(otherAncestor, "Parent", &otherParent), let otherParent = otherParent else { return nil }
            ancestor = parent
            otherAncestor = otherParent
        }
        return valid ? sizes : nil
    }

    private func pairIdentity(_ original: UInt, _ other: UInt) -> Bool? {
        if let existing = identities[original] { return existing == other ? true : nil }
        guard reverseIdentities[other] == nil else { return nil }
        identities[original] = other
        reverseIdentities[other] = original
        return false
    }

    private func pair(_ dictionary: CGPDFDictionaryRef, _ other: CGPDFDictionaryRef, depth: Int, skipParent: Bool = false) -> Bool {
        guard depth <= 64, let visited = pairIdentity(UInt(bitPattern: dictionary.rawValue), UInt(bitPattern: other.rawValue)) else { return false }
        if visited { return true }
        guard CGPDFDictionaryGetCount(dictionary) == CGPDFDictionaryGetCount(other), CGPDFDictionaryGetCount(dictionary) <= 16384 - objects else { return false }
        let context = DictionaryPair(owner: self, other: other, depth: depth, skipParent: skipParent)
        CGPDFDictionaryApplyFunction(dictionary, { key, object, info in
            guard let info = info else { return }
            let context = Unmanaged<DictionaryPair>.fromOpaque(info).takeUnretainedValue()
            guard context.owner.valid else { return }
            let key = String(cString: key)
            if context.skipParent && key == "Parent" { return }
            var otherObject: CGPDFObjectRef?
            guard CGPDFDictionaryGetObject(context.other, ImageDecodePDFEncodedStreams.renamed(key), &otherObject), let otherObject = otherObject,
                  context.owner.pair(object, otherObject, depth: context.depth + 1) else {
                context.owner.valid = false
                return
            }
        }, Unmanaged.passUnretained(context).toOpaque())
        return valid
    }

    private func pair(_ object: CGPDFObjectRef, _ other: CGPDFObjectRef, depth: Int) -> Bool {
        objects += 1
        guard depth <= 64, objects <= 16384, CGPDFObjectGetType(object) == CGPDFObjectGetType(other) else { return false }
        switch CGPDFObjectGetType(object) {
        case .dictionary:
            var dictionary: CGPDFDictionaryRef?, otherDictionary: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary = dictionary,
                  CGPDFObjectGetValue(other, .dictionary, &otherDictionary), let otherDictionary = otherDictionary else { return false }
            return pair(dictionary, otherDictionary, depth: depth)
        case .array:
            var array: CGPDFArrayRef?, otherArray: CGPDFArrayRef?
            guard CGPDFObjectGetValue(object, .array, &array), let array = array,
                  CGPDFObjectGetValue(other, .array, &otherArray), let otherArray = otherArray,
                  CGPDFArrayGetCount(array) == CGPDFArrayGetCount(otherArray), CGPDFArrayGetCount(array) <= 16384 - objects else { return false }
            for index in 0 ..< CGPDFArrayGetCount(array) {
                var value: CGPDFObjectRef?, otherValue: CGPDFObjectRef?
                guard CGPDFArrayGetObject(array, index, &value), let value = value,
                      CGPDFArrayGetObject(otherArray, index, &otherValue), let otherValue = otherValue,
                      pair(value, otherValue, depth: depth + 1) else { return false }
            }
            return true
        case .stream:
            var stream: CGPDFStreamRef?, otherStream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream = stream,
                  CGPDFObjectGetValue(other, .stream, &otherStream), let otherStream = otherStream,
                  let dictionary = CGPDFStreamGetDictionary(stream), let otherDictionary = CGPDFStreamGetDictionary(otherStream),
                  let visited = pairIdentity(UInt(bitPattern: stream.rawValue), UInt(bitPattern: otherStream.rawValue)) else { return false }
            if visited { return true }
            guard pair(dictionary, otherDictionary, depth: depth + 1) else { return false }
            var filter: CGPDFObjectRef?
            guard !CGPDFDictionaryGetObject(otherDictionary, "Filter", &filter), !CGPDFDictionaryGetObject(otherDictionary, "F", &filter) else { return false }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(otherStream, &format), format == .raw, CFDataGetLength(data) <= inputBytes - copiedBytes else { return false }
            copiedBytes += CFDataGetLength(data)
            var length: CGPDFInteger = 0
            if CGPDFDictionaryGetInteger(dictionary, "Length", &length), length >= 0, length == CFDataGetLength(data) {
                sizes[UInt(bitPattern: stream.rawValue)] = length
            }
            return true
        case .name:
            var value: UnsafePointer<CChar>?, otherValue: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(object, .name, &value), let value = value,
                  CGPDFObjectGetValue(other, .name, &otherValue), let otherValue = otherValue else { return false }
            return Self.renamed(String(cString: value)) == String(cString: otherValue)
        case .string:
            var value: CGPDFStringRef?, otherValue: CGPDFStringRef?
            guard CGPDFObjectGetValue(object, .string, &value), let value = value,
                  CGPDFObjectGetValue(other, .string, &otherValue), let otherValue = otherValue,
                  let bytes = CGPDFStringGetBytePtr(value), let otherBytes = CGPDFStringGetBytePtr(otherValue) else { return false }
            let data = Data(bytes: bytes, count: CGPDFStringGetLength(value))
            return Self.renamed(data) == Data(bytes: otherBytes, count: CGPDFStringGetLength(otherValue))
        case .integer:
            var value: CGPDFInteger = 0, otherValue: CGPDFInteger = 0
            return CGPDFObjectGetValue(object, .integer, &value) && CGPDFObjectGetValue(other, .integer, &otherValue) && value == otherValue
        case .real:
            var value: CGPDFReal = 0, otherValue: CGPDFReal = 0
            return CGPDFObjectGetValue(object, .real, &value) && CGPDFObjectGetValue(other, .real, &otherValue) && value == otherValue
        case .boolean:
            var value: CGPDFBoolean = 0, otherValue: CGPDFBoolean = 0
            return CGPDFObjectGetValue(object, .boolean, &value) && CGPDFObjectGetValue(other, .boolean, &otherValue) && value == otherValue
        case .null:
            return true
        @unknown default:
            return false
        }
    }

    private static func renamed(_ name: String) -> String {
        if name == "Filter" { return "FilteX" }
        if name == "F" { return "~" }
        return name
    }

    private static func renamed(_ data: Data) -> Data? {
        var result = data
        let valid = result.withUnsafeMutableBytes { storage -> Bool in
            let bytes = storage.bindMemory(to: UInt8.self)
            let delimiters: Set<UInt8> = [0, 9, 10, 12, 13, 32, 40, 41, 60, 62, 91, 93, 123, 125, 47, 37]
            var offset = 0
            while offset < bytes.count {
                guard bytes[offset] == 47 else { offset += 1; continue }
                offset += 1
                var name = [UInt8]()
                var last = offset
                var escaped = false
                while offset < bytes.count, !delimiters.contains(bytes[offset]) {
                    last = offset
                    escaped = false
                    if bytes[offset] == 35, offset + 2 < bytes.count, let high = hex(bytes[offset + 1]), let low = hex(bytes[offset + 2]) {
                        if name.count <= 7 { name.append(high * 16 + low) }
                        escaped = true
                        offset += 3
                    } else {
                        if name.count <= 7 { name.append(bytes[offset]) }
                        offset += 1
                    }
                }
                let token = String(bytes: name, encoding: .utf8)
                if ["FilteX", "~", "ObjStm", "XRef", "Encrypt"].contains(token) { return false }
                guard token == "Filter" || token == "F" else { continue }
                if escaped {
                    bytes[last + 1] = token == "Filter" ? 53 : 55
                    bytes[last + 2] = token == "Filter" ? 56 : 101
                } else {
                    bytes[last] = token == "Filter" ? 88 : 126
                }
            }
            return true
        }
        return valid ? result : nil
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        if (48 ... 57).contains(byte) { return byte - 48 }
        if (65 ... 70).contains(byte) { return byte - 55 }
        if (97 ... 102).contains(byte) { return byte - 87 }
        return nil
    }
}
