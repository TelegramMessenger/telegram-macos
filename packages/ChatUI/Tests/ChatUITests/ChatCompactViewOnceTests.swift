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
    func testCloudViewOnceVoiceMessagesAndRoundVideosKeepTheirRows() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let once: [MessageAttribute] = [AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)]
        func file(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                              attributes: attributes, alternativeRepresentations: [])
        }
        let voice = file(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let round = file(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let music = file(3, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        func entry(_ media: Media, attributes: [MessageAttribute]) -> ChatHistoryEntry {
            bubbleEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: attributes))
        }
        XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: entry(voice, attributes: once), interaction: interaction, presentation: theme), "view-once voice")
        XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: entry(round, attributes: once), interaction: interaction, presentation: theme), "view-once round")
        XCTAssertNil(ChatCompactMediaAudioItem.make(size, entry: entry(music, attributes: once), interaction: interaction, presentation: theme), "music is never view-once")
        XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: entry(voice, attributes: []), interaction: interaction, presentation: theme), "plain voice")
    }

    func testViewOnceRoundVideosNeverMountThePlayerOrTheUnblurredThumb() {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                                      attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])
        let once: [MessageAttribute] = [AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)]
        let viewOnce = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round], attributes: once)
        let plain = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round], attributes: [])
        XCTAssertTrue(ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(viewOnce))
        XCTAssertFalse(ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(plain))
        XCTAssertEqual(ChatLoomDrawnAudio.roundPlayerSource(viewOnce) { "player:1" }, "", "the player field is empty under a view-once spoiler")
        XCTAssertEqual(ChatLoomDrawnAudio.roundPlayerSource(plain) { "player:1" }, "player:1")
        XCTAssertFalse(ChatLoomDrawnAudioLive.mountsRoundPlayer(viewOnce), "hostedLayer refuses a view-once round")
        XCTAssertTrue(ChatLoomDrawnAudioLive.mountsRoundPlayer(plain))
    }
}
