import TelegramRust

public struct RowHit: Hashable {
    public var key: RowKey
    public var index: Int
    public var topPx: Px
    public var heightPx: Px
    public var flags: RowFlags
    public var order: HistoryOrder

    public var bottomPx: Px { topPx + heightPx }
}

final class PositionBox {
    let id: UInt64

    init(_ answer: TelegramRustAnswer) {
        id = answer.object ?? 0
    }

    deinit {
        if id != 0 { _ = loom_bridge_free(id) }
    }
}

struct RowGeometry {
    private var storage: PositionBox

    var handle: UInt64 { storage.id }

    init(reserving capacity: Int = 512) {
        let input: [UInt64] = [0, UInt64(max(0, capacity))]
        storage = PositionBox(telegram_chat_position_geometry(0, input, 16))
    }

    init(box: PositionBox) {
        storage = box
    }

    var count: Int {
        var out: [UInt64] = [0, 0]
        _ = telegram_chat_position_geom_query(storage.id, [UInt64(0)], 8, &out, 16)
        return Int(out[0])
    }

    var totalPx: Px {
        var out: [UInt64] = [0, 0]
        _ = telegram_chat_position_geom_query(storage.id, [UInt64(0)], 8, &out, 16)
        return Int64(bitPattern: out[1])
    }

    var isEmpty: Bool { count == 0 }

    func contains(_ key: RowKey) -> Bool {
        let input: [UInt64] = [1, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0]
        return telegram_chat_position_geom_query(storage.id, input, 16, &out, 8) == TELEGRAM_RUST_DONE && out[0] != 0
    }

    private func queryHit(_ input: [UInt64]) -> RowHit? {
        var out: [UInt64] = [0, 0, 0, 0, 0, 0, 0]
        guard telegram_chat_position_geom_query(storage.id, input, input.count * 8, &out, 56) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return PositionCodec.decodeHit(out, at: 1)
    }

    func hit(_ key: RowKey) -> RowHit? { queryHit([2, UInt64(bitPattern: key.raw)]) }

    func topPx(of key: RowKey) -> Px? {
        let input: [UInt64] = [3, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0, 0]
        guard telegram_chat_position_geom_query(storage.id, input, 16, &out, 16) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return Int64(bitPattern: out[1])
    }

    func heightPx(of key: RowKey) -> Px? {
        let input: [UInt64] = [4, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0, 0]
        guard telegram_chat_position_geom_query(storage.id, input, 16, &out, 16) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return Int64(bitPattern: out[1])
    }

    func order(of key: RowKey) -> HistoryOrder? {
        let input: [UInt64] = [5, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0, 0, 0]
        guard telegram_chat_position_geom_query(storage.id, input, 16, &out, 24) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return HistoryOrder(major: Int64(bitPattern: out[1]), minor: Int32(Int64(bitPattern: out[2])))
    }

    func index(of key: RowKey) -> Int? {
        let input: [UInt64] = [6, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0, 0]
        guard telegram_chat_position_geom_query(storage.id, input, 16, &out, 16) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return Int(out[1])
    }

    func row(at y: Px) -> RowHit? { queryHit([7, UInt64(bitPattern: y)]) }
    func first() -> RowHit? { queryHit([8]) }
    func last() -> RowHit? { queryHit([9]) }
    func next(after hit: RowHit) -> RowHit? { queryHit([10, UInt64(bitPattern: hit.key.raw)]) }
    func previous(before hit: RowHit) -> RowHit? { queryHit([11, UInt64(bitPattern: hit.key.raw)]) }

    func firstReadingAnchor(atOrBelow y: Px, scanLimit: Int) -> RowHit? {
        guard scanLimit > 0 else { return nil }
        return queryHit([12, UInt64(bitPattern: y), UInt64(scanLimit)])
    }

    func lastPinTarget(scanLimit: Int) -> RowHit? {
        guard scanLimit > 0 else { return nil }
        return queryHit([13, UInt64(scanLimit)])
    }

    func lowerBound(order: HistoryOrder) -> RowHit? {
        queryHit([14, UInt64(bitPattern: order.major), UInt64(bitPattern: Int64(order.minor))])
    }

    @discardableResult
    mutating func insert<C: Collection>(_ rows: C, at index: Int) -> Int where C.Element == RowSpec {
        guard !rows.isEmpty else { return 0 }
        makeUnique()
        var input: [UInt64] = []
        input.reserveCapacity(3 + rows.count * 4)
        input.append(0)
        input.append(UInt64(bitPattern: Int64(index)))
        input.append(UInt64(rows.count))
        for row in rows { PositionCodec.appendRowSpec(row, to: &input) }
        var out: [UInt64] = [0]
        _ = telegram_chat_position_geom_mutate(storage.id, input, input.count * 8, &out, 8)
        return Int(out[0])
    }

