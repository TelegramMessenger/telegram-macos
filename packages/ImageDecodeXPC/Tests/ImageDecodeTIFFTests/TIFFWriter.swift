struct TIFFWriter {
    var isLittleEndian = true
    var fields: [Int: [Int]] = [:]
    var cells: [[UInt8]] = []

    init(_ width: Int, _ height: Int, bits: Int = 8, samples: Int = 1, photometric: Int = 1, compression: Int = 1, rows: Int? = nil, cells: [[UInt8]]) {
        fields = [256: [width], 257: [height], 258: [Int](repeating: bits, count: samples), 259: [compression], 262: [photometric], 277: [samples], 278: [rows ?? height]]
        self.cells = cells
    }

    static func file(_ pages: [TIFFWriter], next: Int = 0, bigTIFF: Bool = false) -> [UInt8] {
        let isLittleEndian = pages[0].isLittleEndian
        func number(_ value: Int, _ size: Int) -> [UInt8] {
            let bytes = (0 ..< size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            return isLittleEndian ? bytes : bytes.reversed()
        }
        let word = bigTIFF ? 8 : 4
        var file = [UInt8](repeating: isLittleEndian ? 0x49 : 0x4d, count: 2) + number(bigTIFF ? 43 : 42, 2)
        if bigTIFF { file += number(8, 2) + number(0, 2) }
        var link = file.count
        file += number(0, word)
        func align() {
            if bigTIFF { file += [UInt8](repeating: 0, count: (8 - file.count % 8) % 8) }
        }
        for page in pages {
            var fields = page.fields, offsets: [Int] = []
            for cell in page.cells {
                align()
                offsets.append(file.count)
                file += cell
            }
            let isTiled = fields[322] != nil
            fields[isTiled ? 324 : 273] = fields[isTiled ? 324 : 273] ?? offsets
            fields[isTiled ? 325 : 279] = fields[isTiled ? 325 : 279] ?? page.cells.map(\.count)
            fields = fields.filter { !$0.value.isEmpty }
            var entries: [UInt8] = []
            for (tag, values) in fields.sorted(by: { $0.key < $1.key }) {
                let isRatio = tag == 282 || tag == 283 || tag == 529 || tag == 532
                let size = tag == 34675 || tag == 347 ? 1 : [273, 279, 324, 325].contains(tag) ? word : 4
                let bytes = values.flatMap { number($0, size) }
                entries += number(tag, 2) + number(isRatio ? 5 : size == 1 ? 7 : size == 8 ? 16 : 4, 2) + number(isRatio ? values.count / 2 : values.count, word)
                if bytes.count > word {
                    align()
                    entries += number(file.count, word)
                    file += bytes
                } else {
                    entries += bytes + [UInt8](repeating: 0, count: word - bytes.count)
                }
            }
            align()
            file.replaceSubrange(link ..< link + word, with: number(file.count, word))
            file += number(fields.count, bigTIFF ? 8 : 2) + entries
            link = file.count
            file += number(0, word)
        }
        file.replaceSubrange(link ..< link + word, with: number(next, word))
        return file
    }

    var file: [UInt8] { Self.file([self]) }
}
