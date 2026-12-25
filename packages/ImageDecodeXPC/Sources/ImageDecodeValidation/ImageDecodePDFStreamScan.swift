import Foundation

public struct ImageDecodePDFStreamScan {
    public enum Filter: Equatable { case none, flate, other }
    public struct Structure: Equatable { public let start: Int, filter: Filter, length: Int? }

    public static let hiddenFilter = "FilteX"
    private static let structureNames: Set<String> = ["First", "W", "ObjStm", "XRef"]

    public private(set) var hidden: Data
    public private(set) var structures: [Structure] = []
    private var filterNames: [Int] = []

    public static func hidesFilter(in data: Data) -> Bool {
        data.range(of: Data(hiddenFilter.utf8)) != nil
    }

    public static func encodedBytes(_ structure: Structure, in data: Data) -> Int {
        let rest = data.count - structure.start
        guard let length = structure.length, let end = data.range(of: Data("endstream".utf8), in: structure.start ..< data.count) else { return rest }
        return min(rest, max(length, end.lowerBound - structure.start))
    }

    public func hides(within range: Range<Int>) -> Bool {
        var low = 0, high = filterNames.count
        while low < high {
            let middle = (low + high) / 2
            if filterNames[middle] < range.lowerBound { low = middle + 1 } else { high = middle }
        }
        return low < filterNames.count && filterNames[low] < range.upperBound
    }

    public init?(_ data: Data) {
        hidden = Data(data)
        let bytes = Array(data)
        var cursor = 0, previous = 0
        while let found = Self.keyword(in: bytes, from: cursor) {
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

    private static func keyword(in bytes: [UInt8], from start: Int) -> Range<Int>? {
        var end = start + 6
        while end <= bytes.count {
            switch bytes[end - 1] {
            case UInt8(ascii: "s"): end += 5
            case UInt8(ascii: "t"): end += 4
            case UInt8(ascii: "r"): end += 3
            case UInt8(ascii: "e"): end += 2
            case UInt8(ascii: "a"): end += 1
            case UInt8(ascii: "m") where bytes[end - 6 ..< end].elementsEqual("stream".utf8): return end - 6 ..< end
            default: end += 6
            }
        }
        return nil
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
