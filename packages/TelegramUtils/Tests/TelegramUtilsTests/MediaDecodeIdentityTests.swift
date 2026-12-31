import XCTest
import SwiftSignalKit
import TelegramCore
import LoomApp; import FoundationUtils; import Colors
@testable import TelegramUtils

final class MediaDecodeIdentityTests: XCTestCase {
    private let data = Data(repeating: 7, count: 1024)

    func testTinyThumbnailRetainsTheSizeBytesAndPayload() throws {
        XCTAssertNil(decodeTinyThumbnail(data: Data([1, 47])))
        XCTAssertNil(decodeTinyThumbnail(data: Data([2, 47, 29])))
        let payload: [UInt8] = [4, 7, 9, 11]
        let result = try XCTUnwrap(decodeTinyThumbnail(data: Data([1, 47, 29] + payload)))
        XCTAssertEqual(Array(result.prefix(2)), [0xff, 0xd8])
        XCTAssertEqual(result[164], 47)
        XCTAssertEqual(result[166], 29)
        XCTAssertEqual(Array(result.suffix(6)), payload + [0xff, 0xd9])
    }

    func testCloudResourcesGetAnIdentityWithTheirIdAndByteCount() throws {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 42, accessHash: 1, size: 1024, fileReference: nil, fileName: nil)
        let identity = try XCTUnwrap(mediaDecodeIdentity(resource, data: data))
        XCTAssertTrue(identity.contains(resource.id.stringRepresentation))
        XCTAssertTrue(identity.hasSuffix(":1024"))
    }

    func testLocalUploadAndTemporaryResourcesGetNoIdentity() {
        XCTAssertNil(mediaDecodeIdentity(LocalFileMediaResource(fileId: 1), data: data))
        XCTAssertNil(mediaDecodeIdentity(LocalFileReferenceMediaResource(localFilePath: "/tmp/a.jpg", randomId: 1, isUniquelyReferencedTemporaryFile: true), data: data))
        XCTAssertNil(mediaDecodeIdentity(HttpReferenceMediaResource(url: "https://example.com/a.jpg", size: 1024), data: data))
        XCTAssertNil(mediaDecodeIdentity(LocalFileMediaResource(fileId: 2, isSecretRelated: true), data: data))
    }

    func testIncompleteOrEmptyDataGetsNoIdentity() {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 42, accessHash: 1, size: 1024, fileReference: nil, fileName: nil)
        XCTAssertNil(mediaDecodeIdentity(resource, data: data, complete: false))
        XCTAssertNil(mediaDecodeIdentity(resource, data: nil))
        XCTAssertNil(mediaDecodeIdentity(resource, data: Data()))
    }

    func testDifferentResourcesRepresentationsAndSizesNeverCollide() {
        let resources: [EngineRawMediaResource] = [
            CloudDocumentMediaResource(datacenterId: 2, fileId: 42, accessHash: 1, size: 1024, fileReference: nil, fileName: nil),
            CloudDocumentMediaResource(datacenterId: 2, fileId: 43, accessHash: 1, size: 1024, fileReference: nil, fileName: nil),
            CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 42, accessHash: 1, sizeSpec: "m", fileReference: nil),
            CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 42, accessHash: 1, sizeSpec: "s", fileReference: nil),
            CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "y", size: 1024, fileReference: nil),
            CloudFileMediaResource(datacenterId: 2, volumeId: 42, localId: 1, secret: 1, size: 1024, fileReference: nil),
            CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 42, sizeSpec: .small, volumeId: nil, localId: nil),
            CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: 42, volumeId: nil, localId: nil)
        ]
        let representations: [EngineRawCachedMediaResourceRepresentation?] = [nil, CachedStickerAJpegRepresentation(size: nil), CachedStickerAJpegRepresentation(size: CGSize(width: 120, height: 120))]
        var seen = Set<String>()
        for resource in resources {
            for representation in representations {
                for count in [1024, 1025] {
                    let identity = mediaDecodeIdentity(resource, representation: representation, data: Data(count: count))
                    XCTAssertNotNil(identity)
                    XCTAssertTrue(seen.insert(identity ?? "").inserted, identity ?? "")
                }
            }
        }
        XCTAssertEqual(seen.count, resources.count * representations.count * 2)
    }

    func testAPictureShowsItsThumbnailUntilTheFullSizeIsThere() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString, resource = LocalFileMediaResource(fileId: 1), fullSize = ValuePromise<EngineRawMediaResourceData>(ignoreRepeated: false)
        try data.write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let waiting = EngineRawMediaResourceData(path: path, offset: 0, size: 0, complete: false), done = EngineRawMediaResourceData(path: path, offset: 0, size: 1024, complete: true)
        var shown: [[Data?]] = [], fetches = 0
        func show() -> Disposable {
            pictureData(fullSize.get(), of: resource, as: nil, fetching: Signal<Void, NoError> { _ in fetches += 1; return EmptyDisposable }, thumbnail: .single((Data([1]), nil)))
                .start(next: { shown.append([$0.thumbnailData, $0.fullSizeData]) })
        }
        fullSize.set(waiting)
        let first = show()
        fullSize.set(done)
        let second = show()
        XCTAssertEqual(shown, [[Data([1]), nil], [Data([1]), data], [nil, data]])
        XCTAssertEqual(fetches, 1)
        first.dispose(); second.dispose()
    }

    func testRenderDataKeepsIdentitiesOnlyForDataItCarries() {
        let complete = ImageRenderData(data, data, true, thumbnailIdentity: "t", fullSizeIdentity: "f")
        XCTAssertEqual(complete.thumbnailIdentity, "t")
        XCTAssertEqual(complete.fullSizeIdentity, "f")
        let partial = ImageRenderData(data, data, false, thumbnailIdentity: "t", fullSizeIdentity: "f")
        XCTAssertEqual(partial.thumbnailIdentity, "t")
        XCTAssertNil(partial.fullSizeIdentity)
        let empty = ImageRenderData(nil, nil, true, thumbnailIdentity: "t", fullSizeIdentity: "f")
        XCTAssertNil(empty.thumbnailIdentity)
        XCTAssertNil(empty.fullSizeIdentity)
        let plain = ImageRenderData(data, data, true)
        XCTAssertNil(plain.thumbnailIdentity)
        XCTAssertNil(plain.fullSizeIdentity)
    }

    func testRepresentationDimensionsTruncateOnlyInTheCacheKey() {
        let fraction = CGSize(width: 12.5, height: 9.75)
        let whole = CGSize(width: 12, height: 9)
        let cases: [(String, (CGSize) -> EngineRawCachedMediaResourceRepresentation)] = [
            ("sticker-v3-png-12x9", { CachedStickerAJpegRepresentation(size: $0) }),
            ("scaled-image-12x9", CachedScaledImageRepresentation.init),
            ("scaled-frame-12x9", CachedScaledVideoFirstFrameRepresentation.init),
            ("-------pattern-wallpaper-mask-12x9", { CachedPatternWallpaperMaskRepresentation(size: $0) })
        ]
        for (key, make) in cases {
            XCTAssertEqual(make(fraction).uniqueId, key)
            XCTAssertEqual(make(whole).uniqueId, key)
            XCTAssertTrue(make(fraction).isEqual(to: make(fraction)))
            XCTAssertFalse(make(fraction).isEqual(to: make(whole)))
            XCTAssertFalse(make(fraction).isEqual(to: CachedVideoFirstFrameRepresentation()))
        }
        XCTAssertTrue(CachedStickerAJpegRepresentation(size: nil).isEqual(to: CachedStickerAJpegRepresentation(size: nil)))
        XCTAssertEqual(CachedPatternWallpaperMaskRepresentation().uniqueId, "-------pattern-wallpaper-mask-")
    }

    func testAFileIsReadOnlyWhileItIsFetched() {
        var events: [String] = []
        func source(_ name: String, _ values: [Int]) -> Signal<Int, NoError> {
            Signal { subscriber in
                events.append("\(name) starts")
                values.forEach(subscriber.putNext)
                return ActionDisposable { events.append("\(name) ends") }
            }
        }
        let reading = (source("file", [1, 2]) |> whileFetching(source("fetch", [9]))).start(next: { events.append("\($0)") })
        XCTAssertEqual(events, ["fetch starts", "file starts", "1", "2"])
        reading.dispose()
        XCTAssertEqual(events.suffix(2), ["fetch ends", "file ends"])
    }

    func testAnImageGetsItsThumbnailAndKeepsBothIdentities() throws {
        var image: ImageRenderData?
        let fullSize = Signal<ImageRenderData, NoError>.single(ImageRenderData(nil, data, true, fullSizeIdentity: "full"))
        _ = (fullSize |> withThumbnail(.single((Data([1]), "small")))).start(next: { image = $0 })
        let result = try XCTUnwrap(image)
        XCTAssertEqual([result.thumbnailData, result.fullSizeData], [Data([1]), data])
        XCTAssertEqual([result.thumbnailIdentity, result.fullSizeIdentity], ["small", "full"])
        XCTAssertTrue(result.fullSizeComplete)
    }
}
