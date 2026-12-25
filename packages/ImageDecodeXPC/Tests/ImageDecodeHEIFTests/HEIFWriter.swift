import Foundation

struct HEIFWriter {
    struct Item {
        var kind = "hvc1"
        var data: [UInt8] = [0, 0, 0, 2, 0x26, 0x01]
        var properties: [Int] = []
        var essential: Set<Int> = []
        var isInData = false
        var isHidden = false
        var protection = 0
        var external = 0
        var method: Int?
        var offset: Int?
    }

    var major = "heic"
    var compatible = ["mif1", "heic"]
    var primary = 1
    var items: [Item] = []
    var properties: [(String, [UInt8])] = []
    var references: [(String, Int, [Int])] = []
    var moreAssociations: [UInt8] = []
    var moreBoxes: [UInt8] = []

    static func number(_ value: Int, _ width: Int) -> [UInt8] {
        (0 ..< width).map { UInt8(truncatingIfNeeded: value >> (8 * (width - 1 - $0))) }
    }

    static func box(_ kind: String, _ body: [UInt8]) -> [UInt8] {
        number(body.count + 8, 4) + Array(kind.utf8) + body
    }

    static func full(_ kind: String, _ version: Int, _ flags: Int, _ body: [UInt8]) -> [UInt8] {
        box(kind, number(version, 1) + number(flags, 3) + body)
    }

    static func size(_ width: Int, _ height: Int) -> (String, [UInt8]) {
        ("ispe", number(0, 4) + number(width, 4) + number(height, 4))
    }

    static func aperture(_ width: Int, _ height: Int, _ x: Int = 0, _ y: Int = 0) -> (String, [UInt8]) {
        ("clap", [width, 1, height, 1, x, 1, y, 1].flatMap { number($0, 4) })
    }

    static func auxiliary(_ name: String) -> (String, [UInt8]) {
        ("auxC", number(0, 4) + Array(name.utf8) + [0])
    }

    static func grid(columns: Int, rows: Int, width: Int, height: Int) -> [UInt8] {
        [0, 0, UInt8(rows - 1), UInt8(columns - 1)] + number(width, 2) + number(height, 2)
    }

    static let configuration: (String, [UInt8]) = ("hvcC", [UInt8](repeating: 1, count: 23))

    static func single(width: Int = 96, height: Int = 64, transforms: [(String, [UInt8])] = []) -> HEIFWriter {
        var writer = HEIFWriter()
        writer.properties = [size(width, height), configuration] + transforms
        writer.items = [Item(properties: Array(1 ... writer.properties.count))]
        return writer
    }

    static func tiles(columns: Int, rows: Int, width: Int, height: Int, side: Int = 512) -> HEIFWriter {
        var writer = HEIFWriter()
        writer.properties = [size(side, side), configuration, size(width, height)]
        writer.items = [Item](repeating: Item(properties: [1, 2], isHidden: true), count: columns * rows)
        writer.items.append(Item(kind: "grid", data: grid(columns: columns, rows: rows, width: width, height: height), properties: [3], isInData: true))
        writer.primary = columns * rows + 1
        writer.references = [("dimg", writer.primary, Array(1 ... columns * rows))]
        return writer
    }

    func written() -> [UInt8] {
        let brands = Self.box("ftyp", Array(major.utf8) + [0, 0, 0, 0] + compatible.flatMap { Array($0.utf8) })
        let inside = items.filter(\.isInData).flatMap(\.data)
        func meta(_ start: Int) -> [UInt8] {
            var file = start, data = 0
            var places: [UInt8] = []
            for (index, item) in items.enumerated() {
                let method = item.method ?? (item.isInData ? 1 : 0)
                let at = item.offset ?? (item.isInData ? data : file)
                places += Self.number(index + 1, 2) + Self.number(method, 2) + Self.number(item.external, 2) + Self.number(1, 2) + Self.number(at, 4) + Self.number(item.data.count, 4)
                if item.isInData { data += item.data.count } else { file += item.data.count }
            }
            let entries = items.enumerated().flatMap { index, item in
                Self.full("infe", 2, item.isHidden ? 1 : 0, Self.number(index + 1, 2) + Self.number(item.protection, 2) + Array(item.kind.utf8) + [0])
            }
            let links = items.enumerated().flatMap { index, item in
                Self.number(index + 1, 2) + [UInt8(item.properties.count)] + item.properties.map { UInt8($0) | (item.essential.contains($0) ? 0x80 : 0) }
            }
            var body = Self.full("hdlr", 0, 0, [0, 0, 0, 0] + Array("pict".utf8) + [UInt8](repeating: 0, count: 13))
            body += Self.full("pitm", 0, 0, Self.number(primary, 2))
            body += Self.full("iinf", 0, 0, Self.number(items.count, 2) + entries)
            body += Self.full("iref", 0, 0, references.flatMap { kind, from, to in
                Self.box(kind, Self.number(from, 2) + Self.number(to.count, 2) + to.flatMap { Self.number($0, 2) })
            })
            let associations = Self.full("ipma", 0, 0, Self.number(items.count, 4) + links)
            body += Self.box("iprp", Self.box("ipco", properties.flatMap { Self.box($0.0, $0.1) }) + associations + moreAssociations)
            body += Self.box("idat", inside)
            body += Self.full("iloc", 1, 0, [0x44, 0x00] + Self.number(items.count, 2) + places)
            return Self.full("meta", 0, 0, body + moreBoxes)
        }
        let start = brands.count + meta(0).count + 8
        return brands + meta(start) + Self.box("mdat", items.filter { !$0.isInData }.flatMap(\.data))
    }
}
