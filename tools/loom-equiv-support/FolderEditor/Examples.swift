import LoomCore
import LoomTelegram
@testable import FolderEditorFixture

func folderEditorExamples() -> [ScreenExample] {
    let rtl = FixtureDomain.strings[3]
    let long = FixtureDomain.strings[2]
    let peers = (1...14).map { Peer(Int64($0), $0 == 1 ? rtl : ($0 == 2 ? long : "Peer \($0)")) }
    let excluded = (21...32).map { Peer(Int64($0), "Excluded \($0)") }
    let hidden = PeerId(raw: 9007199254740993)
    let visibility = HiddenChatsVisibility(hidden: [hidden])
    let link = ExportedChatFolderLink(title: "", link: "https://t.me/addlist/example", peerIds: [peers[0].id, hidden], isRevoked: false)
    let other = ExportedChatFolderLink(title: rtl + long, link: "other", peerIds: [hidden], isRevoked: true)

    let emptyLink = ExportedChatFolderLink(title: "", link: "", peerIds: [], isRevoked: false)
    let exactLimit = ChatListFilterData(categories: .all, excludeMuted: true, excludeRead: true, excludeArchived: true,
                                        includePeers: .init(peers: peers.prefix(3).map(\.id)), excludePeers: excluded.prefix(3).map(\.id))

    func example(_ name: String, _ data: ChatListFilterData?, _ title: String = "Work",
                 include: [Peer] = [], exclude: [Peer] = [], links: [ExportedChatFolderLink]? = [],
                 premium: Bool = false, isNew: Bool = false, creating: Bool = false, linkSaving: String? = nil) -> ScreenExample {
        let entities: [MessageTextEntity] = title.hasPrefix("😀") ? [.init(range: 0..<2, type: .CustomEmoji(nil, 9007199254740995))] : []
        let filter = data.map { ChatListFilter.filter(2, ChatFolderTitle(text: title, entities: entities), nil, $0) } ?? .allChats
        let events: [String: [Value]] = ["done": [], "back": []]
        return ScreenExample(name: name, events: events, observedSlots: ["doneBar", "title", "titleEntities"]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.folderEditor])
            libraries.implementSource("folderEditor.state") { _, _, update in
                update(ChatListFilterLoomLibrary.record(
                    filter: filter, isNew: isNew, isPremium: premium, nameAnimation: premium, titleRevision: 1,
                    includePeers: include, excludePeers: exclude, inviteLinks: links, creatingLink: creating,
                    linkSaving: linkSaving, visibility: visibility, environment: SidebarUIEnvironment(),
                    images: ChatListFilterImages(), changed: isNew
                ))
                return {}
            }
            return libraries
        }
    }

    return [
        ScreenExample(name: "loading", functions: ["folderEditor.state": .record(["ready": false])]),
        example("all-chats", nil),
        example("empty", .init(), "", isNew: true),
        example("archived-only", .init(excludeArchived: true), links: nil),
        example("all-like", .init(categories: .all, excludeArchived: true)),
        example("one-shared", .init(isShared: true, includePeers: .init(peers: [peers[0].id]), color: .init(rawValue: -9)),
                "😀" + rtl, include: [peers[0]], links: [link, other], premium: true, linkSaving: other.link),
        example("all-categories-at-limit", .init(categories: .all, excludeMuted: true, excludeRead: true, excludeArchived: true,
                includePeers: .init(peers: peers.map(\.id)), excludePeers: excluded.map(\.id), color: .init(rawValue: 15)),
                long, include: peers, exclude: excluded, links: [link], premium: true, creating: true),
        example("include-shake-order", .init(categories: [.bots, .groups, .channels, .contacts, .nonContacts]), rtl),
        example("excluded-unresolved", .init(excludeMuted: true, excludeRead: true, excludeArchived: true,
                includePeers: .init(peers: [hidden]), excludePeers: [hidden] + excluded.map(\.id)), exclude: excluded),
        example("default-limit", exactLimit, include: Array(peers.prefix(3)), exclude: Array(excluded.prefix(3))),
        example("premium-limit", exactLimit, include: Array(peers.prefix(3)), exclude: Array(excluded.prefix(3)), premium: true),
        example("unresolved-include", .init(includePeers: .init(peers: [hidden])), links: [emptyLink]),
        example("unknown-category", .init(categories: .init(rawValue: 1 << 20))),
        example("unknown-category-over-limit", .init(categories: .all.union(.init(rawValue: 1 << 20)),
                includePeers: .init(peers: peers.prefix(3).map(\.id)), color: .init(rawValue: .min)),
                include: [peers[1]], links: [other])
    ]
}
