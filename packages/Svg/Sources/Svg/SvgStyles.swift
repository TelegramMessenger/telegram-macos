import Foundation

final class SvgStyles {
    private(set) var classes: [[UInt8]: [[UInt8]]] = [:]
    private(set) var slots: [CGRect] = []
    private let memory: SvgWorkingMemory
    private var element: SvgText?
    private var sheet: [UInt8] = [], length = 0
    private var patternDepth = 0

    init?(_ bytes: [UInt8], memory: SvgWorkingMemory) {
        self.memory = memory
        guard SvgMarkup.read(bytes, visit), !memory.isExceeded, slots.count <= 4096 else { return nil }
    }

    private func visit(_ event: SvgMarkup.Event) -> Bool {
        switch event {
        case let .start(name, attributes):
            element = name
            (sheet, length) = ([], 0)
            start(String(decoding: name.prefix(16), as: UTF8.self), attributes)
        case let .text(text, isEscaped):
            guard let element, element.elementsEqual("style".utf8) else { break }
            let part = SvgMarkup.decoded(text, isEscaped: isEscaped)
            sheet += part
            length += Self.units(part[...])
            return memory.allows(text: length)
        case let .end(name):
            if let element, element.elementsEqual("style".utf8) { readSheet() }
            if name.elementsEqual("g".utf8), patternDepth > 0 { patternDepth -= 1 }
            element = nil
        }
        return true
    }

    private func start(_ name: String, _ attributes: SvgMarkup.Attributes) {
        func value(_ name: String) -> String? { attributes.first { $0.name.elementsEqual(name.utf8) }.map { String(decoding: SvgMarkup.decoded($0.value), as: UTF8.self) } }
        if name == "g", patternDepth > 0 || value("id") == "GiftPatterns" { patternDepth += 1 }
        guard patternDepth > 0, name == "rect", let fill = value("fill") ?? value("style").flatMap(Self.fill),
              ["#ff00ff", "#f0f"].contains(where: { fill.range(of: $0, options: .caseInsensitive) != nil }) else { return }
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

    func applied(to text: SvgText) -> [UInt8]? {
        let mark = Array("class=\"".utf8)
        var result: [UInt8] = [], units = 0, left = Self.units(text), offset = text.startIndex
        guard memory.allows(text: left) else { return nil }
        if classes.isEmpty { return Array(text) }
        func take(_ part: SvgText) {
            result += part
            units += Self.units(part)
        }
        while offset < text.endIndex {
            var open = offset
            while open < text.endIndex, !text.starts(mark, at: open) { open += 1 }
            let start = min(text.endIndex, open + mark.count)
            guard let close = text[start...].firstIndex(of: UInt8(ascii: "\"")) else {
                take(text[offset...])
                break
            }
            let style = classes[Array(text[start ..< close])].map { Array($0.joined(separator: [UInt8(ascii: ";")])) }
            take(text[offset ..< (style == nil ? close : open)])
            if let style { take((Array("style=\"".utf8) + style)[...]) }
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
