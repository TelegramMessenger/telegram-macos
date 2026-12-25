package struct GalleryHistory<Entry, Index: Comparable> {
    package typealias Edges = (earlier: Index?, later: Index?)
    package typealias Window = (lower: Index, upper: Index)

    package private(set) var entries: [Entry] = []
    private var edges: Edges = (nil, nil)
    private var loaded: Window?
    private let index: (Entry) -> Index
    private let isContinuation: (Entry) -> Bool

    package init(index: @escaping (Entry) -> Index, isContinuation: @escaping (Entry) -> Bool) { (self.index, self.isContinuation) = (index, isContinuation) }

    package mutating func replace(with update: [Entry]) { entries = update }

    package mutating func merge(_ update: [Entry], edges new: Edges, window: Window?) {
        guard let known = loaded else {
            (entries, edges, loaded) = (update, new, window)
            return
        }
        guard let window else {
            entries = update
            return
        }
        let kept = placed(entries).filter { $0.index < window.lower || $0.index > window.upper }
        entries = (kept + placed(update)).sorted { $0.index < $1.index }.map(\.entry)
        if window.lower < known.lower { edges.earlier = new.earlier }
        if window.upper > known.upper { edges.later = new.later }
        loaded = (min(known.lower, window.lower), max(known.upper, window.upper))
    }

    private func placed(_ entries: [Entry]) -> [(index: Index, entry: Entry)] {
        var message: Index?
        return entries.map { entry in
            let current = isContinuation(entry) ? message ?? index(entry) : index(entry)
            message = current
            return (current, entry)
        }
    }

    package func edge(atStart: Bool, reversed: Bool) -> Index? { atStart == reversed ? edges.later : edges.earlier }
}

package func galleryLoadsAtStart(from old: Int, to new: Int, count: Int) -> Bool? {
    if new < old, new < 10 { return true }
    return new > old && new >= count - 10 ? false : nil
}

package func gallerySelection<Entry, ID: Equatable, Index: Comparable>(
    in entries: [Entry], shown: (id: ID, index: Index), wasSelected: Bool, current: Int?, reversed: Bool,
    id: (Entry) -> ID?, index: (Entry) -> Index
) -> (index: Int?, isKept: Bool) {
    if let found = entries.firstIndex(where: { id($0) == shown.id }) { return (found, true) }
    guard !entries.isEmpty else { return (current, true) }
    let nearest = entries.firstIndex { reversed ? index($0) <= shown.index : index($0) >= shown.index }
    return (nearest ?? entries.count - 1, wasSelected)
}
