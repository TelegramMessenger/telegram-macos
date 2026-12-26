import Foundation
@testable import ChatHistoryPosition

enum GeometryOp: CustomStringConvertible {
    case insert([RowSpec], at: Int), removeKey(RowKey), removeRange(Range<Int>), setHeight(RowKey, Px)
    case setFlags(RowKey, RowFlags), rename(RowKey, to: RowKey), move(RowKey, toIndex: Int, order: HistoryOrder)
    case replaceAll([RowSpec]), rescale(from: PixelScale, to: PixelScale)

    var description: String {
        switch self {
        case .insert(let rows, let at): return "insert(\(rows.count), at: \(at))"
        case .removeKey(let key): return "remove(\(key.raw))"
        case .removeRange(let range): return "removeRange(\(range))"
        case .setHeight(let key, let h): return "setHeight(\(key.raw), \(h))"
        case .setFlags(let key, let flags): return "setFlags(\(key.raw), \(flags.rawValue))"
        case .rename(let key, let to): return "rename(\(key.raw) -> \(to.raw))"
        case .move(let key, let index, _): return "move(\(key.raw), to: \(index))"
        case .replaceAll(let rows): return "replaceAll(\(rows.count))"
        case .rescale(let from, let to): return "rescale(\(from.factor) -> \(to.factor))"
        }
    }
}

struct GeometryDifferential {
    var geometry: RowGeometry
    var reference = ReferenceGeometry()
    var rng: PositionFuzzRNG
    var nextKey: Int64 = 1
    var scale = PixelScale.two
    var saved: (geometry: RowGeometry, totalPx: Px, count: Int, first: RowHit?)?
    static let spacing: Int64 = 1 << 24

    init(seed: UInt64) {
        rng = PositionFuzzRNG(seed: seed)
        geometry = RowGeometry(reserving: Int(seed % 3) * 200)
        _ = apply(.insert(makeRun(count: rng.int(0...300), lower: nil, upper: nil), at: 0))
    }

    mutating func nextOp() -> GeometryOp {
        let count = reference.count, roll = rng.unit(), shrinking = count > 1_200
        if count == 0 || (roll < 0.30 && !shrinking) {
            let at = rng.int(0...count), length = rng.chance(0.1) ? rng.int(9...64) : rng.int(1...8)
            var run = makeRun(count: length, lower: at > 0 ? reference.rows[at - 1].order : nil, upper: at < count ? reference.rows[at].order : nil)
            if count > 0, rng.chance(0.03) { run[rng.int(0..<run.count)].key = reference.rows[rng.int(0..<count)].key }
            return .insert(run, at: at)
        }
        if roll < 0.44 || (shrinking && roll < 0.6) { return .removeKey(rng.chance(0.05) ? RowKey(-1) : reference.rows[rng.int(0..<count)].key) }
        if roll < 0.52 || (shrinking && roll < 0.8) {
            let start = rng.int(0..<count)
            return .removeRange(start..<min(count + 2, start + (rng.chance(0.1) ? rng.int(1...200) : rng.int(1...12))))
        }
        if roll < 0.70 { return .setHeight(reference.rows[rng.int(0..<count)].key, randomHeight()) }
        if roll < 0.75 { return .setFlags(reference.rows[rng.int(0..<count)].key, randomFlags()) }
        if roll < 0.80 {
            let key = reference.rows[rng.int(0..<count)].key
            return .rename(key, to: rng.chance(0.3) ? reference.rows[rng.int(0..<count)].key : mintKey())
        }
        if roll < 0.95 {
            let from = rng.int(0..<count), key = reference.rows[from].key, remaining = count - 1
            let to = rng.chance(0.2) ? (rng.chance(0.5) ? 0 : remaining) : rng.int(0...remaining)
            var others = reference.rows.map(\.order)
            others.remove(at: from)
            return .move(key, toIndex: to, order: orderBetween(to > 0 ? others[to - 1] : nil, to < others.count ? others[to] : nil, slot: 1, of: 1))
        }
        if roll < 0.985 {
            var rows: [RowSpec] = []
            for row in reference.allRows().filter({ _ in rng.chance(0.3) }).prefix(rng.int(0...400)) {
                if rng.chance(0.3) { rows.append(contentsOf: makeRun(count: rng.int(1...3), lower: nil, upper: nil)) }
                rows.append(RowSpec(key: row.key, heightPx: rng.chance(0.2) ? randomHeight() : row.heightPx, flags: row.flags, order: row.order))
            }
            rows.append(contentsOf: makeRun(count: rng.int(0...200), lower: nil, upper: nil))
            var major: Int64 = 0
            for i in rows.indices { major += Int64(rng.int(0...3)) * Self.spacing; rows[i].order = HistoryOrder(major: major) }
            return .replaceAll(rows)
        }
        return .rescale(from: scale, to: PixelScale(factor: rng.pick([1, 2, 3].filter { $0 != scale.factor })))
    }

