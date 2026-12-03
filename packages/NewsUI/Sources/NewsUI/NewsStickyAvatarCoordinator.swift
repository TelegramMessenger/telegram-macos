import Cocoa
import LoomCore

final class NewsStickyAvatarCoordinator {
    struct Change {
        var rows: Bool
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

    func update(items: [NewsRow], viewportTop: CGFloat, viewportInset: CGFloat, viewportHeight: CGFloat, rebuildsOverlay: Bool = false) -> Change {
        let previous = placement
        placement = NewsStickyAvatars.place(runs: runs(items, viewportTop: viewportTop, viewportHeight: max(0, viewportHeight - viewportInset)), viewportTop: viewportTop, viewportInset: viewportInset)
        rows.avatarPlan = placement.rows
        return Change(rows: placement.rows != previous.rows, overlay: publishOverlay(items, force: rebuildsOverlay))
    }

    private func runs(_ items: [NewsRow], viewportTop: CGFloat, viewportHeight: CGFloat) -> [[NewsStickyAvatars.Row<AnyHashable>]] {
        var runs: [[NewsStickyAvatars.Row<AnyHashable>]] = []
        var peerId: AnyHashable?
        var top: CGFloat = 0
        for item in items {
            defer { top += item.height }
            guard let post = item as? NewsPostRowItem, post.isExpanded else {
                peerId = nil
                continue
            }
            let layout = post.expandedLayout
            let galleryHeight = layout?.gallerySize.height ?? 0
            let visible = top < viewportTop + viewportHeight && top + item.height > viewportTop
            let row = NewsStickyAvatars.Row<AnyHashable>(id: item.stableId, top: top, height: item.height, galleryTop: top + (layout?.galleryFrame.minY ?? 0), galleryHeight: galleryHeight, galleryOffset: galleryHeight > 0 && visible ? post.galleryOffset : 0)
            if peerId == AnyHashable(post.post.peer.id), !runs.isEmpty {
                runs[runs.count - 1].append(row)
            } else {
                runs.append([row])
            }
            peerId = AnyHashable(post.post.peer.id)
        }
        return runs
    }

    private func publishOverlay(_ items: [NewsRow], force: Bool) -> Bool {
        let morphing = placement.pinned.map { rows.isMorphing($0.owner) }
        guard force || placement.pinned != builtPinned || morphing != builtMorphing else { return false }
        builtPinned = placement.pinned
        builtMorphing = morphing
        let value = Value.list(placement.pinned.compactMap { pinned in
            guard let first = items.first(where: { $0.stableId == pinned.id }) as? NewsPostRowItem,
                  let owner = items.first(where: { $0.stableId == pinned.owner }) as? NewsPostRowItem else { return nil }
            return rows.stickyAvatarRecord(for: first, owner: owner, x: pinned.x, y: pinned.y)
        })
        guard value != overlay else { return false }
        overlay = value
        publish?(value)
        return true
    }
}
