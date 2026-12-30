import ChatHistoryPosition

enum InsertPoint {
    case start
    case end
    case index(Int)
    case after(RowKey)
    case before(RowKey)
}

enum RowOp {
    case insert([RowSpec], at: InsertPoint)
    case delete([RowKey])
    case update(RowKey, heightPx: Px, location: ChangeLocation, byUser: Bool)
    case replaceWindow([RowSpec])
    case move(RowKey, to: InsertPoint)
}

struct FixtureTransaction {
    var ops: [RowOp] = []
    var window: WindowEdges?
    var lines: Lines?
    var intents: [Intent] = []
    var resolutions: [TargetResolution] = []
    var animated = true
    var allowArrivals = false
    var cause = TransactionCause.history

    func windowRows(_ previous: [RowSpec], scale: PixelScale) -> [RowSpec] {
        var rows = previous
        if let next = lines?.scale, next != scale {
            for i in rows.indices { rows[i].heightPx = scale.rescale(rows[i].heightPx, to: next) }
        }
        func index(_ key: RowKey) -> Int? { rows.firstIndex { $0.key == key } }
        for op in ops {
            switch op {
            case .replaceWindow(let specs): rows = specs
            case .delete(let keys):
                let gone = Set(keys)
                rows.removeAll { gone.contains($0.key) }
            case .insert(let specs, let point):
                rows.insert(contentsOf: specs, at: point.referenceIndex(in: rows.indices, indexOf: index))
            case .update(let key, let height, let location, _):
                guard let i = index(key) else { continue }
                rows[i].heightPx = height
                rows[i].location = location
            case .move(let key, let point):
                guard let i = index(key) else { continue }
                let row = rows.remove(at: i)
                rows.insert(row, at: point.referenceIndex(in: rows.indices, indexOf: index))
            }
        }
        return rows
    }
}

extension PositionEngine {
    func apply(_ fixture: FixtureTransaction, snapshot: Snapshot, sim: PositionSim? = nil) -> Decision {
        let previous = sim?.geometry.rows ?? rows.map { RowSpec(key: $0.key, heightPx: $0.heightPx, flags: $0.flags, order: $0.order) }
        let window = fixture.windowRows(previous, scale: lines.scale)
        let transaction = PositionTransaction(rows: .window(window), window: fixture.window ?? sim?.window ?? .whole,
            lines: fixture.lines, intents: fixture.intents, resolutions: fixture.resolutions, animated: fixture.animated,
            allowArrivals: fixture.allowArrivals, cause: fixture.cause)
        return apply(transaction, snapshot: snapshot)
    }
}

extension LocationInverse {
    func mappedPoint(_ point: Px) -> Px {
        let delta = newHeightPx - oldHeightPx
        let mapped: Px
        switch location {
        case .end, .whole: mapped = point
        case .start: mapped = point + delta
        case .at(let y): mapped = point < y ? point : max(y, point + delta)
        case .reflow: mapped = oldHeightPx > 0 ? (max(0, point) * newHeightPx + oldHeightPx / 2) / oldHeightPx : 0
        }
        return min(newHeightPx, max(0, mapped))
    }
}
