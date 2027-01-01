import AccountTestSupport
@testable import AppAnalytics
#if canImport(ImageDecodeServer)
import ImageDecodeServer
#endif
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import Localization
@testable import LockdownMode
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import UITestSupport
import XCTest
@testable import GalleryUI

final class ViewerContext: TestAccountContext, LoomUIContextProviding, FetchManagerContextProviding {
    let chats = try! PrivateChats()
    let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private(set) lazy var fetchManager: FetchManager = FetchManagerImpl(engine: engine, storeManager: nil)
    override var account: Account { chats.engine.account }
    override var engine: TelegramEngine { chats.engine }
}

final class GallerySavingTests: XCTestCase {
    private let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM4oaGBFTEMLQkAgl1GAWqNFmsAAAAASUVORK5CYII=")!
    private let resource = LocalFileMediaResource(fileId: 2, size: 74), loading = [20, 21].map { LocalFileMediaResource(fileId: $0, size: nil) }
    private let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let windows = HeadlessWindows()
    private var panels = StandInPanels()
    private var pasteboard = StandInPasteboard()
    private var chats: PrivateChats!
    private var notices: [String] = []
    private var noticeWindow: PlatformWindow?
    private var press: ((String) -> Void)?
    private var downloads: [(data: Data, answer: Subscriber<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError>)] = []
    private var running = 0
    private var saved: Data? { try? Data(contentsOf: place) }
    private var copy: URL? { pasteboard.filePaths?.first.map(URL.init(fileURLWithPath:)) }

    private func open(_ name: String, isLoaded: Bool, isLocked: Bool = false, photos: [TelegramMediaImage] = []) throws -> GalleryViewer {
        closeGalleryViewer(false)
        let platform = Platform.current
        let toast = LoomToast.presentProvider
        (notices, panels, pasteboard) = ([], StandInPanels(), StandInPasteboard())
        let window = Hosts.current.popupWindow(CGRect(x: 0, y: 0, width: 900, height: 600))
        Platform.install(Platform.headless(windows: windows, pasteboard: pasteboard, filePanels: panels))
        TestTheme.install()
        GalleryHooks.install()
        InputDataUIHooks.install(mainWindow: { window })
        LoomToast.presentProvider = { [unowned self] request, window in
            notices.append(request.text)
            noticeWindow = window
            press = request.callback
            return nil
        }
        let context = ViewerContext(window: window)
        panels.answer = place
        try? FileManager.default.removeItem(at: place)
        addTeardownBlock { [place] in
            closeGalleryViewer(false)
            LoomToast.presentProvider = toast
            Platform.install(platform)
            context.chats.close()
            try? FileManager.default.removeItem(at: place)
        }
        chats = context.chats
        if isLoaded { chats.engine.account.postbox.mediaBox.storeResourceData(resource.id, data: picture, synchronous: true) }
        chats.engine.account.postbox.mediaBox.fetchResource = { [unowned self] resource, _, _ in
            Signal { subscriber in
                DispatchQueue.main.async {
                    self.downloads.append((self.bytes(resource), subscriber))
                    self.running += 1
                }
                return ActionDisposable { DispatchQueue.main.async { self.running -= 1 } }
            }
        }
        let media: [EngineRawMedia] = photos.isEmpty ? [file(name, "image/png")] : photos
        openGallery(context: context, .media(media, parent: context.chats.open.withUpdatedMedia(media).withUpdatedFlags(isLocked ? .CopyProtected : [])), from: nil, nil)
        XCTAssertTrue(waits { viewer?.pager.selectedItem != nil && (isLoaded || running == 1) })
        XCTAssertTrue(waits { downloads.forEach { $0.answer.putError(.generic) }; return running == 0 })
        XCTAssertEqual(viewer?.pager.navigation?.presentationOverride?.colors.isDark, true)
        return try XCTUnwrap(viewer)
    }

