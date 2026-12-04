import Foundation
@testable import ChatHistoryPosition
import ChatHistoryPositionLab

enum GeometryOp: CustomStringConvertible {
    case insert([RowSpec], at: Int)
    case removeKey(RowKey)
    case removeRange(Range<Int>)
    case setHeight(RowKey, Px)
    case setFlags(RowKey, RowFlags)
    case rename(RowKey, to: RowKey)
    case move(RowKey, toIndex: Int, order: HistoryOrder)
    case replaceAll([RowSpec])
    case rescale(from: PixelScale, to: PixelScale)

    var description: String {
        switch self {
        case .insert(let rows, let at): return "insert(\(rows.count) rows, at: \(at))"
        case .removeKey(let key): return "remove(\(key.raw))"
        case .removeRange(let range): return "removeRange(\(range))"
        case .setHeight(let key, let h): return "setHeight(\(key.raw), \(h))"
        case .setFlags(let key, let flags): return "setFlags(\(key.raw), \(flags.rawValue))"
        case .rename(let key, let to): return "rename(\(key.raw), to: \(to.raw))"
        case .move(let key, let index, _): return "move(\(key.raw), toIndex: \(index))"
        case .replaceAll(let rows): return "replaceAll(\(rows.count) rows)"
        case .rescale(let from, let to): return "rescale(\(from.factor) → \(to.factor))"
        }
    }
}

struct GeometryDifferential {
    var geometry: RowGeometry
    var reference = ReferenceGeometry()
    var rng: PositionFuzzRNG
    var nextKey: Int64 = 1
    var scale = PixelScale.two
    static let spacing: Int64 = 1 << 24

    init(seed: UInt64) {
        rng = PositionFuzzRNG(seed: seed)
        geometry = RowGeometry(reserving: Int(seed % 3) * 200)
        let initial = makeRun(count: rng.int(0...300), lower: nil, upper: nil)
        _ = apply(.insert(initial, at: 0))
    }

    mutating func nextOp() -> GeometryOp {
        let count = reference.count
        let roll = rng.unit()
        let shrinking = count > 1_200
        if count == 0 || (roll < 0.30 && !shrinking) {
            let at = rng.int(0...count)
            let length = rng.chance(0.1) ? rng.int(9...64) : rng.int(1...8)
            let lower = at > 0 ? reference.orders[at - 1] : nil
            let upper = at < count ? reference.orders[at] : nil
            var run = makeRun(count: length, lower: lower, upper: upper)
            if count > 0, rng.chance(0.03) {
                let duplicate = reference.keys[rng.int(0..<count)]
                run[rng.int(0..<run.count)].key = duplicate
            }
            return .insert(run, at: at)
        }
        if roll < 0.44 || (shrinking && roll < 0.6) {
            return .removeKey(rng.chance(0.05) ? RowKey(-1) : reference.keys[rng.int(0..<count)])
        }
        if roll < 0.52 || (shrinking && roll < 0.8) {
            let start = rng.int(0..<count)
            let length = rng.chance(0.1) ? rng.int(1...200) : rng.int(1...12)
            return .removeRange(start..<min(count + 2, start + length))
        }
        if roll < 0.70 {
            return .setHeight(reference.keys[rng.int(0..<count)], randomHeight())
        }
        if roll < 0.75 {
            return .setFlags(reference.keys[rng.int(0..<count)], randomFlags())
        }
        if roll < 0.80 {
            let key = reference.keys[rng.int(0..<count)]
            let target = rng.chance(0.3) ? reference.keys[rng.int(0..<count)] : mintKey()
            return .rename(key, to: target)
        }
        if roll < 0.95 {
            let from = rng.int(0..<count)
            let key = reference.keys[from]
            let remaining = count - 1
            let to = rng.chance(0.2) ? (rng.chance(0.5) ? 0 : remaining) : rng.int(0...remaining)
            var others = reference.orders
            others.remove(at: from)
            let lower = to > 0 ? others[to - 1] : nil
            let upper = to < others.count ? others[to] : nil
            return .move(key, toIndex: to, order: orderBetween(lower, upper, slot: 1, of: 1))
        }
        if roll < 0.985 {
            var rows: [RowSpec] = []
            let kept = reference.allRows().filter { _ in rng.chance(0.3) }
            for row in kept.prefix(rng.int(0...400)) {
                if rng.chance(0.3) {
                    rows.append(contentsOf: makeRun(count: rng.int(1...3), lower: nil, upper: nil))
                }
                rows.append(RowSpec(key: row.key, heightPx: rng.chance(0.2) ? randomHeight() : row.heightPx, flags: row.flags, order: row.order))
            }
            rows.append(contentsOf: makeRun(count: rng.int(0...200), lower: nil, upper: nil))
            var major: Int64 = 0
            for i in rows.indices {
                major += Int64(rng.int(0...3)) * GeometryDifferential.spacing
                rows[i].order = HistoryOrder(major: major)
            }
            return .replaceAll(rows)
        }
        let factors: [Int64] = [1, 2, 3]
        let target = PixelScale(factor: rng.pick(factors.filter { $0 != scale.factor }))
        return .rescale(from: scale, to: target)
    }

