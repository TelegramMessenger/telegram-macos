import Foundation

public enum BoundedZip {
    public enum Failure: Error, Equatable {
        case malformed
        case unsupported
        case unexpectedEntry(String)
        case sizeLimit
    }

    public struct Entry: Equatable {
        public let name: String
        public let method: Int
        public let flags: Int
        public let compressedSize: Int
        public let uncompressedSize: Int
        public let localHeaderOffset: Int
    }

    public static func directory<Bytes: RandomAccessCollection>(
        _ bytes: Bytes,
        maxArchiveBytes: Int,
        maxEntries: Int,
        maxNameBytes: Int = Int(UInt16.max),
        maxMemberBytes: Int? = nil,
        allowsDeflate: Bool = true,
        allowsEmpty: Bool = false,
        allowsEntry: (String) -> Bool = { _ in true }
    ) throws -> [Entry] where Bytes.Element == UInt8, Bytes.Index == Int {
        guard bytes.count <= maxArchiveBytes else { throw Failure.sizeLimit }
        guard bytes.count >= 22 else { throw Failure.malformed }
        let eocd = try endOfDirectory(bytes)
        let disk = short(bytes, eocd + 4), directoryDisk = short(bytes, eocd + 6)
        let onDisk = short(bytes, eocd + 8), count = short(bytes, eocd + 10)
        let sizeWord = word(bytes, eocd + 12), offsetWord = word(bytes, eocd + 16)
        guard disk == 0, directoryDisk == 0, onDisk == count, count != 0xffff,
              sizeWord != 0xffff_ffff, offsetWord != 0xffff_ffff else { throw Failure.malformed }
        let size = Int(sizeWord), offset = bytes.startIndex + Int(offsetWord)
        guard (allowsEmpty ? count >= 0 : count >= 1), count <= maxEntries,
              offset <= eocd, size <= eocd - offset else { throw Failure.malformed }
        let directoryEnd = offset + size, memberLimit = maxMemberBytes ?? maxArchiveBytes
        var entries: [Entry] = []
        entries.reserveCapacity(min(count, 256))
        var names = Set<String>()
        var cursor = offset
        for _ in 0 ..< count {
            guard directoryEnd - cursor >= 46, word(bytes, cursor) == 0x0201_4b50 else { throw Failure.malformed }
            let flags = short(bytes, cursor + 8), method = short(bytes, cursor + 10)
            let compressed = word(bytes, cursor + 20), uncompressed = word(bytes, cursor + 24)
            let nameLength = short(bytes, cursor + 28), extraLength = short(bytes, cursor + 30)
            let commentLength = short(bytes, cursor + 32), startDisk = short(bytes, cursor + 34)
            let local = word(bytes, cursor + 42)
            let nameStart = cursor + 46, nameEnd = nameStart + nameLength, next = nameEnd + extraLength + commentLength
            guard next <= directoryEnd, nameLength > 0, nameLength <= maxNameBytes,
                  let name = String(bytes: bytes[nameStart ..< nameEnd], encoding: .utf8) else { throw Failure.malformed }
            guard flags & 0x0009 == 0, startDisk == 0,
                  compressed != 0xffff_ffff, uncompressed != 0xffff_ffff, local != 0xffff_ffff,
                  method == 0 || (allowsDeflate && method == 8),
                  method != 0 || compressed == uncompressed else { throw Failure.unsupported }
            guard Int(uncompressed) <= memberLimit, Int(compressed) <= maxArchiveBytes else { throw Failure.sizeLimit }
            guard allowsEntry(name), names.insert(name).inserted else { throw Failure.unexpectedEntry(name) }
            entries.append(Entry(name: name, method: method, flags: flags, compressedSize: Int(compressed), uncompressedSize: Int(uncompressed), localHeaderOffset: Int(local)))
            cursor = next
        }
        guard cursor == directoryEnd else { throw Failure.malformed }
        return entries
    }

