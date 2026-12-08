import LoomCore
import LoomTelegram
@testable import GroupModerationFixture

func groupmoderationExamples() -> [ScreenExample] {
    installPermissionHooks()
    let names = FixtureDomain.strings
    let first = Peer(91, names[2], compact: names[3])
    let second = Peer(19, names[3], compact: "")
    let missing = PeerId(value: 9_007_199_254_740_999)
    func example(_ name: String, ids: [PeerId] = [], peers: [Peer] = [], count: Int = 0, reaction: Bool = false,
                 bans: TelegramChatBannedRightsFlags? = nil, canBan: Bool = true, communityPermission: Bool = false,
                 chats: JoinedChats = JoinedChats(), state: [String: Value] = [:]) -> ScreenExample {
        ScreenExample(name: name, state: state, events: ["primary": [], "authorized": ["allowed"]]) { _ in
            let channel = TelegramChannel(1, names[2], compact: names[3])
            channel.flags = [.isForum]
            channel.permissions = canBan ? [.banMembers, .deleteAllMessages] : []
            channel.defaultBannedRights = bans.map { .init(flags: $0) }
            let input = Input(channel: channel, messages: Array(0..<count), allPeers: ids, reactionAuthor: reaction ? missing : nil)
            let group = TelegramChannel(2, names[3], compact: names[3])
            if communityPermission { group.permissions.insert(.banUsers) }
            let libraries = LoomLibraries([LoomTelegramLibraries.groupMessageModeration])
            libraries.implementSource("groupMessageModeration.options") { _, _, update in
                options(input, peers, update: update)
                return {}
            }
            libraries.implementSource("groupMessageModeration.community") { _, _, update in
                community(.community(group), chats, [first.id: 21], update: update)
                return {}
            }
            libraries.implementAction("groupMessageModeration.authorize") { args, call in call.send(args[0].text, ["allowed"]) }
            return libraries
        }
    }
    let expanded: Value = ["history": true, "ban": true, "media": true]
    let chats = JoinedChats(creatorChatIds: [second.id, missing, first.id, first.id], joinedChatIds: [missing, first.id],
                            peers: [first.id: first, second.id: second])
    return [
        ScreenExample(name: "loading", functions: ["groupMessageModeration.options": ["ready": false], "groupMessageModeration.community": .null]),
        example("empty"),
        example("one-missing", ids: [missing], count: 1),
        example("one-reaction-rtl", ids: [first.id], peers: [first], count: 1, reaction: true, bans: [], state: ["expanded": expanded]),
        example("many-partial", ids: [second.id, missing, first.id], peers: [second, first], count: 5, bans: [.banPinMessages, .banSendText],
                state: ["expanded": expanded, "banFully": false, "banned": ["19"]]),
        example("cannot-ban", ids: [missing, first.id], peers: [first], count: 2, canBan: false, chats: chats, state: ["expanded": expanded]),
        example("community-warning", ids: [first.id], peers: [first], count: 1, bans: [], communityPermission: true, chats: chats, state: ["communityBan": true]),
        example("joined-only", ids: [second.id], peers: [second], count: 1, communityPermission: true,
                chats: JoinedChats(joinedChatIds: [missing, missing]), state: ["communityBan": true]),
    ]
}
