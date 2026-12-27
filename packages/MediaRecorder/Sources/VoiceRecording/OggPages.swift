import Foundation
import TelegramRust

func littleEndian<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
    (0 ..< T.bitWidth / 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

func readLE64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
    (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << ($1 * 8) }
}

final class SoundHandle {
    let id: UInt64
    private let clone: (UInt64) -> UInt64

    init?(_ id: UInt64?, clone: @escaping (UInt64) -> UInt64) {
        guard let id else { return nil }
        (self.id, self.clone) = (id, clone)
    }

    deinit { _ = loom_bridge_free(id) }

    func copy() -> SoundHandle { SoundHandle(clone(id), clone: clone)! }
}

struct OggPageWriter {
    private var handle: SoundHandle
    private(set) var position: Int64 = 0
    private(set) var isEmpty = true
    private(set) var isPageFull = false
    private var scratch: [UInt8] = []

    init(serial: UInt32) {
        self.handle = SoundHandle(telegram_sound_pages_open(0, littleEndian(serial), 4).object ?? 0) { telegram_sound_pages_open($0, [], 0).object ?? 0 }!
    }

    private mutating func uniqueId() -> UInt64 {
        if !isKnownUniquelyReferenced(&handle) { handle = handle.copy() }
        return handle.id
    }

    mutating func add(_ packet: [UInt8], position: Int64, isLast: Bool = false) {
        let id = uniqueId()
        scratch.removeAll(keepingCapacity: true)
        scratch.reserveCapacity(9 + packet.count)
        let bits = UInt64(bitPattern: position)
        for shift in stride(from: 0, to: 64, by: 8) { scratch.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        scratch.append(isLast ? 1 : 0)
        scratch.append(contentsOf: packet)
        var state = [Int64](repeating: 0, count: 3)
        if telegram_sound_pages_add(id, scratch, scratch.count, &state, 24) == TELEGRAM_RUST_DONE {
            (self.position, isEmpty, isPageFull) = (state[0], state[1] != 0, state[2] != 0)
        }
    }

    mutating func nextPage() -> [UInt8] {
        guard var raw = telegram_sound_pages_next(uniqueId(), [], 0).bytes, raw.count >= 9 else { return [] }
        let tail = raw.count - 9
        (position, isEmpty, isPageFull) = (Int64(bitPattern: readLE64(raw, at: tail)), raw[tail + 8] & 1 != 0, raw[tail + 8] & 2 != 0)
        raw.removeLast(9)
        return raw
    }
}

struct OggPackets {
    private(set) var packets: [[UInt8]] = []
    private(set) var end: Int64 = 0

    init?(_ bytes: [UInt8]) {
        guard let raw = telegram_sound_packets(0, bytes, bytes.count).bytes, raw.count >= 16 else { return nil }
        (end, packets) = (Int64(bitPattern: readLE64(raw, at: 0)), [])
        let count = Int(readLE64(raw, at: 8))
        packets.reserveCapacity(count)
        var cursor = 16
        for _ in 0 ..< count {
            guard cursor + 8 <= raw.count else { return nil }
            let size = Int(readLE64(raw, at: cursor))
            cursor += 8
            guard cursor + size <= raw.count else { return nil }
            packets.append(Array(raw[cursor ..< cursor + size]))
            cursor += size
        }
        guard cursor == raw.count else { return nil }
    }
}

func oggOpusSamples(inWholePagesOf bytes: [UInt8]) -> Int64 {
    var result: Int64 = 0
    _ = telegram_sound_stored_samples(0, bytes, bytes.count, &result, 8)
    return result
}
