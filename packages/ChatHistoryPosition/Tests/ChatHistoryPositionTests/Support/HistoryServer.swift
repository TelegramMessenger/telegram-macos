import Foundation
import ChatHistoryPosition

final class HistoryServer {
    private static let pageSize = 50, windowRadius = 40, newestWindow = 80, pageAnswerFrames = 3, preloadAnswerFrames = 12

    private(set) var history: [WorldRow]
    private(set) var loaded: Range<Int>
    let scale: PixelScale
    private var pages: [(direction: PageDirection, due: Int)] = []
    private var windows: [(target: WindowTarget, id: IntentId, due: Int)] = []

    init(world: World) {
        history = world.history; loaded = world.loaded; scale = world.scale
    }

    var outstandingPages: [PageDirection] { pages.map(\.direction) }
    var outstandingWindows: [IntentId] { windows.map(\.id) }
    var windowEdges: WindowEdges { WindowEdges(containsOldest: loaded.lowerBound == 0, containsNewest: loaded.upperBound == history.count) }
    func index(of key: RowKey) -> Int? { history.firstIndex { $0.key == key.raw } }

    func handle(_ request: AdapterRequest, frame: Int) {
        switch request {
        case .loadPage(let direction):
            if !pages.contains(where: { $0.direction == direction }) { pages.append((direction, frame + Self.pageAnswerFrames)) }
        case .loadWindow(let target, let id):
            windows.removeAll { $0.id == id }
            windows.append((target, id, frame + Self.preloadAnswerFrames))
        case .cancelWindow(let id): windows.removeAll { $0.id == id }
        case .progress, .toast, .flight: break
        }
    }

    func setLoaded(_ range: Range<Int>) -> [RowSpec] {
        let lower = min(max(0, range.lowerBound), history.count)
        loaded = lower..<min(max(lower, range.upperBound), history.count)
        return loaded.map { history[$0].spec(scale: scale) }
    }

    func record(_ ops: [RowOp]) {
        func row(_ spec: RowSpec) -> WorldRow {
            WorldRow(key: spec.key.raw, heightPt: scale.points(spec.heightPx), flags: spec.flags, order: spec.order)
        }
        for op in ops {
            switch op {
            case .insert(let specs, let point):
                insert(specs.map(row), at: point.referenceIndex(in: loaded, indexOf: index(of:)))
            case .delete(let keys):
                for key in keys { if let i = index(of: key) { remove(at: i) } }
            case .update(let key, let heightPx, _, _):
                if let i = index(of: key) { history[i].heightPt = scale.points(RowSpec.storableHeight(heightPx)) }
            case .rename(let key, let newKey):
                if let i = index(of: key), index(of: newKey) == nil { history[i].key = newKey.raw }
            case .regroup(let members, let spec, _):
                let indices = members.compactMap { index(of: $0) }.sorted()
                guard let first = indices.first else { continue }
                for i in indices.reversed() { remove(at: i) }
                insert([row(spec)], at: first)
            case .setFlags(let key, let flags):
                if let i = index(of: key) { history[i].flags = flags }
            case .move(let key, let point, let order):
                guard let i = index(of: key) else { continue }
                var moved = history[i]
                remove(at: i)
                if let order { moved.order = order }
                insert([moved], at: point.referenceIndex(in: loaded, indexOf: index(of:)))
            case .replaceWindow: break
            }
        }
    }

    private func insert(_ rows: [WorldRow], at index: Int) {
        let at = min(max(index, 0), history.count)
        history.insert(contentsOf: rows, at: at)
        if at < loaded.lowerBound { loaded = (loaded.lowerBound + rows.count)..<(loaded.upperBound + rows.count) }
        else if at <= loaded.upperBound { loaded = loaded.lowerBound..<(loaded.upperBound + rows.count) }
    }

    private func remove(at index: Int) {
        history.remove(at: index)
        if index < loaded.lowerBound { loaded = (loaded.lowerBound - 1)..<(loaded.upperBound - 1) }
        else if index < loaded.upperBound { loaded = loaded.lowerBound..<(loaded.upperBound - 1) }
    }

    func deliverDue(frame: Int) -> [PositionTransaction] {
        var out: [PositionTransaction] = []
        let duePages = pages.filter { $0.due <= frame }
        pages.removeAll { $0.due <= frame }
        for page in duePages {
            let older = page.direction == .older
            let added = older ? max(0, loaded.lowerBound - Self.pageSize)..<loaded.lowerBound
                : loaded.upperBound..<min(history.count, loaded.upperBound + Self.pageSize)
            let specs = added.map { history[$0].spec(scale: scale) }
            loaded = older ? added.lowerBound..<loaded.upperBound : loaded.lowerBound..<added.upperBound
            out.append(PositionTransaction(ops: specs.isEmpty ? [] : [.insert(specs, at: older ? .start : .end)],
                                           window: windowEdges, cause: older ? .pageOlder : .pageNewer))
        }
        let dueWindows = windows.filter { $0.due <= frame }
        windows.removeAll { $0.due <= frame }
        for window in dueWindows {
            let target: (range: Range<Int>, key: RowKey?)
            switch window.target {
            case .around(let ref):
                let index = Int(ref.raw)
                guard history.indices.contains(index) else { out.append(PositionTransaction(resolutions: [.missing(window.id)])); continue }
                target = ((index - Self.windowRadius)..<(index + Self.windowRadius + 1), RowKey(history[index].key))
            case .newest: target = ((history.count - Self.newestWindow)..<history.count, history.last.map { RowKey($0.key) })
            case .oldest: target = (0..<Self.newestWindow, history.first.map { RowKey($0.key) })
            }
            let specs = setLoaded(target.range)
            out.append(PositionTransaction(ops: [.replaceWindow(specs)], window: windowEdges,
                                           resolutions: [target.key.map { .found(window.id, $0, nil) } ?? .missing(window.id)], cause: .history))
        }
        return out
    }

    func incoming(key: Int64, heightPt: Double) -> PositionTransaction? {
        let holdsNewest = loaded.upperBound == history.count
        let order = HistoryOrder(major: (history.last?.order.major ?? 1_700_000_000) + 60)
        history.append(WorldRow(key: key, heightPt: heightPt, order: order))
        guard holdsNewest else { return nil }
        loaded = loaded.lowerBound..<history.count
        return PositionTransaction(ops: [.insert([history[history.count - 1].spec(scale: scale, isArrival: true)], at: .end)], window: windowEdges, cause: .history)
    }
}
