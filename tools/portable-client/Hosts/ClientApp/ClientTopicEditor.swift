import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientTopicMark: Equatable {
    case emoji(Int64), letter(Int32, String), general

    static let icon = "forumTopic:icon:"
    private static let names = [icon, "forumTopic:out:", "forumTopic:fly:"]

    init(_ id: Int64, _ info: EngineMessageHistoryThread.Info) { self = id == 1 ? .general : info.icon.map { .emoji($0) } ?? .letter(info.iconColor, info.title) }

    init?(spec: String) {
        let parts = spec.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        switch parts[0] {
        case "general" where parts.count == 1: self = .general
        case "emoji" where parts.count == 2:
            guard let id = Int64(parts[1]) else { return nil }
            self = .emoji(id)
        case "letter" where parts.count == 3:
            guard let color = Int32(parts[1]) else { return nil }
            self = .letter(color, String(parts[2]))
        default: return nil
        }
    }

    init?(name: String) {
        guard let prefix = Self.names.first(where: name.hasPrefix) else { return nil }
        self.init(spec: String(name.dropFirst(prefix.count)))
    }

    var spec: String {
        switch self {
        case let .emoji(id): return "emoji:\(id)"
        case let .letter(color, title): return "letter:\(color):\(title)"
        case .general: return "general"
        }
    }
}

extension ClientPages {
    static let editor = "forum.topic"
    private static let grid = "forumTopic:picker"

    func createTopic(in id: PeerId) { openTopicEditor(id, title: "ForumTopic.Title.Create", nil) }

    func editTopic(_ place: PeerAndThreadId, _ data: MessageHistoryThreadData) {
        guard let topic = place.threadId else { return }
        let state: [String: Value] = ["threadId": .string(String(topic)), "name": .string(data.info.title), "originalIcon": .string(data.info.icon.map(String.init) ?? ""), "originalColor": .int(Int(data.info.iconColor)),
                                      "hidden": .bool(data.isHidden)]
        openTopicEditor(place.peerId, state, title: "ForumTopic.Title.Edit", ClientTopicMark(topic, data.info), letter: .letter(data.info.iconColor, data.info.title))
    }

    private func openTopicEditor(_ id: PeerId, _ state: [String: Value] = [:], title: String, _ mark: ClientTopicMark?, letter: ClientTopicMark = .letter(0, "")) {
        guard let media else { return }
        let account = account, picker = ClientTopicPicker(account.account, engine: account.engine, media: media, icons: account.topics.store.icons(), letter: letter, mark: mark ?? letter)
        let made = make(Self.editor, state.merging(["peer": .string(String(id.toInt64()))]) { $1 }) { [weak self] libraries in
            libraries.implementAsync("ui.request") { arguments, call in
                let request = arguments.first?.asList ?? []
                if request.count == 2, request[0] == "syncPicker", let mark = request[1].asString.flatMap(ClientTopicMark.init(spec:)) { picker.show(mark) }
                call.reply(.null)
            }
            libraries.implementAction("navigate.back") { _, call in self?.close(call.origin as? Screen) }
            libraries.implementAction("navigate.openTopic") { arguments, _ in
                let ids = arguments.compactMap { ($0.asString ?? $0.asInt.map(String.init)).flatMap(Int64.init) }
                if ids.count == 2 { self?.topic(PeerAndThreadId(peerId: PeerId(ids[0]), threadId: ids[1])) }
            }
            libraries.implementAction("navigate.premium") { _, _ in self?.unavailable() }
        }
        guard let made else { return }
        made.draw { [weak self, weak made] in self?.icon($0, $1, $2, made) == true }
        if mark != .general {
            guard let grid = make(ClientTopicPicker.document, backend: picker, extend: picker.install) else { return }
            grid.draw { [weak self, weak grid] in self?.icon($0, $1, $2, grid) == true || picker.draw($0, $1, $2, on: grid) }
            made.embedded = { $0 == Self.grid ? grid : nil }
            picker.picked = { [weak made] mark, item in made?.pick(mark, item) }
        }
        push(Self.editor, made, title: title, focus: ["name"])
        made.show(["pickerReady": true])
    }
}

private extension Screen {
    func pick(_ mark: ClientTopicMark, _ item: StickerPackItem?) {
        var fields: [String: Value] = ["kind": "letter", "fileId": "", "effectId": "", "title": "", "color": 0, "isPremiumEmoji": .bool(item?.file.isPremiumEmoji == true),
                                       "from": .list([.double(Double(pressedAt.x)), .double(Double(pressedAt.y))])]
        switch mark {
        case let .emoji(id): for (key, value) in ["kind": "emoji", "fileId": .string(String(id)), "effectId": .string(String(id))] as [String: Value] { fields[key] = value }
        case let .letter(color, title): (fields["color"], fields["title"]) = (.int(Int(color)), .string(title))
        case .general: return
        }
        send("pick", [.record(LoomRecord(fields))])
    }
}
