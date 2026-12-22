import CoreGraphics
import Foundation
import ImageDecodeNative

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

struct ImageDecodePDFStreamScan {
    enum Filter { case none, flate, other }
    struct Structure { let start: Int, filter: Filter, length: Int? }

    static let hiddenFilter = "FilteX"
    private static let structureNames: Set<String> = ["First", "W", "ObjStm", "XRef"]

    private(set) var hidden: Data
    private(set) var structures: [Structure] = []
    private var filterNames: [Int] = []

    static func hidesFilter(in data: Data) -> Bool {
        data.range(of: Data(hiddenFilter.utf8)) != nil
    }

    static func encodedBytes(_ structure: Structure, in data: Data) -> Int {
        let rest = data.count - structure.start
        guard let length = structure.length, let end = data.range(of: Data("endstream".utf8), in: structure.start ..< data.count) else { return rest }
        return min(rest, max(length, end.lowerBound - structure.start))
    }

    func hides(within range: Range<Int>) -> Bool {
        var low = 0, high = filterNames.count
        while low < high {
            let middle = (low + high) / 2
            if filterNames[middle] < range.lowerBound { low = middle + 1 } else { high = middle }
        }
        return low < filterNames.count && filterNames[low] < range.upperBound
    }

    init?(_ data: Data) {
        hidden = Data(data)
        let data = hidden, bytes = Array(data), keyword = Data("stream".utf8)
        var cursor = 0, previous = 0
        while let found = data.range(of: keyword, in: cursor ..< bytes.count) {
            cursor = found.upperBound
            guard Self.follows(dictionaryIn: bytes, keyword: found) else { continue }
            guard let header = Self.header(in: bytes, range: previous ..< found.lowerBound),
                  let entry = Self.entry(in: bytes, range: header ..< found.lowerBound),
                  let start = Self.body(in: bytes, after: found.upperBound) else { return nil }
            previous = found.upperBound
            if entry.structure {
                structures.append(Structure(start: start, filter: entry.filter, length: entry.length))
            } else {
                filterNames += entry.names
            }
        }
        for name in filterNames { hidden[name + 5] = UInt8(ascii: "X") }
    }

    private static func space(_ byte: UInt8) -> Bool {
        byte == 32 || (9 ... 13).contains(byte) && byte != 11 || byte == 0
    }

    private static func regular(_ byte: UInt8) -> Bool {
        !space(byte) && !"()<>[]{}/%".utf8.contains(byte)
    }

    private static func follows(dictionaryIn bytes: [UInt8], keyword: Range<Int>) -> Bool {
        guard keyword.upperBound < bytes.count, !regular(bytes[keyword.upperBound]) else { return false }
        var index = keyword.lowerBound - 1, line = false
        while index >= 0, space(bytes[index]) {
            line = line || bytes[index] == 10 || bytes[index] == 13
            index -= 1
        }
        guard index >= 0 else { return false }
        if index > 0, bytes[index] == UInt8(ascii: ">"), bytes[index - 1] == UInt8(ascii: ">") { return true }
        guard line else { return false }
        while index >= 0, bytes[index] != 10, bytes[index] != 13 {
            if bytes[index] == UInt8(ascii: "%") { return true }
            index -= 1
        }
        return false
    }

    private static func header(in bytes: [UInt8], range: Range<Int>) -> Int? {
        var index = range.upperBound - 3
        while index >= range.lowerBound + 2 {
            if bytes[index] == UInt8(ascii: "o"), bytes[index + 1] == UInt8(ascii: "b"), bytes[index + 2] == UInt8(ascii: "j"),
               space(bytes[index - 1]), (48 ... 57).contains(bytes[index - 2]) { return index + 3 }
            index -= 1
        }
        return nil
    }

    private static func body(in bytes: [UInt8], after keyword: Int) -> Int? {
        var index = keyword
        while index < bytes.count, bytes[index] == 32 || bytes[index] == 9 { index += 1 }
        guard index < bytes.count, bytes[index] == 10 || bytes[index] == 13 else { return nil }
        return index + (bytes[index] == 13 && index + 1 < bytes.count && bytes[index + 1] == 10 ? 2 : 1)
    }

