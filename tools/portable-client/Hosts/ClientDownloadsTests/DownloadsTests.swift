import ClientDownloads
import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import XCTest

final class DownloadsTests: XCTestCase {
    private let content = Data((0 ..< 4000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private let server = FakeServer(), desktop = FakeDesktop()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private lazy var box = MediaBox(basePath: root.appendingPathComponent("media").path, isMainProcess: false)
    private lazy var downloads = Downloads(box)
    private lazy var report = Document("report", size: Int64(content.count))
    private lazy var source = DownloadSource(report, name: "report?.pdf", fetch: box.fetchedResource(report, parameters: nil))
    private lazy var saver = FileSaver(downloads, workspace: self.desktop, panels: self.desktop) { [weak self] in self?.notices.append($0) }
    private var notices: [FileSaver.Notice] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        desktop.defaultDownloadDirectory = root.appendingPathComponent("downloads").path
        box.fetchResource = { [server] _, _, _ in server.fetch() }
    }

    override func tearDown() {
        var isOpen = false
        let _ = (box.cacheStorageBox.totalSize() |> deliverOnMainQueue).start(next: { _ in isOpen = true })
        wait("the cache database is open") { isOpen }
        try? FileManager.default.removeItem(at: root)
    }

    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    private var kept: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: desktop.defaultDownloadDirectory)) ?? []).sorted() }

    private func bytes(_ url: URL?) -> Data? { url.flatMap { try? Data(contentsOf: $0) } }

    private var isKept: Bool { kept == ["report_.pdf"] && bytes(root.appendingPathComponent("downloads/report_.pdf")) == content }

    private var stored: [URL] { notices.compactMap { if case let .stored(url) = $0 { return url } else { return nil } } }

    private var failures: [Error] { notices.compactMap { if case let .failed(error) = $0 { return error } else { return nil } } }

    private func begin() {
        saver.press(source)
        wait("the server is asked") { server.active == 1 }
    }

    func testPressingARemoteFileDownloadsItWithProgressAndKeepsACopy() {
        var states: [Downloads.State] = []
        downloads.changed = { [unowned self] _ in states.append(downloads.state(report)) }
        XCTAssertEqual(downloads.state(report), .remote)
        begin()
        XCTAssertTrue(downloads.state(report).isFetching)
        server.send(content.prefix(1000), at: 0)
        wait("progress is shown") { downloads.state(report) == .fetching(0.25) }
        server.send(content.dropFirst(1000), at: 1000, end: true)
        wait("the copy is kept") { isKept && downloads.state(report) == .local }
        XCTAssertEqual(states.last, .local)
        XCTAssertEqual(states.filter { $0 == .remote }, [])
        XCTAssertTrue(notices.isEmpty)
        XCTAssertEqual(server.active, 0)
    }

    func testPressingAgainCancelsAndTheNextPressContinues() {
        begin()
        server.send(content.prefix(1000), at: 0)
        wait("progress is shown") { downloads.state(report) == .fetching(0.25) }
        saver.press(source)
        XCTAssertEqual(downloads.state(report), .remote)
        wait("the request is dropped") { server.active == 0 }
        settle()
        XCTAssertEqual(downloads.state(report), .remote)
        begin()
        XCTAssertEqual(server.requests, 2)
        wait("progress is kept") { downloads.state(report) == .fetching(0.25) }
        server.send(content.dropFirst(1000), at: 1000, end: true)
        wait("the copy is kept") { isKept }
        XCTAssertTrue(notices.isEmpty)
    }

    func testADownloadWhoseCacheIsRemovedStartsAgainAndStillReports() {
        let target = root.appendingPathComponent("chosen.pdf")
        desktop.answer = .chosen(target)
        saver.saveAs(source)
        wait("the server is asked") { server.active == 1 }
        server.send(content.prefix(1000), at: 0)
        wait("progress is shown") { downloads.state(report) == .fetching(0.25) }
        let _ = box.removeCachedResources([report.id], force: true).start()
        wait("the server is asked again") { server.requests == 2 && server.active == 1 }
        server.fail()
        wait("the failure is reported") { failures.first is Downloads.Interrupted }
        XCTAssertEqual(downloads.state(report), .remote)
        saver.saveAs(source)
        wait("the server is asked once more") { server.requests == 3 && server.active == 1 }
        let _ = box.removeCachedResources([report.id], force: true).start()
        wait("the server is asked for the rest") { server.requests == 4 && server.active == 1 }
        server.send(content, at: 0, end: true)
        wait("the file is written") { bytes(target) == content }
        XCTAssertEqual(notices.count, 1)
    }

    func testAFailedDownloadIsReportedAndCanBeRepeated() {
        begin()
        server.fail()
        wait("the failure is reported") { !failures.isEmpty }
        XCTAssertTrue(failures.first is Downloads.Interrupted)
        XCTAssertEqual(downloads.state(report), .remote)
        XCTAssertEqual(kept, [])
        begin()
        server.send(content, at: 0, end: true)
        wait("the copy is kept") { isKept }
        XCTAssertEqual(notices.count, 1)
    }

    func testPressingALocalFileShowsItsCopyInTheFolder() {
        box.storeResourceData(report.id, data: content, synchronous: true)
        XCTAssertEqual(downloads.state(report), .local)
        saver.press(source)
        wait("the copy is shown") { desktop.revealed.count == 1 }
        saver.press(source)
        wait("the same copy is shown again") { desktop.revealed.count == 2 }
        XCTAssertEqual(Set(desktop.revealed).count, 1)
        XCTAssertEqual(kept, ["report_.pdf"])
        XCTAssertEqual(server.requests, 0)
        desktop.revealsFiles = false
        saver.press(source)
        wait("the path is told when the desktop can't show it") { stored == Array(desktop.revealed.prefix(1)) }
        XCTAssertEqual(desktop.revealed.count, 2)
    }

    func testALocalFileThatIsGoneIsDownloadedAgain() throws {
        box.storeResourceData(report.id, data: content, synchronous: true)
        XCTAssertEqual(downloads.state(report), .local)
        try FileManager.default.removeItem(atPath: XCTUnwrap(box.completedResourceStoragePath(report)))
        begin()
        XCTAssertTrue(downloads.state(report).isFetching)
        server.send(content, at: 0, end: true)
        wait("the copy is shown") { desktop.revealed.count == 1 }
        XCTAssertEqual(bytes(desktop.revealed.first), content)
    }

    func testAnUnusableDownloadFolderIsReported() throws {
        try Data().write(to: root.appendingPathComponent("downloads"))
        box.storeResourceData(report.id, data: content, synchronous: true)
        saver.press(source)
        wait("the failure is reported") { failures.count == 1 }
        XCTAssertFalse(failures.first is Downloads.Interrupted)
        XCTAssertTrue(desktop.revealed.isEmpty)
    }

    func testSaveAsWritesToTheChosenPlaceAfterDownloading() {
        let target = root.appendingPathComponent("chosen.pdf")
        desktop.answer = .chosen(target)
        saver.saveAs(source)
        XCTAssertEqual(desktop.requests.map(\.nameFieldStringValue), ["report_.pdf"])
        XCTAssertEqual(desktop.requests.first?.directoryURL?.path, desktop.defaultDownloadDirectory)
        wait("the server is asked") { server.active == 1 }
        server.send(content, at: 0, end: true)
        wait("the file is written") { bytes(target) == content }
        settle()
        XCTAssertEqual(kept, [])
        XCTAssertTrue(notices.isEmpty)
    }

    func testAFileThatAppearsWhileSavingIsNotOverwritten() throws {
        let target = root.appendingPathComponent("chosen.pdf")
        desktop.answer = .chosen(target)
        saver.saveAs(source)
        wait("the server is asked") { server.active == 1 }
        try Data("other".utf8).write(to: target)
        server.send(content, at: 0, end: true)
        wait("the failure is reported") { notices.count == 1 }
        XCTAssertEqual(bytes(target), Data("other".utf8))
    }

    func testAFileThatChangesAfterTheChoiceIsNotOverwritten() throws {
        let target = root.appendingPathComponent("chosen.pdf")
        desktop.answer = .chosen(target)
        saver.saveAs(source)
        try Data("other".utf8).write(to: target)
        wait("the server is asked") { server.active == 1 }
        server.send(content, at: 0, end: true)
        wait("the new file is kept") { failures.count == 1 }
        XCTAssertEqual(bytes(target), Data("other".utf8))
        saver.saveAs(source)
        try Data("changed".utf8).write(to: target)
        wait("the changed file is kept") { failures.count == 2 }
        XCTAssertEqual(bytes(target), Data("changed".utf8))
        saver.saveAs(source)
        wait("the file is replaced after another choice") { bytes(target) == content }
        XCTAssertEqual(notices.count, 2)
    }

    func testEverySavedFileIsMarkedAsDownloadedOnce() {
        let target = root.appendingPathComponent("chosen.pdf"), photo = DownloadSource(report, name: "photo.jpg", fetch: source.fetch)
        box.storeResourceData(report.id, data: content, synchronous: true)
        for shown in 1 ... 2 {
            saver.press(source)
            wait("the copy is shown") { desktop.revealed.count == shown }
            XCTAssertEqual(desktop.marked.map(\.lastPathComponent), ["report_.pdf"])
        }
        desktop.answer = .chosen(target)
        saver.saveAs(source)
        wait("the chosen file is marked") { desktop.marked.last == target }
        saver.savePhotos([photo, photo]) { true }
        desktop.choose?(.chosen([root]))
        wait("the album is saved") { stored == [root] }
        XCTAssertEqual(desktop.marked.dropFirst(2).map(\.lastPathComponent), ["photo.jpg", "photo (1).jpg"])
    }

    func testAFileThatCannotBeSavedIsNotMarked() {
        desktop.answer = .chosen(root.appendingPathComponent("none/chosen.pdf"))
        box.storeResourceData(report.id, data: content, synchronous: true)
        saver.saveAs(source)
        wait("the failure is reported") { failures.count == 1 }
        XCTAssertEqual(desktop.marked, [])
    }

    func testClosingTheSavePanelDoesNothing() {
        saver.saveAs(source)
        settle()
        XCTAssertEqual(server.requests, 0)
        XCTAssertEqual(downloads.state(report), .remote)
        XCTAssertTrue(notices.isEmpty)
    }

    func testWhereAPanelAlwaysExistsItsFailureIsReportedAndNothingIsWritten() {
        saveWithoutAnAnswer(panelsMayBeMissing: false)
        wait("the failure is reported") { failures.count == 1 }
        settle()
        XCTAssertEqual(kept, [])
        XCTAssertEqual(notices.count, 1)
        #if os(Windows)
        XCTAssertFalse(FileSaver.panelsMayBeMissing)
        #else
        XCTAssertTrue(FileSaver.panelsMayBeMissing)
        #endif
    }

    private func saveWithoutAnAnswer(panelsMayBeMissing: Bool) {
        desktop.answer = .failed
        box.storeResourceData(report.id, data: content, synchronous: true)
        saver = FileSaver(downloads, workspace: self.desktop, panels: self.desktop, panelsMayBeMissing: panelsMayBeMissing) { [weak self] in self?.notices.append($0) }
        saver.saveAs(source)
    }

    func testWithoutASavePanelTheFileGoesToTheDownloadFolder() {
        saveWithoutAnAnswer(panelsMayBeMissing: true)
        wait("the place is told") { stored.map(\.lastPathComponent) == ["report_.pdf"] }
        XCTAssertEqual(bytes(stored.first), content)
    }

    func testSaveAsJoinsARunningDownload() {
        let target = root.appendingPathComponent("chosen.pdf")
        desktop.answer = .chosen(target)
        begin()
        saver.saveAs(source)
        settle()
        server.send(content, at: 0, end: true)
        wait("both copies are written") { bytes(target) == content && isKept }
        XCTAssertEqual(server.requests, 1)
    }

    func testAlbumPicksOneFolderAndSavesRepeatedPhotosWithoutOverwriting() throws {
        let photo = DownloadSource(report, name: "photo.jpg", fetch: source.fetch)
        let previous = root.appendingPathComponent("photo.jpg")
        try Data([42]).write(to: previous)
        saver.savePhotos([photo, photo]) { true }
        XCTAssertEqual(desktop.folders.count, 1)
        let request = try XCTUnwrap(desktop.folders.first)
        XCTAssertTrue(request.canChooseDirectories)
        XCTAssertFalse(request.canChooseFiles)
        XCTAssertFalse(request.allowsMultipleSelection)
        XCTAssertEqual(server.requests, 0)
        desktop.choose?(.chosen([root]))
        wait("a single fetch") { server.active == 1 }
        server.send(content, at: 0, end: true)
        wait("one notice for both photos") { stored == [root] }
        XCTAssertEqual(server.requests, 1)
        XCTAssertEqual(bytes(previous), Data([42]))
        for suffix in 1 ... 2 { XCTAssertEqual(bytes(root.appendingPathComponent("photo (\(suffix)).jpg")), content) }
        XCTAssertTrue(desktop.requests.isEmpty)
    }

    func testCancelledOrStaleAlbumCannotStartDownloading() {
        var available = false
        let photos = [source, source]
        saver.savePhotos(photos) { available }
        XCTAssertTrue(desktop.folders.isEmpty)
        available = true
        saver.savePhotos(photos) { available }
        desktop.choose?(.cancelled)
        settle()
        saver.savePhotos(photos) { available }
        available = false
        desktop.choose?(.chosen([root]))
        settle()
        XCTAssertEqual(desktop.folders.count, 2)
        XCTAssertEqual(server.requests, 0)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertTrue(notices.isEmpty)
    }

    func testAlbumDoesNotPublishTheFirstPhotoIfTheSecondFailsOrAccessChanges() throws {
        let local = Document("local", size: 2), directory = root.appendingPathComponent("album", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        box.storeResourceData(local.id, data: Data([1, 2]), synchronous: true)
        let photos = [DownloadSource(local, name: "local.jpg", fetch: box.fetchedResource(local, parameters: nil)), source]
        var available = true
        for attempt in 1 ... 2 {
            saver.savePhotos(photos) { available }
            desktop.choose?(.chosen([directory]))
            wait("the other photo is requested") { server.requests == attempt && server.active == 1 }
            if attempt == 1 {
                server.fail()
                wait("one failure for the batch") { failures.first is Downloads.Interrupted }
            } else {
                available = false
                server.send(content, at: 0, end: true)
                wait("download settled") { downloads.state(report) == .local }
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
            XCTAssertEqual(notices.count, 1)
        }
    }

    func testAlbumRollsBackWhenPermissionIsLostBetweenWrites() throws {
        let directory = root.appendingPathComponent("album", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        box.storeResourceData(report.id, data: content, synchronous: true)
        var revoked = false
        let first = directory.appendingPathComponent("report_.pdf")
        saver.savePhotos([source, source]) {
            if FileManager.default.fileExists(atPath: first.path) { revoked = true }
            return !revoked
        }
        desktop.choose?(.chosen([directory]))
        wait("writer rolls back and cleans staging") {
            revoked && (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) == []
        }
        XCTAssertTrue(notices.isEmpty)
    }

    func testRowsThatLeaveTheChatKeepOnlyRunningDownloads() {
        let other = Document("other", size: 10)
        XCTAssertEqual(downloads.state(other), .remote)
        begin()
        downloads.trim([])
        server.send(content, at: 0, end: true)
        wait("the copy is kept") { isKept }
        box.storeResourceData(other.id, data: Data(count: 10), synchronous: true)
        XCTAssertEqual(downloads.state(other), .local)
    }
}

private final class Document: MediaResource {
    let id: MediaResourceId
    let size: Int64?

    init(_ id: String, size: Int64) { (self.id, self.size) = (MediaResourceId(id), size) }

    func isEqual(to other: MediaResource) -> Bool { other.id == id }
}

private final class FakeServer {
    private let lock = NSLock()
    private var subscribers: [Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>] = []
    private var stopped = 0

    var requests: Int { lock.withLock { subscribers.count } }
    var active: Int { lock.withLock { subscribers.count - stopped } }

    func fetch() -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
        Signal { [self] subscriber in
            lock.withLock { subscribers.append(subscriber) }
            return ActionDisposable { self.lock.withLock { self.stopped += 1 } }
        }
    }

    func send(_ data: Data, at offset: Int, end: Bool = false) { lock.withLock { subscribers.last }?.putNext(.dataPart(resourceOffset: Int64(offset), data: Data(data), range: 0 ..< Int64(data.count), complete: end)) }

    func fail() { lock.withLock { subscribers.last }?.putError(.generic) }
}

private final class FakeDesktop: PlatformWorkspace, PlatformFilePanels, PlatformPanel {
    var defaultDownloadDirectory = ""
    var revealsFiles = true
    var revealed: [URL] = []
    var answer = PlatformPanelResult<URL>.cancelled
    var requests: [PlatformSavePanelRequest] = []
    var folders: [PlatformOpenPanelRequest] = []
    var choose: ((PlatformPanelResult<[URL]>) -> Void)?
    private let lock = NSLock()
    private var downloaded: [URL] = []
    var marked: [URL] { lock.withLock { downloaded } }

    func activateFileViewerSelecting(_ urls: [URL]) { revealed += urls }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        requests.append(request)
        completion(answer)
        return self
    }

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        folders.append(request)
        choose = completion
        return self
    }
    func cancel() {}
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { nil }
    func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {}
    func markDownloaded(_ file: URL) {
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        lock.withLock { downloaded.append(file) }
    }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}
