import Foundation
import ChatHistoryPosition

public final class HistoryServer {
    public static let pageSize = 50
    public static let windowRadius = 40
    public static let newestWindow = 80

    public private(set) var history: [WorldRow]
    public private(set) var loaded: Range<Int>
    public let scale: PixelScale
    public let pageAnswerFrames: Int
    public let preloadAnswerFrames: Int
    private var pages: [(direction: PageDirection, due: Int)] = []
    private var windows: [(target: WindowTarget, id: IntentId, due: Int)] = []

    public init(world: World, pageAnswerFrames: Int = 3, preloadAnswerFrames: Int = 12) {
        history = world.history
        loaded = world.loaded
        scale = world.scale
        self.pageAnswerFrames = pageAnswerFrames
        self.preloadAnswerFrames = preloadAnswerFrames
    }

    public var outstandingPages: [PageDirection] { pages.map { $0.direction } }
    public var outstandingWindows: [IntentId] { windows.map { $0.id } }

    public var windowEdges: WindowEdges {
        WindowEdges(containsOldest: loaded.lowerBound == 0, containsNewest: loaded.upperBound == history.count)
    }

    public func spec(_ index: Int, isArrival: Bool = false) -> RowSpec {
        let row = history[index]
        return RowSpec(key: RowKey(row.key), heightPx: scale.heightPx(row.heightPt), flags: row.flags, order: row.order, isArrival: isArrival)
    }

    public func index(of key: RowKey) -> Int? {
        history.firstIndex { $0.key == key.raw }
    }

    public func handle(_ request: AdapterRequest, frame: Int) {
        switch request {
        case .loadPage(let direction):
            guard !pages.contains(where: { $0.direction == direction }) else { return }
            pages.append((direction, frame + pageAnswerFrames))
        case .loadWindow(let target, let id):
            windows.removeAll { $0.id == id }
            windows.append((target, id, frame + preloadAnswerFrames))
        case .cancelWindow(let id):
            windows.removeAll { $0.id == id }
        case .progress, .toast, .flight:
            break
        }
    }

    public func setLoaded(_ range: Range<Int>) -> [RowSpec] {
        let lower = min(max(0, range.lowerBound), history.count)
        let upper = min(max(lower, range.upperBound), history.count)
        loaded = lower..<upper
        return loaded.map { spec($0) }
    }

    public func record(_ ops: [RowOp]) {
        for op in ops {
            record(op)
        }
    }

    private func record(_ op: RowOp) {
        switch op {
        case .insert(let specs, let point):
            insert(specs.map { row($0, inner: nil) }, at: historyIndex(point))
        case .delete(let keys):
            for key in keys {
                if let i = index(of: key) { remove(at: i) }
            }
        case .deleteRun(let first, let count):
            guard let start = index(of: first) else { return }
            for i in (start..<min(history.count, start + count)).reversed() {
                remove(at: i)
            }
        case .update(let key, let heightPx, _, _):
            guard let i = index(of: key) else { return }
            history[i].heightPt = scale.points(RowSpec.storableHeight(heightPx))
        case .rename(let key, let newKey):
            guard let i = index(of: key), index(of: newKey) == nil else { return }
            history[i].key = newKey.raw
        case .regroup(let members, let spec, _):
            let indices = members.compactMap { index(of: $0) }.sorted()
            guard let first = indices.first else { return }
            let inner = history[first].inner
            for i in indices.reversed() {
                remove(at: i)
            }
            insert([row(spec, inner: inner)], at: first)
        case .setFlags(let key, let flags):
            guard let i = index(of: key) else { return }
            history[i].flags = flags
        case .move(let key, let point, let order):
            guard let i = index(of: key) else { return }
            var moved = history[i]
            remove(at: i)
            if let order = order { moved.order = order }
            insert([moved], at: historyIndex(point))
        case .replaceWindow:
            break
        }
    }

    private func row(_ spec: RowSpec, inner: InnerLayout?) -> WorldRow {
        WorldRow(key: spec.key.raw, heightPt: scale.points(spec.heightPx), flags: spec.flags, order: spec.order, inner: inner)
    }

