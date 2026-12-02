import XCTest
import Postbox
import TelegramCore
import TGUIKit
@testable import TelegramUtils

final class MediaDecodeIdentityTests: XCTestCase {
    private let data = Data(repeating: 7, count: 1024)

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
        let resources: [MediaResource] = [
            CloudDocumentMediaResource(datacenterId: 2, fileId: 42, accessHash: 1, size: 1024, fileReference: nil, fileName: nil),
            CloudDocumentMediaResource(datacenterId: 2, fileId: 43, accessHash: 1, size: 1024, fileReference: nil, fileName: nil),
            CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 42, accessHash: 1, sizeSpec: "m", fileReference: nil),
            CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 42, accessHash: 1, sizeSpec: "s", fileReference: nil),
            CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "y", size: 1024, fileReference: nil),
            CloudFileMediaResource(datacenterId: 2, volumeId: 42, localId: 1, secret: 1, size: 1024, fileReference: nil),
            CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 42, sizeSpec: .small, volumeId: nil, localId: nil),
            CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: 42, volumeId: nil, localId: nil)
        ]
        let representations: [CachedMediaResourceRepresentation?] = [nil, CachedStickerAJpegRepresentation(size: nil), CachedStickerAJpegRepresentation(size: CGSize(width: 120, height: 120))]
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
}