    mutating func apply(_ op: GeometryOp) -> String? {
        switch op {
        case .insert(let rows, let at):
            let inserted = geometry.insert(rows, at: at)
            let expected = reference.insert(rows, at: at)
            if inserted != expected { return "insert accepted \(inserted) rows, the reference \(expected)" }
        case .removeKey(let key):
            let removed = geometry.remove(key)
            let expected = reference.remove(key)
            if removed?.key != expected?.key || removed?.topPx != expected?.topPx || removed?.index != expected?.index || removed?.heightPx != expected?.heightPx {
                return "remove returned \(String(describing: removed)), the reference \(String(describing: expected))"
            }
        case .removeRange(let range):
            geometry.removeRange(range)
            reference.remove(at: range)
        case .setHeight(let key, let h):
            geometry.setHeight(key, h)
            reference.setHeight(key, h)
        case .setFlags(let key, let flags):
            geometry.setFlags(key, flags)
            reference.setFlags(key, flags)
        case .rename(let key, let to):
            let renamed = geometry.rename(key, to: to)
            let expected = reference.rename(key, to: to)
            if renamed != expected { return "rename returned \(renamed), the reference \(expected)" }
        case .move(let key, let index, let order):
            geometry.move(key, toIndex: index)
            geometry.setOrder(key, order)
            reference.move(key, toIndex: index)
            reference.setOrder(key, order)
        case .replaceAll(let rows):
            geometry.replaceAll(rows)
            reference.replaceAll(rows)
        case .rescale(let from, let to):
            geometry.rescale(from: from, to: to)
            reference.rescale(from: from, to: to)
            scale = to
        }
        return nil
    }

    mutating func compareCheaply() -> String? {
        if geometry.count != reference.count { return "count \(geometry.count) != \(reference.count)" }
        if geometry.totalPx != reference.totalPx { return "total \(geometry.totalPx) != \(reference.totalPx)" }
        if let failure = same(geometry.first(), reference.first(), "first") { return failure }
        if let failure = same(geometry.last(), reference.last(), "last") { return failure }
        let count = reference.count
        let total = reference.totalPx
        guard count > 0 else {
            if geometry.row(at: 0) != nil { return "row(at: 0) in an empty geometry" }
            return nil
        }
        for _ in 0..<32 {
            let expected = reference.row(atIndex: rng.int(0..<count))!
            let key = expected.key
            if geometry.topPx(of: key) != expected.topPx { return "topPx(of: \(key.raw)) \(String(describing: geometry.topPx(of: key))) != \(expected.topPx)" }
            if geometry.index(of: key) != expected.index { return "index(of: \(key.raw)) \(String(describing: geometry.index(of: key))) != \(expected.index)" }
            if geometry.heightPx(of: key) != expected.heightPx { return "heightPx(of: \(key.raw))" }
            if let failure = same(geometry.hit(key), expected, "hit(\(key.raw))") { return failure }
        }
        for i in 0..<32 {
            let y: Px
            switch i % 4 {
            case 0:
                y = rng.px(-2...(total + 2))
            case 1:
                y = reference.row(atIndex: rng.int(0..<count))!.topPx
            case 2:
                y = reference.row(atIndex: rng.int(0..<count))!.topPx - 1
            default:
                y = rng.chance(0.5) ? total - 1 : total
            }
            if let failure = same(geometry.row(at: y), reference.row(at: y), "row(at: \(y))") { return failure }
        }
        for _ in 0..<4 {
            let i = rng.int(0..<count)
            let hit = geometry.row(atIndex: i)
            if let failure = same(hit, reference.row(atIndex: i), "row(atIndex: \(i))") { return failure }
            if let hit = hit {
                if let failure = same(geometry.next(after: hit), reference.row(atIndex: i + 1), "next(after: \(i))") { return failure }
                if let failure = same(geometry.previous(before: hit), reference.row(atIndex: i - 1), "previous(before: \(i))") { return failure }
            }
        }
        for _ in 0..<4 {
            let probe: HistoryOrder
            switch rng.int(0..<4) {
            case 0:
                probe = reference.orders[rng.int(0..<count)]
            case 1:
                let base = reference.orders[rng.int(0..<count)]
                probe = HistoryOrder(major: base.major + Int64(rng.int(-1...1)), minor: base.minor)
            case 2:
                probe = HistoryOrder(major: Int64.min / 2)
            default:
                probe = HistoryOrder(major: Int64.max / 2)
            }
            if let failure = same(geometry.lowerBound(order: probe), reference.lowerBound(order: probe), "lowerBound(\(probe.major))") { return failure }
        }
        for _ in 0..<4 {
            let y = rng.px(-5...(total + 5))
            let limit = rng.chance(0.5) ? 64 : rng.int(1...4)
            if let failure = same(geometry.firstReadingAnchor(atOrBelow: y, scanLimit: limit), reference.firstReadingAnchor(atOrBelow: y, scanLimit: limit), "firstReadingAnchor(\(y), \(limit))") { return failure }
        }
        let pinLimit = rng.chance(0.5) ? 64 : rng.int(1...3)
        if let failure = same(geometry.lastPinTarget(scanLimit: pinLimit), reference.lastPinTarget(scanLimit: pinLimit), "lastPinTarget(\(pinLimit))") { return failure }
        return nil
    }

