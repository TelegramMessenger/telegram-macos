import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientForumMenu {
    static let part = "compose"
    private static let groups: Set<String> = ["manage", "leave", "join"]
    private static let supported: Set<String> = ["forumNewTopic", "forumInfo", "forumAction"]

    let screen: Screen
    private let account: PeerId
    var forum: ClientForum?
    var chosen: (PeerId, String) -> Void = { _, _ in }

    init(_ app: ClientApp, account: PeerId) throws {
        self.account = account
        screen = try app.screen("chatlist.header-control", background: "#00000000", state: ["presentsMenu": true, "presentation": ["kind": "more"]], libraries: { [weak app] libraries in
            libraries.implementAction("ui.menu") { arguments, call in
                app?.choose(Self.kept(arguments.count > 1 ? arguments[1].asList ?? [] : [])) { call.send(arguments.first?.asString ?? "", [$0]) }
            }
        })
        screen.emitted = { [weak self] name, arguments in self?.handle(name, arguments) == true }
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        guard let peer = forum?.peer as? TelegramChannel else { return false }
        switch name {
        case "menu": screen.send("composeMenu", [Self.facts(peer, topics: forum?.topics.count ?? 0, account: account)])
        case "composeMenuSelection": chosen(peer.id, Self.action(arguments.first))
        default: return false
        }
        return true
    }

    static func action(_ id: Value?) -> String { id?.asList?.last?.asString ?? "" }

    static func kept(_ items: [Value]) -> [Value] {
        ClientMenus.kept(items.filter { item in
            let id = item.fields?["id"]
            return ClientMenus.name(id) != "forumAction" || groups.contains(action(id))
        }, supported)
    }

    static func facts(_ peer: TelegramChannel, topics: Int, account: PeerId) -> Value {
        ["kind": "forum", "topicCount": .int(topics), "createsTopics": .bool(peer.hasPermission(.manageTopics) || peer.hasPermission(.createTopics)), "topicShown": false, "infoShown": false, "sidebar": false, "chatShown": false,
         "creator": .bool(peer.flags.contains(.isCreator)), "admin": false, "edit": .bool(ClientRights(peer, account: account).editsInfo), "invite": false, "video": false,
         "member": .bool(peer.participationStatus == .member), "left": .bool(peer.participationStatus == .left)]
    }
}
