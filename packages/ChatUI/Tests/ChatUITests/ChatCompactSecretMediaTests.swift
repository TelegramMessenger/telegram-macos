import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private struct SecretFixture {
        let context: MediaModeTestContext
        let secret: TelegramSecretChat
        let regular: TelegramUser
        let interaction: ChatInteraction
    }

    private func secretFixture(_ test: ChatHistoryMediaModeTests) throws -> SecretFixture {
        let context = try test.sharedCardAccount()
        let regular = test.user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
        let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let interaction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
        return SecretFixture(context: context, secret: secret, regular: regular, interaction: interaction)
    }

    private func secretMessage(_ fixture: SecretFixture, id: Int32 = 1, media: Media, attributes: [MessageAttribute] = [], incoming: Bool = true) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[fixture.secret.id] = fixture.secret
        peers[fixture.regular.id] = fixture.regular
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: fixture.secret.id, namespace: incoming ? Namespaces.Message.SecretIncoming : Namespaces.Message.Local, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                       flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                       author: incoming ? fixture.regular : nil, text: "", attributes: attributes, media: [media], peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func secretEntry(_ message: Message) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    private func photo(_ id: Int64) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id),
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation],
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                          attributes: attributes, alternativeRepresentations: [])
    }

    func testSecretChatMediaKeepsItsRowsInsteadOfSummaryBubbles() throws {
        let fixture = try secretFixture(self)
        let size = CGSize(width: 460, height: 0)
        let interaction = fixture.interaction

        let plain = secretEntry(secretMessage(fixture, media: photo(1)))
        XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: plain, interaction: interaction, presentation: theme), "photo")

        let timedMessage = secretMessage(fixture, media: photo(2), attributes: [AutoremoveTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)])
        XCTAssertTrue(timedMessage.containsSecretMedia)
        let timed = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: secretEntry(timedMessage), interaction: interaction, presentation: theme), "timed photo")
        XCTAssertTrue(timed.visualCells.allSatisfy { $0.parameters.isProtected })

        let video = file(3, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: secretEntry(secretMessage(fixture, media: video)), interaction: interaction, presentation: theme), "video")

        let document = file(4, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: secretEntry(secretMessage(fixture, media: document)), interaction: interaction, presentation: theme), "file")

        let voice = file(5, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: secretEntry(secretMessage(fixture, media: voice)), interaction: interaction, presentation: theme), "voice")

        let round = file(6, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: secretEntry(secretMessage(fixture, media: round)), interaction: interaction, presentation: theme), "round")

        let music = file(7, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: secretEntry(secretMessage(fixture, media: music)), interaction: interaction, presentation: theme), "music")

        let sticker = file(8, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        XCTAssertNotNil(ChatCompactStickerItem.make(size, entry: secretEntry(secretMessage(fixture, media: sticker)), interaction: interaction, presentation: theme), "sticker")

        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertNotNil(ChatCompactLocationItem.make(size, entry: secretEntry(secretMessage(fixture, media: map)), interaction: interaction, presentation: theme), "map")

        let outgoing = secretEntry(secretMessage(fixture, id: 2, media: photo(9), incoming: false))
        XCTAssertNotNil(ChatCompactMediaItem.make(size, entry: outgoing, interaction: interaction, presentation: theme), "outgoing photo")
    }

    func testSecretChatAnimatedStickerWithoutPackIsAFile() throws {
        let fixture = try secretFixture(self)
        let size = CGSize(width: 460, height: 0)
        let animated = file(10, mime: "application/x-tgsticker", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")])
        let entry = secretEntry(secretMessage(fixture, media: animated))
        XCTAssertNil(ChatCompactStickerItem.make(size, entry: entry, interaction: fixture.interaction, presentation: theme))
        XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: entry, interaction: fixture.interaction, presentation: theme))
    }

    func testCloudChatMediaWithAMediaViewTimerDrawsAsAProtectedMediaRowLikeRelease() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [photo(11)],
                                    attributes: [AutoremoveTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)])
        XCTAssertTrue(message.containsSecretMedia)
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let row = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: secretEntry(message), interaction: interaction, presentation: theme),
                                "release draws a cloud photo with a view timer as a media row with the secret thumb")
        XCTAssertTrue(row.visualCells.allSatisfy { $0.parameters.isProtected })
        XCTAssertFalse(ChatCompactChrome.hidesSecretMediaTimer(message))
        let selfDestructing = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [photo(12)],
                                            attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)])
        XCTAssertTrue(ChatCompactChrome.hidesSecretMediaTimer(selfDestructing), "a cloud self-destructing photo stays a service line")
        XCTAssertNil(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: secretEntry(selfDestructing), interaction: interaction, presentation: theme))
    }
}
