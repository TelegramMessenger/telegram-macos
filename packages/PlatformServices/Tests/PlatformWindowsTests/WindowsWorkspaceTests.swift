import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsWorkspaceTests: XCTestCase {
    private let shell = FakeShellBus()

    func testEachPageOfTheSettingsHasItsWindowsAddress() {
        let service: PlatformWorkspace = workspace
        let opened = PlatformSettingsPage.allCases.filter { service.openSettings($0) }
        XCTAssertEqual(opened, [.notifications, .microphone, .camera, .speechRecognition, .storage])
        XCTAssertEqual(shell.links, ["notifications", "privacy-microphone", "privacy-webcam", "privacy-speech", "storagesense"].map { "ms-settings:" + $0 })
        XCTAssertTrue(shell.files.isEmpty)
    }

    func testSettingsReportShellFailureWithoutChangingOrdinaryLinkHandling() throws {
        shell.accept = false
        XCTAssertFalse(workspace.openSettings(.microphone))
        shell.accept = true
        for address in ["ms-settings:notifications", "x-apple.systempreferences:com.apple.preference.notifications"] {
            XCTAssertFalse(workspace.open(try XCTUnwrap(URL(string: address))))
        }
        XCTAssertEqual(shell.links, ["ms-settings:privacy-microphone"])
        XCTAssertFalse(base.openSettings(.camera))
    }

    func testRevealKeepsDistinctUnicodeSpellingsOfFilesAndFolders() throws {
        let paths = ["C:\\docs\\\u{e9}.txt", "C:\\docs\\e\u{301}.txt",
                     "C:\\\u{e9}\\a.txt", "C:\\e\u{301}\\b.txt"]
        let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let urls = try XCTUnwrap(WindowsFileDialogResponse.chosen(paths).files(for: request).value)
        workspace.activateFileViewerSelecting(urls)
        XCTAssertEqual(shell.revealed.map { Array($0.folder.utf16) },
                       ["C:\\docs", "C:\\\u{e9}", "C:\\e\u{301}"].map { Array($0.utf16) })
        XCTAssertEqual(shell.revealed.flatMap(\.paths).map { Array($0.utf16) }, paths.map { Array($0.utf16) })
    }

    func testSelectedFilesOpenAndRevealInTheirExactParentFolders() throws {
        let paths = ["C:\\\u{301}a.txt", "D:\\album\\\u{308}b.txt", "\\\\server\\\u{301}share\\\u{FE0F}c.txt"]
        let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let urls = try XCTUnwrap(WindowsFileDialogResponse.chosen(paths).files(for: request).value)
        for url in urls { XCTAssertTrue(workspace.open(url)) }
        XCTAssertEqual(shell.files, paths)
        workspace.activateFileViewerSelecting(urls)
        XCTAssertEqual(shell.revealed.map(\.folder), ["C:\\", "D:\\album", "\\\\server\\\u{301}share"])
        XCTAssertEqual(shell.revealed.flatMap(\.paths), paths)
    }
    private let sessionBus = FakeWorkspaceSessionBus()
    private let base = FakeBaseWorkspace()
    private lazy var events = WindowsSessionEvents(bus: sessionBus, deliver: { $0() })
    private lazy var workspace = WindowsWorkspace(shell: shell, events: events, base: base, deliver: { $0() })

    func testViewerKeepsCombiningMarksAfterDriveRoot() throws {
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: probe))
        let page = try XCTUnwrap(URL(string: "file:///C:/%CC%81AUX.html"))
        workspace.open([page], withApplicationAt: browser)
        XCTAssertEqual(shell.items, [page.absoluteString])
    }

    func testViewerUsesRegisteredHTTPSHandlerWithEscapedLocalURI() throws {
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: probe))
        let page = try XCTUnwrap(URL(string: "file://localhost/C:/My%20Export/%C3%A9%23%25%7F.html"))
        workspace.open([page, probe], withApplicationAt: browser)
        XCTAssertEqual(shell.schemes, ["https", "https"])
        XCTAssertEqual(shell.handlers, ["FirefoxURL-AB12", "FirefoxURL-AB12"])
        XCTAssertEqual(shell.items, ["file:///C:/My%20Export/%C3%A9%23%25%7F.html", probe.absoluteString])
        XCTAssertTrue(shell.links.isEmpty && shell.files.isEmpty)
    }

    func testBrowserRejectsNetworkPathsStreamsDevicesAndOtherSchemes() throws {
        let link = try XCTUnwrap(URL(string: "http://example.org/a%20b#c"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: link))
        XCTAssertEqual(shell.schemes, ["http"])
        let invalid = try ["file://server/share/index.html", "file:///C:/", "file:///C:/dir/",
                           "file:///C:/a.html:stream", "file:///C:/a%5Cb", "file:///C:/a%00b",
                           "file:///C:/AUX.html", "file:///C:/com1.txt", "file:///C:/foo./view.html",
                           "mailto:x@y", "tel:123", "javascript:void(0)", "https://user@host"]
            .map { try XCTUnwrap(URL(string: $0)) }
        workspace.open(invalid + [link], withApplicationAt: browser)
        XCTAssertEqual(shell.items, [link.absoluteString])
        XCTAssertTrue(shell.files.isEmpty && shell.links.isEmpty)
    }

    func testStaleAndForgedTargetsCannotLaunchOrFallThrough() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org"))
        let old = try XCTUnwrap(workspace.urlForApplication(toOpen: link))
        shell.progID = "MSEdgeHTM"
        workspace.open([link], withApplicationAt: old)
        let forged = try XCTUnwrap(URL(string: "windows-browser://https/MSEdgeHTM?args"))
        workspace.open([link], withApplicationAt: forged)
        XCTAssertTrue(shell.items.isEmpty && shell.links.isEmpty)
        workspace.open([link], withApplicationAt: try XCTUnwrap(workspace.urlForApplication(toOpen: link)))
        XCTAssertEqual(shell.handlers, ["MSEdgeHTM"])
    }

    func testMalformedProbesAndRegistryValuesHaveNoBrowserTarget() throws {
        for raw in ["https:/missing", "mailto:a@b", "file:///C:/test", "https://user@host"] {
            XCTAssertNil(workspace.urlForApplication(toOpen: try XCTUnwrap(URL(string: raw))))
        }
        XCTAssertTrue(shell.schemes.isEmpty)
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        for id in [nil, "", "..", "cmd /c", "path\\value", "name\0", String(repeating: "a", count: 256)] {
            shell.progID = id
            XCTAssertNil(workspace.urlForApplication(toOpen: probe))
        }
    }

    func testOnlyTheShellDropsTheTrailingSeparatorBeyondADriveRoot() {
        let share = #"\\?\uNc\server\share\"#
        XCTAssertTrue(workspace.openFile(#"\\?\C:\"#))
        XCTAssertTrue(workspace.openFile(share))
        XCTAssertEqual(shell.files, [#"C:\"#, #"\\server\share"#])
        let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        XCTAssertEqual(WindowsFileDialogResponse.chosen([share]).files(for: request).value?.first?.absoluteString, "file:////server/share/")
    }

    func testOpenRoutesAllowedLinksLocalAndExtendedWindowsPaths() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org/a%20b?q=1#c"))
        let local = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/%D0%9E%D1%82%D1%87%D1%91%D1%82%201.txt"))
        let localhost = try XCTUnwrap(URL(string: "file://localhost/C:/Users/Alice/note.txt"))
        let unc = try XCTUnwrap(URL(string: "file://fileserver/share/a.txt"))

        XCTAssertTrue(workspace.open(link))
        XCTAssertTrue(workspace.open(local))
        XCTAssertTrue(workspace.open(localhost))
        XCTAssertTrue(workspace.open(unc))
        XCTAssertTrue(workspace.openFile("\\\\?\\C:\\Users\\Alice\\file.txt"))
        XCTAssertTrue(workspace.openFile("\\\\?\\UNC\\fileserver\\share\\doc.pdf"))
        workspace.open([local, link], withApplicationAt: local)

        XCTAssertEqual(shell.links, [link.absoluteString, link.absoluteString])
        XCTAssertEqual(shell.files, [
            "C:\\Users\\Alice\\Отчёт 1.txt",
            "C:\\Users\\Alice\\note.txt",
            "\\\\fileserver\\share\\a.txt",
            "C:\\Users\\Alice\\file.txt",
            "\\\\fileserver\\share\\doc.pdf",
            "C:\\Users\\Alice\\Отчёт 1.txt",
        ])

        shell.accept = false
        XCTAssertFalse(workspace.open(link))
        XCTAssertFalse(workspace.openFile("C:\\Users\\Alice\\file.txt"))
    }

    func testWorkspaceAcceptsLocalhostSharesAndRejectsUnsupportedAuthorities() throws {
        let share = try XCTUnwrap(URL(string: "file://localhost/share/folder/file.txt"))
        XCTAssertTrue(workspace.open(share))
        XCTAssertEqual(shell.files, ["\\\\localhost\\share\\folder\\file.txt"])
        workspace.activateFileViewerSelecting([share])
        XCTAssertEqual(shell.revealed.first?.folder, "\\\\localhost\\share\\folder")
        for value in ["file://user@localhost/C:/test.txt", "file://server:8080/share/doc.txt"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(workspace.open(url))
            workspace.recycle([url]) { _, error in
                XCTAssertEqual(error as? WindowsWorkspaceError, .invalidPath)
            }
        }
        XCTAssertTrue(shell.recycled.isEmpty)
    }

    func testSupportedSchemesPreservePayloadsAndDangerousInputsAreRejected() throws {
        let allowed = ["http://example.org", "mailto:me@example.org?subject=A%20B", "tel:+123456"]
        for uri in allowed {
            XCTAssertTrue(workspace.open(try XCTUnwrap(URL(string: uri))))
        }
        XCTAssertEqual(shell.links, allowed)
        shell.links.removeAll()

        let rejectedURLs = try [
            "relative", "mailto:?subject=Test", "tel:?context=Office",
            "javascript:alert(1)",
            "ms-msdt:/id",
            "search-ms:query=test",
            "https:/missing",
            "file:///etc/passwd",
            "file:///C:/a%2fb.txt",
            "file:///C:/a%5cb.txt",
            "file:///C:/a.txt?x=1",
            "file:///C:/a.txt#frag",
        ].map { try XCTUnwrap(URL(string: $0)) }
        for url in rejectedURLs {
            XCTAssertFalse(workspace.open(url), url.absoluteString)
        }
        for path in ["", "relative\\a.txt", "C:rel.txt", "C:/slash.txt", "\\\\.\\PhysicalDrive0", "\\\\?\\Volume{123}\\a", "C:\\a\0b.txt"] {
            XCTAssertFalse(workspace.openFile(path), path)
        }
        workspace.activateFileViewerSelecting(rejectedURLs)
        XCTAssertTrue(shell.links.isEmpty)
        XCTAssertTrue(shell.files.isEmpty)
        XCTAssertTrue(shell.revealed.isEmpty)
        XCTAssertTrue(shell.openedFolders.isEmpty)
    }

    func testRevealGroupsByParentFolderCaseInsensitivelyAndFallsBackOncePerFolder() throws {
        let first = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/a.txt"))
        let second = try XCTUnwrap(URL(string: "file:///c:/users/alice/b.txt"))
        let duplicate = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/A.TXT"))
        let otherFolder = try XCTUnwrap(URL(string: "file:///D:/Media/photo.png"))
        let rootFile = try XCTUnwrap(URL(string: "file:///C:/top.txt"))
        let uncFile = try XCTUnwrap(URL(string: "file://fileserver/share/sub/item.bin"))

        workspace.activateFileViewerSelecting([first, second, duplicate, otherFolder, rootFile, uncFile])
        XCTAssertEqual(shell.revealed.count, 4)
        XCTAssertEqual(shell.revealed[0].folder, "C:\\Users\\Alice")
        XCTAssertEqual(shell.revealed[0].paths, ["C:\\Users\\Alice\\a.txt", "c:\\users\\alice\\b.txt"])
        XCTAssertEqual(shell.revealed[1].folder, "D:\\Media")
        XCTAssertEqual(shell.revealed[1].paths, ["D:\\Media\\photo.png"])
        XCTAssertEqual(shell.revealed[2].folder, "C:\\")
        XCTAssertEqual(shell.revealed[2].paths, ["C:\\top.txt"])
        XCTAssertEqual(shell.revealed[3].folder, "\\\\fileserver\\share\\sub")
        XCTAssertEqual(shell.revealed[3].paths, ["\\\\fileserver\\share\\sub\\item.bin"])
        XCTAssertEqual(shell.openedFolders, [])

        shell.revealed.removeAll()
        shell.accept = false
        workspace.activateFileViewerSelecting([first, second, otherFolder])
        XCTAssertEqual(shell.openedFolders, ["C:\\Users\\Alice", "D:\\Media"])
    }

    func testRecycleDistinguishesCombiningMarksFromRoots() throws {
        let root = try XCTUnwrap(URL(string: "file://server/%CC%81share/"))
        workspace.recycle([root]) { _, error in
            XCTAssertEqual(error as? WindowsWorkspaceError, .invalidPath)
        }
        XCTAssertTrue(shell.recycled.isEmpty)

        let local = try XCTUnwrap(URL(string: "file:///C:/%CC%81"))
        let remote = try XCTUnwrap(URL(string: "file://server/%CC%81share/%CC%81file"))
        workspace.recycle([local, remote]) { _, error in
            XCTAssertNil(error)
        }
        XCTAssertEqual(shell.recycled, [["C:\\\u{301}", "\\\\server\\\u{301}share\\\u{301}file"]])
    }

    func testRecyclePreservesLeadingCombiningMarksInDestinationURLs() throws {
        let file = try XCTUnwrap(URL(string: "file:///C:/docs/a.txt"))
        let cases = [
            ("C:\\bin\\\u{301}a.txt", "file:///C:/bin/%CC%81a.txt"),
            ("\\\\server\\\u{301}share\\a.txt", "file:////server/%CC%81share/a.txt")
        ]
        for (destination, expected) in cases {
            shell.recycleResult = .success(["C:\\docs\\a.txt": destination])
            var result: URL?
            workspace.recycle([file]) { moved, error in
                XCTAssertNil(error)
                result = moved[file]
            }
            XCTAssertEqual(result?.absoluteString, expected)
        }
    }

    func testRecycleValidatesInputsMapsResultsAndPropagatesErrors() throws {
        let file = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/doc.txt"))
        let driveRoot = try XCTUnwrap(URL(string: "file:///C:/"))
        let uncRoot = try XCTUnwrap(URL(string: "file://fileserver/share/"))
        let web = try XCTUnwrap(URL(string: "https://example.org/a"))

        for invalid in [[], [driveRoot], [uncRoot], [file, web]] as [[URL]] {
            var error: Error?
            var mapped: [URL: URL] = [:]
            workspace.recycle(invalid) { mapped = $0; error = $1 }
            XCTAssertTrue(mapped.isEmpty)
            XCTAssertEqual(error as? WindowsWorkspaceError, .invalidPath)
        }
        XCTAssertTrue(shell.recycled.isEmpty)

        shell.recycleResult = .success(["C:\\Users\\Alice\\doc.txt": "C:\\$Recycle.Bin\\S-1\\$R123.txt"])
        var moved: [URL: URL] = [:]
        var successError: Error?
        workspace.recycle([file]) { moved = $0; successError = $1 }
        XCTAssertNil(successError)
        XCTAssertEqual(shell.recycled, [["C:\\Users\\Alice\\doc.txt"]])
        XCTAssertEqual(moved[file]?.absoluteString, "file:///C:/$Recycle.Bin/S-1/$R123.txt")

        shell.recycleResult = .failure(WindowsWorkspaceError.recycleFailed)
        var failureError: Error?
        workspace.recycle([file]) { _, err in failureError = err }
        XCTAssertEqual(failureError as? WindowsWorkspaceError, .recycleFailed)
    }

    func testTrashWaitsForTheShellAndMapsItsAnswer() throws {
        let file = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/project"))
        let driveRoot = try XCTUnwrap(URL(string: "file:///C:/"))
        XCTAssertThrowsError(try workspace.trash(driveRoot)) { XCTAssertEqual($0 as? WindowsWorkspaceError, .invalidPath) }
        XCTAssertTrue(shell.recycled.isEmpty)

        shell.answers = DispatchQueue(label: "test.shell")
        shell.recycleResult = .success(["C:\\Users\\Alice\\project": "C:\\$Recycle.Bin\\S-1\\$R123"])
        XCTAssertEqual(try workspace.trash(file)?.absoluteString, "file:///C:/$Recycle.Bin/S-1/$R123")
        XCTAssertEqual(shell.recycled, [["C:\\Users\\Alice\\project"]])

        shell.recycleResult = .failure(WindowsWorkspaceError.recycleFailed)
        XCTAssertThrowsError(try workspace.trash(file)) { XCTAssertEqual($0 as? WindowsWorkspaceError, .recycleFailed) }
    }

    func testDownloadedFilesWithoutAMarkGoToTheBaseWorkspace() {
        let file = URL(fileURLWithPath: "/tmp/report #1.pdf")
        WindowsWorkspace(shell: shell, base: base, downloadMark: nil).markDownloaded(file)
        XCTAssertEqual(base.downloaded, [file])
    }

    func testObserveRoutesThroughWindowsSessionEventsOrBase() {
        var received: [PlatformWorkspaceEvent] = []
        let obs = workspace.observe(.willSleep) { received.append(.willSleep) }
        XCTAssertNil(workspace.isScreenLocked)
        sessionBus.emit(.sessionLocked(true))
        XCTAssertEqual(workspace.isScreenLocked, true)
        sessionBus.emit(.suspend)
        XCTAssertEqual(received, [.willSleep])
        XCTAssertEqual(base.observedEvents, [])
        obs.cancel()

        let withoutEvents = WindowsWorkspace(shell: shell, events: nil, base: base, deliver: { $0() })
        _ = withoutEvents.observe(.didWake) {}
        XCTAssertEqual(base.observedEvents, [.didWake])
    }
}

final class FakeShellBus: WindowsBrowserShell {
    var progID: String? = "FirefoxURL-AB12"
    var schemes: [String] = []
    var handlers: [String] = []
    var items: [String] = []

    func defaultProgID(forURLScheme scheme: String) -> String? {
        schemes.append(scheme)
        return progID
    }

    func openBrowserItem(_ uri: String, progID: String) {
        items.append(uri)
        handlers.append(progID)
    }

    var accept = true
    var links: [String] = []
    var files: [String] = []
    var revealed: [(folder: String, paths: [String])] = []
    var openedFolders: [String] = []
    var recycled: [[String]] = []
    var answers: DispatchQueue?
    var recycleResult: Result<[String: String], Error> = .success([:])

    func openURI(_ uri: String) -> Bool {
        links.append(uri)
        return accept
    }

    func openFile(_ path: String) -> Bool {
        files.append(path)
        return accept
    }

    func revealItems(_ paths: [String], inFolder folder: String) -> Bool {
        revealed.append((folder, paths))
        return accept
    }

    func openFolder(_ folder: String) {
        openedFolders.append(folder)
    }

    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void) {
        recycled.append(paths)
        guard let answers else { return completion(recycleResult) }
        answers.async { [recycleResult] in completion(recycleResult) }
    }
}

private final class FakeWorkspaceSessionBus: WindowsSessionBus {
    private var handler: ((WindowsSessionSignal, @escaping () -> Void) -> Void)?
    func observe(_ handler: @escaping (WindowsSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
        self.handler = handler
        return PlatformBlockObservation { [weak self] in self?.handler = nil }
    }
    func emit(_ signal: WindowsSessionSignal) { handler?(signal, {}) }
}

class FakeBaseWorkspace: PlatformWorkspace {
    var observedEvents: [PlatformWorkspaceEvent] = []
    var downloaded: [URL] = []
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { nil }
    func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    var iconRequests: [String] = []
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { iconRequests.append(path); return nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { iconRequests.append(fileExtension); return nil }
    var thumbnailRequests: [URL] = []
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) { thumbnailRequests.append(url); completion(nil) }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
    func markDownloaded(_ file: URL) { downloaded.append(file) }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    var defaultSchemes: [String] = []
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) { defaultSchemes.append(scheme) }
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        observedEvents.append(event)
        return PlatformBlockObservation {}
    }
}
