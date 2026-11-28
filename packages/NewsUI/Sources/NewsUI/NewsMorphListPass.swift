import Cocoa
import TGUIKit
import AvatarUI
import ObjectiveC

final class NewsMorphListPass {
    private struct Row {
        let top: CGFloat
        let height: CGFloat
    }

    static func merge(table: TableView, transition: TableUpdateTransition) {
        let coordinator = coordinator(table: table)
        coordinator.isApplyingList = true
        defer { coordinator.isApplyingList = false }
        let changed = transition.updated.compactMap { $0.1 as? NewsPostRowItem }.filter { item in
            guard let previous = table.item(stableId: item.stableId) as? NewsPostRowItem else { return false }
            return previous.post.displayMode != item.post.displayMode || previous.post.isTextExpanded != item.post.isTextExpanded
        }
        guard !changed.isEmpty else {
            table.merge(with: transition)
            updateAvatars(table: table, animated: false)
            return
        }
        let animated = changed.contains(where: { $0.post.animatesPresentation }) && !NewsMorphMotion.reducesMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let offset = table.liveDocumentOffset.y
        let settledOffset = table.documentOffset.y
        var rows: [AnyHashable: Row] = [:]
        var anchor: (AnyHashable, CGFloat, CGFloat, Bool)?
        let atTop = settledOffset <= -table.contentInsets.top + 0.5
        let centre = (table.contentInsets.top + table.frame.height - table.contentInsets.bottom) / 2
        table.enumerateItems { item in
            let rect = table.rectOf(item: item)
            let view = item.view
            view?.layoutSubtreeIfNeeded()
            let delta = view.map { ($0.layer?.presentation()?.frame.minY ?? $0.frame.minY) - $0.frame.minY } ?? 0
            let height = (view as? NewsPostRowView)?.presentedRowHeight ?? view?.layer?.presentation()?.bounds.height ?? rect.height
            let top = rect.minY + delta - offset
            rows[item.stableId] = Row(top: top, height: height)
            let settledTop = rect.minY - settledOffset
            if changed.count == 1, changed[0].stableId == item.stableId { anchor = (item.stableId, settledTop, 0, false) }
            else if changed.count > 1, settledTop <= centre, settledTop + rect.height > centre { anchor = (item.stableId, settledTop + rect.height / 2, 0.5, true) }
            return true
        }
        var targetItems = table.allItems
        for index in transition.deleted.reversed() where index < targetItems.count { targetItems.remove(at: index) }
        for (index, item) in transition.inserted { targetItems.insert(item, at: min(index, targetItems.count)) }
        for (index, item) in transition.updated where index < targetItems.count { targetItems[index] = item }
        var targetRects: [AnyHashable: CGRect] = [:]
        var targetY: CGFloat = 0
        for item in targetItems {
            let rect = CGRect(x: 0, y: targetY, width: table.frame.width, height: max(1, ceil(item.height)))
            targetRects[item.stableId] = rect
            targetY = rect.maxY
        }
        let predictedOffset = targetOffset(atTop: atTop && changed.count > 1, anchor: anchor, rects: targetRects, height: targetY, offset: offset, table: table)
        let landing = CGRect(x: 0, y: predictedOffset, width: table.frame.width, height: table.frame.height)
        var retained = Set<AnyHashable>()
        table.enumerateViews { view in
            if let id = view.item?.stableId { retained.insert(id) }
            return true
        }
        for (id, rect) in targetRects where rect.intersects(landing) { retained.insert(id) }
        if animated { retain(table: table, ids: retained) }
        table.merge(with: TableUpdateTransition(deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated, animated: false, state: .none(nil), grouping: true))
        table.documentView?.layoutSubtreeIfNeeded()
        let desired = max(-table.contentInsets.top, min(max(-table.contentInsets.top, table.documentSize.height - table.frame.height), predictedOffset))
        table.clipView.updateBounds(to: CGPoint(x: 0, y: desired), cancel: true)
        table.reflectScrolledClipView(table.clipView)
        if animated { retain(table: table, ids: retained) }
        table.enumerateItems { item in
            guard animated, let previous = rows[item.stableId], let view = item.view else { return true }
            let rect = table.rectOf(item: item)
            if let view = view as? NewsPostRowView { view.morphHeight(from: previous.height, to: rect.height) }
            view.layoutSubtreeIfNeeded()
            let delta = previous.top - (rect.minY - desired)
            view.layer?.add(NewsMorphMotion.spring("position", from: NSValue(point: CGPoint(x: 0, y: delta)), to: NSValue(point: .zero), additive: true), forKey: "newsListMorphPosition")
            if !(view is NewsPostRowView) {
                view.layer?.add(NewsMorphMotion.spring("bounds.size.height", from: previous.height, to: rect.height), forKey: "newsListMorphHeight")
            }
            return true
        }
        updateAvatars(table: table, animated: animated)
        CATransaction.commit()
    }

