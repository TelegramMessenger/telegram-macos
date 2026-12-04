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
    private func reactionAttributes() -> [MessageAttribute] {
        [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)],
                                   recentPeers: [], topPeers: [])]
    }

    private func reactionFile(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                          attributes: attributes, alternativeRepresentations: [])
    }

    private func reactionEntry(_ message: Message, render: ChatItemRenderType = .bubble) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    func testOutgoingStickerWithSideReplyKeepsTimestampClearOfReactions() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let author = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
        let dimensions = PixelDimensions(width: 512, height: 288)
        let sticker = reactionFile(11, mime: "video/webm", attributes: [
            .Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: dimensions),
            .Video(duration: 2, size: dimensions, flags: [], preloadSize: nil, coverTime: nil, videoCodec: "vp9")
        ])
        let base = bubbleMessage(id: 6, flags: [], peer: peer, author: author, media: [sticker])
        var associated = SimpleDictionary<MessageId, Message>()
        associated[target.id] = target
        let reply = ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        func row(reacted: Bool) throws -> ChatCompactStickerItem {
            let message = Message(stableId: base.stableId, stableVersion: 0, id: base.id, globallyUniqueId: nil,
                                  groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: base.timestamp, flags: base.flags,
                                  tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "",
                                  attributes: [reply] + (reacted ? reactionAttributes() : []), media: [sticker], peers: base.peers,
                                  associatedMessages: associated, associatedMessageIds: [target.id], associatedMedia: [:],
                                  associatedThreadInfo: nil, associatedStories: [:])
            let item = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: reactionEntry(message),
                                                                interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            return item
        }
        let plain = try row(reacted: false)
        let reacted = try row(reacted: true)
        XCTAssertTrue(try XCTUnwrap(reacted.compactReply).model.isSideAccessory)
        XCTAssertFalse(reacted.isIncoming)
        let reaction = try XCTUnwrap(reacted.reactionsFrame)
        XCTAssertEqual(reacted.geometry.stamp, plain.geometry.stamp)
        XCTAssertLessThanOrEqual(reacted.geometry.stamp.maxY, reaction.minY)
        XCTAssertLessThanOrEqual(reaction.maxY, reacted.height)
    }

    func testMusicRoundAlbumAndLocationRowsShowTheirReactions() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let music = reactionFile(1, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        let round = reactionFile(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        for (media, name) in [(music as Media, "music"), (round as Media, "round")] {
            for render: ChatItemRenderType in [.bubble, .list] {
                let plain = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media]), render: render)
                let reacted = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttributes()), render: render)
                let base = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: plain, interaction: interaction, presentation: theme), "\(name) \(render)")
                let row = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: reacted, interaction: interaction, presentation: theme), "\(name) \(render)")
                XCTAssertNil(base.reactionsLayout)
                let layout = try XCTUnwrap(row.reactionsLayout, "\(name) \(render)")
                let frame = try XCTUnwrap(row.reactionsFrame, "\(name) \(render)")
                XCTAssertGreaterThanOrEqual(frame.minY, row.geometry.media.maxY, "\(name) \(render)")
                XCTAssertLessThanOrEqual(frame.maxY, row.height + 0.5, "\(name) \(render)")
                XCTAssertEqual(frame.size, layout.size)
                if name == "round", render == .bubble {
                    XCTAssertEqual(frame.minY - row.geometry.bubble.maxY, 4, accuracy: 0.5, "round bubble keeps the full-size inset")
                } else {
                    XCTAssertEqual(frame.minY - row.geometry.media.maxY, ChatCompactRowGeometry.reactionsInset, accuracy: 0.5, "\(name) \(render) inset")
                }
                XCTAssertGreaterThan(row.height, base.height, "\(name) \(render)")
            }
        }

        let info = MessageGroupInfo(stableId: 9)
        func albumMessage(_ id: Int32, attributes: [MessageAttribute]) -> Message {
            let file = reactionFile(Int64(id) + 10, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track \(id)", performer: "Band", waveform: nil), .FileName(fileName: "track\(id).mp3")])
            let message = bubbleMessage(id: id, flags: [.Incoming], peer: peer, author: peer, media: [file], attributes: attributes)
            return Message(stableId: message.stableId, stableVersion: 0, id: message.id, globallyUniqueId: nil, groupingKey: Int64(info.stableId), groupInfo: info,
                           threadId: nil, timestamp: message.timestamp, flags: message.flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                           author: peer, text: "", attributes: attributes, media: [file], peers: message.peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func album(_ reactions: Bool) -> ChatHistoryEntry {
            .groupedPhotos([albumMessage(20, attributes: reactions ? reactionAttributes() : []), albumMessage(21, attributes: [])].map { reactionEntry($0) }, groupInfo: info)
        }
        let plainAlbum = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(false), interaction: interaction, presentation: theme))
        let reactedAlbum = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(true), interaction: interaction, presentation: theme))
        XCTAssertNil(plainAlbum.reactionsLayout)
        XCTAssertNotNil(reactedAlbum.reactionsLayout)
        let albumFrame = try XCTUnwrap(reactedAlbum.reactionsFrame)
        XCTAssertGreaterThanOrEqual(albumFrame.minY, reactedAlbum.geometry.media.maxY)
        XCTAssertGreaterThan(reactedAlbum.height, plainAlbum.height)

        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let venue = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil))
        for (media, name) in [(map, "map"), (venue, "venue")] {
            let plain = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media]))
            let reacted = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttributes()))
            let base = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: plain, interaction: interaction, presentation: theme), name)
            let row = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: reacted, interaction: interaction, presentation: theme), name)
            _ = base.makeSize(460, oldWidth: 0)
            _ = row.makeSize(460, oldWidth: 0)
            XCTAssertNil(base.reactionsLayout)
            XCTAssertNotNil(row.reactionsLayout, name)
            let frame = try XCTUnwrap(row.reactionsFrame, name)
            XCTAssertGreaterThanOrEqual(frame.minY, row.geometry.content.maxY, name)
            XCTAssertLessThanOrEqual(frame.maxY, row.height + 0.5, name)
            XCTAssertGreaterThan(row.height, base.height, name)
            if name == "venue" {
                XCTAssertEqual(frame.minY - row.geometry.content.maxY, ChatCompactRowGeometry.reactionsInset, accuracy: 0.5, "venue inset")
            }
        }

        let voice = reactionFile(3, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let document = reactionFile(4, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        for (media, name) in [(voice as Media, "voice"), (document as Media, "file")] {
            let plain = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media]), render: .list)
            let reacted = reactionEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttributes()), render: .list)
            let base = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: plain, interaction: interaction, presentation: theme), name)
            let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: reacted, interaction: interaction, presentation: theme), name)
            XCTAssertGreaterThan(row.height, base.height, "list \(name)")
        }
    }
}
