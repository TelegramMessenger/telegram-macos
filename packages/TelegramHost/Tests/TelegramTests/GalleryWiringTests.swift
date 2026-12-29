import ChatCore
import AppWiring
import BuildConfig
import Foundation
@testable import GalleryUI
import InAppSettings
import InputDataUI
import IsolatedProcess
import Localization
import LockdownMode
import LoomCore
import LoomNavigation
import LoomSignalBridge
@_spi(LoomDesktop) import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramHelpers
import TelegramLinks
import TelegramMedia
import TelegramMediaResources
@testable import TelegramStart
import XCTest

final class WindowRecorder: LoomWindowSystem {
    var hidden: [CGRect?] = [], isCovered = false
    func isOccluded(_: LoomViewWindow) -> Bool? { isCovered }
    func visibleScreenFrame(of _: LoomViewWindow) -> CGRect? { nil }
    func setCaptureExclusion(_ rect: CGRect?, of _: LoomViewWindow) -> Bool { hidden.append(rect); return true }
    func isFullScreen(_: LoomViewWindow) -> Bool? { false }
    func titleChanged(of _: LoomViewWindow) {}
    func hasSheetOrMenu(_: LoomViewWindow) -> Bool { false }
}

final class GalleryWiringTests: OfflineWindowTests {
    private final class Folders: DesktopWorkspace {
        private(set) var shown: [URL] = []
        override func activateFileViewerSelecting(_ urls: [URL]) { shown += urls }
        override func openURI(_ uri: String) -> Bool { URL(string: uri).map { shown.append($0) } != nil }
    }

    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private let filmWindows = HeadlessWindows()
    private var item: MGalleryVideoItem?
    private func screens(_ screens: PlatformScreen...) -> PlatformServicing {
        Platform.headless(windows: filmWindows, isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} }), input: WindowInput.start())
    }

    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: film.path, randomId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
                                                 attributes: [.Video(duration: 1, size: PixelDimensions(width: 96, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
    private static let windows = HeadlessWindows()
    private static var usual: PlatformServicing!

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless(windows: windows, isolatedHelpers: ProcessIsolatedBackend(directory: programs)))
        super.setUp()
    }

    override class func tearDown() {
        super.tearDown()
        if let usual { Platform.install(usual) }
        temporaryMediaFolder = NSTemporaryDirectory()
    }

    override func setUp() {
        StartTheme.install()
        AppHooks.install { nil }
    }

    private func openContext(_ window: PortableWindow = PortableWindow(size: CGSize(width: 800, height: 600))) throws -> StartContext {
        let seed = try XCTUnwrap(Self.context, Self.problem)
        let libraries = StartLibraries(seed.sharedContext, window: window), context = StartContext(seed.account, shared: seed.sharedContext, window: window, environment: LoomUIEnvironment { libraries.context() })
        let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        addTeardownBlock { context.cleanup() }
        return context
    }

    private func webpage(_ picture: TelegramMediaImage, _ article: InstantPage? = nil) -> TelegramMediaWebpage {
        TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: picture, file: nil, story: nil, attributes: [], instantPage: article)))
    }

    private static func picture(_ id: Int64, _ resource: TelegramMediaResource? = nil) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id),
                           representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 64), resource: resource ?? LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func stored(_ media: EngineRawMedia, in context: StartContext, of group: TelegramGroup? = nil) throws -> EngineRawMessage {
        let id = EngineMessage.Id(peerId: group?.id ?? context.peerId, namespace: Namespaces.Message.Cloud, id: 1)
        if let resource = (media as? TelegramMediaFile)?.resource as? LocalFileReferenceMediaResource {
            try context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)), synchronous: true)
        }
        var message: EngineRawMessage?
        _ = (context.account.postbox.transaction { transaction -> EngineRawMessage? in
            if let group { transaction.updatePeersInternal([group]) { $1 } }
            _ = transaction.addMessages([EngineTestStoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [media])], location: .Random)
            return transaction.getMessage(id)
        } |> deliverOnMainQueue).start(next: { message = $0 })
        XCTAssertTrue(Self.wait(10) { message != nil })
        return try XCTUnwrap(message)
    }

    func testTheGalleryShowsThePicturesOfAnArticleInTheirOrder() throws {
        let pictures = (1 ... 3).map { Self.picture($0) }, empty = InstantPageCaption(text: .empty, credit: .empty)
        let block = { (picture: TelegramMediaImage) in InstantPageBlock.image(id: picture.imageId, caption: empty, url: nil, webpageId: nil, spoiler: false) }
        let article = InstantPage(blocks: [block(pictures[1]), .paragraph(.plain("Text")), .collage(items: [block(pictures[2]), block(pictures[0])], caption: empty)],
                                  media: Dictionary(uniqueKeysWithValues: pictures.map { ($0.imageId, EngineMedia($0)) }), isComplete: true, rtl: false, url: "", views: nil)
        try withScreens { _, context in
            try context.openGallery(.message(stored(webpage(pictures[1], article), in: context)))
            XCTAssertTrue(Self.wait(10) { viewer?.pager.items.count == 3 }, "\(viewer?.pager.items.count ?? 0) pages")
            XCTAssertEqual(viewer?.pager.items.dropFirst().map(\.entry.mediaId), [pictures[2].imageId, pictures[0].imageId])
            context.cleanup()
            XCTAssertNil(viewer)
        }
    }

    func testTheMediaKeysReachTheVideoOfTheGallery() throws {
        let keys = MemoryMediaControls()
        try withScreens(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), mediaControls: keys)) { _, context in
            try context.openGallery(.message(stored(Self.video, in: context)))
            XCTAssertTrue(Self.wait(10) { keys.item?.state == .playing })
            XCTAssertEqual(keys.item?.kind, .video)
            XCTAssertTrue(keys.send(.togglePlayPause))
            XCTAssertTrue(Self.wait(5) { keys.item?.state == .paused })
            closeGalleryViewer(false)
            XCTAssertNil(keys.item)
        }
    }

    private static func photo(_ id: Int64) -> TelegramMediaImage {
        let file = programs.appendingPathComponent("Logo_64.png").resolvingSymlinksInPath()
        return picture(id, LocalFileReferenceMediaResource(localFilePath: file.path, randomId: id))
    }

    private func withScreens(_ platform: PlatformServicing = Platform.current, _ check: (ShownWindows, StartContext) throws -> Void) throws {
        let screens = ShownWindows(), usual = Platform.current
        Platform.install(platform)
        LoomPresentedWindow.presenter = screens
        defer {
            closeGalleryViewer(false)
            LoomPresentedWindow.presenter = nil
            Platform.install(usual)
        }
        try check(screens, openContext())
    }

    private func message(_ media: EngineRawMedia, _ context: StartContext, _ text: String, with others: [EngineRawMedia] = []) -> EngineRawMessage {
        EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: nil, text: text, attributes: [], media: [media] + others, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func open(_ media: EngineRawMedia, _ context: StartContext, _ text: String = "", with others: [EngineRawMedia] = [], on screens: ShownWindows) throws -> PortableWindow {
        let before = screens.shown.last
        context.openGallery(.media([media] + others, parent: message(media, context, text, with: others)))
        XCTAssertTrue(Self.wait(10) { screens.shown.last.map { $0 !== before } ?? false }, "the viewer opens")
        return try XCTUnwrap(screens.shown.last as? PortableWindow)
    }

    private func closes(_ window: LoomPresentedWindow) -> Bool {
        window.close()
        return Self.wait(5) {
            LoomHostMotion.advance(to: LoomHostMotion.now())
            return !window.isVisible
        }
    }

    func testClosingTheWindowOfTheViewerClosesTheViewerAndAnotherPhotoOpens() throws {
        try withScreens { screens, context in
            for id in 1 ... 2 as ClosedRange<Int64> {
                XCTAssertTrue(try closes(open(Self.photo(id), context, on: screens)), "photo \(id) closes")
            }
        }
    }

    func testAPhotoThatTakesThePlaceOfADeletedOneShowsItsOwnCaption() throws {
        try withScreens { screens, context in
            _ = try open(Self.photo(1), context, "First", on: screens)
            let pager = try XCTUnwrap(viewer).pager
            XCTAssertTrue(Self.wait(10) { !pager.lockedTransition })
            func item(_ id: Int, _ text: String) -> MGalleryItem { MGalleryPhotoItem(context, .media(Self.photo(Int64(id)), id, message(Self.photo(Int64(id)), context, text)), pager.contentFrame.size) }
            func shows(_ text: String, line: UInt = #line) {
                guard case let .record(caption)? = pager.captionPanel?.view.value(of: "caption"), let sections = caption["sections"]?.asList else { return XCTFail("no caption", line: line) }
                XCTAssertEqual(pager.selectedItem?.entry.message?.text, text, line: line)
                let spoken: [String?] = sections.map { if case let .record(section) = $0 { return section["spoken"]?.asString } else { return nil } }
                XCTAssertEqual(spoken, text.isEmpty ? [] : [text], line: line)
            }
            func change(_ deleted: [Int], _ inserted: [(Int, MGalleryItem)] = [], shows text: String, line: UInt = #line) {
                XCTAssertFalse(pager.merge(with: (deleted: deleted, inserted: inserted, updated: [])), line: line)
                shows(text, line: line)
            }
            change([], [(1, item(2, "Second")), (2, item(3, "Third"))], shows: "First")
            change([], [(0, item(4, "Before"))], shows: "First")
            change([0], shows: "First")
            change([0], shows: "Second")
            pager.next()
            shows("Third")
            pager.prev()
            shows("Second")
            change([1], [(1, item(5, ""))], shows: "Second")
            change([0], shows: "")
            XCTAssertTrue(pager.merge(with: (deleted: [0], inserted: [], updated: [])))
        }
    }

    func testTheQuestionAboutALinkStandsInTheViewerAndWhatOpensStandsInTheMainWindow() throws {
        let browser = Folders(base: Platform.current.workspace), address = "https://example.org/", main = PortableWindow(size: CGSize(width: 800, height: 600)), context = try openContext(main)
        let libraries = StartLibraries(context.sharedContext, window: main), environment = LoomUIEnvironment { libraries.context() }, presentToast = LoomToast.presentProvider, rule = LockdownMode.rule(for: .links)
        var notices: [PlatformWindow] = []
        LoomToast.presentProvider = { notices.append($1); return {} }
        defer { (LoomToast.presentProvider, LockdownMode.isEnabled) = (presentToast, false); LockdownMode.setRule(rule, for: .links) }
        LockdownMode.setRule(.never, for: .links)
        InputDataUIHooks.install(mainWindow: { main }, loomEnvironment: { _ in environment })
        installLinks(AppLinks(window: { main }))
        try withScreens(Platform.headless(windows: Self.windows, isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), workspace: browser)) { screens, _ in
            let caption = { (link: inAppLink) in viewer?.pager.selectedItem?.caption?.sections[0].interactions.processURL(link) }
            for ask in [{ caption(.external(link: address, true)) }, { viewer?.interactions.openLink(address) }] {
                let window = try open(Self.photo(1), context, "here", on: screens), before = browser.shown.count
                for (key, blocks, opened) in [(KeyboardKey.Escape, false, 0), (.Return, true, 0), (.Return, false, 1)] {
                    LockdownMode.isEnabled = false
                    ask()
                    XCTAssertEqual([main, window].map(LoomModals.has), [false, true])
                    (notices, LockdownMode.isEnabled) = ([], blocks)
                    sendKeyPress(key, in: window)
                    XCTAssertTrue(Self.wait(5) { !LoomModals.has(in: window) })
                    XCTAssertEqual([browser.shown.count - before, viewer == nil ? 1 : 0], [opened, opened])
                    XCTAssertEqual(notices.map { $0 === window }, blocks ? [true] : [])
                }
            }
            _ = try open(Self.photo(1), context, "here", on: screens)
            caption(.followResolvedName(link: "", username: privateTelegramPeerPrefix, postId: nil, forceProfile: false, context: context, action: nil, callback: { _, _, _, _ in }))
            XCTAssertNil(viewer)
            XCTAssertEqual(notices.map { $0 === main }, [true])
        }
    }

    func testLeavingFullScreenGivesTheVideoBackToTheViewer() throws {
        try withScreens(screens(PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), backingScaleFactor: 1))) { screens, context in
            let window = try open(Self.video, context, on: screens), shown = screens.shown.count, films = { window.root.subviews.compactMap { $0 as? SVideoView } }
            let video = try XCTUnwrap(viewer?.pager.selectedItem as? MGalleryVideoItem)
            let playing = video.isPlaying
            for (key, held, expected) in [(KeyboardKey.Space, false, !playing), (.Space, true, !playing), (.Space, false, playing),
                                          (.F, false, true), (.F, true, true)] {
                sendKeyPress(key, isARepeat: held, in: window)
                XCTAssertEqual(key == .Space ? video.isPlaying : video.isFullscreen, expected)
            }
            XCTAssertEqual([screens.shown.count, window.isFullScreen ? 1 : 0], [shown, 1])
            XCTAssertEqual(films().map(\.frame), [window.root.bounds])
            sendKeyPress(.Escape, in: window)
            XCTAssertTrue(films().isEmpty)
            XCTAssertTrue(window.isVisible)
            XCTAssertTrue(closes(window))
        }
    }

    private func withFilm(fromFullScreen: Bool = false, _ check: (PortableWindow, SVideoView) throws -> Void) throws {
        try withScreens(screens(
            PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 40, width: 1920, height: 1040), backingScaleFactor: 1),
            PlatformScreen(displayID: 2, frame: CGRect(x: 1920, y: 360, width: 1280, height: 720), visibleFrame: CGRect(x: 1920, y: 400, width: 1280, height: 680), backingScaleFactor: 2)
        )) { screens, context in
            _ = try stored(Self.video, in: context)
            let window = try open(Self.video, context, on: screens)
            window.origin = CGPoint(x: 1920, y: 0)
            defer { closePipVideo() }
            item = viewer?.pager.items.first as? MGalleryVideoItem
            let video = try XCTUnwrap(item?.singleView() as? SVideoView)
            if fromFullScreen { video.interactions?.toggleFullScreen() }
            XCTAssertEqual(item?.isFullscreen, fromFullScreen)
            video.interactions?.togglePictureInPicture()
            let film = try XCTUnwrap(screens.shown.last as? PortableWindow)
            XCTAssertTrue(film !== window && hasPictureInPicture && film.isVisible && video.window === film)
            XCTAssertEqual(screens.frame, film.frame, "the window doesn't jump after it has opened")
            try check(film, video)
        }
    }

    func testAFilmOpensInTheTopRightCornerAndComesBackToTheViewer() throws {
        for fromFullScreen in [false, true] {
            try withFilm(fromFullScreen: fromFullScreen) { film, video in
                XCTAssertEqual([film.frame.minY, film.frame.maxX], [50, 3170])
                XCTAssertTrue(film.frame.height >= 250 && film.frame.height < 252, "\(film.frame)")
                XCTAssertNil(viewer)
                XCTAssertLessThanOrEqual(film.limits.minimum.width, film.frame.width)
                XCTAssertLessThanOrEqual(film.limits.minimum.height, film.frame.height)
                XCTAssertEqual(film.limits.aspectRatio.width / film.limits.aspectRatio.height, 1.5, accuracy: 0.01)
                let photo = fromFullScreen ? try open(Self.photo(1), XCTUnwrap(item?.context as? StartContext), on: XCTUnwrap(LoomPresentedWindow.presenter as? ShownWindows)) : nil, cover = WindowRecorder()
                cover.isCovered = true
                photo?.system = cover
                video.interactions?.togglePictureInPicture()
                XCTAssertFalse(film.isVisible || hasPictureInPicture || photo?.isVisible == true)
                XCTAssertTrue(viewer?.pager.selectedItem === item)
            }
        }
    }

    func testAFilmComesBackToTheViewerPausedOnlyIfThePersonPausedIt() throws {
        for (pause, plays) in [({}, true), ({ self.item?.togglePlayerOrPause() }, false), ({ pausepip() }, true)] as [(() -> Void, Bool)] {
            try withFilm { _, video in
                XCTAssertTrue(Self.wait(10) { self.item?.isPlaying == true })
                pause()
                video.interactions?.togglePictureInPicture()
                XCTAssertTrue(viewer?.pager.selectedItem === item && item?.isPlaying == plays)
            }
        }
    }

    func testAFilmTurnedOnItsSideKeepsTheLimitsOfItsOwnMonitor() throws {
        try withFilm { film, _ in
            let upright = film.limits.maximum
            item?.rotate.set(.right)
            XCTAssertTrue(Self.wait(5) { film.limits.maximum != upright })
            XCTAssertEqual(film.limits.maximum.height, 720, accuracy: 1)
        }
    }

    func testAFilmCarriedOverTheEdgeComesBackToTheScreenItIsOn() throws {
        try withFilm { film, _ in
            let size = film.frame.size
            for (carried, settled) in [(CGPoint(x: 2000, y: 300), CGPoint(x: 2000, y: 300)), (CGPoint(x: 2000, y: 600), CGPoint(x: 2000, y: 650 - size.height)),
                                       (CGPoint(x: 3000, y: 100), CGPoint(x: 3170 - size.width, y: 100)), (CGPoint(x: -100, y: 1000), CGPoint(x: 30, y: 1010 - size.height))] {
                film.origin = carried
                film.movedBySystem()
                film.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseUp.mask, kind: .mouseUp, hostWindow: film, clickCount: 1, location: .zero))
                XCTAssertEqual(film.origin, settled)
            }
        }
    }

    func testTheViewerTakesTheKeysBackOnlyWhileTheProgramIsInFrontAndTheViewerIsNotMinimized() throws {
        try withScreens { screens, context in
            let window = try open(Self.photo(1), context, on: screens), cover = WindowRecorder()
            window.system = cover
            for isMinimized in [false, true] {
                cover.isCovered = isMinimized
                for isInFront in [true, false] {
                    Self.windows.applicationIsActive = isInFront
                    window.isKeyWindow = true
                    window.isKeyWindow = false
                    XCTAssertEqual(window.isKeyWindow, isInFront && !isMinimized)
                }
                NotificationCenter.default.post(name: Platform.current.application.notification(.didBecomeActive), object: nil)
                XCTAssertEqual(window.isKeyWindow, !isMinimized)
            }
            XCTAssertTrue(try open(Self.photo(2), context, on: screens).isKeyWindow)
            XCTAssertFalse(window.isVisible)
        }
    }

    private func page(_ view: LoomHostView) -> LoomView? {
        (view as? LoomView).flatMap { $0.runtime.value(of: "controlsHidden") == nil ? nil : $0 } ?? view.subviews.lazy.compactMap(page).first
    }

    func testADoubleClickClosesTheFilmAndOnAButtonDoesNot() throws {
        try withFilm { film, video in
            filmWindows.update(film) { $0 = PlatformWindowState(isVisible: true, isOrderedIn: true) }
            filmWindows.bringToFront(film, frame: film.frame)
            let page = try XCTUnwrap(page(video))
            page.handle("controlsReveal")
            film.root.layoutSubtreeIfNeeded()
            let button = page.rect(of: try XCTUnwrap(page.element(id: "pipVolumeToggle")))
            for (point, closes) in [(CGPoint(x: button.midX, y: button.midY), false), (CGPoint(x: 60, y: page.bounds.midY), true)] {
                film.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: film, clickCount: 2, location: page.point(point, toHost: nil)))
                XCTAssertEqual(film.isVisible, !closes)
            }
            XCTAssertFalse(hasPictureInPicture)
        }
    }

    func testOutsideTheMacTheSystemCarriesTheFilmByItsBackground() throws {
        try withFilm { film, video in
            guard case let .record(data)? = page(video)?.runtime.value(of: "data") else { return XCTFail("the film has no page") }
            XCTAssertEqual([data["isPipMode"], data["isCarriedBySystem"]], [.bool(true), .bool(true)])
            XCTAssertTrue(film.isBorderless)
            XCTAssertEqual(film.title, translate(key: "VoiceOver.Common.PictureInPicture", []))
        }
    }

    func testAFilmIsQuietDuringACallAndStaysOverAQuestionInTheViewer() throws {
        try withFilm { film, _ in
            let place = film.frame, playing = { self.item?.isPlaying == true }
            XCTAssertTrue(Self.wait(10) { playing() })
            let resume = pauseGalleryVideo()
            XCTAssertFalse(playing())
            resume()
            XCTAssertTrue(playing())
            let context = try XCTUnwrap(item?.context as? StartContext), viewer = try open(Self.photo(1), context, on: XCTUnwrap(LoomPresentedWindow.presenter as? ShownWindows))
            InputDataUIHooks.install(mainWindow: { viewer }, loomEnvironment: { _ in context.loomUI })
            LoomAppUI.info("Question", for: viewer)
            XCTAssertEqual([viewer, film].map(LoomModals.has), [true, false])
            XCTAssertTrue(film.isVisible && film.staysOnTop && film.frame == place)
        }
    }

    func testAFilmThatTheSystemClosesStopsOnce() throws {
        try withFilm { film, _ in
            film.closedBySystem()
            XCTAssertFalse(film.isVisible || hasPictureInPicture)
            closePipVideo()
        }
    }

    func testTheLockTakesTheFilmAway() throws {
        try withFilm { film, _ in
            let shared = try XCTUnwrap(Self.context).sharedContext
            shared.lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
            XCTAssertTrue(Self.wait(5) { shared.lock.isResolved })
            XCTAssertTrue(shared.folder.key.change("1234"))
            _ = shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) }.start()
            defer {
                XCTAssertTrue(shared.folder.key.change(AppEncryptionParameters.defaultKey()))
                _ = shared.accountManager.transaction { $0.setAccessChallengeData(.none) }.start()
            }
            XCTAssertTrue(film.isVisible)
            shared.lock.lock()
            XCTAssertTrue(Self.wait(5) { !film.isVisible })
            XCTAssertFalse(hasPictureInPicture)
        }
    }

    private func send(_ kinds: [PlatformEventKind], to window: PortableWindow, at point: CGPoint) {
        window.mouseLocationOutsideOfEventStream = point
        for kind in kinds {
            window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, location: point))
        }
    }

    func testAShownCaptionGetsThePressWhereTheEmptyBarLiesOverItAndTheThumbnailsOfTheBarKeepTheirs() throws {
        try withScreens { screens, context in
            let window = try open(Self.photo(1), context, "A caption that is wider than the two thumbnails which stand under its lower edge", with: [Self.photo(2)], on: screens), pager = try XCTUnwrap(viewer).pager
            let bar = try XCTUnwrap(pager.controlsDocument), caption = try XCTUnwrap(pager.captionPanel).view, box = caption.convert(caption.bounds, to: nil)
            let thumbnail = box.intersection(bar.convert(bar.rect(of: try XCTUnwrap(bar.element(id: "1"))), to: nil)), point = CGPoint(x: box.minX + 12, y: thumbnail.midY), center = CGPoint(x: thumbnail.midX, y: thumbnail.midY), beside = CGPoint(x: 20, y: point.y)
            for (place, shown) in [(point, 1.0), (beside, 0)] {
                send([.mouseMoved], to: window, at: point)
                XCTAssertTrue(window.host(at: point) === caption)
                XCTAssertTrue(window.host(at: beside) === bar)
                window.mouseLocationOutsideOfEventStream = place
                caption.onEmit?("captionRested", [])
                XCTAssertEqual(caption.value(of: "shown")?.asDouble, shown)
            }
            XCTAssertTrue(window.host(at: point) === bar)
            send([.mouseMoved], to: window, at: center)
            XCTAssertTrue(window.host(at: center) === bar)
            bar.click(at: bar.convert(center, from: nil))
            XCTAssertEqual(pager.currentIndex, 1)
            send([.mouseMoved], to: window, at: point)
            XCTAssertTrue(window.host(at: point) === caption)
            caption.isHidden = true
            XCTAssertTrue(window.host(at: point) === bar)
        }
    }

    func testALongCaptionGrowsUpwardsUnderTheWheelAndGetsThePressOverTheControlsOfAFilm() throws {
        try withScreens { screens, context in
            let window = try open(Self.video, context, String(repeating: "Line\n", count: 40), on: screens), pager = try XCTUnwrap(viewer).pager
            let panel = try XCTUnwrap(pager.captionPanel), film = try XCTUnwrap(pager.selectedMagnifyView?.contentView as? SVideoView), place = film.convert(film.bounds, to: nil), controls = CGPoint(x: place.midX, y: place.maxY - 60)
            let height = panel.view.frame.height, bottom = pager.view.measuredFromBottom(panel.view.frame).minY
            var received: [LoomEventKind] = []
            panel.view.onHostPrimaryPointer = { event, _ in received.append(event.eventKind); return true }
            film.layoutSubtreeIfNeeded()
            send([.mouseMoved], to: window, at: controls)
            for grown in [height + 50, height, 400] {
                panel.view.dispatch("wheel", [.double(panel.view.frame.height - grown), .double(panel.view.frame.height), .double(panel.contentSize.height + panel.inset.height * 2), .double(0), .bool(false)])
                XCTAssertEqual(panel.view.frame.height, grown)
                XCTAssertEqual(pager.view.measuredFromBottom(panel.view.frame).minY, bottom)
                XCTAssertEqual(film.containsControls(at: controls), grown == height)
            }
            send([.mouseDown, .mouseUp], to: window, at: controls)
            XCTAssertEqual(received, [.primaryDown, .primaryUp])
        }
    }

    func testThePhotoOfTheViewerIsDrawnAboveItsDarkBackground() throws {
        func drawn(_ view: LoomHostView) -> [String] {
            (view.paintedPicture == nil ? [] : ["photo"]) + view.paintedSubviews.flatMap(drawn) + view.paintedOverlays.filter { $0 is LoomLayerHostRootLayer }.map { _ in "background" }
        }
        try withScreens { screens, context in
            _ = try open(Self.photo(1), context, on: screens)
            let pages = try XCTUnwrap(viewer).pager.view
            XCTAssertTrue(Self.wait(10) { drawn(pages).contains("photo") }, "\(drawn(pages))")
            XCTAssertEqual(drawn(pages), ["background", "photo"])
        }
    }

    func testTheGalleryKeepsAProtectedPhotoOutOfScreenRecordings() throws {
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), recorder = WindowRecorder(), page = LoomHostView(frame: window.root.bounds), photo = LoomHostView(frame: CGRect(x: 40, y: 30, width: 320, height: 240)), context = try openContext(window)
        window.system = recorder
        window.root.addSubview(page)
        page.addSubview(photo)

        let manager = context.captureExclusionManager, token = manager.addExclusion(for: window, view: photo)
        XCTAssertTrue(Self.wait(5) { !recorder.hidden.isEmpty })
        XCTAssertEqual(recorder.hidden.last??.size, photo.frame.size)
        page.frame.origin.x = 100
        manager.forceReapply(for: window)
        XCTAssertTrue(Self.wait(5) { recorder.hidden.last??.minX == 140 })
        manager.removeExclusion(token, for: window)
        XCTAssertTrue(Self.wait(5) { recorder.hidden.last == .some(nil) })
    }

    func testAVideoInTheGalleryPausesTheSoundOfTheAppAndLetsItGoOn() throws {
        try withScreens { _, context in
            let player = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: LocalFileReferenceMediaResource(localFilePath: Self.film.path, randomId: 1), name: nil, performer: nil, duration: 1, id: 0), streamable: false)
            let message = try stored(Self.video, in: context)
            context.sharedContext.show(player, attachVisible: nil)
            defer { context.sharedContext.endInlinePlayer(animated: false) }
            player.start()
            for sound in [APPlaybackState.Status.playing, .paused] {
                if sound == .paused { _ = player.pause() }
                XCTAssertEqual(player.state.status, sound)
                context.openGallery(.message(message))
                XCTAssertTrue(Self.wait(10) { (Platform.current.mediaControls as? MemoryMediaControls)?.item?.kind == .video })
                XCTAssertEqual(player.state.status, .paused)
                closeGalleryViewer(true)
                XCTAssertEqual(player.state.status, sound)
                closeGalleryViewer(false)
            }
        }
    }

    func testTheGalleryShowsAPictureOfAnSVGFileAndTakesItAwayWhenItIsClosed() throws {
        let folders = Folders(base: Platform.current.workspace), toast = LoomToast.presentProvider
        var notices = 0
        LoomToast.presentProvider = { _, _ in notices += 1; return nil }
        defer { LoomToast.presentProvider = toast }
        let source = Self.folder.appendingPathComponent("plan.svg"), downloads = Self.folder.appendingPathComponent("downloads").path
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><rect x="5" y="10" width="15" height="20" fill="red"/></svg>"#.utf8).write(to: source)
        try FileManager.default.createDirectory(atPath: downloads, withIntermediateDirectories: true)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: source.path, randomId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/svg+xml", size: nil,
                                     attributes: [.FileName(fileName: "plan.svg")], alternativeRepresentations: [])
        let pictures = { Set((try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "png" } ?? []) }, before = pictures()
        try withScreens(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), workspace: folders)) { _, context in
            _ = updateMediaDownloadSettingsInteractively(engine: context.engine) { $0.with(\.downloadFolder, downloads) }.start()
            defer { QuickLookPreview.current.hide() }
            let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            try context.openGallery(.file(file, stored(file, in: context, of: group)))
            XCTAssertTrue(Self.wait(60) { notices == 1 })
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads), [])
            try context.openGallery(.file(file, stored(file, in: context)))
            XCTAssertTrue(Self.wait(60) { !folders.shown.isEmpty })
            XCTAssertEqual(folders.shown.map(\.path), [downloads + "/plan.svg"])
            try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.programs.appendingPathComponent("DocumentFastService").path), "needs DocumentFastService")
            let shown = try XCTUnwrap(pictures().subtracting(before).first)
            XCTAssertEqual(try Data(contentsOf: shown).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
            QuickLookPreview.current.hide()
            XCTAssertTrue(Self.wait(5) { !FileManager.default.fileExists(atPath: shown.path) })
        }
    }
}
