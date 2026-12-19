import Postbox
import TelegramCore
import TelegramUtils
import XCTest
@testable import GalleryUI

final class GalleryPeerPhotoHistoryTests: XCTestCase {
    private func gallery(headerId: Int64, history: [Int64]) -> [GalleryEntry] {
        let header = CloudPeerPhotoSizeMediaResource(datacenterId: 1, photoId: headerId, sizeSpec: .fullSize, volumeId: nil, localId: nil)
        let dimensions = PixelDimensions(width: 640, height: 640)
        let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: header, progressiveSizes: [], immediateThumbnailData: nil)
        let peer = TelegramUser(
            id: PeerId(1), accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil,
            photo: [representation], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
        let photos = history.enumerated().map { index, id in
            let resource = CloudPhotoSizeMediaResource(datacenterId: 1, photoId: id, accessHash: 0, sizeSpec: "c", size: nil, fileReference: nil)
            let image = TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id),
                representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil)],
                immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
            )
            let photo = TelegramPeerPhoto(image: image, reference: nil, date: Int32(100 - index), index: index, totalCount: history.count, messageId: nil)
            return TelegramPeerPhotoHolder(value: photo, caption: nil)
        }
        return buildPeerPhotoGalleryEntries(photos: photos, peer: peer, cachedData: nil, peerId: peer.id, firstStableId: "header", isLoading: false).entries
    }

    func testHeaderMatchingALaterPhotoDoesNotReplaceFirstHistoryImage() throws {
        let entries = gallery(headerId: 202, history: [101, 202])
        XCTAssertEqual(entries.compactMap { $0.photo?.imageId.id }, [101, 202])
        XCTAssertEqual(entries.compactMap { ($0.photo?.representations.first?.resource as? CloudPhotoSizeMediaResource)?.photoId }, [101, 202])
        XCTAssertEqual(try XCTUnwrap(entries.first).stableId, AnyHashable("header"))
    }

    func testMatchingHeaderAndHeaderOutsideHistoryKeepPeerRepresentation() throws {
        for headerId: Int64 in [101, 303] {
            let entries = gallery(headerId: headerId, history: [101, 202])
            let resource = try XCTUnwrap(entries.first?.photo?.representations.first?.resource as? CloudPeerPhotoSizeMediaResource)
            XCTAssertEqual(resource.photoId, headerId)
        }
    }
}