    public static func payloadRange<Bytes: RandomAccessCollection>(of entry: Entry, in bytes: Bytes) throws -> Range<Int> where Bytes.Element == UInt8, Bytes.Index == Int {
        let local = bytes.startIndex + entry.localHeaderOffset
        guard local >= bytes.startIndex, bytes.endIndex - local >= 30, word(bytes, local) == 0x0403_4b50 else { throw Failure.malformed }
        let flags = short(bytes, local + 6), method = short(bytes, local + 8)
        let nameLength = short(bytes, local + 26), extraLength = short(bytes, local + 28)
        let nameStart = local + 30, nameEnd = nameStart + nameLength, start = nameEnd + extraLength
        guard flags == entry.flags, flags & 0x0009 == 0, method == entry.method,
              nameEnd <= bytes.endIndex, start <= bytes.endIndex,
              entry.compressedSize <= bytes.endIndex - start,
              bytes[nameStart ..< nameEnd].elementsEqual(entry.name.utf8) else { throw Failure.malformed }
        if entry.method == 0 { guard entry.compressedSize == entry.uncompressedSize else { throw Failure.malformed } }
        return start ..< (start + entry.compressedSize)
    }

    public static func read(_ entry: Entry, from data: Data) throws -> Data {
        let range = try payloadRange(of: entry, in: data)
        if entry.method == 0 { return data.subdata(in: range) }
        guard let inflated = BoundedInflate.decompress(data[range], format: .raw, maximumOutputSize: entry.uncompressedSize),
              inflated.count == entry.uncompressedSize else { throw Failure.malformed }
        return inflated
    }

    public static func store(_ entries: [(name: String, data: Data)], limit: Int = Int(UInt32.max)) throws -> Data {
        let cap = min(limit, Int(UInt32.max))
        guard entries.count <= Int(UInt16.max), cap >= 22 else { throw Failure.sizeLimit }
        var total = 22
        for (name, file) in entries {
            let nameCount = name.utf8.count
            guard nameCount <= Int(UInt16.max), 76 + nameCount * 2 + file.count <= cap - total else { throw Failure.sizeLimit }
            total += 76 + nameCount * 2 + file.count
        }
        var body = Data(), directory = Data()
        for (name, file) in entries {
            let nameBytes = Data(name.utf8), crc = BoundedInflate.crc32(file), offset = body.count
            func appendHeader(to target: inout Data) {
                for value: UInt16 in [20, 0x0800, 0, 0, 33] { append(value, to: &target) }
                for value: UInt32 in [crc, UInt32(file.count), UInt32(file.count)] { append(value, to: &target) }
                append(UInt16(nameBytes.count), to: &target); append(UInt16(0), to: &target)
            }
            append(UInt32(0x0403_4b50), to: &body); appendHeader(to: &body); body.append(nameBytes); body.append(file)
            append(UInt32(0x0201_4b50), to: &directory); append(UInt16(0x0314), to: &directory); appendHeader(to: &directory)
            for _ in 0 ..< 3 { append(UInt16(0), to: &directory) }
            append(UInt32(0o100644 << 16), to: &directory); append(UInt32(offset), to: &directory); directory.append(nameBytes)
        }
        var out = body
        out.append(directory)
        append(UInt32(0x0605_4b50), to: &out)
        for value: UInt16 in [0, 0, UInt16(entries.count), UInt16(entries.count)] { append(value, to: &out) }
        append(UInt32(directory.count), to: &out); append(UInt32(body.count), to: &out); append(UInt16(0), to: &out)
        return out
    }

    private static func endOfDirectory<Bytes: RandomAccessCollection>(_ bytes: Bytes) throws -> Int where Bytes.Element == UInt8, Bytes.Index == Int {
        let end = bytes.endIndex - 22
        if word(bytes, end) == 0x0605_4b50, short(bytes, end + 20) == 0 { return end }
        let start = max(bytes.startIndex, end - 0xffff)
        for index in stride(from: end, through: start, by: -1) where bytes[index] == 0x50 {
            if word(bytes, index) == 0x0605_4b50, index + 22 + short(bytes, index + 20) == bytes.endIndex { return index }
        }
        throw Failure.malformed
    }

    private static func short<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ at: Int) -> Int where Bytes.Element == UInt8, Bytes.Index == Int {
        guard at >= bytes.startIndex, bytes.endIndex - at >= 2 else { return -1 }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8
    }

    private static func word<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ at: Int) -> UInt32 where Bytes.Element == UInt8, Bytes.Index == Int {
        guard at >= bytes.startIndex, bytes.endIndex - at >= 4 else { return 0 }
        return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to target: inout Data) {
        for shift in stride(from: 0, to: Value.bitWidth, by: 8) { target.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
}
