import AppWiring
import EncryptionProvider
import Foundation
import GalleryUI
import InputDataUI
import IsolatedProcess
import LoomNavigation
import LoomSignalBridge
import LoomUI
import NetworkPrimitives
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
@testable import TelegramStart
import XCTest

final class GalleryWiringTests: XCTestCase {
    private final class NoServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind: NetworkEngineKind = .rust
        let datacenterId = 2
        var requestService: NetworkEngineRequestService { self }

        func makeEngine(context: MTContext) -> NetworkEngine { self }
        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}
        func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
    }

    private final class Recorder: LoomWindowSystem {
        var hidden: [CGRect?] = []
        func isOccluded(_: LoomViewWindow) -> Bool? { false }
        func visibleScreenFrame(of _: LoomViewWindow) -> CGRect? { nil }
        func setCaptureExclusion(_ rect: CGRect?, of _: LoomViewWindow) -> Bool { hidden.append(rect); return true }
        func isFullScreen(_: LoomViewWindow) -> Bool? { false }
        func titleChanged(of _: LoomViewWindow) {}
        func hasSheetOrMenu(_: LoomViewWindow) -> Bool { false }
    }

    private final class Screens: LoomWindowPresenter {
        var shown: [LoomPresentedWindow] = []
        func present(_ window: LoomPresentedWindow) { if !shown.contains(where: { $0 === window }) { shown.append(window) } }
        func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
        func place(_: LoomPresentedWindow, _: CGRect) {}
        func setFullScreen(_: LoomPresentedWindow, _: Bool) {}
        func setTitle(_: LoomPresentedWindow, _: String) {}
    }

    private final class OneScreen: PlatformScreens {
        let main: PlatformScreen? = PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), backingScaleFactor: 1)
        var all: [PlatformScreen] { main.map { [$0] } ?? [] }
        func observeParameters(_: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-wiring-" + UUID().uuidString)
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let subscriptions = DisposableSet()
    private static var usual: PlatformServicing!, shared: StartShared!, logger: Logger!, account: Account?, problem = "the account is not open"

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)))
        do {
            let opened = try StartFolder(folder, warn: { _ in })
            shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true)
        } catch {
            problem = "\(error)"
            return
        }
        logger = .shared
        let manager = shared.accountManager
        shared.openAccounts(with: hostWithoutServer(manager))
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

    private static func hostWithoutServer(_ manager: AccountManager<TelegramAccountManagerTypes>) -> OpenAccounts.Host {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: NoServer())
        let open = { (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: true, isSupportUser: false, rootPath: folder.path,
                          beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods)
        }
        return OpenAccounts.Host(open: open, openSignIn: open, setup: { _ in }, cleanup: { .complete() }, signsInToTest: true)
    }

    private static func wait(_ seconds: Double, until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    override func setUp() { AppHooks.install { nil } }

    private func openContext(_ window: PortableWindow = PortableWindow(size: CGSize(width: 800, height: 600))) throws -> StartContext {
        let account = try XCTUnwrap(Self.account, Self.problem)
        let context = StartContext(account, shared: Self.shared, window: window, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        addTeardownBlock { context.cleanup() }
        return context
    }

    func testOnlyDocumentsThatNeedAHelperArePrepared() {
        for (name, type, format) in [("md", nil, "md"), ("RTF", nil, "rtf"), ("svg", nil, "svg"), ("jpg", "image/jpeg", nil), ("zip", nil, nil)] as [(String, String?, String?)] {
            XCTAssertEqual(GalleryHooks.shared.documentPreviewFormat(name, type), format, name)
        }
    }

    func testALinkOfACaptionReachesTheAppAndItsAnswerComesBack() {
        var opened: [String] = [], answers: [Bool] = []
        GalleryHooks.shared.executeLink(inAppLink.callback("caption") { opened.append($0) }) { answers.append($0) }
        GalleryHooks.shared.executeLink("caption") { answers.append($0) }
        XCTAssertEqual(opened, ["caption"])
        XCTAssertEqual(answers, [true])
    }

    func testTheGalleryShowsThePicturesOfAnArticleInTheirOrder() {
        let pictures = (1 ... 3).map { TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: $0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []) }
        let empty = InstantPageCaption(text: .empty, credit: .empty), block = { (picture: TelegramMediaImage) in InstantPageBlock.image(id: picture.imageId, caption: empty, url: nil, webpageId: nil, spoiler: false) }
        let page = InstantPage(blocks: [block(pictures[1]), .paragraph(.plain("Text")), .collage(items: [block(pictures[2]), block(pictures[0])], caption: empty)],
                               media: Dictionary(uniqueKeysWithValues: pictures.map { ($0.imageId, EngineMedia($0)) }), isComplete: true, rtl: false, url: "", views: nil)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: nil, file: nil, story: nil, attributes: [], instantPage: page)))

        let shown = GalleryHooks.shared.instantPageMedias(webpage)
        XCTAssertEqual(shown.map(\.media.id), [pictures[1], pictures[2], pictures[0]].map(\.id))
        XCTAssertEqual(shown.map(\.index), [0, 1, 2])
        XCTAssertTrue(shown.allSatisfy { $0.webpage == webpage })
    }

    func testTheMediaKeysReachTheVideoOfTheGallery() throws {
        let usual = Platform.current, keys = MemoryMediaControls()
        Platform.install(Platform.headless(mediaControls: keys))
        defer { Platform.install(usual) }
        let control = try XCTUnwrap(GalleryHooks.shared.makeMediaPlaybackControl()), pressed = expectation(description: "the video hears the key")
        control.togglePlayPause = {
            pressed.fulfill()
            return true
        }
        control.activate()
        control.setupNowPlaying(videoTitle: "Holiday", status: MediaPlayerStatus(generationTimestamp: 0, duration: 60, dimensions: CGSize(width: 96, height: 64), timestamp: 12, baseRate: 1, volume: 1, seekId: 0, status: .playing))
        XCTAssertEqual(keys.item?.title, "Holiday")
        XCTAssertTrue(keys.send(.togglePlayPause))
        wait(for: [pressed], timeout: 5)
        control.clearNowPlaying()
        XCTAssertNil(keys.item)
    }

    private static func photo(_ id: Int64) -> TelegramMediaImage {
        let file = programs.appendingPathComponent("Logo_64.png").resolvingSymlinksInPath()
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
                                  representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 64), resource: LocalFileReferenceMediaResource(localFilePath: file.path, randomId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func withScreens(_ check: (Screens, StartContext) throws -> Void) throws {
        let screens = Screens()
        StartTheme.install { .standart }
        LoomPresentedWindow.presenter = screens
        defer {
            closeGalleryViewer(false)
            LoomPresentedWindow.presenter = nil
        }
        try check(screens, openContext())
    }

    private func open(_ media: Media, _ context: StartContext, on screens: Screens) throws -> PortableWindow {
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                              forwardInfo: nil, author: nil, text: "", attributes: [], media: [media], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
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

    func testClosingTheFullScreenWindowOfAVideoGivesTheVideoBackToTheViewer() throws {
        let usual = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), screens: OneScreen()))
        defer { Platform.install(usual) }
        let video = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: Self.film.path, randomId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
                                      attributes: [.Video(duration: 1, size: PixelDimensions(width: 96, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        try withScreens { screens, context in
            let window = try open(video, context, on: screens)
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, keyPress: 3, location: .zero))
            let film = try XCTUnwrap(screens.shown.last)
            XCTAssertFalse(film === window)
            XCTAssertTrue(closes(film))
            XCTAssertTrue(film.root.subviews.isEmpty)
            XCTAssertTrue(closes(window))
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
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), recorder = Recorder(), page = LoomHostView(frame: window.root.bounds), photo = LoomHostView(frame: CGRect(x: 40, y: 30, width: 320, height: 240)), context = try openContext(window)
        window.system = recorder
        window.root.addSubview(page)
        page.addSubview(photo)

        let show = try XCTUnwrap(GalleryHooks.shared.addCaptureExclusion(context, window, photo))
        XCTAssertTrue(Self.wait(5) { !recorder.hidden.isEmpty })
        XCTAssertEqual(recorder.hidden.last??.size, photo.frame.size)
        page.frame.origin.x = 100
        GalleryHooks.shared.reapplyCaptureExclusion(context, window)
        XCTAssertTrue(Self.wait(5) { recorder.hidden.last??.minX == 140 })
        show()
        XCTAssertTrue(Self.wait(5) { recorder.hidden.last == .some(nil) })
    }

    func testAVideoInTheGalleryPausesTheSoundOfTheAppAndLetsItGoOn() throws {
        let context = try openContext(), player = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: LocalFileReferenceMediaResource(localFilePath: Self.film.path, randomId: 1), name: nil, performer: nil, duration: 1, id: 0), streamable: false)
        XCTAssertFalse(GalleryHooks.shared.pauseGlobalAudio(context))
        Self.shared.show(player, attachVisible: nil)
        defer { Self.shared.endInlinePlayer(animated: false) }
        player.start()
        XCTAssertEqual(player.state.status, .playing)
        XCTAssertTrue(GalleryHooks.shared.pauseGlobalAudio(context))
        XCTAssertEqual(player.state.status, .paused)
        XCTAssertFalse(GalleryHooks.shared.pauseGlobalAudio(context))
        GalleryHooks.shared.resumeGlobalAudio(context)
        XCTAssertEqual(player.state.status, .playing)
    }

    func testTheGalleryGetsAPictureOfAnSVGFileAndNothingAfterItIsClosed() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.programs.appendingPathComponent("DocumentFastService").path), "needs DocumentFastService")
        let file = Self.folder.appendingPathComponent("plan.svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><rect x="5" y="10" width="15" height="20" fill="red"/></svg>"#.utf8).write(to: file)
        let format = try XCTUnwrap(GalleryHooks.shared.documentPreviewFormat("svg", nil))
        var closed = 0, shown: [(data: Data, ext: String)?] = []
        GalleryHooks.shared.prepareDocumentPreview(file, format) { _ in DispatchQueue.main.async { closed += 1 } }()
        _ = GalleryHooks.shared.prepareDocumentPreview(file, format) { document in DispatchQueue.main.async { shown.append(document) } }
        XCTAssertTrue(Self.wait(60) { !shown.isEmpty })
        XCTAssertEqual(shown.first??.ext, "png")
        XCTAssertEqual(shown.first??.data.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(closed, 0)
    }
}