    mutating func insert<C: Collection>(_ rows: C, at index: Int, onInsert: (RowSpec) -> Void) -> Int where C.Element == RowSpec {
        guard !rows.isEmpty else { return 0 }
        makeUnique()
        let list = Array(rows)
        var input: [UInt64] = []
        input.reserveCapacity(3 + list.count * 4)
        input.append(0)
        input.append(UInt64(bitPattern: Int64(index)))
        input.append(UInt64(list.count))
        for row in list { PositionCodec.appendRowSpec(row, to: &input) }
        var out = [UInt64](repeating: 0, count: 1 + list.count)
        guard telegram_chat_position_geom_mutate(storage.id, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return 0 }
        let inserted = Int(out[0])
        var cursor = 0
        for i in 0..<inserted {
            let key = RowKey(Int64(bitPattern: out[1 + i]))
            while cursor < list.count, list[cursor].key != key { cursor += 1 }
            if cursor < list.count {
                onInsert(list[cursor])
                cursor += 1
            }
        }
        return inserted
    }

    @discardableResult
    mutating func remove(_ key: RowKey) -> RowHit? {
        makeUnique()
        let input: [UInt64] = [1, UInt64(bitPattern: key.raw)]
        var out: [UInt64] = [0, 0, 0, 0, 0, 0, 0]
        guard telegram_chat_position_geom_mutate(storage.id, input, 16, &out, 56) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return PositionCodec.decodeHit(out, at: 1)
    }

    mutating func removeSingle(_ key: RowKey) {
        makeUnique()
        let input: [UInt64] = [2, UInt64(bitPattern: key.raw)]
        var none: [UInt8] = []
        _ = telegram_chat_position_geom_mutate(storage.id, input, 16, &none, 0)
    }

    mutating func removeRange(_ indices: Range<Int>) {
        guard !indices.isEmpty else { return }
        makeUnique()
        let input: [UInt64] = [3, UInt64(bitPattern: Int64(indices.lowerBound)), UInt64(bitPattern: Int64(indices.upperBound))]
        var none: [UInt8] = []
        _ = telegram_chat_position_geom_mutate(storage.id, input, 24, &none, 0)
    }

    mutating func replaceHeight(_ key: RowKey, _ heightPx: Px) -> (old: Px, new: Px)? {
        makeUnique()
        let input: [UInt64] = [4, UInt64(bitPattern: key.raw), UInt64(bitPattern: heightPx)]
        var out: [UInt64] = [0, 0, 0]
        guard telegram_chat_position_geom_mutate(storage.id, input, 24, &out, 24) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return (Int64(bitPattern: out[1]), Int64(bitPattern: out[2]))
    }

    mutating func setFlags(_ key: RowKey, _ flags: RowFlags) {
        makeUnique()
        let input: [UInt64] = [5, UInt64(bitPattern: key.raw), UInt64(flags.rawValue)]
        var none: [UInt8] = []
        _ = telegram_chat_position_geom_mutate(storage.id, input, 24, &none, 0)
    }

    @discardableResult
    mutating func rename(_ key: RowKey, to newKey: RowKey) -> Bool {
        makeUnique()
        let input: [UInt64] = [6, UInt64(bitPattern: key.raw), UInt64(bitPattern: newKey.raw)]
        var out: [UInt64] = [0]
        return telegram_chat_position_geom_mutate(storage.id, input, 24, &out, 8) == TELEGRAM_RUST_DONE && out[0] != 0
    }

    mutating func replaceAll<C: Collection>(_ rows: C) where C.Element == RowSpec {
        makeUnique()
        var input: [UInt64] = []
        input.reserveCapacity(2 + rows.count * 4)
        input.append(7)
        input.append(UInt64(rows.count))
        for row in rows { PositionCodec.appendRowSpec(row, to: &input) }
        var none: [UInt8] = []
        _ = telegram_chat_position_geom_mutate(storage.id, input, input.count * 8, &none, 0)
    }

    mutating func rescale(from old: PixelScale, to new: PixelScale) {
        guard old != new else { return }
        makeUnique()
        let input: [UInt64] = [8, UInt64(bitPattern: old.factor), UInt64(bitPattern: new.factor)]
        var none: [UInt8] = []
        _ = telegram_chat_position_geom_mutate(storage.id, input, 24, &none, 0)
    }

    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) {
            storage = PositionBox(telegram_chat_position_geometry(storage.id, [UInt64(1)], 8))
        }
    }
}
