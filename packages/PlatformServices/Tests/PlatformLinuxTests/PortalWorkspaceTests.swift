import Foundation
import PlatformServices
import XCTest
@testable import PlatformLinux

final class PortalWorkspaceTests: XCTestCase {
    private let bus = WorkspaceBus()
    private lazy var workspace = PortalWorkspace(bus: bus, base: Platform.current.workspace)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("Отчёт #1% \(UUID()).txt")

    private func reveal(_ urls: [URL]) {
        workspace.activateFileViewerSelecting(urls)
        workspace.fileViewer.sync {}
    }

    func testChangedDefaultAndForgedBrowserNeverLaunch() throws {
        let link = try XCTUnwrap(URL(string: "http://example.org"))
        let old = try XCTUnwrap(workspace.urlForApplication(toOpen: link))
        XCTAssertEqual(bus.types, ["x-scheme-handler/http"])
        bus.desktopID = "other.desktop"
        workspace.open([link], withApplicationAt: old)
        workspace.open([link], withApplicationAt: try XCTUnwrap(URL(string: "linux-browser://http/other.desktop?x")))
        XCTAssertTrue(bus.batches.isEmpty && bus.links.isEmpty)
    }

    func testOnlyWebProbesResolveAndInvalidDesktopEntriesAreIgnored() throws {
        for raw in ["mailto:a@b", "https:/missing", "https://user@host", "file:///tmp"] {
            XCTAssertNil(workspace.urlForApplication(toOpen: try XCTUnwrap(URL(string: raw))))
        }
        XCTAssertTrue(bus.types.isEmpty)
        for id in [nil, "../bad.desktop", "bad.desktop %U", "browser", "evil\0.desktop", String(repeating: "a", count: 256) + ".desktop"] {
            bus.desktopID = id
            XCTAssertNil(workspace.urlForApplication(toOpen: try XCTUnwrap(URL(string: "https://example.org"))))
        }
    }

