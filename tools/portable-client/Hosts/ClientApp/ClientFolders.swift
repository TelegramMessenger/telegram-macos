import Foundation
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

    let screen: Screen
    var changed: (() -> Void)?
    private(set) var tabs: [Tab] = []
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let disposable = MetaDisposable()
    private var selected: Int32 = 0
    private var isPremium = false

    init(_ app: ClientApp, account: Account, media: ClientMedia, open: @escaping (Int32) -> Void) throws {
        self.account = account
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        let engine = TelegramEngine(account: account)
        self.engine = engine
        var reorder: (Int, Int) -> Void = { _, _ in }
        let measure = ClientMeasure()
        screen = try app.screen("chatlist.folders", background: "card", libraries: { libraries in
            measure.install(libraries)
            libraries.implementAction("folders.reorder") { arguments, _ in
                if arguments.count > 1, let from = arguments[0].asInt, let to = arguments[1].asInt { reorder(from, to) }
            }
        })
        measure.screen = screen
        reorder = { [weak self] in self?.move($0, $1) }
        screen.draw { [weak screen] name, canvas, rect in
            let name = name.hasSuffix(":still") ? String(name.dropLast(6)) : name
            if let id = Int64(name) { media.custom(id, nil) }
            return media.draw(ClientMedia.emoji + name, canvas, rect, on: screen)
        }
        screen.emitted = { [weak self] name, arguments in
            guard name == "openFolder", let self, let index = arguments.first?.asInt, self.tabs.indices.contains(index) else { return false }
            open(self.tabs[index].filter.id)
            return true
        }
        let counted = engine.peers.updatedChatListFilters() |> mapToSignal { filters in chatListFilterBadgeCounts(engine: engine, filters: Self.listed(filters)) }
        let premium = account.postbox.peerView(id: account.peerId) |> map { (peerViewMainPeer($0) as? TelegramUser)?.flags.contains(.isPremium) == true } |> distinctUntilChanged
        disposable.set((combineLatest(counted, premium) |> deliverOnMainQueue).start(next: { [weak self] counted, isPremium in
            guard let self else { return }
            (tabs, self.isPremium) = (counted.1.map { Tab(filter: $0.0, unread: $0.1, isLoud: $0.2) }, isPremium)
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

    private func move(_ from: Int, _ to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to) else { return }
        let id = tabs[from].filter.id, target = tabs[to].filter.id
        let _ = engine.peers.updateChatListFiltersInteractively { Self.moved($0, id, onto: target) }.start()
    }

    private func present() { screen.send("folders", [.list(tabs.map(record)), .bool(isPremium), true, .null]) }

    private func record(_ tab: Tab) -> Value {
        var title = labels.text("ChatList.Filter.AllChats"), marks: [Value] = [], animates = false
        if case let .filter(_, named, _, _) = tab.filter {
            (title, animates) = (named.text, named.enableAnimations)
            marks = named.entities.compactMap { entity in
                guard case let .CustomEmoji(_, id) = entity.type else { return nil }
                return ["type": "customEmoji", "offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "fileId": .string(String(id))]
            }
        }
        return ["id": .string(String(tab.filter.id)), "title": .string(title), "entities": .list(marks), "animatesEmoji": .bool(animates), "isAgents": false, "matchesSelection": .bool(tab.filter.id == selected),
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