    func compareFully() -> String? {
        if let violation = geometry.validate() { return "structure: \(violation)" }
        let expected = reference.allRows()
        var actual: [RowHit] = []
        geometry.forEach(indices: 0..<geometry.count) { actual.append($0) }
        if actual.count != expected.count { return "forEach visited \(actual.count) rows, expected \(expected.count)" }
        for (hit, row) in zip(actual, expected) {
            if let failure = same(hit, row, "forEach[\(row.index)]") { return failure }
            if let failure = same(geometry.row(atIndex: row.index), row, "row(atIndex: \(row.index))") { return failure }
            if !geometry.contains(row.key) { return "contains(\(row.key.raw)) is false" }
        }
        if geometry.slotCapacity - geometry.freeSlots != reference.count {
            return "live slots \(geometry.slotCapacity - geometry.freeSlots) != \(reference.count)"
        }
        return nil
    }

    private func same(_ hit: RowHit?, _ row: ReferenceRow?, _ what: String) -> String? {
        switch (hit, row) {
        case (nil, nil):
            return nil
        case (let hit?, let row?):
            if hit.key == row.key, hit.index == row.index, hit.topPx == row.topPx, hit.heightPx == row.heightPx,
               hit.flags == row.flags, hit.order == row.order {
                return nil
            }
            return "\(what): \(describe(hit)) != \(describe(row))"
        case (let hit?, nil):
            return "\(what): \(describe(hit)) but the reference has none"
        case (nil, let row?):
            return "\(what): none but the reference has \(describe(row))"
        }
    }

    private func describe(_ hit: RowHit) -> String {
        "(key \(hit.key.raw), index \(hit.index), top \(hit.topPx), height \(hit.heightPx), flags \(hit.flags.rawValue), order \(hit.order.major).\(hit.order.minor))"
    }

    private func describe(_ row: ReferenceRow) -> String {
        "(key \(row.key.raw), index \(row.index), top \(row.topPx), height \(row.heightPx), flags \(row.flags.rawValue), order \(row.order.major).\(row.order.minor))"
    }

    private mutating func mintKey() -> RowKey {
        defer { nextKey += 1 }
        return RowKey(nextKey)
    }

    private mutating func randomHeight() -> Px {
        if rng.chance(0.06) { return 0 }
        if rng.chance(0.05) { return rng.px(600...4_000) }
        return rng.px(1...600)
    }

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
        (0..<count).map { i in
            RowSpec(key: mintKey(), heightPx: randomHeight(), flags: randomFlags(), order: orderBetween(lower, upper, slot: i + 1, of: count), isArrival: rng.chance(0.1))
        }
    }

    private func orderBetween(_ lower: HistoryOrder?, _ upper: HistoryOrder?, slot: Int, of count: Int) -> HistoryOrder {
        let span = Int64(count + 1) * GeometryDifferential.spacing
        let low = lower?.major ?? ((upper?.major ?? span) - span)
        let high = upper?.major ?? (low + span)
        return HistoryOrder(major: low + (high - low) * Int64(slot) / Int64(count + 1))
    }
}
