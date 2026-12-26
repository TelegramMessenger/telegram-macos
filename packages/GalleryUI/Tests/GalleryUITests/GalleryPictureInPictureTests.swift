import AccountTestSupport
#if os(macOS)
import AppKit
#endif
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

    private final class CalledApplication: NSApplication {
        static var calls: [[Bool]] = []
        override func activate(ignoringOtherApps flag: Bool) { Self.calls.append([hasPictureInPicture, viewer != nil]) }
    }

    func testAReturningFilmLeavesItsWindowThenCallsTheAppThenOpensTheGallery() throws {
        let chats = try PrivateChats(), context = FilmContext(chats), application = NSApplication.shared, usual: AnyClass = try XCTUnwrap(object_getClass(application))
        object_setClass(application, CalledApplication.self)
        defer {
            object_setClass(application, usual)
            closeGalleryViewer(false)
            chats.close()
        }
        openGallery(context: context, .photos(context.peerId, stableId: 1), from: nil, nil)
        let gallery = try XCTUnwrap(viewer), panel = try XCTUnwrap(Platform.current.application.makeAuxiliaryWindow(.media, contentRect: .zero, title: ""))
        let video = SVideoController(context: context, reference: .standalone(media: film), message: nil)
        video.view.frame.size = CGSize(width: 320, height: 180)
        closeGalleryViewer(false)
        showPipVideo(control: video, panel: panel, viewer: gallery, item: MGalleryItem(context, .media(chats.open.media[0], 0, chats.open), CGSize(width: 320, height: 180)), origin: .zero)
        exitPictureInPicture()
        XCTAssertEqual(CalledApplication.calls, [[false, false]])
        XCTAssertEqual((panel as? NSWindow)?.animationBehavior, NSWindow.AnimationBehavior.none)
        XCTAssertTrue(viewer === gallery)
    }
    #endif
}
