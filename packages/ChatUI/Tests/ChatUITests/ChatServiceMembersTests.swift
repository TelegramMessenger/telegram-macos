import ChatCore; import ChatModeTypes; import Foundation
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testMembersStandWhereTheLanguagePutsThemInTheRowAndInTheList() throws {
        for (format, text) in [
            ("%1$@ invited %2$@", "Ada invited Bob, Eve"), ("%1$@ hat %2$@ eingeladen", "Ada hat Bob, Eve eingeladen"),
            ("%1$@, %2$@ kişisini davet etti", "Ada, Bob, Eve kişisini davet etti"), ("%1$@ запрошує %2$@", "Ada запрошує Bob, Eve"),
            ("أضاف %1$@ %2$@", "أضاف Ada Bob, Eve"), ("%2$@ + %1$@", "Bob, Eve + Ada")
        ] {
            let links: [(String, Int64)] = format.hasPrefix("%2") ? [("Bob", 12), ("Eve", 13), ("Ada", 11)] : [("Ada", 11), ("Bob", 12), ("Eve", 13)]
            try checkMembers(["Ada", "Bob", "Eve"], ["Chat.Service.Group.AddedMembers1": format], text, links) { .addedMembers(peerIds: Array($0.dropFirst())) }
        }
        try checkMembers(["Ada", "Bob"], ["Chat.Service.Group.RemovedMembers1": "%1$@ hat %2$@ entfernt"], "Ada hat Bob entfernt", [("Ada", 11), ("Bob", 12)]) { .removedMembers(peerIds: [$0[1]]) }
        try checkMembers(["Ada", "Eve"], [:], "Eve will become the new main admin in 7 days if Ada does not return.", [("Eve", 12), ("Ada", 11)]) {
            .groupCreatorChange(.init(kind: .pending, targetPeerId: $0[1]))
        }
        try checkMembers(["Ada"], [:], "Ada created the group \"Ada\"", [("Ada", 11)]) { _ in .groupCreated(title: "Ada") }
    }

    func testANameFromOutsideStaysANameAndOpensItsOwner() throws {
        let marked = "\(UUID().uuidString)1\(UUID().uuidString)"
        for (name, shown) in [("%1$@", "%1$@"), ("%2$@", "%2$@"), ("%mark%", "%mark%"), (marked, marked), ("Ada", "Ada"), ("נועה", "נועה"), ("ليلى", "ليلى"), ("", " "), (nil, "Deleted Account")] as [(String?, String)] {
            try checkMembers([name, name, "Eve"], [:], "\(shown) invited \(shown), Eve", [(shown, 11), (shown, 12), ("Eve", 13)]) { .addedMembers(peerIds: Array($0.dropFirst())) }
        }
        try checkMembers(["Ada", "Bob"], [:], "Ada invited Bob", [("Ada", 11), ("Bob", 12)]) {
            .addedMembers(peerIds: [$0[1], EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(99))])
        }
    }

    func testALinkOfATranslationToNobodyIsPlainText() throws {
        for target in ["1", "7", "-1", "99999999999999999999"] {
            try checkMembers(["Ada", "Bob"], ["Chat.Service.Group.AddedMembers1": "%1$@ [invited](\(target)) %2$@"], "Ada invited Bob", [("Ada", 11), ("Bob", 12)]) { .addedMembers(peerIds: [$0[1]]) }
        }
    }

    func testSimilarChannelsStandUnderTheJoinRowUntilTheyAreHidden() throws {
        applyMacEnglishStrings()
        try cardContext { context, _, _ in
            let channels = (1 ... 3).map { makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value($0)), title: "Channel \($0)", info: .broadcast(.init(flags: []))) }
            let interaction = ChatInteraction(chatLocation: .peer(channels[0].id), context: context, mode: .history)
            var opened: [EnginePeer.Id] = []
            interaction.openInfo = { id, _, _, _ in opened.append(id) }
            func row(hidden: Bool) throws -> ChatLoomHistoryServiceItem {
                let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: channels[0].id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 2_100_000_000, flags: [.Incoming], author: channels[0], media: [TelegramMediaAction(action: .joinedChannel)], peers: EngineSimpleDictionary([channels[0].id: channels[0]]))
                let similar = RecommendedChannels(channels: channels.dropFirst().map { .init(peer: EnginePeer($0), subscribers: 1200) }, count: 7, isHidden: hidden)
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(recommendedChannels: similar)))
                return try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true))
            }
            let shown = try row(hidden: false), hidden = try row(hidden: true)
            let strip = try XCTUnwrap(ChatLoomDrawnService.service(shown, width: 460)?.similar)
            let titles = strip["channels"]?.asList?.map { channel -> String? in
                guard case let .record(channel) = channel else { return nil }
                return channel["title"]?.asString
            }
            XCTAssertEqual(titles, ["Channel 2", "Channel 3"])
            XCTAssertEqual(strip["more"]?.asInt, 5)
            XCTAssertNil(ChatLoomDrawnService.service(hidden, width: 460)?.similar)
            XCTAssertGreaterThan(shown.height, hidden.height + 100)
            shown.openSimilar(String(channels[1].id.toInt64()))
            interaction.update { $0.withToggledSelectedMessage(EngineMessage.Id(peerId: channels[0].id, namespace: Namespaces.Message.Cloud, id: 1)) }
            shown.openSimilar(String(channels[2].id.toInt64()))
            XCTAssertEqual(opened, [channels[1].id])
        }
    }

    private func checkMembers(_ names: [String?], _ strings: [String: String], _ text: String, _ links: [(String, Int64)], line: UInt = #line, _ action: ([EnginePeer.Id]) -> TelegramMediaActionType) throws {
        applyMacEnglishStrings(macEnglishStrings().merging(strings) { $1 })
        try cardContext { context, _, _ in
            let people = names.enumerated().map { makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64($0) + 11)), firstName: $1) }
            let group = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(403)), title: "Crew", info: .group(.init(flags: [])))
            var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([group.id: group])
            for person in people { peers[person.id] = person }
            let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: group.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 2_100_000_000, flags: [.Incoming], author: people[0], media: [TelegramMediaAction(action: action(people.map(\.id)))], peers: peers)
            XCTAssertEqual(chatListPreviewText(context: context, for: message).text, text, "in the list", line: line)
            let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)
            let row = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(message), interaction: interaction, presentation: theme, anyAction: true), line: line)
            let spans = try XCTUnwrap(row.serviceText.spans, line: line)
            XCTAssertEqual(spans.string, text, "in the chat", line: line)
            let opened = spans.links.sorted { $0.range.location < $1.range.location }.map { link -> String in
                guard case let .peerInfo(_, peerId, _, _, _, _)? = link.value as? inAppLink else { return "" }
                return "\((spans.string as NSString).substring(with: link.range)) \(peerId.id._internalGetInt64Value())"
            }
            XCTAssertEqual(opened, links.map { "\($0.0) \($0.1)" }, text, line: line)
        }
    }
}
