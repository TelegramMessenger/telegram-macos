import TelegramCore
import TelegramMediaResources
import XCTest
@testable import TelegramMedia

final class AudioMetadataAndArtworkTests: XCTestCase {
    private func audio(_ title: String?, _ performer: String?, duration: Int = 10) -> TelegramMediaFileAttribute {
        .Audio(isVoice: false, duration: duration, title: title, performer: performer, waveform: nil)
    }

    func testSongExtensionAndTitleFallbacks() {
        for (mime, name, exp) in [("audio/x-m4a", "song.mp3", "m4a"), ("audio/mp4", "song.ogg", "mp4"), ("audio/m4a-mp4", nil, "m4a"), ("audio/mpeg", "song.flac", "flac"), ("audio/mpeg", "song", ""), ("audio/mpeg", nil, "mp3")] as [(String, String?, String)] {
            XCTAssertEqual(APSongItem.fileExtension(mimeType: mime, fileName: name), exp)
        }
        let first = APSongItem.musicTitles(makeTestFile(mimeType: "audio/mpeg", attributes: [audio("Song", "Band"), audio("Other", "Other")]))
        XCTAssertEqual(first.song, "Song"); XCTAssertEqual(first.performer, "Band")
        let untitled = APSongItem.musicTitles(makeTestFile(mimeType: "audio/mpeg", attributes: [audio(nil, "Band")]))
        XCTAssertFalse(untitled.song.isEmpty); XCTAssertNotEqual(untitled.song, "Band"); XCTAssertEqual(untitled.performer, "Band")
        let named = APSongItem.musicTitles(makeTestFile(mimeType: "audio/mpeg", attributes: [audio("Song", nil), .FileName(fileName: "track.mp3")]))
        XCTAssertEqual(named.song, "Song"); XCTAssertEqual(named.performer, "track.mp3")
        let bare = APSongItem.musicTitles(makeTestFile(mimeType: "audio/mpeg"))
        XCTAssertEqual(bare.song, ""); XCTAssertFalse(bare.performer.isEmpty); XCTAssertNotEqual(bare.performer, untitled.song)
    }

    func testChatQueuesKeepMusicAndVoiceMessagesApart() {
        let music = makeTestFile(mimeType: "audio/mpeg", attributes: [audio("Song", "Band")])
        let voice = makeTestFile(mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: nil)])
        let round = makeTestFile(mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual([music, voice, round].map { APPlaylistSource.queues($0, voice: false) }, [true, false, false])
        XCTAssertEqual([music, voice, round].map { APPlaylistSource.queues($0, voice: true) }, [false, true, true])
    }

    func testMusicArtworkSelectionAndMessageReference() throws {
        let previewRes = LocalFileMediaResource(fileId: 99)
        let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 80, height: 80), resource: previewRes, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        XCTAssertEqual(try XCTUnwrap(peerMediaMusicArtworkResource(makeTestFile(id: 10, mimeType: "audio/ogg", preview: [preview]))).id, previewRes.id)

        let mp3 = makeTestFile(id: 10, mimeType: "audio/mpeg", attributes: [audio("Song", "Artist", duration: 180)])
        let external = try XCTUnwrap(peerMediaMusicArtworkResource(mp3) as? ExternalMusicAlbumArtResource)
        XCTAssertEqual(external.title, "Song"); XCTAssertEqual(external.performer, "Artist"); XCTAssertTrue(external.isThumbnail)
        XCTAssertNil(peerMediaMusicArtworkResource(makeTestFile(id: 10, mimeType: "audio/ogg", attributes: [audio("Voice", "Speaker", duration: 12)])))

        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [], tags: [.music], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [mp3], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        guard case let .message(_, cover) = peerMediaMusicArtworkReference(mp3, message: EngineMessage(message), resource: external) else { return XCTFail() }
        let rep = try XCTUnwrap(cover.previewRepresentations.first)
        XCTAssertEqual(rep.resource.id, external.id); XCTAssertEqual(rep.dimensions, PixelDimensions(width: 40, height: 40)); XCTAssertEqual(cover.resource.id, mp3.resource.id)
    }
}
