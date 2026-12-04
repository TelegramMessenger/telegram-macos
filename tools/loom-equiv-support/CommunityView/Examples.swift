import AppKit
import LoomCore
import LoomTelegram
@testable import CommunityViewFixture

func communityviewExamples() -> [ScreenExample] {
    typealias Preview = CommunityViewLoomLibrary.Preview
    typealias Snapshot = CommunityViewLoomLibrary.Snapshot
    let context = Context()
    let ids = (0..<10).map { PeerId(id: 9_007_199_254_740_993 + Int64($0)) }
    let title = FixtureDomain.strings[3]
    let long = FixtureDomain.strings[2]
    let peers: [EnginePeer] = [
        .channel(Peer(id: ids[0], displayTitle: title, participationStatus: .member)),
        .user(Peer(id: ids[1], displayTitle: long, botInfo: Rights(flags: [.hasWebApp]))),
        .group(Peer(id: ids[2], displayTitle: "Public", addressName: "")),
        .channel(Peer(id: ids[3], displayTitle: "Private", participationStatus: .kicked)),
        .user(Peer(id: ids[4], displayTitle: "", addressName: "bot", botInfo: Rights())),
        .group(Peer(id: ids[5], displayTitle: "History")),
    ]
    let message = NSMutableAttributedString(string: "x⭐!")
    message.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 0, length: 1))
    for (index, emoji) in ["⭐", title].enumerated() {
        let file = index == 0 ? File(resource: LocalBundleResource(name: XTR_ICON)) : nil
        message.addAttribute(TextInputAttributes.embedded, value: EmbeddedCustomEmojiAttributeValue(
            Emoji(emoji: emoji, fileId: Int64.max - Int64(index), file: file)), range: NSRange(location: index + 1, length: 1))
    }
    let previews = Dictionary(uniqueKeysWithValues: [0, 1, 2].map { index in
        (ids[index], Preview(messages: [Message(timestamp: index == 2 ? -5 : 88, text: long, preview: message)],
                             readCounters: EnginePeerReadCounters(count: index == 0 ? 21 : 0, markedUnread: true, isMuted: index < 2)))
    })
    func sample(_ name: String, _ size: Int, admin: Bool, collapsed: Bool? = nil, communityKnown: Bool = true, hasCache: Bool = true, pending: Int32? = nil) -> ScreenExample {
        let links = (0..<size).map { index in
            CachedCommunityData.Link(peerId: ids[index], visible: [nil, false, true][index % 3], canViewHistory: index == 5)
        }
        let community = communityKnown ? TelegramCommunity(title: title, collapsedInDialogs: collapsed, admin: admin) : nil
        let snapshot = Snapshot(community: community, cachedData: hasCache ? CachedCommunityData(linkedPeers: links, pendingRequests: pending) : nil,
                                peers: Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) }),
                                memberCounts: [ids[3]: 1, ids[5]: 50], previews: previews)
        let id = Value.string(String(ids[1].id))
        return ScreenExample(name: name, state: ["canAddChats": .bool(CommunityViewLoomLibrary.canAddChats(community))],
                             functions: ["community.viewState": CommunityViewLoomLibrary.value(snapshot, context: context)],
                             events: ["menu": [id], "chatMenu": [.list(["visibility", id])], "button": [id], "primary": [],
                                      "removeConfirmed": [], "communityViewChatPicked": [id], "open": ["absent"]])
    }
    return [
        sample("no-community-or-cache", 0, admin: false, communityKnown: false, hasCache: false),
        sample("empty", 0, admin: true, collapsed: true, pending: 1),
        sample("one", 1, admin: false),
        sample("mixed-tied-timestamps-missing-peer", 7, admin: true, collapsed: true, pending: 21),
        sample("mixed-nonadmin", 6, admin: false, collapsed: false, pending: 0),
    ]
}
