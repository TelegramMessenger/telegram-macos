import CoreGraphics
import Foundation
import ImageDecodeNative
import ImageDecodeValidation

final class ImageDecodePDFEncodedStreams {
    private let document: CGPDFDocument
    private let inputBytes: Int
    private var identities: [UInt: UInt] = [:]
    private var reverseIdentities: [UInt: UInt] = [:]
    private var streams: [UInt: CFData] = [:]
    private var objects = 0
    private var copiedBytes = 0
    private var valid = true

    init?(scan: ImageDecodePDFStreamScan, inputBytes: Int) {
        guard let provider = CGDataProvider(data: scan.hidden as CFData),
              let document = CGPDFDocument(provider), !document.isEncrypted else { return nil }
        self.document = document
        self.inputBytes = inputBytes
    }

    func streams(page: CGPDFPage) -> [UInt: CFData]? {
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
        return valid ? streams : nil
    }

    private func pairIdentity(_ original: UInt, _ other: UInt) -> Bool? {
        if let existing = identities[original] { return existing == other ? true : nil }
        guard reverseIdentities[other] == nil else { return nil }
        identities[original] = other
        reverseIdentities[other] = original
        return false
    }

    private func pair(_ dictionary: CGPDFDictionaryRef, _ other: CGPDFDictionaryRef, depth: Int, skipParent: Bool = false, stream: Bool = false) -> Bool {
        guard depth <= 64, let visited = pairIdentity(UInt(bitPattern: dictionary.rawValue), UInt(bitPattern: other.rawValue)) else { return false }
        if visited { return true }
        guard CGPDFDictionaryGetCount(dictionary) == CGPDFDictionaryGetCount(other), CGPDFDictionaryGetCount(dictionary) <= 16384 - objects else { return false }
        ImageDecodePDFDictionaryApply(dictionary) { keyBytes, object in
            guard self.valid else { return }
            let key = String(decoding: keyBytes as Data, as: UTF8.self)
            if skipParent && key == "Parent" { return }
            var otherObject: CGPDFObjectRef?
            guard stream && key == "Filter" && CGPDFDictionaryGetObject(other, ImageDecodePDFStreamScan.hiddenFilter, &otherObject) || CGPDFDictionaryGetObject(other, key, &otherObject), let otherObject = otherObject,
                  self.pair(object, otherObject, depth: depth + 1) else {
                self.valid = false
                return
            }
        }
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
            guard pair(dictionary, otherDictionary, depth: depth + 1, stream: true) else { return false }
            var filter: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(otherDictionary, "Filter", &filter) || CGPDFDictionaryGetObject(otherDictionary, "F", &filter) { return true }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(otherStream, &format), format == .raw, CFDataGetLength(data) <= inputBytes - copiedBytes else { return false }
            copiedBytes += CFDataGetLength(data)
            var length: CGPDFInteger = 0
            if CGPDFDictionaryGetInteger(dictionary, "Length", &length), length >= 0, length == CFDataGetLength(data) {
                streams[UInt(bitPattern: stream.rawValue)] = data
            }
            return true
        case .name:
            guard let value = ImageDecodePDFObjectCopyName(object), let otherValue = ImageDecodePDFObjectCopyName(other) else { return false }
            return value as Data == otherValue as Data
        case .string:
            var value: CGPDFStringRef?, otherValue: CGPDFStringRef?
            guard CGPDFObjectGetValue(object, .string, &value), let value = value,
                  CGPDFObjectGetValue(other, .string, &otherValue), let otherValue = otherValue,
                  let bytes = ImageDecodePDFStringCopyBytes(value), let otherBytes = ImageDecodePDFStringCopyBytes(otherValue) else { return false }
            return bytes as Data == otherBytes as Data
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
}

