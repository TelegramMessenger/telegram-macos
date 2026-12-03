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
    func testMusicAlbumKeepsItsCaptionAndReplyHeaderInBubbleAndListMode() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let info = MessageGroupInfo(stableId: 31)
        let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
        func trackMessage(_ id: Int32, text: String, reply: Bool) -> Message {
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(id)), partialReference: nil, resource: LocalFileMediaResource(fileId: Int64(id)),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 4096,
                                         attributes: [.Audio(isVoice: false, duration: 150, title: "Track \(id)", performer: "Band", waveform: nil), .FileName(fileName: "track\(id).mp3")],
                                         alternativeRepresentations: [])
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            var associated = SimpleDictionary<MessageId, Message>()
            var attributes: [MessageAttribute] = []
            if reply {
                attributes.append(ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                associated[target.id] = target
            }
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                           groupingKey: Int64(info.stableId), groupInfo: info, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [],
                           localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes, media: [file], peers: peers,
                           associatedMessages: associated, associatedMessageIds: reply ? [target.id] : [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func album(caption: Bool, reply: Bool, render: ChatItemRenderType) -> ChatHistoryEntry {
            let messages = [trackMessage(20, text: "", reply: reply), trackMessage(21, text: caption ? "A caption under the album" : "", reply: false)]
            return .groupedPhotos(messages.map { message in
                .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            }, groupInfo: info)
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            let plain = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(caption: false, reply: false, render: render), interaction: interaction, presentation: theme), "plain \(render)")
            XCTAssertNil(plain.caption)
            XCTAssertNil(plain.compactReply)
            let captioned = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(caption: true, reply: false, render: render), interaction: interaction, presentation: theme), "caption \(render)")
            let text = try XCTUnwrap(captioned.caption, "caption \(render)")
            let frame = try XCTUnwrap(captioned.geometry.caption, "caption \(render)")
            XCTAssertEqual(text.attributedString.string, "A caption under the album")
            XCTAssertGreaterThanOrEqual(frame.minY, captioned.geometry.media.maxY, "caption \(render)")
            XCTAssertGreaterThan(captioned.height, plain.height, "caption \(render)")
            let replied = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(caption: false, reply: true, render: render), interaction: interaction, presentation: theme), "reply \(render)")
            XCTAssertNotNil(replied.compactReply, "reply \(render)")
            XCTAssertGreaterThan(replied.height, plain.height, "reply \(render)")
        }
    }

    func testFileAlbumKeepsOneCaptionUnderEachCaptionedFileAndASingleCaptionAtTheBottom() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let info = MessageGroupInfo(stableId: 41)
        func track(_ id: Int32, text: String) -> Message {
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(id)), partialReference: nil, resource: LocalFileMediaResource(fileId: Int64(id)),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: 4096,
                                         attributes: [.FileName(fileName: "report\(id).pdf")], alternativeRepresentations: [])
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                           groupingKey: Int64(info.stableId), groupInfo: info, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [],
                           localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: [], media: [file], peers: peers,
                           associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func album(_ texts: [String], _ render: ChatItemRenderType) -> ChatHistoryEntry {
            .groupedPhotos(texts.enumerated().map { index, text in
                let message = track(Int32(30 + index), text: text)
                return .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            }, groupInfo: info)
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            let plain = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(["", "", ""], render), interaction: interaction, presentation: theme), "plain \(render)")
            XCTAssertTrue(plain.captions.isEmpty)
            let single = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(["", "", "Only caption"], render), interaction: interaction, presentation: theme), "single \(render)")
            XCTAssertEqual(single.captions.count, 1)
            XCTAssertFalse(single.inlineCaptions)
            XCTAssertTrue(single.menuCaption(for: nil) === single.caption)
            XCTAssertTrue(single.menuCaption(for: single.messages[2]) === single.caption)
            XCTAssertNil(single.menuCaption(for: single.messages[0]))
            let captionFrame = try XCTUnwrap(single.geometry.caption)
            XCTAssertGreaterThanOrEqual(captionFrame.minY, single.geometry.media.maxY - 0.5, "the single caption is at the bottom")
            let two = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(["First caption", "", "Third caption"], render), interaction: interaction, presentation: theme), "two \(render)")
            XCTAssertEqual(two.captions.count, 2)
            XCTAssertTrue(two.menuCaption(for: two.messages[0]) === two.captions[0].host)
            XCTAssertNil(two.menuCaption(for: two.messages[1]))
            XCTAssertTrue(two.menuCaption(for: two.messages[2]) === two.captions[1].host)
            XCTAssertTrue(two.inlineCaptions)
            XCTAssertNil(two.geometry.caption)
            XCTAssertEqual(two.trackFrames.count, 3)
            XCTAssertEqual(two.captionFrames.count, 2)
            XCTAssertGreaterThanOrEqual(two.captionFrames[0].minY, two.trackFrames[0].maxY - 0.5, "the first caption sits under its own file")
            XCTAssertLessThanOrEqual(two.captionFrames[0].maxY, two.trackFrames[1].minY + 0.5, "and above the next file")
            XCTAssertGreaterThanOrEqual(two.captionFrames[1].minY, two.trackFrames[2].maxY - 0.5, "the last caption sits under the last file")
            XCTAssertGreaterThan(two.height, plain.height)
            XCTAssertEqual(two.message(at: CGPoint(x: two.geometry.media.minX + 5, y: two.geometry.media.minY + two.trackFrames[2].midY))?.id, two.messages[2].id)
        }
        let first = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(["a", "", ""], .bubble), interaction: interaction, presentation: theme))
        XCTAssertEqual(first.messages.count, 3)
        XCTAssertEqual(ChatLoomRefusedRows.version(first), first.messages.reduce(0) { $0 &* 31 &+ Int($1.stableVersion) &+ Int(truncatingIfNeeded: $1.id.id) },
                       "an album's refusal version covers all of its messages")
    }
}
