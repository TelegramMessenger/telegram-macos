import Foundation
import InAppSettings
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientFolders {
    struct Tab: Equatable {
        let filter: ChatListFilter
        let unread: Int
        let isLoud: Bool
    }

    static let archive = "chatlist-archive:"

    private let top: Screen
    private let makeSidebar: () throws -> Screen
    private var side: Screen?
    var screen: Screen { side ?? top }
    var sidebar: Bool { side != nil }
    let open: (Int32) -> Void
    var changed: (() -> Void)?
    private(set) var tabs: [Tab] = []
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let disposable = MetaDisposable()
    private var selected: Int32 = 0
    private var isPremium = false

    init(_ app: ClientApp, client: ClientAccount, media: ClientMedia, open: @escaping (Int32) -> Void) throws {
        let account = client.account, engine = client.engine
        self.account = account
        self.engine = engine
        self.open = open
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        makeSidebar = { [unowned app, weak client] in
            let measure = ClientMeasure()
            let side = try app.screen("sidebar.folders", background: "card", backend: { [weak client] _ in client }, libraries: measure.install)
            measure.screen = side
            side.draw { [weak side] in media.custom($0, $1, $2, on: side) }
            side.emitted = { name, _ in name == "pane" }
            return side
        }
        var reorder: (Int, Int) -> Void = { _, _ in }
        let measure = ClientMeasure()
        top = try app.screen("chatlist.folders", background: "card", libraries: { libraries in
            measure.install(libraries)
            libraries.implementAction("folders.reorder") { arguments, _ in
                if arguments.count > 1, let from = arguments[0].asInt, let to = arguments[1].asInt { reorder(from, to) }
            }
        })
        measure.screen = top
        reorder = { [weak self] in self?.move($0, $1) }
        top.draw { [weak top] in media.custom($0, $1, $2, on: top) }
        top.emitted = { [weak self, weak client] name, arguments in
            guard ["openFolder", "showFolderMenu"].contains(name), let self, let index = arguments.first?.asInt, self.tabs.indices.contains(index) else { return false }
            let filter = self.tabs[index].filter
            if name == "openFolder" { open(filter.id) } else { client?.folders.menu(filter) }
            return true
        }
        let counted = engine.peers.updatedChatListFilters() |> mapToSignal { filters in chatListFilterBadgeCounts(engine: engine, filters: Self.listed(filters)) }
        let premium = account.postbox.peerView(id: account.peerId) |> map { (peerViewMainPeer($0) as? TelegramUser)?.flags.contains(.isPremium) == true } |> distinctUntilChanged
        client.folders.bar = self
        let position = chatListFolderSettings(account.postbox) |> map { $0.sidebar } |> distinctUntilChanged
        disposable.set((combineLatest(counted, premium, position) |> deliverOnMainQueue).start(next: { [weak self] counted, isPremium, onLeft in
            guard let self else { return }
            (tabs, self.isPremium) = (counted.1.map { Tab(filter: $0.0, unread: $0.1, isLoud: $0.2) }, isPremium)
            if onLeft && !tabs.isEmpty {
                if side == nil {
                    do { side = try makeSidebar() } catch { Log.warn("\(error)") }
                }
            } else {
                side = nil
            }
            self.present()
            self.changed?()
        }))
    }

    deinit { disposable.dispose() }

    static func listed(_ filters: [ChatListFilter]) -> [ChatListFilter] {
        guard filters.contains(where: { $0 != .allChats }) else { return [] }
        return filters.contains(.allChats) ? filters : [.allChats] + filters
    }

    static func moved(_ filters: [ChatListFilter], _ id: Int32, onto target: Int32) -> [ChatListFilter] {
        var filters = listed(filters)
        guard let from = filters.firstIndex(where: { $0.id == id }), let to = filters.firstIndex(where: { $0.id == target }) else { return filters }
        filters.insert(filters.remove(at: from), at: to)
        return filters
    }

    func select(_ id: Int32) {
        selected = id
        present()
    }

    func predicate(_ id: Int32) -> Signal<ChatListFilterPredicate?, NoError> {
        guard id != 0 else { return .single(nil) }
        let filter = engine.peers.updatedChatListFilters() |> map { $0.first { $0.id == id } } |> distinctUntilChanged
        return combineLatest(filter, communityFilterCategories(account: account)) |> map { chatListFilterPredicate(for: $0, communityCategories: $1) }
    }

    func entry(_ id: Int32) -> (filter: ChatListFilter, selected: Bool)? {
        tabs.first { $0.filter.id == id }.map { ($0.filter, id == selected) }
    }

    func move(_ from: Int, _ to: Int) {
        guard from != to, tabs.indices.contains(from), tabs.indices.contains(to) else { return }
        if !isPremium && tabs.first?.filter == .allChats && (from == 0 || to == 0) { return }
        let id = tabs[from].filter.id, target = tabs[to].filter.id
        let _ = engine.peers.updateChatListFiltersInteractively { Self.moved($0, id, onto: target) }.start()
    }

    private func present() {
        let rows = Value.list(tabs.map(record))
        if let side {
            side.send("update", [["rows": rows, "selectedId": .string(String(selected)), "premium": .bool(isPremium),
                                  "scale": .double(side.scale), "editIcon": "icon.folderEdit", "edge": false]])
        } else {
            top.send("folders", [rows, .bool(isPremium), true, .null])
        }
    }

    private func record(_ tab: Tab) -> Value {
        var title = labels.text("ChatList.Filter.AllChats"), marks: Value = [], animates = false
        var shared = false, plain = false
        if case let .filter(_, named, _, data) = tab.filter {
            (title, animates) = (named.text, named.enableAnimations)
            marks = ClientFolderTitle.records(named.entities)
            shared = data.isShared
            plain = data.categories.isEmpty && !data.excludeRead && !data.excludeMuted && !data.excludeArchived
                && data.excludePeers.isEmpty && !data.includePeers.peers.isEmpty
        }
        if sidebar {
            let icon = FolderIcon(tab.filter).emoticon.iconName, tint = tab.filter.id == selected ? "accent" : "text"
            return ["id": .string(String(tab.filter.id)), "title": .string(title), "entities": marks, "animated": .bool(animates),
                    "icon": .string("theme:\(icon):\(tint)"), "iw": 32, "ih": 32,
                    "all": .bool(tab.filter == .allChats), "shared": .bool(shared), "plain": .bool(plain),
                    "unread": .int(tab.unread), "hasUnmutedUnread": .bool(tab.isLoud)]
        }
        return ["id": .string(String(tab.filter.id)), "title": .string(title), "entities": marks, "animatesEmoji": .bool(animates), "isAgents": false, "matchesSelection": .bool(tab.filter.id == selected),
                "unreadCount": .int(tab.unread), "hasUnmutedUnread": .bool(tab.isLoud)]
    }
}

extension ClientLabels {
    func archive(_ entry: ChatListGroupReferenceEntry) -> Value {
        let peers = entry.renderedPeers.compactMap { peer -> Value? in
            peer.peer.chatMainPeer.map { ["title": .string(person($0)), "unread": .bool(peer.isUnread)] }
        }
        return ["id": "archive", "kind": "archive", "height": 70, "date": .string(entry.message.map { brief($0.timestamp) } ?? ""), "ring": "", "animate": false,
                "text": [["text": .string(entry.message.map { preview($0).replacingOccurrences(of: "\n", with: " ") } ?? "")]],
                "peers": .list(peers.count > 1 ? peers : []), "unreadCount": .int(Int(entry.unreadState.count(countingCategory: .chats, mutedCategory: .all)))]
    }
}
