enum PDFFax {
    private static let white = codes("""
    00110101 000111 0111 1000 1011 1100 1110 1111 10011 10100 00111 01000 001000 000011 110100 110101 101010 101011 0100111 0001100 0001000 0010111 0000011 0000100 0101000 0101011 0010011 0100100 0011000 00000010 00000011 00011010 \
    00011011 00010010 00010011 00010100 00010101 00010110 00010111 00101000 00101001 00101010 00101011 00101100 00101101 00000100 00000101 00001010 00001011 01010010 01010011 01010100 01010101 00100100 00100101 01011000 01011001 01011010 01011011 01001010 01001011 00110010 00110011 00110100 \
    11011 10010 010111 0110111 00110110 00110111 01100100 01100101 01101000 01100111 011001100 011001101 011010010 011010011 011010100 011010101 011010110 011010111 011011000 011011001 011011010 011011011 010011000 010011001 010011010 011000 010011011
    """)

    private static let black = codes("""
    0000110111 010 11 10 011 0011 0010 00011 000101 000100 0000100 0000101 0000111 00000100 00000111 000011000 0000010111 0000011000 0000001000 00001100111 00001101000 00001101100 00000110111 00000101000 00000010111 00000011000 000011001010 000011001011 000011001100 000011001101 000001101000 000001101001 \
    000001101010 000001101011 000011010010 000011010011 000011010100 000011010101 000011010110 000011010111 000001101100 000001101101 000011011010 000011011011 000001010100 000001010101 000001010110 000001010111 000001100100 000001100101 000001010010 000001010011 000000100100 000000110111 000000111000 000000100111 000000101000 000001011000 000001011001 000000101011 000000101100 000001011010 000001100110 000001100111 \
    0000001111 000011001000 000011001001 000001011011 000000110011 000000110100 000000110101 0000001101100 0000001101101 0000001001010 0000001001011 0000001001100 0000001001101 0000001110010 0000001110011 0000001110100 0000001110101 0000001110110 0000001110111 0000001010010 0000001010011 0000001010100 0000001010101 0000001011010 0000001011011 0000001100100 0000001100101
    """)

    private static let long = "00000001000 00000001100 00000001101 000000010010 000000010011 000000010100 000000010101 000000010110 000000010111 000000011100 000000011101 000000011110 000000011111"

    private static func codes(_ text: String) -> [UInt16] {
        var table = [UInt16](repeating: 0, count: 1 << 13)
        for (index, word) in (text.split(separator: " ") + long.split(separator: " ")).enumerated() {
            guard let code = Int(word, radix: 2) else { continue }
            let run = index < 64 ? index : (index - 63) * 64, start = code << (13 - word.count)
            for place in start ..< start + 1 << (13 - word.count) { table[place] = UInt16(word.count) << 12 | UInt16(run) }
        }
        return table
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0
        var isOver: Bool { at >= bytes.count * 8 }

        func peek(_ count: Int) -> Int {
            var value = 0
            for index in at >> 3 ..< at >> 3 + 3 { value = value << 8 | (index < bytes.count ? Int(bytes[index]) : 0) }
            return value >> (24 - at & 7 - count) & (1 << count - 1)
        }

        mutating func run(_ isBlack: Bool) -> Int? {
            var total = 0
            while !isOver {
                let entry = (isBlack ? black : white)[peek(13)], size = Int(entry >> 12), run = Int(entry & 0xFFF)
                guard size > 0 else { return nil }
                at += size
                total += run
                if run < 64 { return total }
            }
            return nil
        }
    }

    static func decode(_ bytes: [UInt8], columns: Int, rows: Int, scheme: Int, isAligned: Bool, isBlackOne: Bool) -> [UInt8]? {
        var used = 0
        return decode(bytes, columns: columns, rows: rows, scheme: scheme, isAligned: isAligned, isBlackOne: isBlackOne, used: &used)
    }

