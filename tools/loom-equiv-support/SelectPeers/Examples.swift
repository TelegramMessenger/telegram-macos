import AppKit
import LoomCore
@testable import SelectPeersFixture

func app_peer_pickerExamples() -> [ScreenExample] { pickerExamples(modal: true) }
func create_group_membersExamples() -> [ScreenExample] { pickerExamples(modal: false) }

private func pickerExamples(modal: Bool) -> [ScreenExample] {
    let names = FixtureDomain.strings
    let colors = SelectPeersTheme()
    let image = NSImage(size: NSSize(width: 12, height: 8), flipped: false) { _ in true }
        .cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let requirement = NSAttributedString(string: names[3] + " 100%", attributes: [
        .foregroundColor: NSColor.gray, .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    ])
    let account = Peer(id: PeerId(1), displayTitle: "Account", compactDisplayTitle: "Me",
                       emojiStatus: 1, verificationIconFileId: 1, isVerified: true)
    let verifiedEmoji = Peer(id: PeerId(2), displayTitle: names[2], compactDisplayTitle: names[3], emojiStatus: 12, isVerified: true)
    let scam = Peer(id: PeerId(3), displayTitle: names[3], emojiStatus: 13, verificationIconFileId: 20,
                    isVerified: true, isPremium: true, isScam: true, isFake: true)
    let fake = Peer(id: PeerId(4), displayTitle: "Fake", emojiStatus: 14, isFake: true)
    let premium = Peer(id: PeerId(5), displayTitle: "Premium", isPremium: true)
    let unknown = Peer(id: PeerId(9007199254740993), verificationIconFileId: 21)
    func sample(_ name: String, _ entries: [SelectPeerEntry], selected: [Peer] = [], limit: Int32 = 2,
                title: String? = nil, concurrent: Bool = false, maximum: Int32 = 0, query: String = "") -> ScreenExample {
        var events: [String: [Value]] = ["searchChanged": [.string(names[3])], "removeToken": [1], "key": ["return"], "menu": ["2"],
                                         "action": ["1", "-1"], "togglePeer": ["missing"]]
        if modal {
            events["primary"] = []
            events["confirmDone"] = [false, []]
        } else {
            events["done"] = []
        }
        return ScreenExample(name: name, state: ["query": .string(query)], events: events, orderedTapTargets: true,
                             presentationFunctions: ["selectPeers.formatCount", "selectPeers.groupedCount"],
                             observedSlots: modal ? ["selected", "button", "confirming", "query"] : ["selected", "bar", "headerTitle", "query"]) { _ in
            let session = SelectPeersLoomLibrary.Session()
            session.behavior = Behavior(limit: limit, okTitle: title)
            session.preventsConcurrent = concurrent
            session.isNewGroup = maximum > 0
            let libraries = SelectPeersLoomLibrary.formatters()
            libraries.implementSource("selectPeers.initial") { _, _, update in
                update(session.initialRecord(selected: selected, limits: LimitsConfiguration(maxGroupMemberCount: limit, maxSupergroupMemberCount: maximum)))
                return {}
            }
            libraries.implementSource("selectPeers.entries") { _, _, update in
                update(session.encodeEntries(entries, updatedSearch: true))
                return {}
            }
            return libraries
        }
    }
    let right = SelectPeerRightActions(actions: [.init(index: -1, icon: image, accessibilityLabel: nil),
                                                  .init(index: 7, icon: image, accessibilityLabel: names[3])])
    return [
        ScreenExample(name: "loading", functions: ["selectPeers.initial": ["ready": false], "selectPeers.entries": ["ready": false]]),
        sample("empty", []),
        sample("one-saved", [.peer(.init(peer: account, savedStatus: "", statusText: "Online", statusColor: .blue), 0, true)], limit: 1),
        sample("own-peer-normal-appearance", [.peer(.init(peer: account, isLookSavedMessage: false, savedStatus: names[3],
                                                          statusColor: .blue, customTheme: SelectPeersTheme(accentColor: .gray)), 0, true)],
               selected: [account], concurrent: true, maximum: 200000),
        sample("mixed-sorted-ties", [
            .peer(.init(peer: scam, savedStatus: "Only for self", statusText: names[3], selectLeft: true), 4, true),
            .separator(2, colors, "o\u{FB03}ce " + names[3]),
            .actionButton("Invite", image, -8, colors, { _ in }, true, colors.accentColor),
            .search(colors), .requirements(requirement),
            .peer(.init(peer: verifiedEmoji, statusText: "Online", statusColor: .blue, rightActions: right), 2, true),
            .actionButton(names[2], image, 8, colors, { _ in }, false, .red),
            .peer(.init(peer: unknown, selectLeft: true, passLeftAction: true), 1, false),
        ], selected: [unknown, premium], title: "", concurrent: true, maximum: 12000, query: names[3]),
        sample("duplicate-peer-saved-look", [
            .peer(.init(peer: account, isLookSavedMessage: false, rightActions: right), 2, true),
            .peer(.init(peer: account, savedStatus: "Saved", statusColor: .blue), 1, true),
        ], query: "filter"),
        sample("special-avatar-resources", [
            .peer(.init(peer: Peer(id: PeerId(2666000))), 0, true),
            .peer(.init(peer: Peer(id: PeerId(2666000)), isLookSavedMessage: false), 1, true),
            .peer(.init(peer: Peer(id: repliesPeerId)), 2, true),
            .peer(.init(peer: Peer(id: repliesPeerId), isLookSavedMessage: false), 3, true),
        ]),
        sample("marks-and-missing-status", [
            .peer(.init(peer: fake), 0, true),
            .peer(.init(peer: premium), 1, true),
            .peer(.init(peer: unknown), 2, true),
            .peer(.init(peer: Peer(id: PeerId(6), emojiStatus: 1)), 3, true),
            .peer(.init(peer: Peer(id: PeerId(7), isScam: true)), 4, true),
            .peer(.init(peer: Peer(id: PeerId(8), isVerified: true)), 5, true),
        ], limit: 0, title: names[3]),
        sample("presence-and-usernames", [
            .peer(.init(peer: Peer(id: PeerId(9), isBot: true, addressName: names[3]), statusText: "Online"), 1, true),
            .peer(.init(peer: Peer(id: PeerId(10), isBot: true), statusText: "Online", statusColor: .blue), 2, true),
            .peer(.init(peer: Peer(id: PeerId(11), addressName: ""), customTheme: .init(accentColor: .gray)), 3, true),
            .peer(.init(peer: Peer(id: PeerId(12), addressName: "Ada"), ignoreStatus: true), 4, true),
            .peer(.init(peer: Peer(id: PeerId(13), isBot: true)), 5, true),
            .peer(.init(peer: Peer(id: PeerId(14), addressName: "Ada"), statusText: "", statusColor: .red), 6, true),
        ]),
        sample("group-and-channel-status", [
            .peer(.init(peer: Peer(id: PeerId(15), isGroup: true), subscribers: 1), 0, true),
            .peer(.init(peer: Peer(id: PeerId(16), isSupergroup: true), subscribers: 1023456), 1, true),
            .peer(.init(peer: Peer(id: PeerId(17), isChannel: true), subscribers: 97), 2, true),
            .peer(.init(peer: Peer(id: PeerId(18), isGroup: true)), 3, true),
            .peer(.init(peer: Peer(id: PeerId(19), isGroup: true), subscribers: -1), 4, true),
        ]),
        sample("bot-request-with-create", [.botRequestEmpty(requirements: requirement, button: "Create", create: {})]),
        sample("empty-search-and-bot-without-create", [.searchEmpty(colors, image), .botRequestEmpty(requirements: requirement, button: "", create: nil)]),
    ]
}
