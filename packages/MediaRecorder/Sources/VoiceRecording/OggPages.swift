import Foundation

private let checksums: [UInt32] = (0 ..< 256).map { index in
    (0 ..< 8).reduce(UInt32(index) << 24) { value, _ in value & 0x8000_0000 == 0 ? value << 1 : value << 1 ^ 0x04c1_1db7 }
}

private func checksum(_ bytes: [UInt8]) -> UInt32 {
    bytes.reduce(0) { $0 << 8 ^ checksums[Int(UInt8(truncatingIfNeeded: $0 >> 24) ^ $1)] }
}

func littleEndian<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
    (0 ..< T.bitWidth / 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

struct OggPageWriter {
    private struct Segment {
        let size: UInt8
        let position: Int64
        let startsPacket: Bool
    }

    private let serial: UInt32
    private var number: UInt32 = 0
    private(set) var position: Int64 = 0
    private var segments: [Segment] = []
    private var body: [UInt8] = []
    private var isEnded = false

    init(serial: UInt32) { self.serial = serial }

    var isEmpty: Bool { segments.isEmpty }
    var isPageFull: Bool { segments.count >= 255 }

    mutating func add(_ packet: [UInt8], position: Int64, isLast: Bool = false) {
        let full = packet.count / 255
        for index in 0 ... full {
            segments.append(Segment(size: index < full ? 255 : UInt8(packet.count % 255), position: position, startsPacket: index == 0))
        }
        body += packet
        isEnded = isEnded || isLast
    }

    mutating func nextPage() -> [UInt8] {
        guard !segments.isEmpty else { return [] }
        let taken = Array(segments.prefix(255))
        segments.removeFirst(taken.count)
        let size = taken.reduce(0) { $0 + Int($1.size) }
        position = taken.last { $0.size < 255 }?.position ?? -1
        let flags: UInt8 = (taken[0].startsPacket ? 0 : 1) | (number == 0 ? 2 : 0) | (isEnded && segments.isEmpty ? 4 : 0)
        var page = Array("OggS".utf8) + [0, flags] + littleEndian(position) + littleEndian(serial) + littleEndian(number)
        page += [0, 0, 0, 0, UInt8(taken.count)] + taken.map(\.size) + body.prefix(size)
        page.replaceSubrange(22 ..< 26, with: littleEndian(checksum(page)))
        body.removeFirst(size)
        number &+= 1
        return page
    }
}

struct OggPackets {
    private(set) var packets: [[UInt8]] = []
    private(set) var end: Int64 = 0

    init?(_ bytes: [UInt8]) {
        var (offset, partial, serial, number) = (0, [UInt8](), ArraySlice<UInt8>(), UInt32(0))
        while offset < bytes.count {
            guard bytes.count - offset >= 27, bytes[offset ..< offset + 5].elementsEqual(Array("OggS".utf8) + [0]) else { return nil }
            let table = offset + 27, count = Int(bytes[offset + 26])
            guard bytes.count - table >= count else { return nil }
            let sizes = bytes[table ..< table + count]
            var start = table + count
            let next = start + sizes.reduce(0) { $0 + Int($1) }
            guard next <= bytes.count else { return nil }
            var page = Array(bytes[offset ..< next])
            page.replaceSubrange(22 ..< 26, with: [0, 0, 0, 0])
            guard bytes[offset + 22 ..< offset + 26].elementsEqual(littleEndian(checksum(page))) else { return nil }
            if offset == 0 { serial = bytes[14 ..< 18] }
            guard bytes[offset + 14 ..< offset + 18].elementsEqual(serial), bytes[offset + 18 ..< offset + 22].elementsEqual(littleEndian(number)),
                (bytes[offset + 5] & 1 != 0) == !partial.isEmpty else { return nil }
            for size in sizes {
                partial += bytes[start ..< start + Int(size)]
                start += Int(size)
                if size < 255 {
                    packets.append(partial)
                    partial = []
                }
            }
            let position = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + 6 + $1]) << ($1 * 8) }
            if position != .max { end = Int64(bitPattern: position) }
            number &+= 1
            offset = next
        }
        guard partial.isEmpty else { return nil }
    }
}

func oggOpusSamples(inWholePagesOf bytes: [UInt8]) -> Int64 {
    guard bytes.count > 47, bytes[28 ..< 36].elementsEqual("OpusHead".utf8) else { return 0 }
    var (offset, end) = (0, Int64(0))
    while bytes.count - offset >= 27 {
        let table = offset + 27, count = Int(bytes[offset + 26])
        guard bytes.count - table >= count else { break }
        let next = bytes[table ..< table + count].reduce(table + count) { $0 + Int($1) }
        guard next <= bytes.count else { break }
        let position = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + 6 + $1]) << ($1 * 8) }
        if position != .max { end = Int64(bitPattern: position) }
        offset = next
    }
    return max(0, end - (Int64(bytes[38]) | Int64(bytes[39]) << 8))
}
