import InputDataUI
import LoomApp
import Foundation
import LoomUI
import TelegramCore
import TelegramContext
import TelegramTheme
import FoundationUtils

public enum ChatListPluginHooks {
    public static var menu: ((any AccountContextProtocol, EnginePeer.Id) -> [ChatListPluginMenuGroup])?
    public static var headerMenu: ((any AccountContextProtocol) -> [ChatListPluginMenuGroup])?
    public static var hasBadges: ((any AccountContextProtocol) -> Bool)?
    public static var badge: ((any AccountContextProtocol, EnginePeer.Id) -> (any LoomPageView)?)?
}

struct ChatListRowMenuPlugins {
    private var actions: [() -> Void] = []
    private(set) var records: Value = .list([])

    init(_ groups: [ChatListPluginMenuGroup] = [], handler: String = "menu") {
        guard !groups.isEmpty else { return }
        func entry(_ item: ChatListPluginMenuEntry) -> Value {
            actions.append(item.open)
            return .record(["title": .string(item.title), "index": .int(actions.count - 1)])
        }
        let data = groups.map { group -> Value in
            .record(["visible": .list(group.items.map(entry)), "more": .list(group.more.map(entry)), "title": .string(group.moreTitle)])
        }
        records = LoomMenuHost.rows("chatlist.plugins.menu", bundle: .module, data: .list(data), handler: handler)
    }

    func pick(_ id: Value) {
        guard let index = ChatListRowMenu.argument(id)?.asInt, actions.indices.contains(index) else { return }
        actions[index]()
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
    private var badges: [String: any LoomPageView] = [:]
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
        guard let view = body.screen.platformView else { return }
        update(in: view) { key in
            guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _)? = body.entries[key]?.entry else { return nil }
            return ChatListPluginHooks.badge?(context, item.renderedPeer.peerId)
        }
    }

    func update(in view: any LoomPageView, badge: (String) -> (any LoomPageView)?) {
        var visible = Set<String>()
        for row in view.renderedRows(presentation: true) {
            if visible.count == 22 { break }
            guard let key = row.key.asString else { continue }
            let rect = row.rect
            guard rect.height > 32, rect.width > 185, rect.intersects(view.bounds) else { continue }
            visible.insert(key)
            let overlay: any LoomPageView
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
        for key in badges.keys where !visible.contains(key) { badges.removeValue(forKey: key)?.removeFromSuperview() }
    }
}