    static func decode(_ bytes: [UInt8], columns: Int, rows: Int, scheme: Int, isAligned: Bool, isBlackOne: Bool, used: inout Int) -> [UInt8]? {
        guard columns > 0, columns <= 1 << 16, rows > 0, rows <= 1 << 16, columns * rows <= 1 << 29 else { return nil }
        let line = (columns + 7) / 8
        var output = [UInt8](repeating: isBlackOne ? 0 : 255, count: line * rows), reader = Reader(bytes: bytes), above = [columns], row = 0, failures = 0
        while row < rows, !reader.isOver {
            if isAligned { reader.at = (reader.at + 7) / 8 * 8 }
            var isFlat = scheme == 0
            if scheme >= 0 {
                var zeros = 0
                while !reader.isOver, reader.peek(12) == 0 { reader.at += 1 }
                while !reader.isOver, reader.peek(12) == 1 {
                    reader.at += 12
                    zeros += 1
                    if scheme > 0 {
                        isFlat = reader.peek(1) == 1
                        reader.at += 1
                    }
                    while !reader.isOver, reader.peek(12) == 0 { reader.at += 1 }
                }
                if zeros > 1, row > 0 { break }
            } else if reader.peek(12) == 1 {
                break
            }
            guard let changes = isFlat ? flat(&reader, columns) : mixed(&reader, columns, above) else {
                failures += 1
                if scheme < 0 || failures > 64 { break }
                while !reader.isOver, reader.peek(12) != 1 { reader.at += 1 }
                continue
            }
            for index in stride(from: 0, to: changes.count, by: 2) {
                let end = index + 1 < changes.count ? changes[index + 1] : columns
                for column in changes[index] ..< max(changes[index], end) { output[row * line + column >> 3] ^= 0x80 >> UInt8(column & 7) }
            }
            above = changes
            row += 1
        }
        if scheme < 0, reader.peek(12) == 1 { reader.at += 24 }
        used = min(bytes.count, (reader.at + 7) / 8)
        return row > 0 ? output : nil
    }

    private static func flat(_ reader: inout Reader, _ columns: Int) -> [Int]? {
        var changes: [Int] = [], place = 0, isBlack = false
        while place < columns {
            guard let run = reader.run(isBlack) else { return nil }
            place = min(columns, place + run)
            changes.append(place)
            isBlack.toggle()
        }
        return changes
    }

    private static func mixed(_ reader: inout Reader, _ columns: Int, _ above: [Int]) -> [Int]? {
        var changes: [Int] = [], place = -1, isBlack = false, index = 0
        func start(_ at: Int) -> Int { at < above.count ? above[at] : columns }
        while place < columns {
            while index > 0, start(index - 1) > place { index -= 1 }
            while index < above.count, above[index] <= place || (index % 2 == 0) == isBlack { index += 1 }
            let first = start(index), second = start(index + 1), code = reader.peek(7)
            var shift: Int?
            if code >> 6 == 1 { (shift, reader.at) = (0, reader.at + 1) } else if code >> 4 == 3 { (shift, reader.at) = (1, reader.at + 3) } else if code >> 4 == 2 { (shift, reader.at) = (-1, reader.at + 3) } else if code >> 4 == 1 {
                reader.at += 3
                guard let one = reader.run(isBlack), let two = reader.run(!isBlack) else { return nil }
                let middle = min(columns, max(0, place) + one)
                place = min(columns, middle + two)
                changes += [middle, place]
                continue
            } else if code >> 3 == 1 {
                reader.at += 4
                place = second
                continue
            } else if code >> 1 == 3 { (shift, reader.at) = (2, reader.at + 6) } else if code >> 1 == 2 { (shift, reader.at) = (-2, reader.at + 6) } else if code == 3 { (shift, reader.at) = (3, reader.at + 7) } else if code == 2 { (shift, reader.at) = (-3, reader.at + 7) }
            guard let shift else { return nil }
            place = max(max(0, place), min(columns, first + shift))
            changes.append(place)
            isBlack.toggle()
            guard changes.count <= columns * 2 + 4 else { return nil }
        }
        return changes
    }
}
