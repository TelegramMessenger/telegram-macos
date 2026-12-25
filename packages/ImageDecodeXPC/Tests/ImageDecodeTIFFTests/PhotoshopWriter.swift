struct PhotoshopWriter {
    var width = 4
    var height = 2
    var mode = 3
    var depth = 8
    var planes: [[UInt8]]
    var palette: [UInt8] = []
    var resources: [(number: Int, content: [UInt8])] = []
    var layers: [UInt8] = []
    var isPacked = false

    static func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    static func section(_ content: [UInt8]) -> [UInt8] { number(content.count, 4) + content }

    static func layers(_ count: Int) -> [UInt8] { section(number(count, 2)) + number(0, 4) }

    var file: [UInt8] {
        let number = Self.number, rowBytes = (width * depth + 7) / 8
        var blocks: [UInt8] = []
        for resource in resources {
            blocks += Array("8BIM".utf8) + number(resource.number, 2) + [2, 0x61, 0x62, 0] + Self.section(resource.content)
            if resource.content.count % 2 == 1 { blocks.append(0) }
        }
        var file = Array("8BPS".utf8) + number(1, 2) + [UInt8](repeating: 0, count: 6) + number(planes.count, 2) + number(height, 4) + number(width, 4)
        file += number(depth, 2) + number(mode, 2) + Self.section(palette) + Self.section(blocks) + Self.section(layers) + number(isPacked ? 1 : 0, 2)
        guard isPacked else { return file + Array(planes.joined()) }
        let rows = planes.flatMap { plane -> [[UInt8]] in (0 ..< height).map { [UInt8(rowBytes - 1)] + plane[$0 * rowBytes ..< ($0 + 1) * rowBytes] } }
        return file + rows.flatMap { number($0.count, 2) } + Array(rows.joined())
    }
}