    func testInvalidBrowserItemsAreSkippedWithoutAnEmptyLaunch() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org/a%20b#c"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: link))
        let invalid = try ["file://remote/etc", "javascript:alert(1)", "tel:123", "file:///"].map { try XCTUnwrap(URL(string: $0)) } + [file]
        workspace.open(invalid, withApplicationAt: browser)
        workspace.open(invalid + [link], withApplicationAt: browser)
        XCTAssertEqual(bus.batches, [[link.absoluteString]])
    }

    #if !os(Windows)
    func testExportUsesHTTPSHandlerInsteadOfFileAssociation() throws {
        let page = file.appendingPathExtension("html")
        try Data().write(to: page)
        defer { try? FileManager.default.removeItem(at: page) }
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: probe))
        workspace.open([page, probe], withApplicationAt: browser)
        XCTAssertEqual(bus.types, Array(repeating: "x-scheme-handler/https", count: 2))
        XCTAssertEqual(bus.browsers, ["org.example.Browser.desktop"])
        XCTAssertEqual(bus.batches, [[page.absoluteString, probe.absoluteString]])
        XCTAssertTrue(bus.links.isEmpty && bus.files.isEmpty)
    }

    func testOpenRoutesLinksAndFilesAndReportsFailure() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org/a%20b?q=1#c"))
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(workspace.open(link))
        XCTAssertTrue(workspace.openFile(file.path))
        workspace.open([file, link], withApplicationAt: file)
        XCTAssertEqual(bus.links, [link.absoluteString, link.absoluteString])
        XCTAssertEqual(bus.files, [file.path, file.path])
        bus.accept = false
        XCTAssertFalse(workspace.open(link))
        XCTAssertFalse(workspace.openFile(file.path))
    }
    #endif

    func testObserveUsesTheSessionEventsOrTheBase() {
        let sessionBus = FakeSessionBus(), baseBus = FakeSessionBus()
        let base = PortalWorkspace(bus: bus, base: workspace, sessionEvents: DesktopSessionEvents(bus: baseBus, deliver: { $0() }))
        let session = PortalWorkspace(bus: bus, base: base, sessionEvents: DesktopSessionEvents(bus: sessionBus, deliver: { $0() }))
        let changes: [DesktopSessionSignal] = [.sleeping(true), .sleeping(false), .displaysAsleep(true), .displaysAsleep(false),
                                               .active(false), .locked(true), .locked(false), .active(true)]
        for (workspace, used, unused) in [(session, sessionBus, baseBus), (PortalWorkspace(bus: bus, base: base), baseBus, sessionBus)] {
            var received: [PlatformWorkspaceEvent] = []
            let observations = PlatformWorkspaceEvent.allCases.map { event in workspace.observe(event) { received.append(event) } }
            changes.forEach { unused.emit($0) }
            XCTAssertEqual(received, [])
            used.emit(.locked(true))
            XCTAssertEqual(workspace.isScreenLocked, true)
            used.emit(.locked(false))
            XCTAssertEqual(workspace.isScreenLocked, false)
            received = []
            changes.forEach { used.emit($0) }
            XCTAssertEqual(received, [.willSleep, .didWake, .screensDidSleep, .screensDidWake,
                                      .sessionDidResignActive, .screenDidLock, .screenDidUnlock, .sessionDidBecomeActive])
            observations.forEach { $0.cancel() }
            used.emit(.sleeping(true))
            used.emit(.sleeping(false))
            XCTAssertEqual(received.count, changes.count)
        }
    }

    func testInvalidInputsNeverReachTheBus() throws {
        XCTAssertFalse(workspace.openFile(""))
        XCTAssertFalse(workspace.openFile(file.path))
        let invalid = try ["relative", "javascript:alert(1)", "https:/missing", "file://remote/etc", "file:///etc%00x"].map { try XCTUnwrap(URL(string: $0)) }
        for url in invalid { XCTAssertFalse(workspace.open(url)) }
        reveal(invalid + [file])
        XCTAssertEqual(bus.links + bus.files + bus.selection + bus.fallback, [])
    }

    #if os(Linux)
    func testRecycleCompletesAnEmptyBatchOnMain() {
        let workspace: PlatformWorkspace = PortalWorkspace(bus: bus, base: Platform.headless().workspace)
        let finished = expectation(description: "recycle completed")
        var returned = false
        workspace.recycle([]) { moved, error in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(returned)
            XCTAssertNil(error)
            XCTAssertTrue(moved.isEmpty)
            finished.fulfill()
        }
        returned = true
        wait(for: [finished], timeout: 5)
    }

    func testTrashAnswersBeforeItReturns() throws {
        let root = file.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let item = root.appendingPathComponent("item")
        try Data("one".utf8).write(to: item)
        let workspace: PlatformWorkspace = PortalWorkspace(bus: bus, base: Platform.headless().workspace, thumbnails: nil, dataDirectory: root.path)
        let moved = try XCTUnwrap(workspace.trash(item))
        XCTAssertEqual(moved, root.appendingPathComponent("Trash/files/item"))
        XCTAssertEqual(try Data(contentsOf: moved), Data("one".utf8))
        XCTAssertThrowsError(try workspace.trash(item)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileNoSuchFile) }
        XCTAssertThrowsError(try Platform.headless().workspace.trash(moved)) { XCTAssertEqual(($0 as? CocoaError)?.code, .featureUnsupported) }
    }

    func testRecycleQueuesMovesWithoutCompletionAndReportsPartialFailure() throws {
        let root = file.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        let queue = DispatchQueue(label: "test.trash")
        let workspace: PlatformWorkspace = PortalWorkspace(bus: bus, base: Platform.headless().workspace, thumbnails: nil,
                                                         dataDirectory: root.path, trashQueue: queue)
        let finished = expectation(description: "second batch completed")
        queue.suspend()
        workspace.recycle([first], completion: nil)
        workspace.recycle([root.appendingPathComponent("missing"), second]) { moved, error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile)
            XCTAssertEqual(moved, [second: root.appendingPathComponent("Trash/files/second")])
            finished.fulfill()
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        queue.resume()
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Trash/files/first")), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Trash/files/second")), Data("two".utf8))
    }
    #endif

    func testSupportedSchemesPreserveTheirPayload() throws {
        let links = ["http://example.org", "mailto:me@example.org?subject=A%20B", "tel:+123"]
        for link in links { XCTAssertTrue(workspace.open(try XCTUnwrap(URL(string: link)))) }
        XCTAssertEqual(bus.links, links)
    }

    #if !os(Windows)
    func testRevealBatchesEncodedURIsAndFallsBackOncePerFolder() throws {
        let other = file.appendingPathExtension("bak")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: other)
        defer { try? FileManager.default.removeItem(at: other) }
        reveal([file, other])
        XCTAssertEqual(bus.selection, [file.absoluteString, other.absoluteString])
        XCTAssertEqual(bus.fallback, [])
        bus.accept = false
        reveal([file, other])
        XCTAssertEqual(bus.fallback, [file.path])
    }

    func testRevealReturnsBeforeTheFileManagerAnswers() throws {
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let answer = DispatchSemaphore(value: 0), asked = expectation(description: "asked")
        var returnedFirst = false
        bus.onShow = {
            returnedFirst = answer.wait(timeout: .now() + 1) == .success
            asked.fulfill()
        }
        workspace.activateFileViewerSelecting([file])
        answer.signal()
        wait(for: [asked], timeout: 3)
        XCTAssertTrue(returnedFirst)
    }
    #endif
}

private final class WorkspaceBus: LinuxBrowserBus {
    var desktopID: String? = "org.example.Browser.desktop"
    var types: [String] = []
    var browsers: [String] = []
    var batches: [[String]] = []

    func defaultDesktopID(for contentType: String) -> String? {
        types.append(contentType)
        return desktopID
    }

