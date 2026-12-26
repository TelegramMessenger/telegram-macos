import PlatformServices
import Postbox
import TelegramCore
import UITestSupport
import XCTest
@testable import GalleryUI

final class GalleryPictureInPictureTests: XCTestCase {
    func testWithoutAFloatingWindowTheVideoStaysInTheGallery() {
        let previous = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(previous) }
        GalleryHooks.install()
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1, size: 128), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [], alternativeRepresentations: [])
        let video = SVideoController(context: TestAccountContext(), reference: .standalone(media: file), message: nil)
        video.togglePictureInPictureImpl = { _, _ in XCTFail("The gallery closed without a window to move the video to") }
        for _ in 0 ..< 2 { video.togglePictureInPicture() }
        XCTAssertFalse(video.isPictureInPicture)
        XCTAssertFalse(hasPictureInPicture)
    }
}
