import XCTest
import Postbox
import TelegramCore
import TelegramMediaResources
import TGUIKit
@testable import AudioPlayerCore

final class PeerMediaMusicArtworkTests: XCTestCase {
    private func file(mimeType: String, preview: [TelegramMediaImageRepresentation] = [], attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: 0, id: 10),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: 10),
            previewRepresentations: preview,
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: 1024,
            attributes: attributes,
            alternativeRepresentations: []
        )
    }

    func testPrefersEmbeddedPreviewRepresentation() throws {
        let previewResource = LocalFileMediaResource(fileId: 99)
        let preview = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 80, height: 80),
            resource: previewResource,
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        let track = file(mimeType: "audio/ogg", preview: [preview])
        let resource = try XCTUnwrap(peerMediaMusicArtworkResource(track))
        XCTAssertEqual(resource.id, previewResource.id)
    }

    func testBuildsExternalArtworkForNonOggAndSkipsOgg() throws {
        let mp3 = file(mimeType: "audio/mpeg", attributes: [
            .Audio(isVoice: false, duration: 180, title: "Song", performer: "Artist", waveform: nil),
        ])
        let external = try XCTUnwrap(peerMediaMusicArtworkResource(mp3) as? ExternalMusicAlbumArtResource)
        XCTAssertEqual(external.title, "Song")
        XCTAssertEqual(external.performer, "Artist")
        XCTAssertTrue(external.isThumbnail)

        let ogg = file(mimeType: "audio/ogg", attributes: [
            .Audio(isVoice: false, duration: 12, title: "Voice", performer: "Speaker", waveform: nil),
        ])
        XCTAssertNil(peerMediaMusicArtworkResource(ogg))
    }

    func testReferenceWrapsArtworkResourceAtIconSize() throws {
        let track = file(mimeType: "audio/mpeg", attributes: [
            .Audio(isVoice: false, duration: 180, title: "Song", performer: "Artist", waveform: nil),
        ])
        let resource = try XCTUnwrap(peerMediaMusicArtworkResource(track))
        let message = Message(
            stableId: 1,
            stableVersion: 0,
            id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 1),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1_700_000_000,
            flags: [],
            tags: [.music],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: [],
            media: [track],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
        let reference = peerMediaMusicArtworkReference(track, message: message, resource: resource)
        guard case let .message(_, cover) = reference else {
            return XCTFail("Expected a message file reference")
        }
        let representation = try XCTUnwrap(cover.previewRepresentations.first)
        XCTAssertEqual(representation.resource.id, resource.id)
        XCTAssertEqual(representation.dimensions.width, Int32(PeerMediaIconSize.width))
        XCTAssertEqual(representation.dimensions.height, Int32(PeerMediaIconSize.height))
        XCTAssertEqual(cover.resource.id, track.resource.id)
    }
}