    func openBrowser(_ desktopID: String, uris: [String]) {
        browsers.append(desktopID)
        batches.append(uris)
    }

    var accept = true
    var links: [String] = []
    var files: [String] = []
    var selection: [String] = []
    var fallback: [String] = []

    func openURI(_ uri: String) -> Bool { links.append(uri); return accept }
    func openFile(_ path: String) -> Bool { files.append(path); return accept }
    var onShow: () -> Void = {}
    func showItems(_ uris: [String]) -> Bool {
        selection = uris
        onShow()
        return accept
    }
    func openDirectory(containing path: String) { fallback.append(path) }
}

final class PortalSettingsPagesTests: XCTestCase {
    private let programs = FakeProgramStarter()

    private func workspace(_ desktops: [String]) -> PortalWorkspace {
        PortalWorkspace(bus: SettingsBus(), base: Platform.current.workspace, programs: programs, desktops: desktops)
    }

    func testGnomeStartsItsControlCenterOnThePageAsked() {
        let workspace = workspace(LinuxSettingsCommand.desktops(["XDG_CURRENT_DESKTOP": "ubuntu:GNOME"]))
        programs.installed = ["gnome-control-center"]
        for page in PlatformSettingsPage.allCases { XCTAssertTrue(workspace.openSettingsPage(page)) }
        XCTAssertEqual(programs.started.map(\.program), Array(repeating: "gnome-control-center", count: 3))
        XCTAssertEqual(programs.started.map(\.arguments), [["notifications"], ["privacy", "microphone"], ["privacy", "camera"]])
    }

    func testKdeFallsBackToTheOlderProgramAndHasNoCameraPage() {
        let workspace = workspace(["KDE"])
        programs.installed = ["systemsettings5"]
        XCTAssertTrue(workspace.openSettingsPage(.notifications))
        XCTAssertTrue(workspace.openSettingsPage(.microphone))
        XCTAssertFalse(workspace.openSettingsPage(.camera))
        XCTAssertEqual(programs.started.map(\.program), ["systemsettings5", "systemsettings5"])
        XCTAssertEqual(programs.started.map(\.arguments), [["kcm_notifications"], ["kcm_pulseaudio"]])
        XCTAssertEqual(programs.asked, ["systemsettings", "systemsettings5", "systemsettings", "systemsettings5"])
    }

    func testAnOtherDesktopOrAMissingProgramStartsNothing() {
        programs.installed = ["gnome-control-center", "systemsettings", "xfce4-settings-manager"]
        for desktops in [[], ["XFCE"], ["X-Cinnamon"], ["LXQt", "gnomeish"]] {
            for page in PlatformSettingsPage.allCases { XCTAssertFalse(workspace(desktops).openSettingsPage(page)) }
        }
        programs.installed = []
        XCTAssertFalse(workspace(["GNOME"]).openSettingsPage(.notifications))
        XCTAssertTrue(programs.started.isEmpty)
    }

    func testCapturePrivacySettingsGoThroughTheSamePages() {
        programs.installed = ["gnome-control-center"]
        let workspace = workspace(["GNOME"])
        XCTAssertTrue(workspace.openCapturePrivacySettings(for: .audio))
        XCTAssertTrue(workspace.openCapturePrivacySettings(for: .video))
        XCTAssertEqual(programs.started.map(\.arguments), [["privacy", "microphone"], ["privacy", "camera"]])
    }

    func testTheDesktopNamesComeFromTheEnvironmentList() {
        XCTAssertEqual(LinuxSettingsCommand.desktops(["XDG_CURRENT_DESKTOP": "KDE"]), ["KDE"])
        XCTAssertEqual(LinuxSettingsCommand.desktops(["XDG_CURRENT_DESKTOP": "ubuntu:GNOME"]), ["ubuntu", "GNOME"])
        XCTAssertEqual(LinuxSettingsCommand.desktops([:]), [])
    }

    func testTheRealStarterNeedsAProgramInAFolderItWasGiven() {
        XCTAssertFalse(LinuxProcessStarter(folders: ["/nonexistent-folder", "relative"]).start("true", arguments: []))
        XCTAssertFalse(LinuxProcessStarter(folders: ["/usr/bin", "/bin"]).start("../bin/true", arguments: []))
        #if os(Linux)
        XCTAssertTrue(LinuxProcessStarter(folders: ["/usr/bin", "/bin"]).start("true", arguments: []))
        #endif
    }
}

private final class FakeProgramStarter: LinuxProgramStarter {
    var installed: Set<String> = []
    var asked: [String] = []
    var started: [(program: String, arguments: [String])] = []

    func start(_ program: String, arguments: [String]) -> Bool {
        asked.append(program)
        guard installed.contains(program) else { return false }
        started.append((program, arguments))
        return true
    }
}

private final class SettingsBus: PortalWorkspaceBus {
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}
}
