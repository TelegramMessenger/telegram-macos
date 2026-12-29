import Colors
import Foundation
import TelegramCore
@testable import TelegramMediaResources
import XCTest

final class ResourceRegistrationTests: XCTestCase {
    func testAnExportedAnimationIsWrittenOnceToAnOwnedDirectory() throws {
        let name = UUID().uuidString
        let ext = "tgs-\(name)"
        let bytes = Data(repeating: 1, count: 2 * 1024 * 1024)
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            XCTAssertNotNil(LocalBundleResources.export(name: name, ext: ext, data: bytes))
        }
        let path = try XCTUnwrap(LocalBundleResources.export(name: name, ext: ext, data: bytes))
        let url = URL(fileURLWithPath: path)
        let exports = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == ext }
        addTeardownBlock {
            try exports.forEach(FileManager.default.removeItem(at:))
        }
        XCTAssertEqual(exports.map(\.lastPathComponent), [url.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(LocalBundleResources.export(name: name, ext: ext, data: Data([3])), path)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testRegisteredResourcesDecodeAfterRepeatedRegistration() throws {
        registerTelegramMediaResources(); registerTelegramMediaResources()
        let resources: [(any TelegramMediaResource, String)] = [
            (VideoLibraryMediaResource(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer())), "vi-"),
            (LocalFileVideoMediaResource(randomId: -1, path: "/sample.mov"), "lmov--1"),
            (LocalFileGifMediaResource(randomId: 2, path: "/sample.gif"), "lgif-2"),
            (LottieSoundMediaResource(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer())), "lottie-sound-0"),
            (LocalFileArchiveMediaResource(randomId: 4, path: "/sample.zip"), "larchive-4"),
            (LocalFileArchiveMediaResource(randomId: 5, path: "/staging", isStagingDirectory: true), "larchive-5"),
            (ExternalMusicAlbumArtResource(title: "A/B", performer: "C/D", isThumbnail: true), "ext-album-art-thump-A_B-C_D"),
            (LocalBundleResource(name: "sample", ext: "png", resize: false), "local-bundle-sample-png-nr"),
        ]

        for (resource, key) in resources {
            XCTAssertEqual(resource.id.stringRepresentation, key)
            let encoder = EnginePostboxEncoder()
            encoder.encodeRootObject(resource)
            let decoder = EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset())
            let decoded = try XCTUnwrap(decoder.decodeRootObject() as? any TelegramMediaResource)
            XCTAssertEqual(String(reflecting: type(of: decoded)), String(reflecting: type(of: resource)))
            XCTAssertEqual(decoded.id, resource.id)
            XCTAssertEqual((decoded as? LocalFileArchiveMediaResource)?.isStagingDirectory, (resource as? LocalFileArchiveMediaResource)?.isStagingDirectory)
        }
    }

    func testTopicCacheKey() {
        let topic = ForumTopicIconResource(title: "Topic", bgColors: [], strokeColors: [], iconColor: 1)
        XCTAssertEqual(topic.id.stringRepresentation, "forum-topic-icon-Topic-[]-[]")
    }

    func testLocalBundleResourceIdDistinguishesColorAndResize() {
        let light = LocalBundleResource(name: "Icon_General", ext: "png", color: PlatformColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1), resize: true)
        let dark = LocalBundleResource(name: "Icon_General", ext: "png", color: PlatformColor(red: 0.7, green: 0.8, blue: 0.9, alpha: 1), resize: true)
        let unresized = LocalBundleResource(name: "Icon_General", ext: "png", color: PlatformColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1), resize: false)
        let untinted = LocalBundleResource(name: "Icon_General", ext: "png", color: nil, resize: true)
        XCTAssertNotEqual(light.id, dark.id)
        XCTAssertFalse(light.isEqual(to: dark))
        XCTAssertNotEqual(light.id, unresized.id)
        XCTAssertFalse(light.isEqual(to: unresized))
        XCTAssertNotEqual(light.id, untinted.id)
        XCTAssertFalse(light.isEqual(to: untinted))
    }

    func testFileAndImageLocationsUseTheMessagePeer() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(7))
        let user: EngineRawPeer = TelegramGroup(id: peerId, title: "G", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        func message(_ namespace: EngineMessage.Id.Namespace) -> EngineRawMessage {
            EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: .init([peerId: user]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
        let cloud = MessageReference(message(Namespaces.Message.Cloud)), local = MessageReference(message(Namespaces.Message.Local))
        XCTAssertEqual(FileMediaReference.message(message: cloud, media: file).userLocation, .peer(peerId)); XCTAssertEqual(ImageMediaReference.message(message: cloud, media: photo).userLocation, .peer(peerId))
        XCTAssertEqual(FileMediaReference.message(message: local, media: file).userLocation, .other); XCTAssertEqual(ImageMediaReference.message(message: local, media: photo).userLocation, .other)
        XCTAssertEqual(FileMediaReference.standalone(media: file).userLocation, .other); XCTAssertEqual(ImageMediaReference.standalone(media: photo).userLocation, .other)
    }
}