    mutating func apply(_ op: GeometryOp) -> String? {
        if rng.chance(0.05) { saved = (geometry, geometry.totalPx, geometry.count, geometry.first()) }
        switch op {
        case .insert(let rows, let at):
            let inserted = geometry.insert(rows, at: at), expected = reference.insert(rows, at: at)
            if inserted != expected { return "insert accepted \(inserted), expected \(expected)" }
        case .removeKey(let key):
            if let f = same(geometry.remove(key), reference.remove(key), "remove") { return f }
        case .removeRange(let range): geometry.removeRange(range); reference.remove(at: range)
        case .setHeight(let key, let h): _ = geometry.replaceHeight(key, h); reference.setHeight(key, h)
        case .setFlags(let key, let flags): geometry.setFlags(key, flags); reference.setFlags(key, flags)
        case .rename(let key, let to):
            if geometry.rename(key, to: to) != reference.rename(key, to: to) { return "rename mismatch" }
        case .move(let key, let index, let order):
            if let hit = geometry.remove(key) {
                geometry.insert([RowSpec(key: hit.key, heightPx: hit.heightPx, flags: hit.flags, order: order)], at: index)
            }
            reference.move(key, toIndex: index); reference.setOrder(key, order)
        case .replaceAll(let rows): geometry.replaceAll(rows); reference.replaceAll(rows)
        case .rescale(let from, let to): geometry.rescale(from: from, to: to); reference.rescale(from: from, to: to); scale = to
        }
        return nil
    }

