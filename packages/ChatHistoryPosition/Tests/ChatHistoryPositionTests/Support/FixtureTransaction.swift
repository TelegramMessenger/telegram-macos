import ChatHistoryPosition

enum RowOp {
    case delete([RowKey])
    case insert([RowSpec], at: Int)
}

extension PositionEngine {
    func apply(_ ops: [RowOp], snapshot: Snapshot) -> Decision {
        var window = rows.map { RowSpec(key: $0.key, heightPx: $0.heightPx, flags: $0.flags, order: $0.order) }
        for op in ops {
            switch op {
            case .delete(let keys): window.removeAll { keys.contains($0.key) }
            case .insert(let specs, let index): window.insert(contentsOf: specs, at: index)
            }
        }
        return apply(PositionTransaction(rows: .window(window), allowArrivals: false), snapshot: snapshot)
    }
}
