import Foundation
import ImageDecodeValidation

public struct HEIFPicture {
    enum Codec {
        case hevc
        case av1
    }

    struct Coded {
        let configuration: Range<Int>
        let data: [Range<Int>]
    }

    struct Layer {
        let codec: Codec
        let columns: Int
        let rows: Int
        let cell: (width: Int, height: Int)
        let size: (width: Int, height: Int)
        let pictures: [Coded]
        let color: HEIFColor
    }

    struct Area: Equatable {
        var x, y, width, height: Int
    }

    private static let maximumTiles = 1024
    private static let understood = ["ispe", "irot", "imir", "clap", "colr", "pixi", "hvcC", "av1C", "auxC", "pasp", "clli", "mdcv"].map(HEIFBox.code)
    private static let alphaNames = ["urn:mpeg:hevc:2015:auxid:1", "urn:mpeg:mpegB:cicp:systems:auxiliary:alpha"].map { Array($0.utf8) + [0] }
    private static let turns = [[1, 0, 0, 1], [-1, 0, 0, 1], [-1, 0, 0, -1], [1, 0, 0, -1], [0, 1, 1, 0], [0, -1, 1, 0], [0, -1, -1, 0], [0, 1, -1, 0]]

    public let type: String
    public let width: Int
    public let height: Int
    public let orientation: Int
    public var hasAlpha: Bool { alpha != nil }
    let colour: Layer
    let alpha: Layer?
    let area: Area
    let bytes: [UInt8]

    public static func hasHeader(_ data: Data) -> Bool {
        data.count >= 12 && data.dropFirst(4).starts(with: Array("ftyp".utf8))
    }

    public init?(_ bytes: [UInt8]) {
        var file = HEIFFields(bytes, 0 ..< bytes.count)
        guard let first = file.box(), first.kind == HEIFBox.code("ftyp"), let type = Self.type(bytes, first.body) else { return nil }
        var meta: Range<Int>?
        while meta == nil, let box = file.box() {
            if box.kind == HEIFBox.code("meta") { meta = box.body }
        }
        guard let body = meta, let items = HEIFItems(bytes, meta: body), let properties = Self.properties(items.primary, items),
              let colour = Self.layer(items.primary, bytes, items) else { return nil }
        var alpha: Layer?
        if let id = items.references.first(where: { $0.kind == HEIFBox.code("auxl") && $0.to.contains(items.primary) && Self.isAlpha($0.from, bytes, items) })?.from {
            guard let layer = Self.layer(id, bytes, items), layer.size == colour.size else { return nil }
            alpha = layer
        }
        var area = Area(x: 0, y: 0, width: colour.size.width, height: colour.size.height), turn = Self.turns[0]
        for property in properties {
            var fields = HEIFFields(bytes, property.body)
            switch property.kind {
            case HEIFBox.code("irot"):
                guard let quarters = fields.number(1) else { return nil }
                for _ in 0 ..< quarters & 3 { turn = Self.then(turn, [0, 1, -1, 0]) }
            case HEIFBox.code("imir"):
                guard let axis = fields.number(1) else { return nil }
                turn = Self.then(turn, axis & 1 == 0 ? [1, 0, 0, -1] : [-1, 0, 0, 1])
            case HEIFBox.code("clap"):
                guard let cut = Self.cut(&fields, from: area, orientation: Self.orientation(turn)) else { return nil }
                area = cut
            default:
                break
            }
        }
        (self.type, self.colour, self.alpha, self.area, self.bytes) = (type, colour, alpha, area, bytes)
        (width, height, orientation) = (area.width, area.height, Self.orientation(turn))
    }

    private static func type(_ bytes: [UInt8], _ range: Range<Int>) -> String? {
        var fields = HEIFFields(bytes, range)
        guard let major = fields.code(), fields.take(4) != nil else { return nil }
        var brands = [major]
        while brands.count < 64, let brand = fields.code() { brands.append(brand) }
        func isNamed(_ names: [String]) -> Bool { names.contains { brands.contains(HEIFBox.code($0)) } }
        if major == HEIFBox.code("avis") || major == HEIFBox.code("msf1") { return nil }
        if isNamed(["heic", "heix"]) { return "public.heic" }
        if major == HEIFBox.code("avif") { return "public.avif" }
        return isNamed(["mif1", "mif2", "miaf", "heim", "heis"]) ? "public.heif" : nil
    }

    private static func properties(_ id: Int, _ items: HEIFItems) -> [HEIFBox]? {
        var found: [HEIFBox] = []
        for association in items.associations[id] ?? [] {
            guard association.property <= items.properties.count else { return nil }
            let property = items.properties[association.property - 1]
            guard !association.isEssential || understood.contains(property.kind) else { return nil }
            found.append(property)
        }
        return found
    }

    private static func isAlpha(_ id: Int, _ bytes: [UInt8], _ items: HEIFItems) -> Bool {
        guard let property = properties(id, items)?.first(where: { $0.kind == HEIFBox.code("auxC") }) else { return false }
        var fields = HEIFFields(bytes, property.body)
        guard fields.version() != nil else { return false }
        return alphaNames.contains { bytes[fields.rest].starts(with: $0) }
    }

