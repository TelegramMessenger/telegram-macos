import Foundation
import LoomCore
import ImageDecodeXPC
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import LoomUI; import Colors; import FoundationUtils
import XCTest

final class StickerImageTests: XCTestCase {
    func testCachedStickerVariantsRenderTheirOwnBytes() throws {
        let postbox = try openFixturePostbox()
        let resources = StickerImageResources(cached: { postbox.mediaBox.cachedResourceRepresentation($0, representation: $1, complete: $2, fetch: $3, attemptSynchronously: $4) }, fetch: { fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: $0.userLocation, userContentType: $0.userContentType, reference: $0.stickerResourceReference($1)).start() })
        let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: .imageDecode, backend: helpers)
        helpers.handle("ImageDecodeService") { _, answer in
            var reply = ImageDecodeReply(width: 16, height: 16)
            (reply.pixelWidth, reply.pixelHeight, reply.rowBytes, reply.type) = (16, 16, 64, "public.png")
            reply.pixels = Data(repeating: 255, count: 1024)
            answer(.message(reply.message))
        }
        let previous = ImageDecodeClient.shared
        ImageDecodeClient.install(ImageDecodeClient { service })
        defer { ImageDecodeClient.install(previous) }

        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: 42, accessHash: 1, size: 1, fileReference: nil, fileName: nil)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 42), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
        let reference = FileMediaReference.standalone(media: file)
        let size = CGSize(width: 31, height: 27)
        let representations: [EngineRawCachedMediaResourceRepresentation] = [
            CachedStickerAJpegRepresentation(size: CGSize(width: 120, height: 120)),
            CachedAnimatedStickerRepresentation(thumb: true, size: size, frame: 2, isVideo: true),
        ]
        func store(_ resource: EngineRawMediaResource, as representation: EngineRawCachedMediaResourceRepresentation, byte: UInt8) {
            let saved = expectation(description: "Cached variant \(representation.uniqueId)")
            postbox.mediaBox.storeCachedResourceRepresentation(resource, representationId: representation.uniqueId, keepDuration: representation.keepDuration, data: Data([byte])) { _ in saved.fulfill() }
            wait(for: [saved], timeout: 5)
        }
        for (index, representation) in representations.enumerated() {
            store(resource, as: representation, byte: UInt8(index + 1))
        }
        let signals = [
            chatMessageSticker(resources: resources, file: reference, small: true, scale: 1.25, fetched: false),
            chatMessageAnimatedSticker(resources: resources, file: reference, small: true, scale: 1.25, size: size, thumbAtFrame: 2, isVideo: true),
        ]
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: CGSize(width: 43, height: 39), emptyColor: .fill(.init(red: 1, green: 0, blue: 0, alpha: 1)), mirror: true)
        for (index, signal) in signals.enumerated() {
            let transformation = try XCTUnwrap(awaitSignal(signal |> take(1)))
            XCTAssertTrue(transformation.data.fullSizeComplete)
            XCTAssertNil(transformation.data.thumbnailData)
            XCTAssertEqual(transformation.data.fullSizeData, Data([UInt8(index + 1)]))
            XCTAssertTrue(transformation.data.fullSizeIdentity?.contains(representations[index].uniqueId) == true)
            let image = transformation.execute(arguments, transformation.data)?.makeImage()
            XCTAssertEqual([image?.width, image?.height], [53, 48])
        }
        let preview = CloudDocumentMediaResource(datacenterId: 1, fileId: 43, accessHash: 1, size: 1, fileReference: nil, fileName: nil)
        let pendingFile = file.withUpdatedPreviewRepresentations([
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 16, height: 16), resource: preview, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ])
        let pending = FileMediaReference.standalone(media: pendingFile)
        store(preview, as: CachedStickerAJpegRepresentation(size: nil), byte: 3)
        let fittedSize = size.aspectFitted(CGSize(width: 60, height: 60))
        store(preview, as: CachedAnimatedStickerRepresentation(thumb: true, size: fittedSize, frame: 3), byte: 4)
        let progressive = [
            chatMessageSticker(resources: resources, file: pending, small: false, scale: 1.25, fetched: false),
            chatMessageAnimatedSticker(resources: resources, file: pending, small: false, scale: 1.25, size: size, thumbAtFrame: 3, isVideo: true),
        ]
        for (index, signal) in progressive.enumerated() {
            let transformation = try XCTUnwrap(awaitSignal(signal |> take(1)))
            XCTAssertFalse(transformation.data.fullSizeComplete)
            XCTAssertEqual(transformation.data.thumbnailData, Data([UInt8(index + 3)]))
            guard let image = transformation.execute(arguments, transformation.data)?.makeImage(),
                  let pixels = LoomImage(image, size: arguments.boundingSize).pixels,
                  pixels.width > 26, pixels.height > 24 else { return XCTFail("Expected a rendered thumbnail") }
            let center = (24 * pixels.width + 26) * 4
            let alpha = Int(pixels.premultipliedRGBA[center + 3])
            let green = Int(pixels.premultipliedRGBA[center + 1])
            XCTAssertGreaterThan(alpha * 10, 7 * 255)
            if index == 0 { XCTAssertGreaterThan(green * 10, 7 * alpha) }
            else { XCTAssertLessThan(green * 5, alpha) }
        }
        withExtendedLifetime(service) {}
    }

    func testStickerPackThumbnailIsFetchedThroughItsPack() throws {
        let pack = StickerPackReference.id(id: 7, accessHash: 8)
        let thumbnail = CloudStickerPackThumbnailMediaResource(datacenterId: 1, thumbVersion: 3, volumeId: nil, localId: nil)
        XCTAssertEqual(try fetchedReferences(of: thumbnail, in: pack), ["stickerPackThumbnail"])
    }

    func testStickerIsFetchedThroughItsMedia() throws {
        let pack = StickerPackReference.id(id: 7, accessHash: 8)
        let sticker = CloudDocumentMediaResource(datacenterId: 1, fileId: 43, accessHash: 1, size: 1, fileReference: nil, fileName: nil)
        XCTAssertEqual(try fetchedReferences(of: sticker, in: pack), ["media"])
    }

    func testBuiltInStatusReferencesIgnoreAccessHash() {
        for id: Int64 in [773947703670341676, 2964141614563343] {
            for hash: Int64 in [.min, -1, 0, 1, .max] {
                XCTAssertTrue(isDefaultStatusesPackId(.id(id: id, accessHash: hash)), "id=\(id), hash=\(hash)")
            }
        }
        XCTAssertTrue(isDefaultStatusesPackId(.iconStatusEmoji))
    }

    func testOtherReferencesAreNotDefaultStatusPacks() {
        let references: [StickerPackReference?] = [
            nil, .name(""), .name("773947703670341676"), .animatedEmoji,
            .dice("🎲"), .animatedEmojiAnimations, .premiumGifts,
            .emojiGenericAnimations, .iconTopicEmoji, .iconChannelStatusEmoji, .tonGifts,
        ] + [Int64.min, -1, 0, 1, 773947703670341675, 773947703670341677,
             2964141614563342, 2964141614563344, Int64.max].map { .id(id: $0, accessHash: 773947703670341676) }
        for reference in references { XCTAssertFalse(isDefaultStatusesPackId(reference), String(describing: reference)) }
    }

    private func fetchedReferences(of resource: TelegramMediaResource, in pack: StickerPackReference) throws -> Set<String> {
        let postbox = try openFixturePostbox()
        let references = Atomic<Set<String>>(value: [])
        let requested = expectation(description: "Requested \(resource.id)")
        requested.assertForOverFulfill = false
        postbox.mediaBox.fetchResource = { _, _, parameters in
            let name: String
            switch (parameters?.info as? TelegramCloudMediaResourceFetchInfo)?.reference {
            case .stickerPackThumbnail: name = "stickerPackThumbnail"
            case .media: name = "media"
            default: name = "other"
            }
            _ = references.modify { $0.union([name]) }
            requested.fulfill()
            return .never()
        }
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 43), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: [], alternativeRepresentations: [])
        let resources = StickerImageResources(cached: { postbox.mediaBox.cachedResourceRepresentation($0, representation: $1, complete: $2, fetch: $3, attemptSynchronously: $4) }, fetch: { fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: $0.userLocation, userContentType: $0.userContentType, reference: $0.stickerResourceReference($1)).start() })
        let disposable = chatMessageAnimatedSticker(resources: resources, file: .stickerPack(stickerPack: pack, media: file), small: false, scale: 1, size: CGSize(width: 40, height: 40), fetched: true, isVideo: false).start()
        wait(for: [requested], timeout: 5); disposable.dispose()
        return references.with { $0 }
    }
}
