import Foundation
import TelegramRust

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
        let memberLimit = maxMemberBytes ?? maxArchiveBytes
        var input: [UInt8] = []
        input.reserveCapacity(32 + bytes.count)
        append(UInt64(max(0, maxArchiveBytes)), to: &input)
        append(UInt64(max(0, maxEntries)), to: &input)
        append(UInt64(max(0, maxNameBytes)), to: &input)
        append(UInt64(max(0, memberLimit)), to: &input)
        input.append(contentsOf: bytes)
        let flags: UInt64 = (allowsDeflate ? 1 : 0) | (allowsEmpty ? 2 : 0)
        guard let raw = telegram_zip_directory(flags, input, input.count).bytes, !raw.isEmpty else { throw Failure.malformed }
        switch raw[0] {
        case 0:
            guard raw.count >= 5 else { throw Failure.malformed }
            let count = Int(readU32(raw, 1))
            var entries: [Entry] = []
            entries.reserveCapacity(min(count, 256))
            var names = Set<String>()
            var at = 5
            for _ in 0 ..< count {
                guard at + 18 <= raw.count else { throw Failure.malformed }
                let method = Int(readU16(raw, at))
                let entryFlags = Int(readU16(raw, at + 2))
                let compressed = Int(readU32(raw, at + 4))
                let uncompressed = Int(readU32(raw, at + 8))
                let local = Int(readU32(raw, at + 12))
                let nameLength = Int(readU16(raw, at + 16))
                at += 18
                guard at + nameLength <= raw.count else { throw Failure.malformed }
                let name = String(decoding: raw[at ..< at + nameLength], as: UTF8.self)
                at += nameLength
                guard allowsEntry(name), names.insert(name).inserted else { throw Failure.unexpectedEntry(name) }
                entries.append(Entry(name: name, method: method, flags: entryFlags, compressedSize: compressed, uncompressedSize: uncompressed, localHeaderOffset: local))
            }
            return entries
        case 2:
            throw Failure.unsupported
        case 3:
            throw Failure.sizeLimit
        case 4:
            guard raw.count >= 3 else { throw Failure.malformed }
            let length = Int(readU16(raw, 1))
            guard 3 + length <= raw.count else { throw Failure.malformed }
            throw Failure.unexpectedEntry(String(decoding: raw[3 ..< 3 + length], as: UTF8.self))
        default:
            throw Failure.malformed
        }
    }

    public static func payloadRange<Bytes: RandomAccessCollection>(of entry: Entry, in bytes: Bytes) throws -> Range<Int> where Bytes.Element == UInt8, Bytes.Index == Int {
        guard entry.localHeaderOffset >= 0, entry.localHeaderOffset <= bytes.count,
              let method = UInt16(exactly: entry.method), let flags = UInt16(exactly: entry.flags),
              let compressed = UInt32(exactly: entry.compressedSize), let uncompressed = UInt32(exactly: entry.uncompressedSize),
              let localOffset = UInt32(exactly: entry.localHeaderOffset) else { throw Failure.malformed }
        let name = Array(entry.name.utf8)
        guard let nameLength = UInt16(exactly: name.count) else { throw Failure.malformed }
        let local = bytes.startIndex + entry.localHeaderOffset
        let headerCount = min(bytes.endIndex - local, 30 + name.count)
        guard headerCount >= 30 else { throw Failure.malformed }
        var input: [UInt8] = []
        input.reserveCapacity(18 + name.count + headerCount)
        append(method, to: &input)
        append(flags, to: &input)
        append(compressed, to: &input)
        append(uncompressed, to: &input)
        append(localOffset, to: &input)
        append(nameLength, to: &input)
        input.append(contentsOf: name)
        input.append(contentsOf: bytes[local ..< local + headerCount])
        var out: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        guard telegram_zip_payload_range(UInt64(bytes.count), input, input.count, &out, 16) == TELEGRAM_RUST_DONE else { throw Failure.malformed }
        let start = Int(readU64(out, 0))
        let end = Int(readU64(out, 8))
        return (bytes.startIndex + start) ..< (bytes.startIndex + end)
    }

    public static func read(_ entry: Entry, from data: Data) throws -> Data {
        let range = try payloadRange(of: entry, in: data)
        if entry.method == 0 { return data.subdata(in: range) }
        guard let inflated = BoundedInflate.decompress(data[range], format: .raw, maximumOutputSize: entry.uncompressedSize),
              inflated.count == entry.uncompressedSize else { throw Failure.malformed }
        return inflated
    }

    public static func store(_ entries: [(name: String, data: Data)], limit: Int = Int(UInt32.max)) throws -> Data {
        guard limit >= 22, let entryCount = UInt32(exactly: entries.count) else { throw Failure.sizeLimit }
        var input: [UInt8] = []
        append(entryCount, to: &input)
        for (name, file) in entries {
            let nameBytes = Array(name.utf8)
            guard let nameLen = UInt32(exactly: nameBytes.count), let dataLen = UInt32(exactly: file.count) else { throw Failure.sizeLimit }
            append(nameLen, to: &input)
            input.append(contentsOf: nameBytes)
            append(dataLen, to: &input)
            input.append(contentsOf: file)
        }
        guard let raw = telegram_zip_store(UInt64(limit), input, input.count).bytes else { throw Failure.sizeLimit }
        return Data(raw)
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to target: inout [UInt8]) {
        for shift in stride(from: 0, to: Value.bitWidth, by: 8) { target.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func readU16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
    }

    private static func readU32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }

    private static func readU64(_ bytes: [UInt8], _ at: Int) -> UInt64 {
        UInt64(readU32(bytes, at)) | UInt64(readU32(bytes, at + 4)) << 32
    }
}
