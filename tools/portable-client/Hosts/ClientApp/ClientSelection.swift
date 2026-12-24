import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSelection {
    enum Wish {
        case delete([MessageId])
        case forward([Message])
        case tell(String)
        case end
    }

    private struct Drag {
        let anchor: Int
        let takes: Bool
        var changed: Set<MessageId> = []
    }

    private static let height: CGFloat = 52

    let history: ClientHistory
    private(set) var ids: Set<MessageId> = []
    private(set) var messages: [Message] = []
    private unowned let app: ClientApp
    private let account: Account
    private let menus: ClientMenus
    private let bar: Screen
    private let wish: (Wish) -> Void
    private let watching = MetaDisposable()
    private let filling = MetaDisposable()
    private var peer: Peer?
    private var rights = (delete: false, forward: false)
    private var drag: Drag?
    private var last: MessageId?

    var isLoaded: Bool { ids == Set(messages.map(\.id)) }

    static func takes(_ message: Message) -> Bool {
        guard let media = message.media.first else { return true }
        if media is TelegramMediaAction { return ClientCallCard.handles(message) }
        if media is TelegramMediaExpiredContent { return false }
        if let story = media as? TelegramMediaStory { return !story.isMention }
        guard message.id.peerId.namespace != Namespaces.Peer.SecretChat, message.attributes.contains(where: { $0 is AutoclearTimeoutMessageAttribute }) else { return true }
        guard let file = media as? TelegramMediaFile else { return !(media is TelegramMediaImage) }
        return !file.isVideo || file.isInstantVideo
    }

    init(_ app: ClientApp, account: Account, menus: ClientMenus, history: ClientHistory, wish: @escaping (Wish) -> Void) throws {
        (self.app, self.account, self.menus, self.history, self.wish) = (app, account, menus, history, wish)
        bar = try app.screen("chat.input.selection", background: "#00000000", libraries: { _ in })
        bar.resized = { [weak self] in self?.lay($0) }
        bar.repainted = { [weak self] in self?.tint() }
        bar.emitted = { [weak self] name, arguments in
            guard name == "partTap", let part = arguments.last?.asString else { return false }
            self?.tap(part)
            return true
        }
        tint()
        app.place(bar, "selection")
        app.show(["selecting": true])
        change([])
    }

    deinit {
        watching.dispose()
        filling.dispose()
    }

    func close() {
        watching.dispose()
        filling.dispose()
        history.mark(nil, spacing: 0)
        app.place(nil, "selection")
        app.show(["selecting": false])
    }

    func handle(_ name: String, _ arguments: [Value]) -> Bool {
        func number(_ index: Int) -> Double { arguments.count > index ? arguments[index].asDouble ?? 0 : 0 }
        func flag(_ index: Int) -> Bool { arguments.count > index && arguments[index].isTruthy }
        switch name {
        case "selectionPressed": press(history.selectable(at: CGPoint(x: number(0), y: number(1))), withShift: flag(2))
        case "selectionDragged": drag(from: CGPoint(x: number(0), y: number(1)), to: CGPoint(x: number(2), y: number(3)), began: flag(4), ended: flag(5))
        case "selectionScrolled": history.screen.scroll(CGPoint(x: number(0), y: number(1)), dx: number(2), dy: number(3), precise: flag(4))
        case "selectionDone": wish(.end)
        default: return false
        }
        return true
    }

    func add(_ new: [MessageId]) { change(turned(new, on: true)) }

    private func press(_ targets: [MessageId], withShift: Bool) {
        let isNew = targets.first.map { !ids.contains($0) } == true, next = turned(targets, on: isNew, keepsLast: withShift)
        guard !next.isEmpty else { return wish(.end) }
        change(next)
        if withShift, isNew, let last, let end = targets.first { fill(last, end) }
    }

    private func turned(_ targets: [MessageId], on: Bool, keepsLast: Bool = false) -> Set<MessageId> {
        var next = ids
        for id in targets where next.contains(id) != on {
            if on { next.insert(id) } else { next.remove(id) }
            if !keepsLast { last = on ? id : next.filter { $0 > id }.min() ?? id }
        }
        return next
    }

    private func fill(_ start: MessageId, _ end: MessageId) {
        let topic = history.place.threadId
        let between = account.postbox.transaction { transaction in
            (min(start.id, end.id) ..< max(start.id, end.id)).compactMap { id in
                [Namespaces.Message.Cloud, Namespaces.Message.Local].lazy.compactMap { transaction.getMessage(MessageId(peerId: start.peerId, namespace: $0, id: id)) }.first
            }.filter { Self.takes($0) && (topic == nil || $0.threadId == topic) }.map(\.id)
        }
        filling.set((between |> deliverOnMainQueue).start(next: { [weak self] found in
            guard let self else { return }
            self.change(self.ids.union(found))
        }))
    }

    private func drag(from start: CGPoint, to end: CGPoint, began: Bool, ended: Bool) {
        if began {
            drag = history.index(at: start).map { Drag(anchor: history.key(at: $0), takes: history.selectable(at: start).first.map { !ids.contains($0) } ?? true) }
            reach(start)
        }
        let size = history.screen.size, low = size.height - Self.height, beyond = min(end.y, 0) + max(end.y - low, 0)
        if beyond != 0 { history.screen.scroll(CGPoint(x: size.width / 2, y: low / 2), dx: 0, dy: -Double(beyond), precise: true) }
        reach(CGPoint(x: end.x, y: min(max(end.y, 0), low - 1)))
        guard ended else { return }
        drag = nil
        if ids.isEmpty { wish(.end) }
    }

    private func reach(_ point: CGPoint) {
        func rule(_ name: String, _ facts: Value...) -> Value { menus.ask("chat.history.text-selection", name, facts) }
        func picked(_ indices: Value?, of known: [MessageId]) -> [MessageId] { (indices?.asList ?? []).compactMap(\.asInt).filter(known.indices.contains).map { known[$0] } }
        guard var drag, let anchor = history.index(of: drag.anchor), let target = history.index(at: point),
              let rows = rule("rows", .int(anchor), .int(target), .int(history.count), false, true, .null, false, false, true, 0).fields,
              let first = rows["first"]?.asInt, let last = rows["last"]?.asInt else { return }
        let (inside, taken) = history.selectable(in: first...last, at: point), next = turned(taken, on: drag.takes)
        let known = Array(drag.changed.union(ids.symmetricDifference(next)))
        let facts = known.map { id -> Value in ["changed": .bool(drag.changed.contains(id)), "before": .bool(ids.contains(id)), "after": .bool(next.contains(id))] }
        let changed = picked(rule("changed", .list(facts), .bool(drag.takes)), of: known)
        let left = rule("leaving", .list(changed.map { .bool(inside.contains($0)) }), .bool(drag.takes)).fields, leaving = picked(left?["indices"], of: changed)
        drag.changed = Set(changed).subtracting(leaving)
        self.drag = drag
        let result = left?["action"]?.asString == "remove" ? next.subtracting(leaving) : next.union(leaving)
        if result != ids { change(result) }
    }

    private func change(_ next: Set<MessageId>) {
        ids = next
        history.mark(next, spacing: Self.height + 1)
        let postbox = account.postbox, changes = combineLatest(postbox.combinedView(keys: [.messages(next)]), postbox.peerView(id: history.peerId))
        let current = changes |> mapToSignal { _, chat in postbox.transaction { transaction in (next.compactMap { transaction.getMessage($0) }, chat) } }
        watching.set((current |> deliverOnMainQueue).start(next: { [weak self] messages, chat in
            self?.found(messages, peerViewMainPeer(chat), protected: (chat.cachedData as? CachedUserData).map(ClientHistory.copyProtected) ?? false)
        }))
        lay(bar.size)
    }

    private func found(_ found: [Message], _ peer: Peer?, protected: Bool) {
        let known = Set(found.map(\.id))
        guard known == ids else { return change(known) }
        messages = found.sorted { $0.index < $1.index }
        self.peer = peer
        rights = (ClientDeletion.allows(messages, account: account.peerId), ClientHistory.canForward(messages.map(\.id), from: history.peerId, protected: protected) { id in found.first { $0.id == id } })
        lay(bar.size)
    }

    private var facts: Value {
        let channel = peer as? TelegramChannel, isPost: Bool = { if case .broadcast? = channel?.info { return true } else { return false } }()
        let kind = isPost ? "channel" : channel != nil || peer is TelegramGroup ? "group" : (peer as? TelegramUser)?.botInfo != nil ? "bot" : "secret"
        return ["count": .int(ids.count), "report": false, "canDelete": .bool(rights.delete), "canForward": .bool(rights.forward), "peerKind": .string(kind)]
    }

    private func lay(_ size: CGSize) {
        guard size.width > 0 else { return }
        let made = menus.resolve("chat.screen", "selectionLayout", [facts, .double(Double(size.width)), .double(Double(Self.height)), 12, [30, 30], [30, 30], ["duration": 0]])
        if let panel = made?.fields?["panel"] { _ = bar.send("update", [panel]) }
    }

    private func tint() {
        let ink = bar.ink("palette.background")
        _ = bar.send("glass", [["on": true, "hidden": false, "tint": [.double(ink.r), .double(ink.g), .double(ink.b), 0.4], "appearance": ""]])
    }

    private func tap(_ part: String) {
        guard isLoaded, let answer = menus.resolve("chat.screen", "selectionTap", [.string(part), facts, .bool(rights.forward)])?.fields else { return }
        switch answer["kind"]?.asString {
        case "delete": wish(.delete(messages.map(\.id)))
        case "forward": wish(.forward(messages))
        case "restriction": wish(.tell(answer["text"]?.asString ?? ""))
        case "cancel": wish(.end)
        default: break
        }
    }
}

