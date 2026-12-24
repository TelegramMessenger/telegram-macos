import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChatSearch {
    static let field = "seek-field"
    private static let policy = "chat.header.search-policy"
    private static let ahead = 5
    private static let screen = "seek"

    private let app: ClientApp
    private let menus: ClientMenus
    private let feed: ClientSearchFeed
    private let row: Screen
    private let input: Screen
    private let reveal: (MessageId) -> Void
    private let place: PeerAndThreadId
    private let jumping = MetaDisposable()
    private var query = ClientSearchQuery()
    private var found: [MessageId] = []
    private var index = -1
    private var isAsked = false

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, menus: ClientMenus, pages: ClientPages, place: PeerAndThreadId, reveal: @escaping (MessageId) -> Void) throws {
        (self.app, self.menus, self.reveal, self.place) = (app, menus, reveal, place)
        feed = ClientSearchFeed(account, engine: engine, sample: app.sample)
        row = try app.screen("client.seek", state: ["scale": .double(Screen.scale)]) { _ in }
        input = try app.screen("client.seek.field") { _ in }
        query.limit(to: place.peerId, thread: place.threadId)
        feed.changed = { [weak self] in self?.receive() }
        row.embedded = { [weak input] in $0 == "search:field" ? input : nil }
        row.resized = { [weak row] in row?.show(["width": .double(Double($0.width))]) }
        for screen in [row, input] {
            screen.emitted = { [weak self, weak pages] name, arguments in
                if name == "searchCalendar", let self, let pages { self.pickDay(pages, account, engine) }
                return self?.handle(name, arguments.first?.asString ?? "") ?? false
            }
        }
        app.place(row, Self.screen)
        app.place(input, Self.field)
        app.show(["seek": true])
        app.focus(Self.field)
        present()
    }

    deinit {
        feed.stop()
        jumping.dispose()
        app.place(nil, Self.screen)
        app.place(nil, Self.field)
        app.show(["seek": false])
    }

    func enter(older: Bool) -> Bool {
        guard input.editing else { return false }
        step(older: older)
        return true
    }

    private func handle(_ name: String, _ text: String) -> Bool {
        switch name {
        case "seek": find(text)
        case "previousSearchResult": step(older: true)
        case "nextSearchResult": step(older: false)
        case "cancelSearch": _ = app.window?.emitted?("seekClosed", [])
        case "searchCalendar": break
        default: return false
        }
        return true
    }

    private func pickDay(_ pages: ClientPages, _ account: Account, _ engine: TelegramEngine) {
        let now = Value.int(Int(Date().timeIntervalSince1970)), place = place, sample = app.sample
        do {
            let made = try app.screen("calendar.modal", state: ["initialDate": now, "now": now, "backingScale": .double(Screen.scale)]) { [weak self, weak pages] libraries in
                libraries.implementAction("ui.done") { arguments, _ in
                    pages?.closeModal()
                    guard let self, let day = arguments.first?.asInt.map(Int32.init) else { return }
                    let found = sample ? account.postbox.transaction { $0.findClosestMessageIdByTimestamp(peerId: place.peerId, timestamp: day) } : engine.messages.searchMessageIdByTimestamp(peerId: place.peerId, threadId: place.threadId, timestamp: day)
                    self.jumping.set((found |> deliverOnMainQueue).start(next: { [weak self] in if let id = $0 { self?.reveal(id) } }))
                }
            }
            pages.show(made, size: CGSize(width: 380, height: 394))
        } catch {
            Log.warn("\(error)")
        }
    }

    private func find(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query.text else { return }
        query.text = text
        (index, isAsked) = (-1, true)
        if text.isEmpty {
            (found, isAsked) = ([], false)
            feed.stop()
        } else {
            feed.search(query, typed: true)
        }
        present()
    }

    private func receive() {
        let ids = feed.messages.map(\.id), previous = isAsked ? [] : found
        let page = menus.ask(Self.policy, "page", [.int(previous.count), .int(ids.count), .bool(ids.starts(with: previous)), .int(index)]).fields ?? [:]
        (found, isAsked) = (ids, false)
        index = page["index"]?.asInt ?? -1
        if page["jump"]?.isTruthy == true { jump() }
        present()
    }

    private func step(older: Bool) {
        guard !found.isEmpty, !isAsked, let next = menus.ask(Self.policy, "step", [.bool(older), .int(index), .int(found.count)]).asInt else { return }
        index = next
        jump()
        present()
    }

    private func jump() {
        guard found.indices.contains(index) else { return }
        reveal(found[index])
        if index >= found.count - Self.ahead { feed.more() }
    }

    private func present() {
        let facts: Value = ["group": false, "supergroup": false, "loaded": .int(found.count), "index": .int(index), "total": .int(feed.total)]
        let controls = menus.ask(Self.policy, "controls", [facts]).fields ?? [:]
        input.show(["loading": .bool(isAsked)])
        _ = row.send("found", [[
            "current": controls["current"] ?? 0, "total": .int(found.isEmpty ? 0 : controls["total"]?.asInt ?? 0), "calendar": .bool(controls["calendar"]?.isTruthy == true),
            "older": .bool(!isAsked && controls["previous"]?.isTruthy == true), "newer": .bool(!isAsked && controls["next"]?.isTruthy == true),
        ]])
    }
}