    private func historyIndex(_ point: InsertPoint) -> Int {
        switch point {
        case .start: return loaded.lowerBound
        case .end: return loaded.upperBound
        case .index(let i): return min(max(loaded.lowerBound + i, loaded.lowerBound), loaded.upperBound)
        case .after(let key): return index(of: key).map { $0 + 1 } ?? loaded.upperBound
        case .before(let key): return index(of: key) ?? loaded.lowerBound
        }
    }

    private func insert(_ rows: [WorldRow], at index: Int) {
        let at = min(max(index, 0), history.count)
        history.insert(contentsOf: rows, at: at)
        if at < loaded.lowerBound {
            loaded = (loaded.lowerBound + rows.count)..<(loaded.upperBound + rows.count)
        } else if at <= loaded.upperBound {
            loaded = loaded.lowerBound..<(loaded.upperBound + rows.count)
        }
    }

    private func remove(at index: Int) {
        history.remove(at: index)
        if index < loaded.lowerBound {
            loaded = (loaded.lowerBound - 1)..<(loaded.upperBound - 1)
        } else if index < loaded.upperBound {
            loaded = loaded.lowerBound..<(loaded.upperBound - 1)
        }
    }

    public func deliverDue(frame: Int) -> [PositionTransaction] {
        var out: [PositionTransaction] = []
        let duePages = pages.filter { $0.due <= frame }
        pages.removeAll { $0.due <= frame }
        for page in duePages {
            switch page.direction {
            case .older:
                let lower = max(0, loaded.lowerBound - HistoryServer.pageSize)
                let specs = (lower..<loaded.lowerBound).map { spec($0) }
                loaded = lower..<loaded.upperBound
                out.append(PositionTransaction(ops: specs.isEmpty ? [] : [.insert(specs, at: .start)], window: windowEdges, cause: .pageOlder))
            case .newer:
                let upper = min(history.count, loaded.upperBound + HistoryServer.pageSize)
                let specs = (loaded.upperBound..<upper).map { spec($0) }
                loaded = loaded.lowerBound..<upper
                out.append(PositionTransaction(ops: specs.isEmpty ? [] : [.insert(specs, at: .end)], window: windowEdges, cause: .pageNewer))
            }
        }
        let dueWindows = windows.filter { $0.due <= frame }
        windows.removeAll { $0.due <= frame }
        for window in dueWindows {
            let target: (range: Range<Int>, key: RowKey?)
            switch window.target {
            case .around(let ref):
                let index = Int(ref.raw)
                guard index >= 0, index < history.count else {
                    out.append(PositionTransaction(resolutions: [.missing(window.id)]))
                    continue
                }
                target = ((index - HistoryServer.windowRadius)..<(index + HistoryServer.windowRadius + 1), RowKey(history[index].key))
            case .newest:
                target = ((history.count - HistoryServer.newestWindow)..<history.count, history.last.map { RowKey($0.key) })
            case .oldest:
                target = (0..<HistoryServer.newestWindow, history.first.map { RowKey($0.key) })
            }
            let specs = setLoaded(target.range)
            let resolution: TargetResolution = target.key.map { .found(window.id, $0, nil) } ?? .missing(window.id)
            out.append(PositionTransaction(ops: [.replaceWindow(specs)], window: windowEdges, resolutions: [resolution], cause: .history))
        }
        return out
    }

    public func incoming(key: Int64, heightPt: Double, flags: RowFlags = []) -> PositionTransaction? {
        let holdsNewest = loaded.upperBound == history.count
        let order = HistoryOrder(major: (history.last?.order.major ?? 1_700_000_000) + 60)
        history.append(WorldRow(key: key, heightPt: heightPt, flags: flags, order: order, inner: .standard))
        guard holdsNewest else { return nil }
        loaded = loaded.lowerBound..<history.count
        return PositionTransaction(ops: [.insert([spec(history.count - 1, isArrival: true)], at: .end)], window: windowEdges, cause: .history)
    }
}
