import BoundedInflate
import PictureCompression

enum PDFFilters {
    static let largest = 256 << 20
    private static let mostFilters = 8

    struct Image {
        let kind: String
        let settings: [String: PDFObject]
    }

    static func data(_ stream: PDFStream, _ file: PDFFile) -> [UInt8]? {
        guard let result = decode(stream, file), result.image == nil else { return nil }
        return result.bytes
    }

    static func decode(_ stream: PDFStream, _ file: PDFFile) -> (bytes: [UInt8], image: Image?)? {
        decode(file.plain(stream), stream.dictionary, file)
    }

    static func decode(_ input: ArraySlice<UInt8>, _ dictionary: [String: PDFObject], _ file: PDFFile) -> (bytes: [UInt8], image: Image?)? {
        func list(_ keys: [String]) -> [PDFObject] {
            let value = file.resolve(keys.lazy.compactMap { dictionary[$0] }.first)
            if case let .array(values) = value { return values.prefix(mostFilters + 1).map(file.resolve) }
            return value.isNull ? [] : [value]
        }
        let filters = list(["Filter", "F"]), settings = list(["DecodeParms", "DP"])
        guard filters.count <= mostFilters, filters.isEmpty ? file.budget.take(input.count) : file.budget.spend(input.count + 256) else { return nil }
        var bytes = Array(input)
        for (index, filter) in filters.enumerated() {
            let values = settings.indices.contains(index) ? file.dictionary(settings[index]) ?? [:] : [:]
            guard let name = filter.name else { return nil }
            let limit = min(largest, file.budget.data)
            switch name {
            case "DCTDecode", "DCT", "JPXDecode", "CCITTFaxDecode", "CCF", "JBIG2Decode": return (bytes, Image(kind: name, settings: values))
            default: break
            }
            guard let output = unpack(name, bytes, values, file.budget, limit, integer: file.integer), file.budget.take(output.count) else { return nil }
            bytes = output
        }
        return (bytes, nil)
    }

    static func unpack(_ name: String, _ bytes: [UInt8], _ values: [String: PDFObject], _ budget: PDFBudget, _ limit: Int, integer: (PDFObject?) -> Int? = { $0?.integer }) -> [UInt8]? {
        switch name {
        case "FlateDecode", "Fl": return inflate(bytes, limit).flatMap { predict($0, values, budget, limit, integer: integer) }
        case "LZWDecode", "LZW": return predict(LZWReader.expand(bytes, in: 0 ..< bytes.count, size: limit, growsEarly: integer(values["EarlyChange"]) != 0) { !budget.spend(1 << 16) }, values, budget, limit, integer: integer)
        case "ASCII85Decode", "A85": return ascii85(bytes, limit)
        case "ASCIIHexDecode", "AHx": return hex(bytes)
        case "RunLengthDecode", "RL": return budget.spend(bytes.count, 64) ? runs(bytes, limit) : nil
        case "Crypt": return bytes
        default: return nil
        }
    }

    private static func inflate(_ bytes: [UInt8], _ limit: Int) -> [UInt8]? {
        guard bytes.count > 2 else { return [] }
        if let output = BoundedInflate.decompress(bytes, in: 0 ..< bytes.count, format: .zlib, maximumOutputSize: limit, allowsTrailingBytes: true, keepsPartialOutput: true), !output.isEmpty { return output }
        let start = bytes[0] & 15 == 8 ? 2 : 0
        return BoundedInflate.decompress(bytes, in: start ..< bytes.count, format: .raw, maximumOutputSize: limit, allowsTrailingBytes: true, keepsPartialOutput: true)
    }

    private static func hex(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [], high: UInt8?
        for byte in bytes {
            if byte == 0x3E { break }
            guard let digit = PDFLexer.hex(byte) else { continue }
            if let first = high {
                output.append(first << 4 | digit)
                high = nil
            } else {
                high = digit
            }
        }
        if let high { output.append(high << 4) }
        return output
    }

