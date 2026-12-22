import AppKit
import IOSurface
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import LoomAppKit; import Colors; import FoundationUtils
import XCTest

final class StickerImageTests: XCTestCase {
    func testCachedStickerVariantsRenderTheirOwnBytes() throws {
        let postbox = try openFixturePostbox()

        let service = StickerTestDecoder()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let previous = ImageDecodeClient.shared
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        defer {
            ImageDecodeClient.install(previous)
            listener.invalidate()
            service.close()
        }

        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: 42, accessHash: 1, size: 1, fileReference: nil, fileName: nil)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 42), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
        let reference = FileMediaReference.standalone(media: file)
        let size = CGSize(width: 31, height: 27)
        let representations: [CachedMediaResourceRepresentation] = [
            CachedStickerAJpegRepresentation(size: CGSize(width: 120, height: 120)),
            CachedAnimatedStickerRepresentation(thumb: true, size: size, frame: 2, isVideo: true),
        ]
        func store(_ resource: MediaResource, as representation: CachedMediaResourceRepresentation, byte: UInt8) {
            let saved = expectation(description: "Cached variant \(representation.uniqueId)")
            postbox.mediaBox.storeCachedResourceRepresentation(resource, representationId: representation.uniqueId, keepDuration: representation.keepDuration, data: Data([byte])) { _ in saved.fulfill() }
            wait(for: [saved], timeout: 5)
        }
        for (index, representation) in representations.enumerated() {
            store(resource, as: representation, byte: UInt8(index + 1))
        }
        let signals = [
            chatMessageSticker(postbox: postbox, file: reference, small: true, scale: 1.25, fetched: false),
            chatMessageAnimatedSticker(postbox: postbox, file: reference, small: true, scale: 1.25, size: size, thumbAtFrame: 2, isVideo: true),
        ]
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: CGSize(width: 43, height: 39), emptyColor: .fill(NSColor.red.cgColor), mirror: true)
        for (index, signal) in signals.enumerated() {
            let rendered = expectation(description: "Rendered variant \(index)")
            let disposable = (signal |> deliverOnMainQueue).start(next: { transformation in
                XCTAssertTrue(transformation.data.fullSizeComplete)
                XCTAssertNil(transformation.data.thumbnailData)
                XCTAssertEqual(transformation.data.fullSizeData, Data([UInt8(index + 1)]))
                XCTAssertTrue(transformation.data.fullSizeIdentity?.contains(representations[index].uniqueId) == true)
                let image = transformation.execute(arguments, transformation.data)?.makeImage()
                XCTAssertEqual(image?.width, 53)
                XCTAssertEqual(image?.height, 48)
                rendered.fulfill()
            })
            wait(for: [rendered], timeout: 8)
            disposable.dispose()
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
            chatMessageSticker(postbox: postbox, file: pending, small: false, scale: 1.25, fetched: false),
            chatMessageAnimatedSticker(postbox: postbox, file: pending, small: false, scale: 1.25, size: size, thumbAtFrame: 3, isVideo: true),
        ]
        for (index, signal) in progressive.enumerated() {
            let rendered = expectation(description: "Rendered thumbnail \(index)")
            let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { transformation in
                XCTAssertFalse(transformation.data.fullSizeComplete)
                XCTAssertEqual(transformation.data.thumbnailData, Data([UInt8(index + 3)]))
                if let image = transformation.execute(arguments, transformation.data)?.makeImage(),
                   let center = NSBitmapImageRep(cgImage: image).colorAt(x: 26, y: 24)?.usingColorSpace(.sRGB) {
                    XCTAssertGreaterThan(center.alphaComponent, 0.7)
                    if index == 0 {
                        XCTAssertGreaterThan(center.greenComponent, 0.7)
                    } else {
                        XCTAssertLessThan(center.greenComponent, 0.2)
                    }
                } else {
                    XCTFail("Expected a rendered thumbnail")
                }
                rendered.fulfill()
            })
            wait(for: [rendered], timeout: 8)
            disposable.dispose()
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
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 43), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: [], alternativeRepresentations: [])
        let disposable = chatMessageAnimatedSticker(postbox: postbox, file: .stickerPack(stickerPack: pack, media: file), small: false, scale: 1, size: CGSize(width: 40, height: 40), fetched: true, isVideo: false).start()
        wait(for: [requested], timeout: 5)
        disposable.dispose()
        return references.with { $0 }
    }
}

private final class StickerTestDecoder: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    private let connections = Atomic<[NSXPCConnection]>(value: [])

    func close() {
        for connection in connections.swap([]) { connection.invalidate() }
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        reply(nil, Data(repeating: 255, count: 1024), ["width": 16, "height": 16, "pixelWidth": 16, "pixelHeight": 16, "orientation": 1, "count": 1, "rowBytes": 64, "type": "public.png", "properties": [:] as [String: Any]])
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        _ = connections.modify { $0 + [connection] }
        connection.resume()
        return true
    }
}
