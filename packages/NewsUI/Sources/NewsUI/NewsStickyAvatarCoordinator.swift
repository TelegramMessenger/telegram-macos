import Foundation
import LoomCore
import NewsRules

final class NewsStickyAvatarCoordinator {
    struct Change {
        var rows: Bool
        var changedRowIds: Set<AnyHashable> = []
        var overlay: Bool

        var any: Bool { rows || overlay }
    }

    private unowned let rows: NewsFeedRows
    private var runs = NewsStickyAvatarRuns<AnyHashable>()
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
        runs = NewsStickyAvatarRuns<AnyHashable>()
        builtPinned = []
        builtMorphing = []
        overlay = restored
        publish?(restored)
    }

    func suspend() -> Set<AnyHashable> {
        let affected = runs.suspend()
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

    func update(items: [NewsRow], revision: Int? = nil, itemById: ((AnyHashable) -> NewsRow?)? = nil, viewportTop: CGFloat, viewportInset: CGFloat, viewportHeight: CGFloat, rebuildsOverlay: Bool = false) -> Change {
        let feed = NewsStickyAvatarRuns<AnyHashable>.Feed(
            count: items.count,
            revision: revision,
            row: { ObjectIdentifier(items[$0]) },
            height: { items[$0].height },
            post: { index in
                guard let post = items[index] as? NewsPostRowItem, post.isExpanded else { return nil }
                let gallery = post.galleryBand
                return .init(id: post.stableId, channel: AnyHashable(post.post.peer.id), galleryTop: gallery.top, galleryHeight: gallery.height) { post.galleryOffset }
            })
        let (changed, rebuilt) = runs.update(feed, viewportTop: viewportTop, viewportInset: viewportInset, viewportHeight: viewportHeight)
        if !changed.isEmpty || rebuilt {
            rows.avatarPlan = runs.placement.rows
        }
        return Change(rows: !changed.isEmpty, changedRowIds: changed, overlay: publishOverlay(items, itemById: itemById, force: rebuildsOverlay))
    }

    private func publishOverlay(_ items: [NewsRow], itemById: ((AnyHashable) -> NewsRow?)?, force: Bool) -> Bool {
        let pinned = runs.placement.pinned
        let morphing = pinned.map { rows.isMorphing($0.owner) }
        guard force || pinned != builtPinned || morphing != builtMorphing else { return false }
        builtPinned = pinned
        builtMorphing = morphing
        let lookup: (AnyHashable) -> NewsPostRowItem? = { id in
            if let itemById {
                return itemById(id) as? NewsPostRowItem
            }
            return items.first(where: { $0.stableId == id }) as? NewsPostRowItem
        }
        let value = Value.list(pinned.compactMap { avatar in
            guard let first = lookup(avatar.id), let owner = lookup(avatar.owner) else { return nil }
            return rows.stickyAvatarRecord(for: first, owner: owner, x: avatar.x, y: avatar.y)
        })
        guard value != overlay else { return false }
        overlay = value
        publish?(value)
        return true
    }
}
