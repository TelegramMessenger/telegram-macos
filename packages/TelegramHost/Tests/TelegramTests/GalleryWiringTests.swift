import ChatCore; import AccountTestSupport
import AppWiring
import BuildConfig
import Foundation
@testable import GalleryUI
import InAppSettings
import InputDataUI
import IsolatedProcess
import Localization
import LockdownMode
import LoomNavigation
import LoomSignalBridge
@_spi(LoomDesktop) import LoomUI
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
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

final class GalleryWiringTests: XCTestCase {
    private final class Folders: DesktopWorkspace {
        private(set) var shown: [URL] = []
        override func activateFileViewerSelecting(_ urls: [URL]) { shown += urls }
        override func openURI(_ uri: String) -> Bool { URL(string: uri).map { shown.append($0) } != nil }
    }

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-wiring-" + UUID().uuidString)
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private let filmWindows = HeadlessWindows()
    private var item: MGalleryVideoItem?
    private func screens(_ screens: PlatformScreen...) -> PlatformServicing {
        Platform.headless(windows: filmWindows, isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} }), input: WindowInput.start())
    }

    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let video = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: film.path, randomId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
                                                 attributes: [.Video(duration: 1, size: PixelDimensions(width: 96, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
    private static let windows = HeadlessWindows()
    private static let subscriptions = DisposableSet()
    private static var usual: PlatformServicing!, shared: StartShared!, logger: Logger!, account: Account?, problem = "the account is not open"

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless(windows: windows, isolatedHelpers: ProcessIsolatedBackend(directory: programs)))
        do {
            let opened = try StartFolder(folder, warn: { _ in })
            shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true)
        } catch {
            problem = "\(error)"
            return
        }
        logger = .shared
        let manager = shared.accountManager
        shared.openAccounts(with: .offline(at: folder.path, manager: manager))
        subscriptions.add(shared.openAccounts.signIns.start(next: { request in
            guard let account = request?.account else { return }
            _ = (account.postbox.transaction { transaction in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), state: nil, invalidatedChannels: []))
            } |> mapToSignal {
                manager.transaction { transaction in
                    transaction.updateRecord(account.id) { _ in AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: .test))], temporarySessionId: nil) }
                    transaction.setCurrentId(account.id)
                    transaction.removeAuth()
                }
            }).start()
        }))
        subscriptions.add((shared.openAccounts.states |> deliverOnMainQueue).start(next: { account = account ?? $0.primary }))
        shared.openAccounts.start()
        shared.beginNewAuth(testingEnvironment: true)
        _ = wait(60) { account != nil }
    }

    override class func tearDown() {
        subscriptions.dispose()
        if let usual { Platform.install(usual) }
        temporaryMediaFolder = NSTemporaryDirectory()
        try? FileManager.default.removeItem(at: folder)
    }

    override func setUp() {
        StartTheme.install()
        AppHooks.install { nil }
    }

    private func openContext(_ window: PortableWindow = PortableWindow(size: CGSize(width: 800, height: 600))) throws -> StartContext {
        let account = try XCTUnwrap(Self.account, Self.problem)
        let context = StartContext(account, shared: Self.shared, window: window, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        addTeardownBlock { context.cleanup() }
        return context
    }

    private func webpage(_ picture: TelegramMediaImage, _ article: InstantPage? = nil) -> TelegramMediaWebpage {
        TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: picture, file: nil, story: nil, attributes: [], instantPage: article)))
    }

    private static func picture(_ id: Int64, _ resource: TelegramMediaResource? = nil) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
                           representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 64), resource: resource ?? LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func stored(_ media: Media, in context: StartContext, of group: TelegramGroup? = nil) throws -> Message {
        let id = MessageId(peerId: group?.id ?? context.peerId, namespace: Namespaces.Message.Cloud, id: 1)
        if let resource = (media as? TelegramMediaFile)?.resource as? LocalFileReferenceMediaResource {
            try context.account.postbox.mediaBox.storeResourceData(resource.id, data: Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)), synchronous: true)
        }
        var message: Message?
        _ = (context.account.postbox.transaction { transaction -> Message? in
            if let group { transaction.updatePeersInternal([group]) { $1 } }
            _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [media])], location: .Random)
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

    private func open(_ media: Media, _ context: StartContext, _ text: String = "", on screens: ShownWindows) throws -> PortableWindow {
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                              forwardInfo: nil, author: nil, text: text, attributes: [], media: [media], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let before = screens.shown.last
        context.openGallery(.media([media], parent: message))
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

    func testTheQuestionAboutALinkStandsInTheViewerAndWhatOpensStandsInTheMainWindow() throws {
        let browser = Folders(base: Platform.current.workspace), address = "https://example.org/", main = PortableWindow(size: CGSize(width: 800, height: 600)), context = try openContext(main)
        let libraries = StartLibraries(Self.shared, window: main), environment = LoomUIEnvironment { libraries.context() }, presentToast = LoomToast.presentProvider, rule = LockdownMode.rule(for: .links)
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
                    window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, keyPress: key.rawValue, location: .zero))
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
            let press = { (key: KeyboardKey) in window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, keyPress: key.rawValue, location: .zero)) }
            press(.F)
            XCTAssertEqual([screens.shown.count, window.isFullScreen ? 1 : 0], [shown, 1])
            XCTAssertEqual(films().map(\.frame), [window.root.bounds])
            press(.Escape)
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
                video.interactions?.togglePictureInPicture()
                XCTAssertFalse(film.isVisible || hasPictureInPicture)
                XCTAssertNotNil(viewer)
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

    func testTheViewerTakesTheKeysBackOnlyWhileTheProgramIsInFront() throws {
        try withScreens { screens, context in
            let window = try open(Self.photo(1), context, on: screens)
            for isInFront in [true, false] {
                Self.windows.applicationIsActive = isInFront
                window.isKeyWindow = false
                XCTAssertEqual(window.isKeyWindow, isInFront)
            }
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
            let viewer = try open(Self.photo(1), XCTUnwrap(item?.context as? StartContext), on: XCTUnwrap(LoomPresentedWindow.presenter as? ShownWindows))
            let libraries = StartLibraries(Self.shared, window: viewer), environment = LoomUIEnvironment { libraries.context() }
            InputDataUIHooks.install(mainWindow: { viewer }, loomEnvironment: { _ in environment })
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
            Self.shared.lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
            XCTAssertTrue(Self.wait(5) { Self.shared.lock.isResolved })
            XCTAssertTrue(Self.shared.folder.key.change("1234"))
            _ = Self.shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) }.start()
            defer {
                XCTAssertTrue(Self.shared.folder.key.change(AppEncryptionParameters.defaultKey()))
                _ = Self.shared.accountManager.transaction { $0.setAccessChallengeData(.none) }.start()
            }
            XCTAssertTrue(film.isVisible)
            Self.shared.lock.lock()
            XCTAssertTrue(Self.wait(5) { !film.isVisible })
            XCTAssertFalse(hasPictureInPicture)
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
            Self.shared.show(player, attachVisible: nil)
            defer { Self.shared.endInlinePlayer(animated: false) }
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
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: source.path, randomId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/svg+xml", size: nil,
                                     attributes: [.FileName(fileName: "plan.svg")], alternativeRepresentations: [])
        let pictures = { Set((try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "png" } ?? []) }, before = pictures()
        try withScreens(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), workspace: folders)) { _, context in
            _ = updateMediaDownloadSettingsInteractively(postbox: context.account.postbox) { $0.with(\.downloadFolder, downloads) }.start()
            defer { QuickLookPreview.current.hide() }
            let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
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
