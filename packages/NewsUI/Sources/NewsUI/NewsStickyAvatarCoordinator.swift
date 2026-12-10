import Cocoa
import LoomCore

final class NewsStickyAvatarCoordinator {
    struct Change {
        var rows: Bool
        var changedRowIds: Set<AnyHashable> = []
        var overlay: Bool

        var any: Bool { rows || overlay }
    }

    private unowned let rows: NewsFeedRows
    private var placement = NewsStickyAvatars.Placement<AnyHashable>()
    private var overlay: Value = .list([])
    private var publish: ((Value) -> Void)?
    private var builtPinned: [NewsStickyAvatars.Pinned<AnyHashable>] = []
    private var builtMorphing: [Bool] = []

    init(rows: NewsFeedRows) {
        self.rows = rows
    }

    func subscribe(update: @escaping (Value) -> Void) -> () -> Void {
        publish = update
        update(overlay)
        return { [weak self] in
            self?.publish = nil
        }
    }

    var overlayValue: Value {
        overlay
    }

    func reset(overlay restored: Value = .list([])) {
        placement = NewsStickyAvatars.Placement<AnyHashable>()
        builtPinned = []
        builtMorphing = []
        runCache = []
        cachedItems = []
        cachedHeights = []
        cachedRevision = nil
        cachedItemCount = 0
        placedRuns = 0 ..< 0
        overlay = restored
        publish?(restored)
    }

    func suspend() -> Set<AnyHashable> {
        let affected = Set(placement.rows.compactMap { $0.value == .own ? nil : $0.key })
        placement = NewsStickyAvatars.Placement<AnyHashable>()
        placedRuns = 0 ..< 0
        builtPinned = []
        builtMorphing = []
        rows.avatarPlan = [:]
        let empty = Value.list([])
        let overlayChanged = overlay != empty
        overlay = empty
        if overlayChanged {
            publish?(empty)
        }
        return affected
    }

    private struct Run {
        let rows: [NewsStickyAvatars.Row<AnyHashable>]
        let posts: [NewsPostRowItem]

        var top: CGFloat { rows[0].top }
        var bottom: CGFloat { rows[rows.count - 1].bottom }
    }

    private var runCache: [Run] = []
    private var cachedItems: [ObjectIdentifier] = []
    private var cachedHeights: [CGFloat] = []
    private var cachedRevision: Int?
    private var cachedItemCount = 0
    private var placedRuns: Range<Int> = 0 ..< 0

    func update(items: [NewsRow], revision: Int? = nil, itemById: ((AnyHashable) -> NewsRow?)? = nil, viewportTop: CGFloat, viewportInset: CGFloat, viewportHeight: CGFloat, rebuildsOverlay: Bool = false) -> Change {
        let visibleHeight = max(0, viewportHeight - viewportInset)
        let rebuilt = refreshRuns(items, revision: revision)
        let window = runRange(from: viewportTop - max(viewportHeight, 1), to: viewportTop + max(viewportHeight, 1) * 2)
        var changedIds = Set<AnyHashable>()
        var pinned: [NewsStickyAvatars.Pinned<AnyHashable>] = []
        if rebuilt {
            var next: [AnyHashable: NewsStickyAvatars.RowAvatar] = [:]
            for index in runCache.indices {
                let placed = place(index, viewportTop: viewportTop, viewportInset: viewportInset, visibleHeight: visibleHeight)
                next.merge(placed.rows) { $1 }
                pinned.append(contentsOf: placed.pinned)
            }
            for (id, avatar) in next where (placement.rows[id] ?? .own) != avatar {
                changedIds.insert(id)
            }
            for (id, avatar) in placement.rows where (next[id] ?? .own) != avatar {
                changedIds.insert(id)
            }
            placement.rows = next
        } else {
            let lower = min(window.lowerBound, placedRuns.isEmpty ? window.lowerBound : placedRuns.lowerBound)
            let upper = max(window.upperBound, placedRuns.isEmpty ? window.upperBound : placedRuns.upperBound)
            for index in lower ..< min(upper, runCache.count) {
                let placed = place(index, viewportTop: viewportTop, viewportInset: viewportInset, visibleHeight: visibleHeight)
                for (id, avatar) in placed.rows {
                    if (placement.rows[id] ?? .own) != avatar {
                        changedIds.insert(id)
                    }
                    placement.rows[id] = avatar
                }
                pinned.append(contentsOf: placed.pinned)
            }
        }
        let changed = !changedIds.isEmpty
        placement.pinned = pinned
        placedRuns = window
        if changed || rebuilt {
            rows.avatarPlan = placement.rows
        }
        return Change(rows: changed, changedRowIds: changedIds, overlay: publishOverlay(items, itemById: itemById, force: rebuildsOverlay))
    }