    private static func ascii85(_ bytes: [UInt8], _ limit: Int) -> [UInt8]? {
        guard limit >= 0 else { return nil }
        var output: [UInt8] = [], group: UInt64 = 0, count = 0
        output.reserveCapacity(min(limit, bytes.count / 5 * 4))
        func append(_ value: UInt64, _ n: Int) -> Bool {
            guard n <= limit - output.count else { return false }
            for index in 0 ..< n { output.append(UInt8(truncatingIfNeeded: value >> UInt64(24 - index * 8))) }
            return true
        }
        for byte in bytes {
            if byte == 0x7E { break }
            if byte == 0x7A, count == 0 {
                guard append(0, 4) else { return nil }
                continue
            }
            guard (0x21 ... 0x75).contains(byte) else { continue }
            group = group * 85 + UInt64(byte - 0x21)
            count += 1
            if count == 5 {
                guard append(group, 4) else { return nil }
                (group, count) = (0, 0)
            }
        }
        if count > 1 {
            for _ in count ..< 5 { group = group * 85 + 84 }
            guard append(group, count - 1) else { return nil }
        }
        return output
    }

    private static func runs(_ bytes: [UInt8], _ limit: Int) -> [UInt8]? {
        var output: [UInt8] = [], at = 0
        while at < bytes.count, bytes[at] != 128 {
            let count = Int(bytes[at])
            at += 1
            if count < 128 {
                output += bytes[at ..< min(bytes.count, at + count + 1)]
                at += count + 1
            } else if at < bytes.count {
                output += repeatElement(bytes[at], count: 257 - count)
                at += 1
            }
            guard output.count <= limit else { return nil }
        }
        return output
    }

    private static func predict(_ bytes: [UInt8], _ values: [String: PDFObject], _ budget: PDFBudget, _ limit: Int, integer: (PDFObject?) -> Int?) -> [UInt8]? {
        let kind = integer(values["Predictor"]) ?? 1
        guard kind > 1 else { return bytes }
        guard budget.spend(bytes.count, 4) else { return nil }
        let colors = integer(values["Colors"]) ?? 1, bits = integer(values["BitsPerComponent"]) ?? 8, columns = integer(values["Columns"]) ?? 1
        guard (1 ... 32).contains(colors), [1, 2, 4, 8, 16].contains(bits), (1 ... 1 << 24).contains(columns) else { return nil }
        let size = max(1, colors * bits / 8), line = (colors * bits * columns + 7) / 8
        guard let count = PDFCheck.product((bytes.count + line) / (line + 1), line, most: limit) else { return nil }
        if kind == 2 { return tiff(bytes, colors: colors, bits: bits, line: line) }
        var output = [UInt8](repeating: 0, count: count), at = 0, row = 0
        while at < bytes.count, row + line <= output.count {
            let filter = bytes[at], count = min(line, bytes.count - at - 1), above = row - line
            for index in 0 ..< count {
                let value = bytes[at + 1 + index]
                let left = index >= size ? Int(output[row + index - size]) : 0, up = above >= 0 ? Int(output[above + index]) : 0
                let guess: Int
                switch filter {
                case 1: guess = left
                case 2: guess = up
                case 3: guess = (left + up) / 2
                case 4:
                    let corner = above >= 0 && index >= size ? Int(output[above + index - size]) : 0
                    let sum = left + up - corner, first = abs(sum - left), second = abs(sum - up), third = abs(sum - corner)
                    guess = first <= second && first <= third ? left : second <= third ? up : corner
                default: guess = 0
                }
                output[row + index] = value &+ UInt8(truncatingIfNeeded: guess)
            }
            at += line + 1
            row += line
        }
        return output
    }

    private static func tiff(_ bytes: [UInt8], colors: Int, bits: Int, line: Int) -> [UInt8] {
        var output = bytes
        for start in stride(from: 0, to: bytes.count, by: line) {
            let end = min(bytes.count, start + line)
            if bits == 8 {
                guard end - start > colors else { continue }
                for index in start + colors ..< end { output[index] = output[index] &+ output[index - colors] }
            } else if bits == 16 {
                guard end - start > colors * 2 + 1 else { continue }
                for index in stride(from: start + colors * 2, to: end - 1, by: 2) {
                    let sum = (Int(output[index]) << 8 | Int(output[index + 1])) + (Int(output[index - colors * 2]) << 8 | Int(output[index - colors * 2 + 1]))
                    (output[index], output[index + 1]) = (UInt8(truncatingIfNeeded: sum >> 8), UInt8(truncatingIfNeeded: sum))
                }
            } else {
                var last = [Int](repeating: 0, count: colors), color = 0
                let mask = 1 << bits - 1
                for index in start ..< end {
                    var byte = 0
                    for shift in stride(from: 8 - bits, through: 0, by: -bits) {
                        last[color] = (last[color] + Int(bytes[index]) >> shift) & mask
                        byte |= last[color] << shift
                        color = (color + 1) % colors
                    }
                    output[index] = UInt8(byte)
                }
            }
        }
        return output
    }
}
