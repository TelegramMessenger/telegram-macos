import Foundation

func svgUtf16Units(_ bytes: [UInt8]) -> Int? {
    var index = 0, units = 0
    let count = bytes.count
    while index < count {
        while index &+ 8 <= count {
            let mask = bytes[index] | bytes[index &+ 1] | bytes[index &+ 2] | bytes[index &+ 3]
                | bytes[index &+ 4] | bytes[index &+ 5] | bytes[index &+ 6] | bytes[index &+ 7]
            if mask < 0x80 {
                units &+= 8
                index &+= 8
            } else {
                break
            }
        }
        guard index < count else { break }
        let b = bytes[index]
        if b < 0x80 {
            units &+= 1
            index &+= 1
        } else if b >= 0xC2, b <= 0xDF {
            guard index + 1 < count, bytes[index + 1] & 0xC0 == 0x80 else { return nil }
            units &+= 1
            index &+= 2
        } else if b >= 0xE0, b <= 0xEF {
            guard index + 2 < count else { return nil }
            let b1 = bytes[index + 1], b2 = bytes[index + 2]
            guard b2 & 0xC0 == 0x80 else { return nil }
            if b == 0xE0 { guard b1 >= 0xA0 && b1 <= 0xBF else { return nil } }
            else if b == 0xED { guard b1 >= 0x80 && b1 <= 0x9F else { return nil } }
            else { guard b1 & 0xC0 == 0x80 else { return nil } }
            units &+= 1
            index &+= 3
        } else if b >= 0xF0, b <= 0xF4 {
            guard index + 3 < count else { return nil }
            let b1 = bytes[index + 1], b2 = bytes[index + 2], b3 = bytes[index + 3]
            guard b2 & 0xC0 == 0x80, b3 & 0xC0 == 0x80 else { return nil }
            if b == 0xF0 { guard b1 >= 0x90 && b1 <= 0xBF else { return nil } }
            else if b == 0xF4 { guard b1 >= 0x80 && b1 <= 0x8F else { return nil } }
            else { guard b1 & 0xC0 == 0x80 else { return nil } }
            units &+= 2
            index &+= 4
        } else {
            return nil
        }
    }
    return units
}

final class SvgStyles {
    private(set) var classes: [[UInt8]: [[UInt8]]] = [:]
    private(set) var slots: [CGRect] = []
    private(set) var hasGiftPatterns = false
    private let memory: SvgWorkingMemory
    private var inStyle = false
    private var sheet: [UInt8] = [], length = 0
    private var patternDepth = 0

    init(memory: SvgWorkingMemory) { self.memory = memory }

    func visit(_ event: SvgMarkup.Event, in bytes: [UInt8]) -> Bool {
        switch event {
        case let .start(name, attributes):
            inStyle = name.count == 5 && svgBytesEqual(bytes, name, "style")
            if inStyle { (sheet, length) = ([], 0) }
            if name.count == 1, bytes[name.lowerBound] | 32 == UInt8(ascii: "g") {
                let first = bytes[name.lowerBound]
                if first == UInt8(ascii: "g"), patternDepth > 0 {
                    patternDepth += 1
                } else if let idAttr = attributes.first(where: { $0.name.count == 2 && (bytes[$0.name.lowerBound] | 32) == UInt8(ascii: "i") && (bytes[$0.name.lowerBound &+ 1] | 32) == UInt8(ascii: "d") }) {
                    let raw = bytes[idAttr.value]
                    let decoded = raw.contains(UInt8(ascii: "&")) ? SvgMarkup.decoded(raw)[...] : raw
                    if first == UInt8(ascii: "g"), bytes[idAttr.name.lowerBound] == UInt8(ascii: "i"), bytes[idAttr.name.lowerBound &+ 1] == UInt8(ascii: "d"), decoded.equals("GiftPatterns") { patternDepth += 1 }
                    if decoded.starts("giftpatterns".utf8, at: decoded.startIndex, ignoresCase: true) { hasGiftPatterns = true }
                }
            } else if patternDepth > 0, name.count == 4, svgBytesEqual(bytes, name, "rect") {
                addSlot(attributes, in: bytes)
            }
        case let .text(text, isEscaped):
            guard inStyle else { break }
            let part = SvgMarkup.decoded(bytes[text], isEscaped: isEscaped)
            sheet += part
            length += Self.units(part[...])
            return memory.allows(text: length)
        case let .end(name):
            if inStyle { readSheet() }
            if patternDepth > 0, name.count == 1, bytes[name.lowerBound] == UInt8(ascii: "g") { patternDepth -= 1 }
            inStyle = false
        }
        return true
    }

