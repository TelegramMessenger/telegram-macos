import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private final class OpaqueLink: NSObject {}

    func testGiveawayWithLongChannelNamesTruncatesThemAndSkipsMissingPeers() throws {
        LinkHooks.install(.init(callbackLink: { _, _ in OpaqueLink() }, globalLinkExecutor: { TextViewInteractions() },
                                openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text },
                                linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
        try cardContext { _, peer, interaction in
            let long = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), name: String(repeating: "Wolfeschlegelstein", count: 8))
            let short = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), name: "Lab")
            let missingId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(22))
            let giveaway = TelegramMediaGiveaway(flags: [], channelPeerIds: [long.id, missingId, short.id], countries: [], quantity: 3, prize: .premium(months: 3),
                                                 untilDate: 1_900_000_000, prizeDescription: nil)
            let message = cardMessage(chat: peer, media: [giveaway], peers: [long, short])
            XCTAssertTrue(ChatCompactGiveawayCard.handles(message))
            let source = try XCTUnwrap(ChatCompactGiveawayCard.source(message, interaction: interaction, presentation: theme, isIncoming: false))
            let card = try XCTUnwrap(ChatCompactGiveawayCard.make(source, blockWidth: 400))
            XCTAssertEqual(card.channels.count, 2)
            for channel in card.channels {
                XCTAssertLessThanOrEqual(channel.text.layoutSize.width, card.contentSize.width - 46 + 0.5)
            }
            let results = TelegramMediaGiveawayResults(flags: [], launchMessageId: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), additionalChannelsCount: 0,
                                                       winnersPeerIds: [long.id, missingId], winnersCount: 2, unclaimedCount: 0, prize: .premium(months: 3),
                                                       untilDate: 1_900_000_000, prizeDescription: nil)
            let resultsMessage = cardMessage(id: 2, chat: peer, media: [results], peers: [long])
            XCTAssertTrue(ChatCompactGiveawayCard.handles(resultsMessage))
            let resultsSource = try XCTUnwrap(ChatCompactGiveawayCard.source(resultsMessage, interaction: interaction, presentation: theme, isIncoming: false))
            let resultsCard = try XCTUnwrap(ChatCompactGiveawayCard.make(resultsSource, blockWidth: 400))
            XCTAssertEqual(resultsCard.channels.count, 1)
        }
    }

    func testGiveawayThatIsAReplyBuildsACardRowWithTheReplyHeader() throws {
        try cardContext { _, peer, interaction in
            let original = cardMessage(id: 5, chat: peer, media: [])
            let giveaway = TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil)
            let message = cardMessage(id: 6, chat: peer, media: [giveaway], replyTo: original)
            let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertNotNil(item.compactReply)
            let geometry = try XCTUnwrap(item.geometry)
            XCTAssertTrue(geometry.drawable)
            XCTAssertGreaterThan(geometry.height, 0)
        }
    }
}
