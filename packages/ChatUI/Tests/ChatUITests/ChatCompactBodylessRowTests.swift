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
    func plainTextMessage(chat: Peer, id: Int32 = 1, text: String, incoming: Bool = true, replyTo: Message? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        var attributes: [MessageAttribute] = []
        var associated = SimpleDictionary<MessageId, Message>()
        if let replyTo {
            attributes.append(ReplyMessageAttribute(messageId: replyTo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
            associated[replyTo.id] = replyTo
        }
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                       flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: chat, text: text,
                       attributes: attributes, media: [], peers: peers, associatedMessages: associated, associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    func normalTextRowHeights() throws -> [String: String] {
        ChatHistoryModelHooks.install(.placeholder)
        let zone = DateSelectorUtil.chatDateFormatter.timeZone
        DateSelectorUtil.chatDateFormatter.timeZone = TimeZone(identifier: "UTC")
        defer { DateSelectorUtil.chatDateFormatter.timeZone = zone }
        var result: [String: String] = [:]
        try cardContext { _, peer, interaction in
            installLinkDetectingHooks()
            let long = String(repeating: "A longer message that wraps over several lines in the bubble. ", count: 6)
            let quoted = plainTextMessage(chat: peer, id: 5, text: "The message being replied to")
            let cases: [(String, Message)] = [
                ("short", plainTextMessage(chat: peer, text: "Hi")),
                ("oneLine", plainTextMessage(chat: peer, text: "A normal single line message")),
                ("long", plainTextMessage(chat: peer, text: long)),
                ("paragraphs", plainTextMessage(chat: peer, text: "First paragraph\n\nSecond paragraph\nThird line")),
                ("outgoing", plainTextMessage(chat: peer, text: "Outgoing reply", incoming: false)),
                ("reply", plainTextMessage(chat: peer, id: 2, text: "Replying here", replyTo: quoted)),
                ("replyLong", plainTextMessage(chat: peer, id: 3, text: long, replyTo: quoted))
            ]
            for (name, message) in cases {
                let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil), name)
                for width in [320, 460, 700] as [CGFloat] {
                    _ = item.makeSize(width, oldWidth: 0)
                    let frame = item.geometry?.bubbleFrame ?? .zero
                    result["\(name)@\(Int(width))"] = "\(item.height) \(Int(frame.width)) \(Int(item.geometry?.contentFrame.minY ?? -1))"
                }
            }
        }
        return result
    }

    func testNormalTextRowHeightsAreUnchanged() throws {
        let actual = try normalTextRowHeights()
        let report = actual.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        XCTAssertEqual(report, ChatCompactBodylessRowTests.expectedHeights, "HEIGHTS: " + report)
    }
}

extension ChatHistoryMediaModeTests {
    func expiredStoryMessage(chat: Peer, mention: Bool = false, incoming: Bool = true) -> Message {
        let storyId = StoryId(peerId: chat.id, id: 5)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? chat : nil, text: "", attributes: [],
                       media: [TelegramMediaStory(storyId: storyId, isMention: mention)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [storyId: CodableEntry(data: Data())])
    }

    func testAnExpiredSharedStoryIsATextRowWithOnlyTheExpiredStoryReplyHeader() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let message = expiredStoryMessage(chat: peer)
            XCTAssertTrue(message.isExpiredStory)
            XCTAssertTrue(ChatCompactTextEntry.eligible(cardEntry(message), interaction: interaction, context: context))
            XCTAssertFalse(ChatCompactTextEntry.eligible(cardEntry(expiredStoryMessage(chat: peer, mention: true)), interaction: interaction, context: context))
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertNil(item.body)
            XCTAssertTrue(item.compactReply?.model is ExpiredStoryReplyModel)
            let geometry = try XCTUnwrap(item.geometry)
            XCTAssertEqual(geometry.contentSize.height, 0)
            XCTAssertGreaterThan(geometry.bubbleFrame.height, item.compactReply?.model.size.height ?? .greatestFiniteMagnitude)
            XCTAssertGreaterThan(item.height, 0)
            let layout = try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0))
            XCTAssertNil(layout.body)
            let bubble = ChatLoomTextBubble.make(layout)
            XCTAssertTrue(bubble.hidesBody)
            XCTAssertTrue(bubble.extras.texts.filter { $0.role == .body }.isEmpty)
        }
    }

    func testARepliedToExpiredStoryStillShowsTheExpiredStoryHeaderForTheRepliedMessage() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let story = expiredStoryMessage(chat: peer)
            let reply = plainTextMessage(chat: peer, id: 2, text: "Replying", replyTo: story)
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(reply), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertTrue(item.compactReply?.model is ExpiredStoryReplyModel)
            XCTAssertNotNil(item.body)
        }
    }
}

enum ChatCompactBodylessRowTests {
    static let expectedHeights = "long@320=212.0 244 10; long@460=132.0 385 10; long@700=116.0 476 10; oneLine@320=52.0 204 10; oneLine@460=36.0 253 10; oneLine@700=36.0 253 10; outgoing@320=36.0 185 10; outgoing@460=36.0 185 10; outgoing@700=36.0 185 10; paragraphs@320=84.0 140 10; paragraphs@460=84.0 140 10; paragraphs@700=84.0 140 10; reply@320=82.0 222 56; reply@460=82.0 222 56; reply@700=82.0 222 56; replyLong@320=258.0 244 56; replyLong@460=178.0 385 56; replyLong@700=162.0 476 56; short@320=36.0 90 10; short@460=36.0 90 10; short@700=36.0 90 10"
}
