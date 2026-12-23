import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSearchFilters {
    typealias Change = ((inout ClientSearchQuery) -> Void) -> Void

    private struct Place {
        let title: String
        let isPerson: Bool
        let isGroup: Bool
        let isChannel: Bool
    }

    let screen: Screen
    private weak var app: ClientApp?
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let change: Change
    private let tabs: Screen
    private let listing = MetaDisposable()
    private var calendar: Screen?
    private var places: [PeerId: Place] = [:]
    private var query = ClientSearchQuery()

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, results: Screen, change: @escaping Change) throws {
        self.app = app
        self.account = account
        self.engine = engine
        self.labels = labels
        self.change = change
        tabs = try app.screen("chatlist.search-tabs", background: "card", libraries: { _ in })
        screen = try app.screen("client.search", background: "card", libraries: { _ in })
        screen.embedded = { [weak self, weak results] in ["screen:tabs": self?.tabs, "screen:results": results, "screen:calendar": self?.calendar][$0] ?? nil }
        screen.emitted = { [weak self] in self?.handle($0, $1) ?? false }
        tabs.emitted = { [weak self] name, arguments in
            guard name == "selectTab", let tab = arguments.first?.asString.flatMap(ClientSearchTab.init) else { return false }
            self?.change { $0.tab = tab }
            return true
        }
        show(query)
    }

    deinit { listing.dispose() }

    func show(_ query: ClientSearchQuery) {
        self.query = query
        listing.set(nil)
        let chat = query.chat.flatMap { places[$0] }
        tabs.send("configureTabs", [["selected": .string(query.tab.rawValue), "isCommunity": true, "hasPeerTag": .bool(chat != nil)]])
        screen.show(["picking": "", "filters": .list([
            chip("chat", labels.text("Chat.Accessory.Forward.From"), chat.map { labels.text("Search.Filter.From", $0.title) }),
            chat?.isGroup == true ? chip("sender", labels.text("Wallet.TransactionController.Sender"), query.sender.flatMap { places[$0]?.title }) : nil,
            chip("dates", labels.text("VoiceOver.Common.Date"), dates()),
        ].compactMap { $0 })])
    }

    func limit(to peer: Peer) {
        add(peer)
        let isPerson = places[peer.id]?.isPerson == true
        change {
            $0.text = ""
            $0.limit(to: peer.id, sender: isPerson ? peer.id : nil)
        }
    }

    private func add(_ peer: Peer) {
        let isGroup = labels.isGroup(peer)
        places[peer.id] = Place(title: title(peer), isPerson: peer is TelegramUser && peer.id != account.peerId, isGroup: isGroup, isChannel: peer is TelegramChannel)
    }

    private func title(_ peer: Peer) -> String { query.chat != nil && peer.id == account.peerId ? labels.text("ChatList.You") : labels.title(peer) }

    private func chip(_ id: String, _ name: String, _ value: String?) -> Value { ["id": .string(id), "title": .string(value ?? name), "active": .bool(value != nil)] }

    private func dates() -> String? {
        let from = query.dates.first.map(labels.heading), until = query.dates.last.map(labels.heading)
        if query.dates.isOneDay { return from }
        if let from, let until { return from + " – " + until }
        return from.map { labels.text("Search.Filter.From", $0) } ?? until.map { labels.text("ChatExport.Controller.RangeTo") + " " + $0 }
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        let id = arguments.first?.asString ?? ""
        switch (name, id) {
        case ("pick", "chat"):
            offer(account.viewTracker.tailChatListView(groupId: .root, count: 50) |> map { view, _ in
                view.entries.reversed().compactMap { if case let .MessageEntry(data) = $0 { return data.renderedPeer.peer } else { return nil } }
            }) { [weak self] in self?.limit(to: $0) }
        case ("pick", "sender"):
            guard let chat = query.chat else { return true }
            let members = places[chat]?.isChannel == true ? engine.peers.channelMembers(peerId: chat) |> map { ($0 ?? []).map { $0.peer._asPeer() } } : engine.peers.searchGroupMembers(peerId: chat, query: "") |> map { $0.map { $0._asPeer() } }
            offer(members) { [weak self] peer in
                self?.add(peer)
                self?.change { $0.limit(to: chat, sender: peer.id) }
            }
        case ("pick", "dates"): offerDates()
        case ("clear", "chat"): change { $0.limit(to: nil) }
        case ("clear", "sender"): change { $0.limit(to: $0.chat) }
        case ("clear", "dates"): change { $0.dates = ClientSearchDates() }
        case ("calendarClosed", _): show(query)
        default: return false
        }
        return true
    }

    private func offer(_ peers: Signal<[Peer], NoError>, _ done: @escaping (Peer) -> Void) {
        listing.set((peers |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            self.app?.choose(peers.map { ["id": .string(String($0.id.toInt64())), "title": .string(self.title($0))] }) { id in
                if let peer = peers.first(where: { String($0.id.toInt64()) == id.asString }) { done(peer) }
            }
        }))
    }

    private func offerDates() {
        func edge(_ id: String, _ title: String, _ open: String) -> Value {
            ["title": .string(labels.text(title)), "items": [["id": .string(id + "Open"), "title": .string(labels.text(open))], ["id": .string(id), "title": .string(labels.text("ChatExport.Controller.ChooseDate"))]]]
        }
        let days: [Value] = [["id": "today", "title": .string(labels.text("Date.Today"))], ["id": "yesterday", "title": .string(labels.text("News.Channels.Yesterday"))], ["separator": true]]
        app?.choose(days + [edge("first", "ChatExport.Controller.RangeFrom", "ChatExport.Controller.RangeOldest"), edge("last", "ChatExport.Controller.RangeTo", "ChatExport.Controller.RangePresent")]) { [weak self] in
            switch $0.asString {
            case "today": self?.change { $0.dates = ClientSearchDates(day: Date()) }
            case "yesterday": self?.change { $0.dates = ClientSearchDates(day: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()) }
            case "firstOpen": self?.change { $0.dates.start(nil) }
            case "lastOpen": self?.change { $0.dates.end(nil) }
            case "first": self?.pickDay("ChatExport.Controller.RangeFrom", self?.query.dates.first) { $0.dates.start($1) }
            case "last": self?.pickDay("ChatExport.Controller.RangeTo", self?.query.dates.last) { $0.dates.end($1) }
            default: break
            }
        }
    }

    private func pickDay(_ title: String, _ day: Int32?, _ apply: @escaping (inout ClientSearchQuery, Int32) -> Void) {
        let now = Int(Date().timeIntervalSince1970)
        do {
            let made = try app?.screen("calendar.picker", background: "card", state: ["initialDate": .int(day.map(Int.init) ?? now), "now": .int(now), "limitDate": .int(now)]) { [weak self] libraries in
                libraries.implementAction("ui.done") { arguments, _ in
                    guard let day = arguments.first?.asInt else { return }
                    self?.change { apply(&$0, Int32(day)) }
                }
            }
            _ = made?.send("appear")
            calendar = made
            screen.show(["picking": .string(labels.text(title))])
        } catch {
            Log.warn("\(error)")
        }
    }
}
