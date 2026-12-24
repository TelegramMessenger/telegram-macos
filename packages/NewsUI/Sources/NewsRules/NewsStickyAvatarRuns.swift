import Foundation

package struct NewsStickyAvatarRuns<ID: Hashable> {
    package struct Post {
        let id: ID
        let channel: AnyHashable
        let galleryTop: CGFloat
        let galleryHeight: CGFloat
        let galleryOffset: () -> CGFloat

        package init(id: ID, channel: AnyHashable, galleryTop: CGFloat, galleryHeight: CGFloat, galleryOffset: @escaping () -> CGFloat) {
            self.id = id
            self.channel = channel
            self.galleryTop = galleryTop
            self.galleryHeight = galleryHeight
            self.galleryOffset = galleryOffset
        }
    }

    package struct Feed {
        let count: Int
        let revision: Int?
        let row: (Int) -> ObjectIdentifier
        let height: (Int) -> CGFloat
        let post: (Int) -> Post?

        package init(count: Int, revision: Int?, row: @escaping (Int) -> ObjectIdentifier, height: @escaping (Int) -> CGFloat, post: @escaping (Int) -> Post?) {
            self.count = count
            self.revision = revision
            self.row = row
            self.height = height
            self.post = post
        }
    }

    private struct Run {
        let rows: [NewsStickyAvatars.Row<ID>]
        let posts: [Post]

        var top: CGFloat { rows[0].top }
        var bottom: CGFloat { rows[rows.count - 1].bottom }
    }

    package private(set) var placement = NewsStickyAvatars.Placement<ID>()
    private var runs: [Run] = []
    private var cachedRows: [ObjectIdentifier] = []
    private var cachedHeights: [CGFloat] = []
    private var cachedRevision: Int?
    private var cachedCount = 0
    private var placedRuns: Range<Int> = 0 ..< 0

    package init() {}

    @_specialize(exported: true, where ID == AnyHashable)
    package mutating func suspend() -> Set<ID> {
        let affected = Set(placement.rows.compactMap { $0.value == .own ? nil : $0.key })
        placement = NewsStickyAvatars.Placement<ID>()
        placedRuns = 0 ..< 0
        return affected
    }

    @_specialize(exported: true, where ID == AnyHashable)
    package mutating func update(_ feed: Feed, viewportTop: CGFloat, viewportInset: CGFloat, viewportHeight: CGFloat) -> (changed: Set<ID>, rebuilt: Bool) {
        let visibleHeight = max(0, viewportHeight - viewportInset)
        let rebuilt = refresh(feed)
        let window = runRange(from: viewportTop - max(viewportHeight, 1), to: viewportTop + max(viewportHeight, 1) * 2)
        var changed = Set<ID>()
        var pinned: [NewsStickyAvatars.Pinned<ID>] = []
        if rebuilt {
            var next: [ID: NewsStickyAvatars.RowAvatar] = [:]
            for index in runs.indices {
                let placed = place(index, viewportTop: viewportTop, viewportInset: viewportInset, visibleHeight: visibleHeight)
                next.merge(placed.rows) { $1 }
                pinned.append(contentsOf: placed.pinned)
            }
            for (id, avatar) in next where (placement.rows[id] ?? .own) != avatar {
                changed.insert(id)
            }
            for (id, avatar) in placement.rows where (next[id] ?? .own) != avatar {
                changed.insert(id)
            }
            placement.rows = next
        } else {
            let lower = min(window.lowerBound, placedRuns.isEmpty ? window.lowerBound : placedRuns.lowerBound)
            let upper = max(window.upperBound, placedRuns.isEmpty ? window.upperBound : placedRuns.upperBound)
            for index in lower ..< min(upper, runs.count) {
                let placed = place(index, viewportTop: viewportTop, viewportInset: viewportInset, visibleHeight: visibleHeight)
                for (id, avatar) in placed.rows {
                    if (placement.rows[id] ?? .own) != avatar {
                        changed.insert(id)
                    }
                    placement.rows[id] = avatar
                }
                pinned.append(contentsOf: placed.pinned)
            }
        }
        placement.pinned = pinned
        placedRuns = window
        return (changed, rebuilt)
    }

    private mutating func refresh(_ feed: Feed) -> Bool {
        if let revision = feed.revision, cachedRevision == revision, cachedCount == feed.count {
            return false
        }
        let indices = 0 ..< feed.count
        if feed.revision == nil {
            let same = feed.count == cachedRows.count
                && indices.allSatisfy { cachedRows[$0] == feed.row($0) && cachedHeights[$0] == feed.height($0) }
            guard !same else { return false }
            cachedRows = indices.map(feed.row)
            cachedHeights = indices.map(feed.height)
        } else {
            cachedRows.removeAll(keepingCapacity: false)
            cachedHeights.removeAll(keepingCapacity: false)
        }
        cachedRevision = feed.revision
        cachedCount = feed.count
        runs = Self.runs(in: feed)
        placedRuns = 0 ..< 0
        return true
    }

    private static func runs(in feed: Feed) -> [Run] {
        var runs: [Run] = []
        var rows: [NewsStickyAvatars.Row<ID>] = []
        var posts: [Post] = []
        var top: CGFloat = 0
        func close() {
            if !rows.isEmpty {
                runs.append(Run(rows: rows, posts: posts))
            }
            rows = []
            posts = []
        }
        for index in 0 ..< feed.count {
            let height = feed.height(index)
            defer { top += height }
            guard let post = feed.post(index) else {
                close()
                continue
            }
            if let last = posts.last, last.channel != post.channel {
                close()
            }
            rows.append(NewsStickyAvatars.Row(id: post.id, top: top, height: height, galleryTop: top + post.galleryTop, galleryHeight: post.galleryHeight, galleryOffset: 0))
            posts.append(post)
        }
        close()
        return runs
    }

    private func runRange(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        let low = newsPartitionIndex(count: runs.count) { runs[$0].bottom <= top }
        var end = low
        while end < runs.count, runs[end].top < bottom {
            end += 1
        }
        return low ..< end
    }

    private func place(_ index: Int, viewportTop: CGFloat, viewportInset: CGFloat, visibleHeight: CGFloat) -> NewsStickyAvatars.Placement<ID> {
        let run = runs[index]
        var rows = run.rows
        for (index, row) in run.rows.enumerated() {
            guard row.galleryHeight > 0, row.top < viewportTop + visibleHeight, row.bottom > viewportTop else { continue }
            let offset = run.posts[index].galleryOffset()
            guard offset != 0 else { continue }
            rows[index] = NewsStickyAvatars.Row(id: row.id, top: row.top, height: row.height, galleryTop: row.galleryTop, galleryHeight: row.galleryHeight, galleryOffset: offset)
        }
        return NewsStickyAvatars.place(runs: [rows], viewportTop: viewportTop, viewportInset: viewportInset)
    }
}