extension ClientMain {
    func select(_ ids: [MessageId]) {
        guard let history else { return }
        do {
            let made = try selection ?? ClientSelection(app, account: account, menus: menus, history: history) { [weak self] in self?.answer($0) }
            selection = made
            made.add(ids)
        } catch {
            Log.warn("\(error)")
        }
    }

    func select(_ id: MessageId, asGroup: Bool, in shown: ClientHistory?) {
        guard let history, history === shown else { return }
        let ids = history.selectable(id, asGroup: asGroup)
        if !ids.isEmpty { select(ids) }
    }

    func endSelection() {
        selection?.close()
        selection = nil
    }

    private func answer(_ wish: ClientSelection.Wish) {
        switch wish {
        case let .delete(ids): delete(ids)
        case let .forward(messages): carry(messages.map(\.id), preview: messages.count == 1 ? labels.preview(messages[0]) : labels.text("Message.ActionsPanel.SelectedCount", messages.count))
        case let .tell(text): app.toast(text)
        case .end: endSelection()
        }
    }
}

enum ClientCheck {
    static func slide(_ row: ClientRow) -> CGFloat { row.isOwn && !row.selectable.isEmpty ? -32 : 0 }

    static func marks(_ row: ClientRow, _ selected: Set<MessageId>, width: CGFloat, moves: Bool) -> [String: Value] {
        func toggle(_ frame: CGRect, _ isOn: Bool, _ more: [String: Value]) -> Value {
            let place: [String: Value] = ["x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)), "w": .double(Double(frame.width)), "h": .double(Double(frame.height))]
            let look: [String: Value] = ["u": "icon.chatToggleUnselected", "uw": 18, "uh": 18, "si": "icon.chatToggleSelected", "sw": 22, "sh": 22, "s": .bool(isOn), "scale": .double(Screen.scale)]
            return .record(LoomRecord(place.merging(look) { $1 }.merging(more) { $1 }))
        }
        var fields: [String: Value] = ["bb": .double(Double(row.bottom)), "cb": 0, "rowWidth": .double(Double(width))]
        if moves { fields["enter"] = true }
        var marks: [String: Value] = ["dx": .double(Double(slide(row))), "dd": moves ? 0.2 : 0, "ck": toggle(CGRect(x: 0, y: 0, width: 22, height: 22), row.selectable.allSatisfy(selected.contains), fields)]
        if row.tiles.count > 1 {
            marks["tk"] = .list(row.tiles.map { toggle($0.frame, selected.contains($0.id), ["files": false, "id": .string("tk\($0.id.id)")]) })
        }
        return marks
    }
}