    private static func targetOffset(atTop: Bool, anchor: (AnyHashable, CGFloat, CGFloat, Bool)?, rects: [AnyHashable: CGRect], height: CGFloat, offset: CGFloat, table: TableView) -> CGFloat {
        let minimum = -table.contentInsets.top
        let maximum = max(minimum, height - table.frame.height)
        if atTop { return minimum }
        if let (id, screen, fraction, crosses) = anchor, let rect = rects[id] {
            let top: CGFloat
            if fraction == 0 {
                top = max(table.contentInsets.top, screen)
            } else {
                let centre = (table.contentInsets.top + table.frame.height - table.contentInsets.bottom) / 2
                top = NewsCentreAnchor.top(midpoint: screen, height: rect.height, centre: centre, crosses: crosses, scale: table.backingScaleFactor)
            }
            return max(minimum, min(maximum, rect.minY - top))
        }
        return max(minimum, min(maximum, offset))
    }

    private static func retain(table: TableView, ids: Set<AnyHashable>) {
        let indices = ids.compactMap { table.item(stableId: $0)?.index }
        if let first = indices.min(), let last = indices.max() {
            table.preserveRowsDuringPresentationTransition(rows: NSRange(location: first, length: last - first + 1), duration: NewsMorphMotion.duration)
        }
    }

    private static var association: UInt8 = 0
    static func updateAvatars(table: TableView, animated: Bool) {
        coordinator(table: table).update(table: table, animated: animated)
    }

    private static func coordinator(table: TableView) -> NewsFloatingAvatars {
        let coordinator: NewsFloatingAvatars
        if let value = objc_getAssociatedObject(table, &association) as? NewsFloatingAvatars { coordinator = value }
        else {
            coordinator = NewsFloatingAvatars(table: table)
            objc_setAssociatedObject(table, &association, coordinator, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        return coordinator
    }
}

final class NewsFloatingAvatarControl: AvatarControl {
    weak var landingRow: NewsPostRowView?

    func takeOver(from frame: CGRect) {
        guard !NewsMorphMotion.reducesMotion else { return }
        let offset = CGPoint(x: frame.midX - self.frame.midX, y: frame.midY - self.frame.midY)
        guard abs(offset.x) > 0.5 || abs(offset.y) > 0.5 else { return }
        let animation = NewsMorphMotion.spring("position", from: NSValue(point: offset), to: NSValue(point: .zero), additive: true)
        animation.duration = 0.3
        layer?.add(animation, forKey: "newsAvatarHandOff")
    }
}

private final class NewsFloatingAvatars {
    private var avatars: [String: NewsFloatingAvatarControl] = [:]
    private var boundsObserver: NSObjectProtocol?
    var isApplyingList = false

    init(table: TableView) {
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: table.clipView, queue: nil) { [weak self, weak table] _ in
            guard let self, let table, !self.isApplyingList else { return }
            self.update(table: table, animated: false)
        }
    }

    deinit {
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
    }
    func update(table: TableView, animated: Bool) {
        var runs: [(String, [NewsPostRowItem])] = []
        var peer: AnyHashable?
        table.enumerateItems { value in
            guard let item = value as? NewsPostRowItem, item.isExpanded else { peer = nil; return true }
            if peer == AnyHashable(item.post.peer.id), !runs.isEmpty { runs[runs.count - 1].1.append(item) }
            else { runs.append((item.post.identity, [item])) }
            peer = AnyHashable(item.post.peer.id)
            return true
        }
        var valid = Set<String>()
        let offset = table.liveDocumentOffset.y
        let topInset = offset + table.contentInsets.top + 12
        for (key, items) in runs {
            guard let first = items.first, let last = items.last else { continue }
            let y = min(max(table.rectOf(item: first).minY + 12, topInset), table.rectOf(item: last).maxY - 48)
            guard y + 36 > offset, y < offset + table.frame.height else { continue }
            valid.insert(key)
            let avatar: NewsFloatingAvatarControl
            if let value = avatars[key] { avatar = value }
            else {
                avatar = NewsFloatingAvatarControl(font: .avatar(16))
                avatar.frame = CGRect(x: 14, y: y, width: 36, height: 36)
                avatars[key] = avatar
                table.documentView?.addSubview(avatar)
            }
            avatar.setPeer(account: first.context.account, peer: first.post.peer)
            avatar.removeAllHandlers()
            let action = first.arguments.openPeer
            let post = first.post
            avatar.set(handler: { _ in action(post) }, for: .Click)
            let owner = items.first(where: { table.rectOf(item: $0).minY <= y && table.rectOf(item: $0).maxY > y }) ?? first
            var x: CGFloat = 14
            if let view = owner.view as? NewsPostRowView, let gallery = view.expandedGallery {
                let rect = table.rectOf(item: owner)
                let galleryY = rect.minY + gallery.frame.minY
                if galleryY < y + 36, galleryY + gallery.frame.height > y { x -= min(gallery.offset, 60) }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            avatar.frame = CGRect(x: x, y: y, width: 36, height: 36)
            CATransaction.commit()
            for item in items { (item.view as? NewsPostRowView)?.receiveFloatingAvatar(avatar, owner: item.stableId == owner.stableId, animated: animated) }
        }
        for (key, avatar) in avatars where !valid.contains(key) { avatar.removeFromSuperview(); avatars.removeValue(forKey: key) }
    }
}