    private static func layer(_ id: Int, _ bytes: [UInt8], _ items: HEIFItems) -> Layer? {
        guard items.kinds[id] == HEIFBox.code("grid") else {
            guard let one = coded(id, bytes, items) else { return nil }
            var color = HEIFColor()
            color.read(bytes, properties(id, items) ?? [])
            return Layer(codec: one.codec, columns: 1, rows: 1, cell: one.size, size: one.size, pictures: [one.picture], color: color)
        }
        guard let own = properties(id, items), let extents = items.extents[id],
              let tiles = items.references.first(where: { $0.kind == HEIFBox.code("dimg") && $0.from == id })?.to, tiles.count <= maximumTiles else { return nil }
        var data: [UInt8] = []
        for extent in extents { data += bytes[extent].prefix(16 - data.count) }
        var fields = HEIFFields(data, 0 ..< data.count)
        guard fields.number(1) == 0, let flags = fields.number(1), let lastRow = fields.number(1), let lastColumn = fields.number(1),
              let width = fields.number(flags & 1 == 0 ? 2 : 4), let height = fields.number(flags & 1 == 0 ? 2 : 4),
              ImageDecodeLimits.validSource(width: width, height: height), tiles.count == (lastRow + 1) * (lastColumn + 1) else { return nil }
        var pictures: [Coded] = [], found: (codec: Codec, size: (width: Int, height: Int))?, room = bytes.count
        for tile in tiles {
            guard let one = coded(tile, bytes, items), found == nil || found?.codec == one.codec && found?.size.width == one.size.width && found?.size.height == one.size.height else { return nil }
            room -= one.picture.data.reduce(0) { $0 + $1.count }
            guard room >= 0 else { return nil }
            found = (one.codec, one.size)
            pictures.append(one.picture)
        }
        guard let first = found, covers(width, lastColumn + 1, first.size.width), covers(height, lastRow + 1, first.size.height),
              pictures.count * first.size.width * first.size.height <= 2 * ImageDecodeLimits.maximumSourcePixels else { return nil }
        var color = HEIFColor()
        color.read(bytes, own)
        color.read(bytes, properties(tiles[0], items) ?? [])
        return Layer(codec: first.codec, columns: lastColumn + 1, rows: lastRow + 1, cell: first.size, size: (width, height), pictures: pictures, color: color)
    }

    private static func covers(_ whole: Int, _ count: Int, _ side: Int) -> Bool {
        count * side >= whole && (count - 1) * side < whole
    }

    private static func coded(_ id: Int, _ bytes: [UInt8], _ items: HEIFItems) -> (codec: Codec, size: (width: Int, height: Int), picture: Coded)? {
        let codec: Codec, configuration: String
        switch items.kinds[id] {
        case HEIFBox.code("hvc1"): (codec, configuration) = (.hevc, "hvcC")
        case HEIFBox.code("av01"): (codec, configuration) = (.av1, "av1C")
        default: return nil
        }
        guard let properties = properties(id, items), let data = items.extents[id], data.reduce(0, { $0 + $1.count }) <= bytes.count,
              let settings = properties.first(where: { $0.kind == HEIFBox.code(configuration) })?.body, !settings.isEmpty, settings.count <= 1 << 16,
              let extent = properties.first(where: { $0.kind == HEIFBox.code("ispe") })?.body else { return nil }
        var fields = HEIFFields(bytes, extent)
        guard fields.version() != nil, let width = fields.number(4), let height = fields.number(4), ImageDecodeLimits.validSource(width: width, height: height) else { return nil }
        return (codec, (width, height), Coded(configuration: settings, data: data))
    }

    private static func then(_ turn: [Int], _ next: [Int]) -> [Int] {
        [next[0] * turn[0] + next[1] * turn[2], next[0] * turn[1] + next[1] * turn[3], next[2] * turn[0] + next[3] * turn[2], next[2] * turn[1] + next[3] * turn[3]]
    }

    private static func orientation(_ turn: [Int]) -> Int {
        (turns.firstIndex(of: turn) ?? 0) + 1
    }

    private static func cut(_ fields: inout HEIFFields, from area: Area, orientation: Int) -> Area? {
        var values: [Int] = []
        for _ in 0 ..< 8 {
            guard let value = fields.number(4) else { return nil }
            values.append(value)
        }
        let (across, down) = orientation > 4 ? (area.height, area.width) : (area.width, area.height)
        guard let horizontal = side(values[0], values[1], shift: values[4], values[5], of: across),
              let vertical = side(values[2], values[3], shift: values[6], values[7], of: down) else { return nil }
        func within(_ x: Int, _ y: Int) -> (x: Int, y: Int) {
            let right = area.width - 1, bottom = area.height - 1
            switch orientation {
            case 2: return (right - x, y)
            case 3: return (right - x, bottom - y)
            case 4: return (x, bottom - y)
            case 5: return (y, x)
            case 6: return (y, bottom - x)
            case 7: return (right - y, bottom - x)
            case 8: return (right - y, x)
            default: return (x, y)
            }
        }
        let first = within(horizontal.start, vertical.start), last = within(horizontal.start + horizontal.length - 1, vertical.start + vertical.length - 1)
        return Area(x: area.x + min(first.x, last.x), y: area.y + min(first.y, last.y), width: abs(first.x - last.x) + 1, height: abs(first.y - last.y) + 1)
    }

    private static func side(_ length: Int, _ parts: Int, shift: Int, _ shiftParts: Int, of whole: Int) -> (start: Int, length: Int)? {
        guard parts > 0, shiftParts > 0, shiftParts <= Int(Int32.max), length / parts > 0, length / parts <= whole else { return nil }
        let kept = length / parts, spare = whole - kept
        let start = (spare * shiftParts + 2 * Int(Int32(truncatingIfNeeded: shift))) / (2 * shiftParts)
        return (0 ... spare).contains(start) ? (start, kept) : nil
    }
}
