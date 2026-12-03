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
    func testLocationThatRepliesKeepsItsRowAndShowsTheReplyHeader() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
        for venue in [false, true] {
            let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil,
                                       venue: venue ? MapVenue(title: "Cafe", address: "12 Market Street", provider: nil, id: nil, type: nil) : nil)
            for render: ChatItemRenderType in [.bubble, .list] {
                func row(reply: Bool) throws -> ChatCompactLocationItem {
                    let base = bubbleMessage(id: 6, flags: [.Incoming], peer: peer, author: peer, media: [map])
                    var associated = SimpleDictionary<MessageId, Message>()
                    var attributes: [MessageAttribute] = []
                    if reply {
                        attributes.append(ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                        associated[target.id] = target
                    }
                    let message = Message(stableId: base.stableId, stableVersion: 0, id: base.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                                          timestamp: base.timestamp, flags: base.flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                          author: peer, text: "", attributes: attributes, media: [map], peers: base.peers, associatedMessages: associated,
                                          associatedMessageIds: reply ? [target.id] : [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                    let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                    let item = try XCTUnwrap(ChatCompactLocationItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme),
                                             "venue \(venue) \(render) reply \(reply)")
                    _ = item.makeSize(460, oldWidth: 0)
                    return item
                }
                let plain = try row(reply: false)
                let replied = try row(reply: true)
                XCTAssertNil(plain.compactReply)
                let reply = try XCTUnwrap(replied.compactReply, "venue \(venue) \(render)")
                XCTAssertGreaterThan(replied.height, plain.height, "venue \(venue) \(render)")
                XCTAssertGreaterThan(replied.geometry.content.minY, plain.geometry.content.minY, "venue \(venue) \(render)")
                XCTAssertLessThanOrEqual(reply.frame.maxY, replied.geometry.content.minY + 0.5, "venue \(venue) \(render) header above the map")
                XCTAssertGreaterThan(reply.frame.height, 0)
            }
        }
    }
}
