struct TIFFWriter {
    var fields: [Int: [Int]]
    let cells: [[UInt8]]

    init(_ width: Int, _ height: Int, samples: Int = 1, photometric: Int = 1, compression: Int = 1, rows: Int? = nil, cells: [[UInt8]]) {
        fields = [256: [width], 257: [height], 258: [Int](repeating: 8, count: samples), 259: [compression], 262: [photometric], 277: [samples], 278: [rows ?? height]]
        self.cells = cells
    }

    static func file(_ pages: [TIFFWriter]) -> [UInt8] {
        func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        var file: [UInt8] = [0x49, 0x49, 42, 0, 0, 0, 0, 0], link = 4
        for page in pages {
            var fields = page.fields, entries: [UInt8] = []
            fields[273] = []
            fields[279] = page.cells.map(\.count)
            for cell in page.cells {
                fields[273]?.append(file.count)
                file += cell
            }
            for (tag, values) in fields.sorted(by: { $0.key < $1.key }) {
                let isRatio = tag == 282 || tag == 283, size = tag == 34675 || tag == 347 ? 1 : 4
                let bytes = values.flatMap { number($0, size) }
                entries += number(tag, 2) + number(isRatio ? 5 : size == 1 ? 7 : 4, 2) + number(isRatio ? values.count / 2 : values.count, 4)
                if bytes.count > 4 {
                    entries += number(file.count, 4)
                    file += bytes
                } else {
                    entries += bytes + [UInt8](repeating: 0, count: 4 - bytes.count)
                }
            }
            file.replaceSubrange(link ..< link + 4, with: number(file.count, 4))
            file += number(fields.count, 2) + entries
            link = file.count
            file += number(0, 4)
        }
        return file
    }

    var file: [UInt8] { Self.file([self]) }
}
