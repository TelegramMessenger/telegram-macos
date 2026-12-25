import Foundation
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testForwardedAndRepliedLocationsKeepTheirHeadersInBubbleAndListMode() throws {
        try cardContext { _, peer, interaction in
            TelegramUtilsHooks.install(.init(isLite: { _ in false }))
            let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
            let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
            let forwards: [(String, MessageForwardInfo)] = [
                ("user", MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])),
                ("hidden", MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: "Hidden Name", psaType: nil, flags: []))
            ]
            for venue in [false, true] {
                let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil,
                                           venue: venue ? MapVenue(title: "Cafe", address: "12 Market Street", provider: nil, id: nil, type: nil) : nil)
                for render: ChatItemRenderType in [.bubble, .list] {
                    func row(forward: MessageForwardInfo? = nil, reply: Bool = false) throws -> ChatCompactLocationItem {
                        let attrs: [MessageAttribute] = reply ? [ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] : []
                        let msg = makeChatTestMessage(
                            stableId: 6, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 6), timestamp: 1_800_000_000,
                            flags: [.Incoming], forwardInfo: forward, author: peer, attributes: attrs, media: [map],
                            peers: SimpleDictionary([peer.id: peer]),
                            associatedMessages: reply ? SimpleDictionary([target.id: target]) : SimpleDictionary(),
                            associatedMessageIds: reply ? [target.id] : []
                        )
                        let entry = ChatHistoryEntry.MessageEntry(msg, msg.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                        let item = try XCTUnwrap(ChatCompactLocationItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
                        _ = item.makeSize(460, oldWidth: 0)
                        return item
                    }
                    let plain = try row()
                    XCTAssertNil(plain.forwardHeader)
                    XCTAssertNil(plain.compactReply)
                    for (name, info) in forwards {
                        let forwarded = try row(forward: info)
                        let header = try XCTUnwrap(forwarded.forwardHeader, "\(name) venue \(venue) \(render)")
                        XCTAssertGreaterThan(forwarded.height, plain.height, "\(name) venue \(venue) \(render)")
                        XCTAssertEqual(forwarded.geometry.content.minY, plain.geometry.content.minY + (render == .list ? header.height : forwarded.forwardHeight), accuracy: 0.5)
                        if render == .bubble {
                            XCTAssertGreaterThanOrEqual(forwarded.height, plain.height + header.height)
                            let origin = header.origin(authorHeight: forwarded.mediaHeader?.height, bubble: forwarded.geometry.bubble, incoming: true)
                            XCTAssertLessThanOrEqual(origin.y + header.text.layoutSize.height, forwarded.geometry.content.minY)
                            XCTAssertGreaterThanOrEqual(forwarded.geometry.bubble.width, header.text.layoutSize.width)
                        }
                    }
                    let replied = try row(reply: true)
                    let reply = try XCTUnwrap(replied.compactReply, "venue \(venue) \(render)")
                    XCTAssertGreaterThan(replied.height, plain.height)
                    XCTAssertGreaterThan(replied.geometry.content.minY, plain.geometry.content.minY)
                    XCTAssertLessThanOrEqual(reply.frame.maxY, replied.geometry.content.minY + 0.5)
                    XCTAssertGreaterThan(reply.frame.height, 0)
                }
            }
        }
    }
}
