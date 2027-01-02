struct PhotoshopWriter {
    var width = 4
    var height = 2
    var mode = 3
    var planes: [[UInt8]]
    var resources: [(number: Int, content: [UInt8])] = []
    var layers: [UInt8] = []

    static func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    static func section(_ content: [UInt8]) -> [UInt8] { number(content.count, 4) + content }

    static func layers(_ count: Int) -> [UInt8] { section(number(count, 2)) + number(0, 4) }

    var file: [UInt8] {
        let number = Self.number
        var blocks: [UInt8] = []
        for resource in resources {
            blocks += Array("8BIM".utf8) + number(resource.number, 2) + [2, 0x61, 0x62, 0] + Self.section(resource.content)
            if resource.content.count % 2 == 1 { blocks.append(0) }
        }
        var file = Array("8BPS".utf8) + number(1, 2) + [UInt8](repeating: 0, count: 6) + number(planes.count, 2) + number(height, 4) + number(width, 4)
        file += number(8, 2) + number(mode, 2) + Self.section([]) + Self.section(blocks) + Self.section(layers) + number(0, 2)
        return file + Array(planes.joined())
    }
}
