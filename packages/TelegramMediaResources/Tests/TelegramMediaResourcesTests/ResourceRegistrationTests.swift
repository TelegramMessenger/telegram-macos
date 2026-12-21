import AppKit
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramMediaResources
import XCTest

final class ResourceRegistrationTests: XCTestCase {
    func testRegisteredResourcesDecodeAfterRepeatedRegistration() throws {
        registerTelegramMediaResources(); registerTelegramMediaResources()
        let resources: [any TelegramMediaResource] = [
            VideoLibraryMediaResource(decoder: PostboxDecoder(buffer: MemoryBuffer())),
            LocalFileVideoMediaResource(randomId: 1, path: "/sample.mov"),
            LocalFileGifMediaResource(randomId: 2, path: "/sample.gif"),
            LottieSoundMediaResource(decoder: PostboxDecoder(buffer: MemoryBuffer())),
            LocalFileArchiveMediaResource(randomId: 4, path: "/sample.zip"),
            ExternalMusicAlbumArtResource(title: "Title", performer: "Performer", isThumbnail: true),
            LocalBundleResource(name: "sample", ext: "png", resize: false),
        ]

        for resource in resources {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(resource)
            let decoder = PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
            let decoded = try XCTUnwrap(decoder.decodeRootObject() as? any TelegramMediaResource)
            XCTAssertEqual(String(reflecting: type(of: decoded)), String(reflecting: type(of: resource)))
            XCTAssertEqual(decoded.id, resource.id)
        }
    }

    func testLocalBundleResourceIdDistinguishesColorAndResize() {
        let light = LocalBundleResource(name: "Icon_General", ext: "png", color: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1), resize: true)
        let dark = LocalBundleResource(name: "Icon_General", ext: "png", color: NSColor(srgbRed: 0.7, green: 0.8, blue: 0.9, alpha: 1), resize: true)
        let unresized = LocalBundleResource(name: "Icon_General", ext: "png", color: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1), resize: false)
        let untinted = LocalBundleResource(name: "Icon_General", ext: "png", color: nil, resize: true)
        XCTAssertNotEqual(light.id, dark.id)
        XCTAssertFalse(light.isEqual(to: dark))
        XCTAssertNotEqual(light.id, unresized.id)
        XCTAssertFalse(light.isEqual(to: unresized))
        XCTAssertNotEqual(light.id, untinted.id)
        XCTAssertFalse(light.isEqual(to: untinted))
    }

    func testMapSnapshotFailureCompletesInsteadOfHangingAndEncodesJPEG() throws {
        let resource = MapSnapshotMediaResource(latitude: 25.2, longitude: 55.27, width: 100, height: 100, zoom: 14)
        let failedCompleted = expectation(description: "map snapshot failure completes")
        var emitted = false
        let disposable = fetchMapSnapshotResource(resource: resource) { _, completion in
            DispatchQueue.global().async {
                completion(nil, NSError(domain: "test", code: 1))
            }
            return {}
        }.start(next: { _ in
            emitted = true
        }, completed: {
            failedCompleted.fulfill()
        })
        wait(for: [failedCompleted], timeout: 5)
        disposable.dispose()
        XCTAssertFalse(emitted)

        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: NSSize(width: 8, height: 8))
        let jpeg = try XCTUnwrap(encodeMapSnapshotJPEG(image)); XCTAssertGreaterThan(jpeg.count, 2); XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8])
    }

    func testFileAndImageLocationsUseTheMessagePeer() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(7))
        let user: Peer = TelegramGroup(id: peerId, title: "G", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        func message(_ namespace: MessageId.Namespace) -> Message {
            Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: namespace, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: .init([peerId: user]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
        let cloud = MessageReference(message(Namespaces.Message.Cloud)), local = MessageReference(message(Namespaces.Message.Local))
        XCTAssertEqual(FileMediaReference.message(message: cloud, media: file).userLocation, .peer(peerId)); XCTAssertEqual(ImageMediaReference.message(message: cloud, media: photo).userLocation, .peer(peerId))
        XCTAssertEqual(FileMediaReference.message(message: local, media: file).userLocation, .other); XCTAssertEqual(ImageMediaReference.message(message: local, media: photo).userLocation, .other)
        XCTAssertEqual(FileMediaReference.standalone(media: file).userLocation, .other); XCTAssertEqual(ImageMediaReference.standalone(media: photo).userLocation, .other)
    }
}
