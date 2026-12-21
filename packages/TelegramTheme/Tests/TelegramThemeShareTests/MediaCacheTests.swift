import AppKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramThemeShare
import LoomAppKit; import FoundationUtils; import Colors
import XCTest

final class MediaCacheTests: XCTestCase {
    func testAvatarKeysUseTheExistingResourceAndPeerComparisons() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(37))
        let size = CGSize(width: 20, height: 20)
        func avatar(_ fileId: Int64, forum: Bool = false) -> PhotoCacheKeyEntry {
            let image = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 20, height: 20), resource: LocalFileMediaResource(fileId: fileId), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return .avatar(peer, image, nil, size, 2, forum, false)
        }
        let key = avatar(1)
        XCTAssertFalse(key.isValueEqual(to: avatar(1)))
        XCTAssertTrue(key.isValueEqual(to: avatar(2)))
        XCTAssertFalse(key.isValueEqual(to: avatar(2, forum: true)))
    }

    func testHistoryAndMessageCachesStorePreviewAndFullImages() {
        let size = CGSize(width: 100, height: 100)
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 44_696), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let thumbnail = LoomRaster.image(in: size.bounds, scale: 1, flipped: false, space: deviceColorSpace, draw: { context in context.clear(size.bounds) })!
        let full = LoomRaster.image(in: size.bounds, scale: 1, flipped: false, space: deviceColorSpace, draw: { context in context.clear(size.bounds) })!
        let history = { cachedMedia(media: media, arguments: arguments, scale: 1) }
        defer { purgeImageCachesForMemoryPressure() }

        func assertImage(_ signal: Signal<TransformImageResult?, NoError>, _ expected: CGImage?, highQuality: Bool? = nil, line: UInt = #line) {
            var observed = false
            _ = signal.start(next: { result in
                observed = true
                XCTAssertIdentical(result?.image, expected, line: line)
                XCTAssertEqual(result?.highQuality, highQuality, line: line)
            })
            XCTAssertTrue(observed, line: line)
        }

        cacheMedia(TransformImageResult(thumbnail, false), media: media, arguments: arguments, scale: 1)
        assertImage(history(), thumbnail, highQuality: false)
        cacheMedia(TransformImageResult(full, true), media: media, arguments: arguments, scale: 1)
        cacheMedia(TransformImageResult(nil, true), media: media, arguments: arguments, scale: 1)
        assertImage(history(), full, highQuality: true)
    }
}
