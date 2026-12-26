import AccountTestSupport
import PlatformServices
import Postbox
import TelegramCore
import UITestSupport
import XCTest
@testable import GalleryUI

final class GalleryPictureInPictureTests: XCTestCase {
    private let film = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1, size: 128), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [], alternativeRepresentations: [])

    func testWithoutAFloatingWindowTheVideoStaysInTheGallery() {
        let previous = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(previous) }
        GalleryHooks.install()
        let video = SVideoController(context: TestAccountContext(), reference: .standalone(media: film), message: nil)
        video.togglePictureInPictureImpl = { _, _ in XCTFail("The gallery closed without a window to move the video to") }
        for _ in 0 ..< 2 { video.togglePictureInPicture() }
        XCTAssertFalse(video.isPictureInPicture)
        XCTAssertFalse(hasPictureInPicture)
    }

    #if os(macOS)
    private final class FilmContext: TestAccountContext {
        let chats: PrivateChats
        override var account: Account { chats.engine.account }
        override var engine: TelegramEngine { chats.engine }
        init(_ chats: PrivateChats) {
            self.chats = chats
            super.init(window: TestWindow.make(CGSize(width: 400, height: 300)))
        }
    }

    func testTheSmallWindowStartsWhereTheFilmWasAndTakesTheCorner() throws {
        let chats = try PrivateChats(), context = FilmContext(chats)
        defer { closeGalleryViewer(false); chats.close() }
        openGallery(context: context, .photos(context.peerId, stableId: 1), from: nil, nil)
        let gallery = try XCTUnwrap(viewer), panel = try XCTUnwrap(Platform.current.application.makeAuxiliaryWindow(.media, contentRect: .zero, title: ""))
        for place in [CGRect(x: 40, y: 30, width: 640, height: 360), CGRect(x: 40, y: 30, width: 360, height: 640)] {
            let video = SVideoController(context: context, reference: .standalone(media: film), message: nil), item = MGalleryItem(context, .media(film, 0, chats.open), place.size)
            video.view.frame.size = place.size
            var frames: [CGRect] = []
            panel.onFrameChange = { frames.append(panel.frame) }
            showPipVideo(control: video, panel: panel, viewer: gallery, item: item, origin: place.origin)
            XCTAssertEqual(frames.first, place)
            XCTAssertEqual(panel.frame.maxX, Platform.current.screens.main.map { $0.frame.maxX - 30 })
            closePipVideo()
        }
    }
    #endif
}
