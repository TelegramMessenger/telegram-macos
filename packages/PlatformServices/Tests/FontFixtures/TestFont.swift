public struct TestFont {
    private let family: String, style: String, characters: String, advance: Int
    private var postScript: String { family.filter { $0 != " " } + "-" + style }

    public init(family: String = "Test", style: String = "Book", characters: String, advance: Int = 500) {
        (self.family, self.style, self.characters, self.advance) = (family, style, characters, advance)
    }

    private static func number(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    private static func words(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 2) } }

    public static func collection(_ fonts: [[UInt8]]) -> [UInt8] {
        var header = Array("ttcf".utf8) + number(0x10000, 4) + number(fonts.count, 4), body: [UInt8] = []
        for var font in fonts {
            let start = 12 + fonts.count * 4 + body.count
            header += number(start, 4)
            for at in (0..<Int(font[5])).map({ 20 + $0 * 16 }) {
                font.replaceSubrange(at..<at + 4, with: number(font[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } + start, 4))
            }
            body += font
        }
        return header + body
    }

    public func bytes() -> [UInt8] {
        let scalars = Array(characters.unicodeScalars)
        let count = scalars.count + 1
        let square = Self.words([1, 0, 0, 400, 700, 3, 0]) + [1, 1, 1, 1] + Self.words([0, 400, 0, -400, 0, 0, 700, 0])
        var head = [UInt8](repeating: 0, count: 54)
        head.replaceSubrange(18 ..< 20, with: Self.words([1000]))
        head.replaceSubrange(36 ..< 44, with: Self.words([0, -200, 500, 800]))
        let hhea = Self.number(0x10000, 4) + Self.words([800, -200, 0]) + [UInt8](repeating: 0, count: 24) + Self.words([count])
        var metrics = [UInt8](repeating: 0, count: 96)
        metrics.replaceSubrange(0 ..< 2, with: Self.words([4]))
        var sorted = scalars.enumerated().map { (Int($0.element.value), $0.offset + 1) }
        sorted.sort { $0.0 < $1.0 }
        let groups = sorted.flatMap { Self.number($0.0, 4) + Self.number($0.0, 4) + Self.number($0.1, 4) }
        let map = Self.words([0, 1, 3, 10]) + Self.number(12, 4) + Self.words([12, 0]) + Self.number(16 + groups.count, 4) + Self.number(0, 4) + Self.number(sorted.count, 4) + groups
        let texts = [family, style, postScript].map { Self.words($0.utf16.map { Int($0) }) }
        let records = zip([1, 2, 6], texts.indices).map { [3, 1, 0x409, $0, texts[$1].count, texts[..<$1].joined().count] }
        let names = Self.words([0, 3, 42] + records.joined()) + texts.joined()
        let tables: [(String, [UInt8])] = [
            ("name", names), ("OS/2", metrics), ("cmap", map), ("glyf", (0 ..< count).flatMap { _ in square }), ("head", head), ("hhea", hhea),
            ("hmtx", (0 ..< count).flatMap { _ in Self.words([advance, 0]) }), ("loca", Self.words((0 ... count).map { $0 * square.count / 2 })),
            ("maxp", Self.number(0x5000, 4) + Self.words([count])),
        ]
        var header = Self.number(0x10000, 4) + Self.words([tables.count, 0, 0, 0]), body: [UInt8] = []
        for (tag, table) in tables {
            header += Array(tag.utf8) + Self.number(0, 4) + Self.number(12 + tables.count * 16 + body.count, 4) + Self.number(table.count, 4)
            body += table
        }
        return header + body
    }
}
