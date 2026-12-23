import Foundation
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func bubbleMessage(id: Int32 = 1, namespace: Int32 = Namespaces.Message.Cloud, flags: MessageFlags, peer: TelegramUser,
                       author: TelegramUser, media: [Media], attributes: [MessageAttribute] = [], forwardInfo: MessageForwardInfo? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        peers[author.id] = author
        return makeChatTestMessage(
            stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: namespace, id: id), timestamp: 1_800_000_000,
            flags: flags, forwardInfo: forwardInfo, author: author, attributes: attributes, media: media, peers: peers
        )
    }

    private func protectedMessage(_ id: Int32, peer: TelegramUser, media: Media, protected: Bool, group: MessageGroupInfo? = nil) -> Message {
        makeChatTestMessage(
            stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
            groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: 1_800_000_000,
            flags: protected ? [.Incoming, .CopyProtected] : [.Incoming], author: peer, media: [media], peers: SimpleDictionary([peer.id: peer])
        )
    }

    func testProtectionRuleAndCopyProtectedMediaRows() throws {
        installPreviewHooks()
        try cardContext { _, peer, interaction in
            let plain = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1)
            XCTAssertFalse(ChatCompactRowHelpers.mediaProtected(plain, cachedData: nil))
            XCTAssertTrue(ChatCompactRowHelpers.mediaProtected(plain.withUpdatedFlags(.CopyProtected), cachedData: nil))

            let size = CGSize(width: 460, height: 0)
            let round = localTestFile(90, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let zip = localTestFile(5, mime: "application/zip", attributes: [.FileName(fileName: "report.zip")])
            let doc = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_910_001), resource: LocalFileMediaResource(fileId: 9_910_001), mimeType: "application/pdf", size: 1000, attributes: [.FileName(fileName: "report.pdf")])
            let game = TelegramMediaGame(gameId: 9_910_010, accessHash: 1, name: "docgame", title: "Doc Game", description: "A game with a document", image: nil, file: doc)

            for protected in [false, true] {
                let photo = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: bubbleTestEntry(protectedMessage(1, peer: peer, media: localTestPhoto(1), protected: protected)), interaction: interaction, presentation: theme))
                XCTAssertTrue(photo.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "photo \(protected)")

                let albumInfo = MessageGroupInfo(stableId: 5)
                let album = ChatHistoryEntry.groupedPhotos([2, 3].map { bubbleTestEntry(protectedMessage(Int32($0), peer: peer, media: localTestPhoto(Int64($0)), protected: protected, group: albumInfo)) }, groupInfo: albumInfo)
                let grouped = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: album, interaction: interaction, presentation: theme))
                XCTAssertEqual(grouped.visualCells.count, 2)
                XCTAssertTrue(grouped.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "album \(protected)")

                let circle = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(protectedMessage(4, peer: peer, media: round, protected: protected)), interaction: interaction, presentation: theme))
                XCTAssertEqual(circle.parameters.isProtected, protected, "round \(protected)")

                let attachment = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: bubbleTestEntry(protectedMessage(5, peer: peer, media: zip, protected: protected)), interaction: interaction, presentation: theme))
                let label = try XCTUnwrap(attachment.finderLabel)
                XCTAssertEqual(label.linkRuns.contains { ($0.value as? String)?.hasSuffix("finder") == true }, !protected, "finder \(protected)")
                XCTAssertEqual(attachment.parameters.isProtected, protected)

                let fileInfo = MessageGroupInfo(stableId: 9)
                let files = [41, 42].map { id in
                    bubbleTestEntry(protectedMessage(Int32(id), peer: peer, media: localTestFile(Int64(id), mime: "application/pdf", attributes: [.FileName(fileName: "report\(id).pdf")]), protected: protected, group: fileInfo))
                }
                let fileAlbum = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: .groupedPhotos(files, groupInfo: fileInfo), interaction: interaction, presentation: theme), "file album \(protected)")
                XCTAssertEqual(fileAlbum.visualCells.count, 2)
                XCTAssertTrue(fileAlbum.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "file album \(protected)")

                let textItem = try XCTUnwrap(ChatCompactTextItem(size, entry: cardEntry(protectedMessage(6, peer: peer, media: game, protected: protected)), interaction: interaction, presentation: theme, channelCommentButton: nil))
                _ = textItem.makeSize(460, oldWidth: 0)
                let layout = try XCTUnwrap(textItem.webpageLayout as? WPMediaLayout, "game \(protected)")
                let params = try XCTUnwrap(layout.parameters as? ChatFileLayoutParameters)
                XCTAssertEqual(params.isCopyProtected, protected)
                XCTAssertEqual(params.isProtected, protected)
            }
        }
    }

    func testSecretChatMediaAndCloudViewTimerProtection() throws {
        try cardContext { context, regular, cloudInteraction in
            let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
            let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            let interaction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
            let size = CGSize(width: 460, height: 0)
            let peers = SimpleDictionary<PeerId, Peer>([secretId: secret, regular.id: regular])
            func secretEntry(id: Int32 = 1, media: Media, attributes: [MessageAttribute] = [], incoming: Bool = true) -> (Message, ChatHistoryEntry) {
                let msg = makeChatTestMessage(
                    stableId: UInt32(id), id: MessageId(peerId: secretId, namespace: incoming ? Namespaces.Message.SecretIncoming : Namespaces.Message.Local, id: id),
                    timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], author: incoming ? regular : nil, attributes: attributes, media: [media], peers: peers
                )
                return (msg, bubbleTestEntry(msg))
            }

            let video = localTestFile(3, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let doc = localTestFile(4, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
            let voice = localTestFile(5, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
            let round = localTestFile(6, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let music = localTestFile(7, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            let sticker = localTestFile(8, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
            let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)

            XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: secretEntry(media: localTestPhoto(1)).1, interaction: interaction, presentation: theme), "photo")
            let (timedMsg, timedEntry) = secretEntry(media: localTestPhoto(2), attributes: [AutoremoveTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)])
            XCTAssertTrue(timedMsg.containsSecretMedia)
            let timed = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: timedEntry, interaction: interaction, presentation: theme), "timed photo")
            XCTAssertTrue(timed.visualCells.allSatisfy { $0.parameters.isProtected })
            XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: secretEntry(media: video).1, interaction: interaction, presentation: theme), "video")
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: secretEntry(media: doc).1, interaction: interaction, presentation: theme), "file")
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: secretEntry(media: voice).1, interaction: interaction, presentation: theme), "voice")
            XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: secretEntry(media: round).1, interaction: interaction, presentation: theme), "round")
            XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: secretEntry(media: music).1, interaction: interaction, presentation: theme), "music")
            XCTAssertNotNil(ChatCompactStickerItem.make(size, entry: secretEntry(media: sticker).1, interaction: interaction, presentation: theme), "sticker")
            XCTAssertNotNil(ChatCompactLocationItem.make(size, entry: secretEntry(media: map).1, interaction: interaction, presentation: theme), "map")
            XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: secretEntry(id: 2, media: localTestPhoto(9), incoming: false).1, interaction: interaction, presentation: theme), "outgoing photo")

            let animated = localTestFile(10, mime: "application/x-tgsticker", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")])
            let animEntry = secretEntry(media: animated).1
            XCTAssertNil(ChatCompactStickerItem.make(size, entry: animEntry, interaction: interaction, presentation: theme))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: animEntry, interaction: interaction, presentation: theme))

            let viewTimed = bubbleMessage(flags: [.Incoming], peer: regular, author: regular, media: [localTestPhoto(11)], attributes: [AutoremoveTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)])
            XCTAssertTrue(viewTimed.containsSecretMedia)
            let row = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: bubbleTestEntry(viewTimed), interaction: cloudInteraction, presentation: theme))
            XCTAssertTrue(row.visualCells.allSatisfy { $0.parameters.isProtected })
            XCTAssertFalse(ChatCompactChrome.hidesSecretMediaTimer(viewTimed))

            let selfDestruct = bubbleMessage(flags: [.Incoming], peer: regular, author: regular, media: [localTestPhoto(12)], attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)])
            XCTAssertTrue(ChatCompactChrome.hidesSecretMediaTimer(selfDestruct))
            XCTAssertNil(ChatCompactMediaItem.make(size, entry: bubbleTestEntry(selfDestruct), interaction: cloudInteraction, presentation: theme))
        }
    }

    func testLockdownRestrictedStickerIsADrawnPlaceholderWithoutAPlayer() throws {
        applyMacEnglishStrings()
        let defaults = UserDefaults.standard
        let keys = ["lockdown_mode_enabled", "lockdown_mode_rule_media"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(true, forKey: keys[0])
        defaults.set("ask", forKey: keys[1])
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        try cardContext { _, peer, interaction in
            let file = localTestFile(21, mime: "application/x-tgsticker", attributes: [
                .Sticker(displayText: "\u{1F600}", packReference: nil, maskData: nil),
                .ImageSize(size: PixelDimensions(width: 512, height: 512)), .FileName(fileName: "sticker.tgs")
            ])
            let message = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [file])
            XCTAssertTrue(LockdownContentPolicy.restricts(message))
            let item = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme))
            XCTAssertTrue(item.isLockdownPlaceholder)
            XCTAssertFalse(item.drawnStickerPlays)
            XCTAssertNil(item.staticSticker)
            _ = item.makeSize(460, oldWidth: 0)
            let drawn = item.drawnSticker(textOffset: 0)
            XCTAssertFalse(drawn.hostsMedia)
            let placeholder = try XCTUnwrap(drawn.parts.first { $0.suffix == "lk" })
            guard case let .box(index) = placeholder.slot else { return XCTFail("placeholder text sits in its box") }
            XCTAssertEqual(drawn.boxes[index].frame, item.geometry.content)
            let spoken = try XCTUnwrap(item.lockdownPlaceholderAccessibility)
            XCTAssertTrue(spoken.contains("\u{1F600}"))
            XCTAssertTrue((item.accessibilityValue ?? "").hasSuffix(spoken))
        }
    }
}
