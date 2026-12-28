import AccountTestSupport
#if os(macOS)
import AppKit
#endif
import InputDataUI
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import UITestSupport
import XCTest
@testable import GalleryUI

final class GalleryPictureInPictureTests: XCTestCase {
    private let film = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1, size: 128), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [], alternativeRepresentations: [])

    private func installTestScreen() -> PlatformScreen {
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720), screens = [PlatformScreen(displayID: nil, frame: bounds, visibleFrame: bounds, backingScaleFactor: 1)]
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        return screens[0]
    }

    func testWithoutAFloatingWindowTheVideoStaysInTheGallery() {
        let previous = Platform.current; defer { Platform.install(previous) }
        Platform.install(Platform.headless())
        GalleryHooks.install()
        let video = SVideoController(context: TestAccountContext(), reference: .standalone(media: film), message: nil)
        video.togglePictureInPictureImpl = { _, _ in XCTFail("The gallery closed without a window to move the video to") }
        for _ in 0 ..< 2 { video.togglePictureInPicture() }
        XCTAssertFalse(video.isPictureInPicture)
        XCTAssertFalse(hasPictureInPicture)
    }

    #if os(macOS)
    func testTheSmallWindowStartsWhereTheFilmWasAndTakesTheCorner() throws {
        let context = ViewerContext(window: TestWindow.make(CGSize(width: 400, height: 300))), chats = context.chats
        defer { closeGalleryViewer(false); chats.close() }
        openGallery(context: context, .photos(context.peerId, stableId: 1), from: nil, nil)
        let gallery = try XCTUnwrap(viewer), panel = try XCTUnwrap(Platform.current.application.makeAuxiliaryWindow(.media, contentRect: .zero, title: ""))
        for place in [CGRect(x: 40, y: 30, width: 640, height: 360), CGRect(x: 40, y: 30, width: 360, height: 640)] {
            let video = SVideoController(context: context, reference: .standalone(media: film), message: nil), item = MGalleryItem(context, .media(film, 0, chats.open), place.size)
            video.view.frame.size = place.size
            var frames: [CGRect] = []
            panel.onFrameChange = { [unowned panel] in frames.append(panel.frame) }
            let previous = Platform.current, screen = previous.screens.main ?? installTestScreen(); defer { Platform.install(previous) }
            showPipVideo(control: video, panel: panel, viewer: gallery, item: item, origin: place.origin)
            XCTAssertEqual(frames.first, place)
            XCTAssertEqual(panel.frame.maxX, screen.frame.maxX - 30)
            closePipVideo()
        }
    }

    private var steps: [String] = [], isAway = false, isActive = false, shown: XCTestExpectation?

    private func replace(_ type: NSObject.Type, _ name: String, _ body: Any) throws {
        let method = try XCTUnwrap(class_getInstanceMethod(type, NSSelectorFromString(name))), usual = method_setImplementation(method, imp_implementationWithBlock(body))
        addTeardownBlock { imp_removeBlock(method_setImplementation(method, usual)) }
    }

    private func returnFilm(from another: Bool, active: Bool = false) throws {
        let context = ViewerContext(window: TestWindow.make(CGSize(width: 400, height: 300))), chats = context.chats
        addTeardownBlock { closeGalleryViewer(false); chats.close() }
        try replace(NSWindow.self, "isOnActiveSpace", { [unowned self] _ in !isAway } as @convention(block) (NSWindow) -> Bool)
        try replace(NSWindow.self, "setFrame:display:animate:", { [unowned self] _, _, _, _ in steps.append("fly") } as @convention(block) (NSWindow, NSRect, Bool, Bool) -> Void)
        try replace(NSWindow.self, "orderOut:", { [unowned self] window, _ in steps.append(window.animationBehavior == .none ? "vanish" : "leave") } as @convention(block) (NSWindow, AnyObject?) -> Void)
        try replace(NSWindow.self, "makeKeyAndOrderFront:", { [unowned self] window, _ in
            steps.append("show")
            if window === viewer?.window, !steps.dropLast().contains("show") { shown?.fulfill() }
        } as @convention(block) (NSWindow, AnyObject?) -> Void)
        try replace(NSApplication.self, "isActive", { [unowned self] _ in isActive } as @convention(block) (NSApplication) -> Bool)
        try replace(NSApplication.self, "activateIgnoringOtherApps:", { [unowned self] application, _ in
            steps.append(hasPictureInPicture ? "call too early" : "call")
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: application)
        } as @convention(block) (NSApplication, Bool) -> Void)
        (steps, shown) = ([], expectation(description: "The gallery is shown"))
        openGallery(context: context, .media(chats.open.media, index: 0, parent: chats.open, closed: nil), from: nil, nil)
        waitForExpectations(timeout: 5)
        let gallery = try XCTUnwrap(viewer), item = try XCTUnwrap(gallery.pager.selectedItem), panel = try XCTUnwrap(Platform.current.application.makeAuxiliaryWindow(.media, contentRect: .zero, title: ""))
        let video = SVideoController(context: context, reference: .standalone(media: film), message: nil)
        video.view.frame.size = CGSize(width: 320, height: 180)
        closeGalleryViewer(false)
        showPipVideo(control: video, panel: panel, viewer: gallery, item: item, origin: .zero)
        (steps, isAway, isActive, shown) = ([], another, active, expectation(description: "The gallery is back"))
        exitPictureInPicture()
        XCTAssertTrue(viewer === gallery)
    }

    private func changeDesktop(arriving: Bool) {
        isAway = !arriving
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
    }

    func testAReturningFilmFliesIntoTheGalleryOnTheSameDesktopWithoutCallingTheApp() throws {
        try returnFilm(from: false)
        waitForExpectations(timeout: 0)
        XCTAssertEqual(steps, ["fly", "leave", "show"])
    }

    func testAReturningFilmDoesNotWaitWhileTheAppIsActive() throws {
        try returnFilm(from: true, active: true)
        waitForExpectations(timeout: 0)
        XCTAssertEqual(steps, ["fly", "leave", "show"])
    }

    func testAReturningFilmOpensTheGalleryOnlyAfterItsDesktopIsReached() throws {
        try returnFilm(from: true)
        XCTAssertEqual(steps, ["vanish"])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        changeDesktop(arriving: false)
        XCTAssertEqual(steps, ["vanish", "call"])
        changeDesktop(arriving: true)
        waitForExpectations(timeout: 0)
        XCTAssertEqual(steps, ["vanish", "call", "show"])
    }

    func testAReturningFilmOpensTheGalleryOnceWhenItsDesktopIsReachedEarlyOrStays() throws {
        for isEarly in [true, false] {
            try returnFilm(from: true)
            if isEarly { changeDesktop(arriving: true) }
            waitForExpectations(timeout: 3)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.3))
            XCTAssertEqual(steps, ["vanish", "call", "show"])
            closeGalleryViewer(false)
        }
    }

    func testAGalleryClosedWhileItsDesktopIsAwaitedStaysClosed() throws {
        for isCalled in [false, true] {
            try returnFilm(from: true)
            if isCalled { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }
            shown?.isInverted = true
            closeGalleryViewer(false)
            changeDesktop(arriving: true)
            waitForExpectations(timeout: 1.5)
            XCTAssertEqual(steps, isCalled ? ["vanish", "call", "leave"] : ["vanish", "leave"])
        }
    }
    #else
    func testAFilmInFullScreenStaysInTheWindowOfItsViewer() throws {
        let previous = Platform.current, screen = installTestScreen(), place = CGRect(x: 40, y: 30, width: 320, height: 180)
        defer { Platform.install(previous) }
        GalleryHooks.install()
        let viewer = Hosts.current.galleryWindow(screen.frame, title: "", on: screen), page = LoomHostView(frame: place)
        defer { viewer.orderOut(nil) }
        let content = try XCTUnwrap(viewer.contentHost), video = SVideoController(context: ViewerContext(), reference: .standalone(media: film), message: nil)
        content.attachSlot(page, below: nil)
        page.addSubview(video.view)
        video.view.frame = place
        for isFullscreen in [true, false, true, false] {
            video.toggleFullScreen()
            XCTAssertEqual(video.isFullscreen, isFullscreen)
            XCTAssertTrue(video.view.hostWindow === viewer)
            XCTAssertTrue(video.view.parentHost === (isFullscreen ? content : page))
            XCTAssertEqual(video.view.frame, isFullscreen ? content.bounds : place)
        }
    }
    #endif
}
