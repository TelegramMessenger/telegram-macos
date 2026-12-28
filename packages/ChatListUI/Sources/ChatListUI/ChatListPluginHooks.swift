import InputDataUI
import LoomCore
import Foundation
import LoomUI
import Postbox
import TelegramContext
import TelegramTheme
import FoundationUtils

public enum ChatListPluginHooks {
    public static var menu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])?
    public static var headerMenu: ((any AccountContextProtocol) -> [ContextMenuItem])?
    public static var hasBadges: ((any AccountContextProtocol) -> Bool)?
    public static var badge: ((any AccountContextProtocol, PeerId) -> LoomView?)?

    public static func headerMenuItems(_ groups: [ChatListPluginMenuGroup]) -> [ContextMenuItem] {
        var actions: [() -> Void] = []
        func entry(_ item: ChatListPluginMenuEntry) -> Value {
            let index = actions.count
            actions.append(item.open)
            return .record(["title": .string(item.title), "index": .int(index)])
        }
        let data = groups.map { group -> Value in
            .record(["visible": .list(group.items.map(entry)), "more": .list(group.more.map(entry)), "title": .string(group.moreTitle)])
        }
        return LoomMenuHost.items("chatlist.plugins.menu", bundle: .module, data: .list(data)) { [actions] id in
            guard let index = id.asInt, actions.indices.contains(index) else { return }
            actions[index]()
        }
    }
}

public struct ChatListPluginMenuEntry {
    public let title: String
    public let open: () -> Void

    public init(title: String, open: @escaping () -> Void) {
        self.title = title
        self.open = open
    }
}

public struct ChatListPluginMenuGroup {
    public let items: [ChatListPluginMenuEntry]
    public let more: [ChatListPluginMenuEntry]
    public let moreTitle: String

    public init(items: [ChatListPluginMenuEntry], more: [ChatListPluginMenuEntry], moreTitle: String) {
        self.items = items
        self.more = more
        self.moreTitle = moreTitle
    }
}

extension ChatListSession {
    public func refreshPluginBadges() {
        loomRows?.refreshPluginBadges()
    }
}

final class ChatListPluginBadges {
    private var badges: [String: LoomView] = [:]
    private var updateScheduled = false

    deinit {
        for badge in badges.values { badge.removeFromSuperview() }
    }

    func scheduleUpdate(in body: ChatListLoomBody, context: any AccountContextProtocol) {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self, weak body] in
            guard let self, let body else { return }
            self.updateScheduled = false
            self.update(in: body, context: context)
        }
    }

    func update(in body: ChatListLoomBody, context: any AccountContextProtocol) {
        guard let view = body.screen.loomView else { return }
        update(in: view) { key in
            guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _)? = body.entries[key]?.entry else { return nil }
            return ChatListPluginHooks.badge?(context, item.renderedPeer.peerId)
        }
    }

    func update(in view: LoomView, badge: (String) -> LoomView?) {
        var visible = Set<String>()
        lists: for list in view.runtime.lazyForEaches {
            guard let rows = list.lazyRows else { continue }
            for index in list.renderedRange where rows.indices.contains(index) {
                if visible.count == 22 { break lists }
                guard let row = rows[index], let key = row.key.asString,
                      let drawn = row.kind.isTransparent ? row.layoutChildren.first : row else { continue }
                let rect = view.renderedFrame(drawn)
                guard rect.height > 32, rect.width > 185, rect.intersects(view.bounds) else { continue }
                visible.insert(key)
                let overlay: LoomView
                if let current = badges[key] {
                    overlay = current
                } else {
                    guard let created = badge(key) else { continue }
                    created.allowsHitTest = { _ in false }
                    overlay = created
                    view.addSubview(overlay, positioned: .above, relativeTo: nil)
                    badges[key] = overlay
                }
                overlay.frame.origin = NSPoint(x: rect.maxX - overlay.frame.width - 12, y: rect.minY + 5)
            }
        }
        for key in badges.keys where !visible.contains(key) { badges.removeValue(forKey: key)?.removeFromSuperview() }
    }
}