    private func addSlot(_ attributes: SvgMarkup.Attributes, in bytes: [UInt8]) {
        func value(_ name: String) -> String? { attributes.first { svgBytesEqual(bytes, $0.name, name) }.map { String(decoding: SvgMarkup.decoded(bytes[$0.value]), as: UTF8.self) } }
        guard let fill = value("fill") ?? value("style").flatMap(Self.fill),
              fill.range(of: "#ff00ff", options: .caseInsensitive) != nil || fill.range(of: "#f0f", options: .caseInsensitive) != nil else { return }
        func side(_ name: String) -> Double { value(name).map { ($0 as NSString).doubleValue } ?? 0 }
        slots.append(CGRect(x: side("x"), y: side("y"), width: side("width"), height: side("height")))
    }

    private static func fill(_ style: String) -> String? {
        guard let start = style.range(of: "fill:", options: .caseInsensitive)?.upperBound else { return nil }
        return String(style[start...].prefix { $0 != ";" }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func readSheet() {
        for rule in sheet.split(separator: UInt8(ascii: "}"), omittingEmptySubsequences: false) {
            guard let brace = rule.firstIndex(of: UInt8(ascii: "{")) else { continue }
            let declarations = Array(rule[(brace + 1)...])
            var names = Set<[UInt8]>()
            for selector in rule[..<brace].split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false) {
                guard let dot = selector.lastIndex(of: UInt8(ascii: ".")) else { continue }
                let name = Array(String(decoding: selector[(dot + 1)...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).utf8)
                if names.insert(name).inserted { classes[name, default: []].append(declarations) }
            }
        }
    }

    func applied(to text: SvgText, knownUnits: Int? = nil) -> [UInt8]? {
        var result: [UInt8] = [], units = 0, left = knownUnits ?? Self.units(text), offset = text.startIndex
        guard memory.allows(text: left) else { return nil }
        if classes.isEmpty { return Array(text) }
        result.reserveCapacity(text.count)
        let mark = "class=\"".utf8, stylePrefix = "style=\"".utf8
        func take(_ part: SvgText) {
            result.append(contentsOf: part)
            units += Self.units(part)
        }
        while offset < text.endIndex {
            var open = offset
            while open < text.endIndex, !(text[open] == UInt8(ascii: "c") && text.starts(mark, at: open)) { open += 1 }
            let start = min(text.endIndex, open + mark.count)
            guard let close = text[start...].firstIndex(of: UInt8(ascii: "\"")) else {
                take(text[offset...])
                break
            }
            let style = classes[Array(text[start ..< close])].map { Array($0.joined(separator: [UInt8(ascii: ";")])) }
            take(text[offset ..< (style == nil ? close : open)])
            if let style {
                result.append(contentsOf: stylePrefix)
                result.append(contentsOf: style)
                units += stylePrefix.count + Self.units(style[...])
            }
            left -= Self.units(text[offset ..< close])
            offset = close
            guard memory.allows(text: units + left) else { return nil }
        }
        return result
    }

    private static func units(_ text: SvgText) -> Int { text.reduce(0) { $0 + ($1 & 0xC0 == 0x80 ? 0 : $1 >= 0xF0 ? 2 : 1) } }
}

final class SvgWorkingMemory {
    private static let key = "org.telegram.svg.memory", mostText = 1 << 26

    static var current: SvgWorkingMemory {
        if let known = Thread.current.threadDictionary[key] as? SvgWorkingMemory { return known }
        return install(limit: 0)
    }

    static var ofPicture: SvgWorkingMemory { current.limit == nil ? SvgWorkingMemory(limit: 0) : current }

    @discardableResult
    static func install(limit: Int) -> SvgWorkingMemory {
        let memory = SvgWorkingMemory(limit: limit)
        Thread.current.threadDictionary[key] = memory
        return memory
    }

    let limit: Int?
    var isExceeded = false

    private init(limit: Int) { self.limit = limit > 0 ? limit : nil }

    func allows(text units: Int) -> Bool {
        guard units > limit.map({ $0 / 8 }) ?? Self.mostText else { return true }
        isExceeded = true
        return false
    }
}
