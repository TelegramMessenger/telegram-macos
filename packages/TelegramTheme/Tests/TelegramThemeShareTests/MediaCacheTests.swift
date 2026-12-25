#if canImport(AppKit)
import AppKit
#endif
import Postbox
import SwiftSignalKit; import ColorPalette; import ThemeSettings
import TelegramCore
import TelegramThemeShare
import LoomUI; import FoundationUtils; import Colors
import XCTest
#if !os(macOS)
import ThemeTestSupport
#endif
import LoomCore

final class MediaCacheTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = BlankInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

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

    func testWallpaperCacheComparesKeysByValue() {
        defer { purgeImageCachesForMemoryPressure() }
        let size = CGSize(width: 300, height: 200), mode = TableBackgroundMode.color(color: PlatformColor(0x112233).cgColor)
        cacheBackground(.color(0x112233), palette: whitePalette, size: size, background: mode, scaleFactor: 1)
        cacheBackground(.none, palette: whitePalette, size: size, background: .plain, scaleFactor: 1)
        XCTAssertEqual(cachedBackground(.color(0x112233), palette: whitePalette, size: CGSize(width: 150, height: 90), scaleFactor: 2), mode)
        XCTAssertEqual(cachedBackground(.none, palette: whitePalette, size: size, scaleFactor: 1), .plain)
        XCTAssertNil(cachedBackground(.color(0x112234), palette: whitePalette, size: size, scaleFactor: 1))
        XCTAssertNil(cachedBackground(.color(0x112233), palette: whitePalette, size: size, scaleFactor: 2))
        XCTAssertNil(cachedBackground(.none, palette: darkPalette, size: size, scaleFactor: 1))
        purgeImageCachesForMemoryPressure()
        XCTAssertNil(cachedBackground(.color(0x112233), palette: whitePalette, size: size, scaleFactor: 1))
    }

    func testHistoryAndMessageCachesStorePreviewAndFullImages() {
        let size = CGSize(width: 100, height: 100)
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 44_696), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let thumbnail = blank(size)
        let full = blank(size)
        let history = { cachedMedia(media: media, arguments: arguments, scale: 1) }
        defer { purgeImageCachesForMemoryPressure() }

        func assertImage(_ signal: Signal<TransformImageResult?, NoError>, _ expected: LoomPixelImage?, highQuality: Bool? = nil, line: UInt = #line) {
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

    private func blank(_ size: CGSize) -> LoomPixelImage {
        #if canImport(AppKit)
        return LoomRaster.image(in: size.bounds, scale: 1, flipped: false, space: deviceColorSpace, draw: { context in context.clear(size.bounds) })!
        #else
        return LoomPictureDrawing(size: size, space: deviceColorSpace).image()!
        #endif
    }
}