    private func file(_ name: String, _ type: String, _ attributes: [TelegramMediaFileAttribute] = [], _ other: LocalFileMediaResource? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: other ?? resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: type, size: resource.size, attributes: attributes + [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    private func photo(_ resource: LocalFileMediaResource) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: resource.fileId), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1280, height: 1280), resource: self.resource, progressiveSizes: [], immediateThumbnailData: nil),
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 2560, height: 2560), resource: resource, progressiveSizes: [], immediateThumbnailData: nil),
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func bytes(_ other: EngineRawMediaResource) -> Data { other.id == resource.id ? picture : picture + Data(other.id.stringRepresentation.utf8) }

    private func finishDownload() {
        downloads.forEach { $0.answer.putNext(.dataPart(resourceOffset: 0, data: $0.data, range: 0 ..< Int64($0.data.count), complete: true)) }
    }

    private func downloadsToPlace(isFolder: Bool) throws {
        EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + UUID().uuidString, processType: "tests", launchSpecificId: 1)
        if isFolder { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false) } else { try Data([1]).write(to: place) }
        _ = updateMediaDownloadSettingsInteractively(engine: chats.engine) { [place] in $0.with(\.downloadFolder, place.path) }.start()
        settle()
    }

    private func forbid(whileAsking ask: () -> Void = {}) {
        let chat = chats.open.id.peerId, asked = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        _ = chats.engine.account.postbox.transaction { XCTAssertEqual(asked.wait(timeout: .now() + 5), .success); $0.updatePeerCachedData(peerIds: [chat]) { _, _ in CachedUserData().withUpdatedFlags(.copyProtectionEnabled) } }.start(completed: { done.signal() })
        ask()
        asked.signal()
        done.wait()
    }

    private func settle() {
        for _ in 0 ..< 5 {
            var isDone = false
            let base = chats.engine.account.postbox
            let queues = base.mediaBox.resourceData(resource) |> take(1) |> mapToSignal { _ in base.transaction { _ in } } |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
            _ = queues.start(completed: { isDone = true })
            XCTAssertTrue(waits { isDone })
        }
    }

    func testAFileIsSavedAndCopiedUnderItsOwnNameUnlessItsChatForbidsItEvenAtTheLastMoment() throws {
        let defaults = LockdownMode.defaults
        let suite = UUID().uuidString
        LockdownMode.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            LockdownMode.defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = defaults
        }
        for (name, isLocked, isLockedLate) in [("plan.png", false, false), ("plan.png", true, false), ("setup.sh", false, false), ("setup.sh", false, true)] {
            LockdownMode.isEnabled = name == "setup.sh"
            let viewer = try open(name, isLoaded: true, isLocked: isLocked)
            let ask = { viewer.copy(); for _ in 0 ..< 2 { viewer.saveAs() } }
            isLockedLate ? forbid(whileAsking: ask) : ask()
            settle()
            let names = isLocked || isLockedLate ? [] : [name]
            XCTAssertTrue(waits { saved == (names.isEmpty ? nil : picture) })
            XCTAssertEqual(panels.saved, names)
            XCTAssertEqual([copy?.lastPathComponent].compactMap { $0 }, names)
            XCTAssertEqual(notices, Array(repeating: translate(key: names.isEmpty ? "CopyRestricted.Chat" : "Context.Alert.Copied", []), count: isLockedLate ? 2 : 1))
            XCTAssertTrue(isLocked || isLockedLate || noticeWindow === InputDataUIHooks.mainWindow())
        }
        let viewer = try open("setup.sh", isLoaded: true)
        LockdownMode.setRule(.never, for: .riskyFiles)
        viewer.copy()
        viewer.saveAs()
        settle()
        XCTAssertNil(copy)
        XCTAssertEqual(panels.saved, [])
    }

    func testEveryKindOfPageGivesItsFileUnderItsNameAndAPictureGoesAlongWithIt() throws {
        var pictures = 0
        #if canImport(ImageDecodeServer)
        let service = ImageDecodeService.headless(), reader = ImageDecodeClient.shared
        ImageDecodeClient.install(ImageDecodeClient { service })
        defer { ImageDecodeClient.install(reader) }
        pictures = 1
        #endif
        let viewer = try open("plan.png", isLoaded: true), context = viewer.pager.selectedItem!.context, size = CGSize(width: 90, height: 60)
        let resources = (0 ..< 5).map { LocalFileMediaResource(fileId: 10 + $0, size: 75) }, bytes = resources.map { picture + [UInt8($0.fileId)] }
        for (resource, data) in zip(resources, bytes) { chats.engine.account.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true) }
        let film = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 8, height: 8), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let clip = file("clip.mp4", "video/mp4", [film], resources[2]), moon = file("moon.mp4", "video/mp4", [film, .Animated], resources[3])
        func entry(_ media: EngineRawMedia) -> GalleryEntry { .media(media, 0, chats.open.withUpdatedMedia([media])) }
        let face = GalleryEntry.photo(index: 0, stableId: 1, photo: photo(resources[4]), reference: nil, peer: chats.open.author!, message: nil, date: 0, caption: nil, publicPhoto: nil)
        let pages: [(MGalleryItem, String, Int)] = [
            (MGalleryPhotoItem(context, entry(photo(resources[0])), size), ".jpg", pictures),
            (MGalleryPhotoItem(context, entry(file("plan.png", "image/png", [], resources[1])), size), "plan.png", pictures),
            (MGalleryVideoItem(context, entry(clip), size), "clip.mp4", 0),
            (MGalleryGIFItem(context, entry(moon), size), "moon.mp4", 0),
            (MGalleryPeerPhotoItem(context, face, size), ".jpg", pictures),
        ]
        windows.update(viewer.window) { $0.isOrderedIn = true }
        var isTold = false
        panels.willSave = { [unowned self] in isTold = Analytics.shared.screens.presenting.contains(ObjectIdentifier(panels)) }
        for ((page, name, count), picture) in zip(pages, bytes) {
            try? FileManager.default.removeItem(at: place)
            _ = pasteboard.write(fileURLs: [], images: [])
            (isTold, noticeWindow) = (false, nil)
            page.export(for: viewer.window)?.save()
            XCTAssertTrue(waits { saved == picture }, name)
            XCTAssertEqual(panels.saved.last?.hasSuffix(name), true, name)
            XCTAssertTrue(isTold, name)
            page.export(for: viewer.window)?.copy()
            XCTAssertTrue(waits { noticeWindow != nil }, name)
            XCTAssertEqual(copy?.lastPathComponent.hasSuffix(name), true, name)
            XCTAssertEqual(copy.flatMap { try? Data(contentsOf: $0) }, picture, name)
            XCTAssertEqual(pasteboard.pictures.map(\.width), Array(repeating: 8, count: count), name)
            XCTAssertTrue(noticeWindow === viewer.window, name)
        }
    }

    func testNothingIsWrittenOnceTheChatForbidsItWhileTheFileIsLoadedThePanelIsOpenOrThePictureIsRead() throws {
        for (isLoaded, isCopied) in [(false, false), (false, true), (true, false), (true, true)] {
            let viewer = try open("plan.png", isLoaded: isLoaded)
            let reading = DispatchSemaphore(value: 0)
            ImageDecodeClient.synchronousQueue.async { reading.wait() }
            if isLoaded { panels.willSave = { [unowned self] in forbid() } }
            isCopied ? viewer.copy() : viewer.saveAs()
            XCTAssertTrue(waits { isLoaded || running == 1 })
            if isLoaded { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5)) }
            if !isLoaded || isCopied { forbid() }
            if isLoaded { reading.signal() } else { finishDownload() }
            XCTAssertTrue(waits { notices.last == translate(key: "CopyRestricted.Chat", []) }, "\(isLoaded) \(isCopied) \(notices)")
            if !isLoaded { reading.signal() }
            settle()
            XCTAssertNil(saved)
            XCTAssertNil(copy)
        }
    }

    func testAClosedViewerStopsItsCopyAndItsDownloadButNotASaveWhosePlaceIsChosen() throws {
        try autoreleasepool {
            let viewer = try open("plan.png", isLoaded: true)
            viewer.copy()
            viewer.saveAs()
            closeGalleryViewer(false)
        }
        forbid()
        settle()
        XCTAssertEqual(notices, [])
        XCTAssertEqual(panels.saved, [])
        for isCopied in [true, false] {
            try autoreleasepool {
                let viewer = try open("plan.png", isLoaded: false)
                isCopied ? viewer.copy() : viewer.saveAs()
                XCTAssertTrue(waits { running == 1 })
                closeGalleryViewer(false)
            }
            if !isCopied { finishDownload() }
            XCTAssertTrue(waits { running == 0 && saved == (isCopied ? nil : picture) })
        }
        try autoreleasepool {
            let viewer = try open("", isLoaded: true, photos: loading.map(photo))
            viewer.saveAs(true)
            viewer.pager.next()
            viewer.saveAs(true)
            XCTAssertTrue(waits { running == 2 })
            closeGalleryViewer(false)
        }
        XCTAssertTrue(waits { running == 0 })
    }

    func testACopyDoesNotReplaceWhatWasCopiedAfterItNorStopASave() throws {
        let viewer = try open("plan.png", isLoaded: true)
        try downloadsToPlace(isFolder: true)
        viewer.saveAs(true)
        viewer.copy()
        pasteboard.copy("newer")
        settle()
        XCTAssertTrue(waits { (try? FileManager.default.contentsOfDirectory(atPath: place.path)) == ["plan.png"] })
        XCTAssertEqual(pasteboard.string(forType: .string), "newer")
        XCTAssertEqual(notices, [])
    }

    func testAPictureThatIsNotLoadedIsDownloadedAndThenCopiedOrSaved() throws {
        for isCopied in [false, true] {
            let viewer = try open("plan.png", isLoaded: false)
            let start = { isCopied ? viewer.copy() : viewer.saveAs() }
            start()
            XCTAssertTrue(waits { notices == [translate(key: "AppUpdate.Downloading", [])] && running == 1 }, "\(notices)")
            if isCopied {
                viewer.pager.selectedItem?.export(for: viewer.window)?.copy()
                XCTAssertTrue(waits { notices.count == 2 && running == 1 })
                press?("button")
            } else {
                downloads.forEach { $0.answer.putError(.generic) }
                XCTAssertTrue(waits { notices.last == translate(key: "UnknownError", []) })
            }
            XCTAssertTrue(waits { running == 0 })
            start()
            XCTAssertTrue(waits { running == 1 })
            finishDownload()
            XCTAssertTrue(waits { running == 0 && (isCopied ? copy.flatMap { try? Data(contentsOf: $0) } : saved) == picture })
        }
    }

    func testEveryPhotoSavedWhileAnotherLoadsReachesTheDownloadFolderOnceOrTellsWhyNot() throws {
        for isWritable in [true, false] {
            let viewer = try open("", isLoaded: true, photos: loading.map(photo))
            try downloadsToPlace(isFolder: isWritable)
            for _ in 0 ..< 2 { viewer.saveAs(true) }
            viewer.pager.next()
            viewer.saveAs(true)
            viewer.copy()
            settle()
            XCTAssertTrue(waits { running == 2 })
            finishDownload()
            var files: [Data]? { try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil).compactMap { try? Data(contentsOf: $0) }.sorted { $0.lexicographicallyPrecedes($1) } }
            XCTAssertEqual(waits(isWritable ? 5 : 0.5) { LoomDocumentModal.presented.contains { $0.presentingWindow === viewer.window } }, isWritable)
            XCTAssertTrue(waits { notices.filter { $0 == translate(key: "UnknownError", []) }.count == (isWritable ? 0 : 2) }, "\(notices)")
            XCTAssertTrue(waits { copy.flatMap { try? Data(contentsOf: $0) } == bytes(loading[1]) })
            XCTAssertTrue(waits { files == (isWritable ? loading.map(bytes) : nil) })
            settle()
            XCTAssertEqual(files, isWritable ? loading.map(bytes) : nil)
        }
    }

    func testASavedFilmIsInTheDownloadFolderWhenItIsSaidToBeAndACancelledOneIsNot() throws {
        for (isLoaded, isCancelled) in [(true, false), (false, false), (false, true)] {
            let viewer = try open("plan.png", isLoaded: isLoaded)
            let item = try XCTUnwrap(viewer.pager.selectedItem)
            let present = LoomToast.presentProvider
            try downloadsToPlace(isFolder: true)
            var names: [String]? { try? FileManager.default.contentsOfDirectory(atPath: place.path) }
            LoomToast.presentProvider = { XCTAssertEqual(names, isLoaded ? ["plan.png"] : []); return present?($0, $1) }
            try viewer.downloadVideo(XCTUnwrap(item.entry.file), message: XCTUnwrap(item.entry.message))
            XCTAssertTrue(waits { !notices.isEmpty && (isLoaded || running == 1) })
            if isCancelled {
                accountFetchManager(for: item.context)?.cancelInteractiveFetches(resourceId: resource.id.stringRepresentation)
                XCTAssertTrue(waits { running == 0 })
                _ = chats.engine.account.postbox.mediaBox.fetchedResource(resource, parameters: nil).start()
                XCTAssertTrue(waits { running == 1 })
            }
            finishDownload()
            XCTAssertEqual(waits(isCancelled ? 0.5 : 5) { names == ["plan.png"] }, !isCancelled)
            XCTAssertEqual(notices, [translate(key: isLoaded ? "Gallery.Context.Alert.Downloaded" : "Gallery.Context.Alert.Downloading", [])])
        }
    }

    func testCancellingAFilmDownloadEndsTheRequest() throws {
        let viewer = try open("plan.png", isLoaded: false)
        let item = try XCTUnwrap(viewer.pager.selectedItem)
        let message = try XCTUnwrap(item.entry.message)
        var ended = 0
        let file = try XCTUnwrap(item.entry.file)
        downloadToShow(file, from: message, context: item.context, in: { viewer.window }, ended: { ended += 1 }) { _, _, _ in }
        XCTAssertTrue(waits { running == 1 })
        messageMediaFileCancelInteractiveFetch(context: item.context, messageId: message.id, file: file)
        XCTAssertTrue(waits { running == 0 && ended == 1 })
    }

    func testSavingAFilmEndsWithoutTheNoticeWhenItCannotBeCopiedOrTheChatForbidsIt() throws {
        for isForbidden in [false, true] {
            let viewer = try open("plan.png", isLoaded: true)
            let item = try XCTUnwrap(viewer.pager.selectedItem)
            try downloadsToPlace(isFolder: false)
            if isForbidden { forbid() }
            var ended = 0
            try downloadToShow(XCTUnwrap(item.entry.file), from: XCTUnwrap(item.entry.message), context: item.context, in: { viewer.window }, ended: { ended += 1 }) { _, _, _ in
                XCTFail("nothing was saved")
            }
            XCTAssertTrue(waits { ended == 1 && !notices.isEmpty })
            XCTAssertEqual(notices, [translate(key: isForbidden ? "CopyRestricted.Chat" : "UnknownError", [])])
        }
    }

    func testTheDownloadButtonStartsNothingWhenTheViewerWasClosedBeforeTheAnswer() throws {
        for isClosed in [true, false] {
            try autoreleasepool {
                let viewer = try open("plan.png", isLoaded: false)
                let entry = try XCTUnwrap(viewer.pager.selectedItem?.entry)
                try viewer.downloadVideo(XCTUnwrap(entry.file), message: XCTUnwrap(entry.message))
                if isClosed { closeGalleryViewer(false) }
            }
            XCTAssertEqual(waits(isClosed ? 0.5 : 5) { running == 1 }, !isClosed)
            XCTAssertEqual(notices, isClosed ? [] : [translate(key: "Gallery.Context.Alert.Downloading", [])])
        }
    }
}