    private static func entry(in bytes: [UInt8], range: Range<Int>) -> (names: [Int], structure: Bool, filter: Filter, length: Int?)? {
        var names: [Int] = [], structure = false, filters: [String] = [], direct = true, started = false
        var open: [UInt8] = [], key: String?, lengths: [Int?] = [], measuresLength = false, index = range.lowerBound
        func pair(_ byte: UInt8) -> Bool { index + 1 < range.upperBound && bytes[index + 1] == byte }
        while index < range.upperBound {
            let byte = bytes[index]
            if space(byte) { index += 1; continue }
            if byte == UInt8(ascii: "%") {
                while index < range.upperBound, bytes[index] != 10, bytes[index] != 13 { index += 1 }
                continue
            }
            if open.isEmpty, !(!started && byte == UInt8(ascii: "<") && pair(byte)) { return nil }
            switch byte {
            case UInt8(ascii: "<") where pair(byte), UInt8(ascii: "["):
                if key == "Filter", byte == UInt8(ascii: "<") || open.count > 1 { direct = false }
                open.append(byte)
                index += byte == UInt8(ascii: "<") ? 2 : 1
                started = true
                continue
            case UInt8(ascii: ">") where pair(byte), UInt8(ascii: "]"):
                guard open.popLast() == (byte == UInt8(ascii: ">") ? UInt8(ascii: "<") : UInt8(ascii: "[")) else { return nil }
                index += byte == UInt8(ascii: ">") ? 2 : 1
                if open.count == 1 { key = nil }
                continue
            case UInt8(ascii: "/"):
                let start = index + 1
                index = start
                while index < range.upperBound, regular(bytes[index]) { index += 1 }
                let escaped = bytes[start ..< index].contains(UInt8(ascii: "#"))
                let name = decoded(bytes[start ..< index])
                structure = structure || open.count == 1 && structureNames.contains(name)
                if open.count == 1, key == nil {
                    key = name
                    measuresLength = name == "Length"
                    if name == "Filter", escaped { direct = false } else if name == "Filter" { names.append(start) }
                    continue
                }
                if key == "Filter" { filters.append(name) }
            case UInt8(ascii: "("):
                var nested = 0
                repeat {
                    if bytes[index] == UInt8(ascii: "\\") { index += 1 } else if bytes[index] == UInt8(ascii: "(") { nested += 1 } else if bytes[index] == UInt8(ascii: ")") { nested -= 1 }
                    index += 1
                } while nested > 0 && index < range.upperBound
                guard nested == 0 else { return nil }
            case UInt8(ascii: "<"):
                while index < range.upperBound, bytes[index] != UInt8(ascii: ">") { index += 1 }
                index += 1
            default:
                guard regular(byte) else { return nil }
                let start = index
                while index < range.upperBound, regular(bytes[index]) { index += 1 }
                let token = String(decoding: bytes[start ..< index], as: UTF8.self), number = Int(token)
                if key == "Filter" || ["DecodeParms", "DP"].contains(key) && (token == "R" || number.map { open.count == 1 || $0 > 512 } ?? false) { direct = false }
                if measuresLength { lengths.append(number) }
            }
            if open.count == 1 { key = nil }
        }
        guard open.isEmpty, started, index == range.upperBound else { return nil }
        let filter: Filter = !direct || names.count > 1 || filters.count > 1 ? .other : filters.isEmpty ? .none : ["FlateDecode", "Fl"].contains(filters[0]) ? .flate : .other
        return (names, structure, filter, lengths.count == 1 ? lengths[0] : nil)
    }

    private static func decoded(_ name: ArraySlice<UInt8>) -> String {
        guard name.count <= 64 else { return "" }
        guard name.contains(UInt8(ascii: "#")) else { return String(decoding: name, as: UTF8.self) }
        let parts = String(decoding: name, as: UTF8.self).components(separatedBy: "#")
        return parts.dropFirst().reduce(parts[0]) { result, part in
            guard let value = UInt8(part.prefix(2), radix: 16) else { return result + "#" + part }
            return result + String(UnicodeScalar(value)) + part.dropFirst(2)
        }
    }
}
