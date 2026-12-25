import Foundation

struct UpdateFeedReader {
    private(set) var items: [UpdateItem] = []
    private var rest: Substring
    private var path: [String] = []
    private var text = "", notes = "", minimumSystem = ""
    private var enclosures: [[String: String]] = []

    init?(_ feed: Data) {
        guard let feed = String(data: feed, encoding: .utf8) else { return nil }
        rest = feed[...]
        while let start = rest.firstIndex(of: "<") {
            guard let content = Self.plain(rest[..<start]) else { return nil }
            text += content
            rest = rest[start...].dropFirst()
            guard readMarkup() else { return nil }
        }
        guard path.isEmpty, rest.allSatisfy(\.isWhitespace) else { return nil }
    }

    private mutating func take(until end: String) -> Substring? {
        guard let range = rest.range(of: end) else { return nil }
        defer { rest = rest[range.upperBound...] }
        return rest[..<range.lowerBound]
    }

    private mutating func skip(_ prefix: String) -> Bool {
        guard rest.hasPrefix(prefix) else { return false }
        rest = rest.dropFirst(prefix.count)
        return true
    }

    private mutating func readMarkup() -> Bool {
        if skip("?") { return take(until: "?>") != nil }
        if skip("!--") { return take(until: "-->") != nil }
        if skip("![CDATA[") {
            guard let block = take(until: "]]>") else { return false }
            text += block
            return true
        }
        if skip("/") {
            guard let name = take(until: ">"), let open = path.last, open == name.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            close()
            return true
        }
        return readElement()
    }

    private mutating func readElement() -> Bool {
        guard let name = readName() else { return false }
        var attributes: [String: String] = [:]
        while true {
            rest = rest.drop(while: \.isWhitespace)
            if skip(">") {
                open(name, attributes)
                return true
            }
            if skip("/>") {
                open(name, attributes)
                close()
                return true
            }
            guard let key = readName(), skip("="), let quote = rest.first, quote == "\"" || quote == "'" else { return false }
            rest = rest.dropFirst()
            guard let value = take(until: String(quote)).flatMap(Self.plain), attributes.updateValue(value, forKey: key) == nil else { return false }
        }
    }

    private mutating func readName() -> String? {
        let name = rest.prefix { $0.isLetter || $0.isNumber || ":_-.".contains($0) }
        rest = rest[name.endIndex...]
        return name.isEmpty ? nil : String(name)
    }

    private mutating func open(_ name: String, _ attributes: [String: String]) {
        path.append(name)
        text = ""
        if path == ["rss", "channel", "item"] { (notes, minimumSystem, enclosures) = ("", "", []) }
        if path == ["rss", "channel", "item", "enclosure"] { enclosures.append(attributes) }
    }

    private mutating func close() {
        switch path {
        case ["rss", "channel", "item", "description"]: notes = text
        case ["rss", "channel", "item", "sparkle:minimumSystemVersion"]: minimumSystem = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case ["rss", "channel", "item"]: items += enclosures.compactMap { UpdateItem($0, notes: notes, minimumSystem: minimumSystem) }
        default: break
        }
        path.removeLast()
    }

    private static let entities = ["lt": "<", "gt": ">", "amp": "&", "quot": "\"", "apos": "'"]

    private static func plain(_ text: Substring) -> String? {
        var result = "", rest = text
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            guard let end = rest[start...].firstIndex(of: ";") else { return nil }
            let name = String(rest[start..<end].dropFirst())
            if let value = entities[name] {
                result += value
            } else {
                let number = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
                guard let scalar = number.flatMap(Unicode.Scalar.init) else { return nil }
                result.unicodeScalars.append(scalar)
            }
            rest = rest[end...].dropFirst()
        }
        return result + rest
    }
}
