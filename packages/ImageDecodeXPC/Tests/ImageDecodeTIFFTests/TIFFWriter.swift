struct TIFFWriter {
    var isLittleEndian = true
    var fields: [Int: [Int]] = [:]
    var cells: [[UInt8]] = []

    init(_ width: Int, _ height: Int, bits: Int = 8, samples: Int = 1, photometric: Int = 1, compression: Int = 1, rows: Int? = nil, cells: [[UInt8]]) {
        fields = [256: [width], 257: [height], 258: [Int](repeating: bits, count: samples), 259: [compression], 262: [photometric], 277: [samples], 278: [rows ?? height]]
        self.cells = cells
    }

    static func file(_ pages: [TIFFWriter], next: Int = 0) -> [UInt8] {
        let isLittleEndian = pages[0].isLittleEndian
        func number(_ value: Int, _ size: Int) -> [UInt8] {
            let bytes = (0 ..< size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            return isLittleEndian ? bytes : bytes.reversed()
        }
        var file: [UInt8] = (isLittleEndian ? [0x49, 0x49, 42, 0] : [0x4d, 0x4d, 0, 42]) + [0, 0, 0, 0], link = 4
        for page in pages {
            var fields = page.fields, offsets: [Int] = []
            for cell in page.cells {
                offsets.append(file.count)
                file += cell
            }
            let isTiled = fields[322] != nil
            fields[isTiled ? 324 : 273] = fields[isTiled ? 324 : 273] ?? offsets
            fields[isTiled ? 325 : 279] = fields[isTiled ? 325 : 279] ?? page.cells.map(\.count)
            fields = fields.filter { !$0.value.isEmpty }
            var entries: [UInt8] = []
            for (tag, values) in fields.sorted(by: { $0.key < $1.key }) {
                let isRatio = tag == 282 || tag == 283 || tag == 529 || tag == 532, size = tag == 34675 || tag == 347 ? 1 : 4, bytes = values.flatMap { number($0, size) }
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
        file.replaceSubrange(link ..< link + 4, with: number(next, 4))
        return file
    }

    var file: [UInt8] { Self.file([self]) }
}