    private func refreshRuns(_ items: [NewsRow], revision: Int?) -> Bool {
        if let revision, cachedRevision == revision, cachedItemCount == items.count {
            return false
        }
        if revision == nil {
            var same = items.count == cachedItems.count
            if same {
                for (index, item) in items.enumerated() where cachedItems[index] != ObjectIdentifier(item) || cachedHeights[index] != item.height {
                    same = false
                    break
                }
            }
            guard !same else { return false }
            cachedItems = items.map { ObjectIdentifier($0) }
            cachedHeights = items.map { $0.height }
        } else {
            cachedItems.removeAll(keepingCapacity: false)
            cachedHeights.removeAll(keepingCapacity: false)
        }
        cachedRevision = revision
        cachedItemCount = items.count
        var runs: [Run] = []
        var rowsInRun: [NewsStickyAvatars.Row<AnyHashable>] = []
        var postsInRun: [NewsPostRowItem] = []
        var peerId: AnyHashable?
        var top: CGFloat = 0
        func close() {
            if !rowsInRun.isEmpty {
                runs.append(Run(rows: rowsInRun, posts: postsInRun))
            }
            rowsInRun = []
            postsInRun = []
        }
        for item in items {
            defer { top += item.height }
            guard let post = item as? NewsPostRowItem, post.isExpanded else {
                close()
                peerId = nil
                continue
            }
            let peer = AnyHashable(post.post.peer.id)
            if peerId != peer {
                close()
            }
            let gallery = post.galleryBand
            rowsInRun.append(NewsStickyAvatars.Row<AnyHashable>(id: item.stableId, top: top, height: item.height, galleryTop: top + gallery.top, galleryHeight: gallery.height, galleryOffset: 0))
            postsInRun.append(post)
            peerId = peer
        }
        close()
        runCache = runs
        placedRuns = 0 ..< 0
        return true
    }

    private func runRange(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        var low = 0
        var high = runCache.count
        while low < high {
            let middle = (low + high) / 2
            if runCache[middle].bottom <= top {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var end = low
        while end < runCache.count, runCache[end].top < bottom {
            end += 1
        }
        return low ..< end
    }

    private func place(_ index: Int, viewportTop: CGFloat, viewportInset: CGFloat, visibleHeight: CGFloat) -> NewsStickyAvatars.Placement<AnyHashable> {
        let run = runCache[index]
        var needsOffset = false
        for i in run.rows.indices {
            let row = run.rows[i]
            if row.galleryHeight > 0, run.posts[i].galleryOffset != 0, row.top < viewportTop + visibleHeight, row.bottom > viewportTop {
                needsOffset = true
                break
            }
        }
        let rows: [NewsStickyAvatars.Row<AnyHashable>]
        if needsOffset {
            rows = zip(run.rows, run.posts).map { row, post -> NewsStickyAvatars.Row<AnyHashable> in
                let visible = row.top < viewportTop + visibleHeight && row.bottom > viewportTop
                guard row.galleryHeight > 0, post.galleryOffset != 0, visible else { return row }
                return NewsStickyAvatars.Row<AnyHashable>(id: row.id, top: row.top, height: row.height, galleryTop: row.galleryTop, galleryHeight: row.galleryHeight, galleryOffset: post.galleryOffset)
            }
        } else {
            rows = run.rows
        }
        return NewsStickyAvatars.place(runs: [rows], viewportTop: viewportTop, viewportInset: viewportInset)
    }

    private func publishOverlay(_ items: [NewsRow], itemById: ((AnyHashable) -> NewsRow?)?, force: Bool) -> Bool {
        let morphing = placement.pinned.map { rows.isMorphing($0.owner) }
        guard force || placement.pinned != builtPinned || morphing != builtMorphing else { return false }
        builtPinned = placement.pinned
        builtMorphing = morphing
        let lookup: (AnyHashable) -> NewsPostRowItem? = { id in
            if let itemById {
                return itemById(id) as? NewsPostRowItem
            }
            return items.first(where: { $0.stableId == id }) as? NewsPostRowItem
        }
        let value = Value.list(placement.pinned.compactMap { pinned in
            guard let first = lookup(pinned.id), let owner = lookup(pinned.owner) else { return nil }
            return rows.stickyAvatarRecord(for: first, owner: owner, x: pinned.x, y: pinned.y)
        })
        guard value != overlay else { return false }
        overlay = value
        publish?(value)
        return true
    }
}