    mutating func compareCheaply() -> String? {
        if let s = saved, (s.geometry.totalPx != s.totalPx || s.geometry.count != s.count || s.geometry.first() != s.first) { return "CoW snapshot mutated" }
        if geometry.count != reference.count || geometry.totalPx != reference.totalPx { return "count/total mismatch" }
        if let f = same(geometry.first(), reference.first(), "first") ?? same(geometry.last(), reference.last(), "last") { return f }
        let count = reference.count, total = reference.totalPx
        guard count > 0 else { return geometry.row(at: 0) != nil ? "row(at: 0) in empty geometry" : nil }
        for _ in 0..<32 {
            let expected = reference.row(atIndex: rng.int(0..<count))!, key = expected.key
            if geometry.topPx(of: key) != expected.topPx || geometry.index(of: key) != expected.index || geometry.heightPx(of: key) != expected.heightPx {
                return "key \(key.raw) mismatch"
            }
            if let f = same(geometry.hit(key), expected, "hit") { return f }
        }
        for i in 0..<32 {
            let y: Px = switch i % 4 {
            case 0: rng.px(-2...(total + 2))
            case 1: reference.row(atIndex: rng.int(0..<count))!.topPx
            case 2: reference.row(atIndex: rng.int(0..<count))!.topPx - 1
            default: rng.chance(0.5) ? total - 1 : total
            }
            if let f = same(geometry.row(at: y), reference.row(at: y), "row(at: \(y))") { return f }
        }
        for _ in 0..<4 {
            let i = rng.int(0..<count), expected = reference.row(atIndex: i)!, hit = geometry.hit(expected.key)
            if let f = same(hit, expected, "hit") { return f }
            if let hit, let f = same(geometry.next(after: hit), reference.row(atIndex: i + 1), "next")
                ?? same(geometry.previous(before: hit), reference.row(atIndex: i - 1), "prev") { return f }
        }
        for _ in 0..<4 {
            let probe: HistoryOrder
            switch rng.int(0..<4) {
            case 0: probe = reference.rows[rng.int(0..<count)].order
            case 1: let b = reference.rows[rng.int(0..<count)].order; probe = HistoryOrder(major: b.major + Int64(rng.int(-1...1)), minor: b.minor)
            case 2: probe = HistoryOrder(major: Int64.min / 2)
            default: probe = HistoryOrder(major: Int64.max / 2)
            }
            if let f = same(geometry.lowerBound(order: probe), reference.lowerBound(order: probe), "lowerBound") { return f }
        }
        for _ in 0..<4 {
            let y = rng.px(-5...(total + 5)), limit = rng.chance(0.5) ? 64 : rng.int(1...4)
            if let f = same(geometry.firstReadingAnchor(atOrBelow: y, scanLimit: limit), reference.firstReadingAnchor(atOrBelow: y, scanLimit: limit), "anchor") { return f }
        }
        let pinLimit = rng.chance(0.5) ? 64 : rng.int(1...3)
        return same(geometry.lastPinTarget(scanLimit: pinLimit), reference.lastPinTarget(scanLimit: pinLimit), "lastPinTarget")
    }

    func compareFully() -> String? {
        let expected = reference.allRows()
        var actual: [RowHit] = [], cursor = geometry.first()
        while let hit = cursor { actual.append(hit); cursor = geometry.next(after: hit) }
        if actual.count != expected.count { return "walk visited \(actual.count), expected \(expected.count)" }
        for (hit, row) in zip(actual, expected) {
            if let f = same(hit, row, "walk[\(row.index)]") { return f }
            if !geometry.contains(row.key) { return "contains(\(row.key.raw)) false" }
        }
        cursor = geometry.last()
        for row in expected.reversed() {
            if let f = same(cursor, row, "reverse walk[\(row.index)]") { return f }
            cursor = cursor.flatMap { geometry.previous(before: $0) }
        }
        return same(cursor, nil, "before first")
    }

    private func same(_ hit: RowHit?, _ row: RowHit?, _ what: String) -> String? {
        hit == row ? nil : "\(what): \(String(describing: hit)) != \(String(describing: row))"
    }

    private mutating func mintKey() -> RowKey { defer { nextKey += 1 }; return RowKey(nextKey) }
    private mutating func randomHeight() -> Px { rng.chance(0.06) ? 0 : (rng.chance(0.05) ? rng.px(600...4_000) : rng.px(1...600)) }

    private mutating func randomFlags() -> RowFlags {
        switch rng.int(0..<20) {
        case 0, 1: return .notAnchorable
        case 2: return .dateHeader
        case 3: return [.dateHeader, .notAnchorable]
        case 4: return .unreadDivider
        case 5, 6: return .sponsored
        default: return []
        }
    }

    private mutating func makeRun(count: Int, lower: HistoryOrder?, upper: HistoryOrder?) -> [RowSpec] {
        (0..<count).map { RowSpec(key: mintKey(), heightPx: randomHeight(), flags: randomFlags(), order: orderBetween(lower, upper, slot: $0 + 1, of: count), isArrival: rng.chance(0.1)) }
    }

    private func orderBetween(_ lower: HistoryOrder?, _ upper: HistoryOrder?, slot: Int, of count: Int) -> HistoryOrder {
        let span = Int64(count + 1) * Self.spacing
        let low = lower?.major ?? ((upper?.major ?? span) - span)
        let high = upper?.major ?? (low + span)
        return HistoryOrder(major: low + (high - low) * Int64(slot) / Int64(count + 1))
    }
}
