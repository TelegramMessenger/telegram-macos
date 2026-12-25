enum USDCCompression {
    static func decompress(_ input: ArraySlice<UInt8>, maximumSize: Int) throws -> [UInt8] {
        guard maximumSize >= 0, let chunks = input.first else { throw ModelReaderError.malformed }
        var output: [UInt8] = []
        if chunks == 0 {
            try block(input.dropFirst(), into: &output, limit: maximumSize)
            return output
        }
        var cursor = ByteCursor(Array(input.dropFirst()))
        for _ in 0 ..< chunks {
            let size = Int(try cursor.u32())
            let range = try cursor.advance(size)
            try block(cursor.bytes[range], into: &output, limit: maximumSize)
        }
        return output
    }

    private static func block(_ input: ArraySlice<UInt8>, into output: inout [UInt8], limit: Int) throws {
        var index = input.startIndex
        let start = output.count

        func length(_ initial: Int) throws -> Int {
            var total = initial
            guard initial == 15 else { return total }
            while true {
                guard index < input.endIndex else { throw ModelReaderError.malformed }
                let byte = input[index]
                index += 1
                total += Int(byte)
                guard total <= limit else { throw ModelReaderError.malformed }
                if byte != 255 {
                    return total
                }
            }
        }

        while index < input.endIndex {
            let token = input[index]
            index += 1
            let literals = try length(Int(token >> 4))
            guard literals <= input.endIndex - index, literals <= limit - output.count else { throw ModelReaderError.malformed }
            output.append(contentsOf: input[index ..< index + literals])
            index += literals
            if index == input.endIndex {
                return
            }
            guard input.endIndex - index >= 2 else { throw ModelReaderError.malformed }
            let distance = Int(input[index]) | Int(input[index + 1]) << 8
            index += 2
            let match = try length(Int(token & 15)) + 4
            guard distance > 0, distance <= output.count - start, match <= limit - output.count else { throw ModelReaderError.malformed }
            var from = output.count - distance
            for _ in 0 ..< match {
                output.append(output[from])
                from += 1
            }
        }
    }

    static func integers(_ input: ArraySlice<UInt8>, count: Int, wide: Bool = false) throws -> [Int64] {
        guard count > 0 else { return [] }
        let width = wide ? 8 : 4
        let codeBytes = (count * 2 + 7) / 8
        let encoded = try decompress(input, maximumSize: width + codeBytes + count * width)
        var header = ByteCursor(encoded)
        let common = try signed(&header, width: width)
        let codes = try header.advance(codeBytes)
        var result: [Int64] = []
        result.reserveCapacity(count)
        var previous: Int64 = 0
        for index in 0 ..< count {
            let code = (encoded[codes.lowerBound &+ index >> 2] &>> UInt8(truncatingIfNeeded: (index & 3) &* 2)) & 3
            let delta: Int64
            switch code {
            case 0: delta = common
            case 1: delta = wide ? try signed(&header, width: 2) : Int64(Int8(bitPattern: try header.u8()))
            case 2: delta = try signed(&header, width: wide ? 4 : 2)
            default: delta = try signed(&header, width: width)
            }
            previous = wide ? previous &+ delta : Int64(Int32(truncatingIfNeeded: previous &+ delta))
            result.append(previous)
        }
        return result
    }

    private static func signed(_ cursor: inout ByteCursor, width: Int) throws -> Int64 {
        let raw = try cursor.unsigned(width)
        let shift = 64 - width * 8
        return Int64(bitPattern: raw << shift) >> shift
    }
}
