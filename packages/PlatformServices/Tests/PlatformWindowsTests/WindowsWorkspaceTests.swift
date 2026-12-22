#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsWorkspaceTests: XCTestCase {
    private let shell = FakeShellBus()
    private let sessionBus = FakeWorkspaceSessionBus()
    private let base = FakeBaseWorkspace()
    private lazy var events = WindowsSessionEvents(bus: sessionBus, deliver: { $0() })
    private lazy var workspace = WindowsWorkspace(shell: shell, events: events, base: base, deliver: { $0() })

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

    func testObserveRoutesThroughWindowsSessionEventsOrBase() {
        var received: [PlatformWorkspaceEvent] = []
        let obs = workspace.observe(.willSleep) { received.append(.willSleep) }
        sessionBus.emit(.suspend)
        XCTAssertEqual(received, [.willSleep])
        XCTAssertEqual(base.observedEvents, [])
        obs.cancel()

        let withoutEvents = WindowsWorkspace(shell: shell, events: nil, base: base, deliver: { $0() })
        _ = withoutEvents.observe(.didWake) {}
        XCTAssertEqual(base.observedEvents, [.didWake])
    }

    func testBrowserLookupReturnsTheProbeAndRoutesTheViewerThroughItsAssociation() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let viewer = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/viewer.html"))

        XCTAssertEqual(browserWorkspace.urlForApplication(toOpen: probe), probe)
        XCTAssertNil(browserWorkspace.urlForApplication(toOpen: viewer))

        browserWorkspace.open([viewer], withApplicationAt: probe)

        XCTAssertEqual(browserShell.opened.count, 1)
        XCTAssertEqual(browserShell.opened.first?.progID, "ChromeHTML")
        XCTAssertEqual(browserShell.opened.first?.uri, "file:///C:/Users/Alice/viewer.html")
        XCTAssertTrue(shell.files.isEmpty)
        XCTAssertTrue(shell.links.isEmpty)
    }

    func testBrowserEncodesSpacesUnicodeAndPunctuationInViewerPaths() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let viewer = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/%D0%9E%D1%82%D1%87%D1%91%D1%82%20(1)%23%26.html"))

        browserWorkspace.open([viewer], withApplicationAt: probe)

        let uri = try XCTUnwrap(browserShell.opened.first?.uri)
        XCTAssertFalse(uri.contains(" "))
        XCTAssertEqual(uri.removingPercentEncoding, "file:///C:/Users/Alice/Отчёт (1)#&.html")
        XCTAssertTrue(uri.hasPrefix("file:///C:/Users/Alice/"))
    }

    func testStaleBrowserAssociationFallsBackToTheGenericFileOpen() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        browserShell.accept = false
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let viewer = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/viewer.html"))

        browserWorkspace.open([viewer], withApplicationAt: probe)

        XCTAssertEqual(browserShell.opened.count, 1)
        XCTAssertEqual(shell.files, ["C:\\Users\\Alice\\viewer.html"])
    }

    func testMalformedBrowserProgIDsAreIgnored() throws {
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let viewer = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/viewer.html"))
        for progID in ["", "Chrome HTML", "Chrome\"HTML", "Chrome\\HTML", "Chrome\nHTML", String(repeating: "A", count: 256)] {
            browserShell.progIDs["https"] = progID
            browserShell.opened.removeAll()
            shell.files.removeAll()

            XCTAssertNil(browserWorkspace.urlForApplication(toOpen: probe), progID)
            browserWorkspace.open([viewer], withApplicationAt: probe)
            XCTAssertTrue(browserShell.opened.isEmpty, progID)
            XCTAssertEqual(shell.files, ["C:\\Users\\Alice\\viewer.html"], progID)
        }
    }

    func testBrowserPrefersTheProbeSchemeAndFallsBackToTheOther() throws {
        let httpsProbe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let httpProbe = try XCTUnwrap(URL(string: "http://telegram.org"))
        let viewer = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/viewer.html"))

        browserShell.progIDs["http"] = "FirefoxURL"
        XCTAssertEqual(browserWorkspace.urlForApplication(toOpen: httpsProbe), httpsProbe)
        browserWorkspace.open([viewer], withApplicationAt: httpsProbe)
        XCTAssertEqual(browserShell.opened.last?.progID, "FirefoxURL")

        browserShell.progIDs["https"] = "ChromeHTML"
        browserWorkspace.open([viewer], withApplicationAt: httpsProbe)
        XCTAssertEqual(browserShell.opened.last?.progID, "ChromeHTML")

        browserShell.progIDs["http"] = nil
        XCTAssertEqual(browserWorkspace.urlForApplication(toOpen: httpProbe), httpProbe)
    }

    func testBrowserRejectsDevicePathsAndStreams() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let device = try XCTUnwrap(URL(string: "file://./PhysicalDrive0"))
        let stream = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/a.txt:stream"))

        browserWorkspace.open([device, stream], withApplicationAt: probe)

        XCTAssertTrue(browserShell.opened.isEmpty)
    }

    func testBrowserKeepsUNCViewersAndGenericOpens() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let unc = try XCTUnwrap(URL(string: "file://fileserver/share/viewer.html"))

        browserWorkspace.open([unc], withApplicationAt: probe)
        XCTAssertEqual(browserShell.opened.first?.uri, "file://fileserver/share/viewer.html")

        XCTAssertTrue(browserWorkspace.openFile("\\\\fileserver\\share\\doc.pdf"))
        XCTAssertEqual(shell.files.last, "\\\\fileserver\\share\\doc.pdf")
    }

    func testNonBrowserApplicationKeepsGenericOpenBehavior() throws {
        browserShell.progIDs["https"] = "ChromeHTML"
        let local = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/file.txt"))
        let link = try XCTUnwrap(URL(string: "https://example.org/a"))
        let editor = try XCTUnwrap(URL(string: "file:///Applications/Editor.app"))

        browserWorkspace.open([local, link], withApplicationAt: editor)

        XCTAssertTrue(browserShell.opened.isEmpty)
        XCTAssertEqual(shell.files, ["C:\\Users\\Alice\\file.txt"])
        XCTAssertEqual(shell.links, ["https://example.org/a"])
    }

    private let browserShell = FakeBrowserShell()
    private lazy var browserWorkspace = WindowsWorkspace(shell: shell, browser: browserShell, base: base, deliver: { $0() })
}

private final class FakeShellBus: WindowsShellBus {
    var accept = true
    var links: [String] = []
    var files: [String] = []
    var revealed: [(folder: String, paths: [String])] = []
    var openedFolders: [String] = []
    var recycled: [[String]] = []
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
        completion(recycleResult)
    }
}

private final class FakeBrowserShell: WindowsBrowserShell {
    var progIDs: [String: String] = [:]
    var accept = true
    var opened: [(uri: String, progID: String)] = []

    func browserProgID(for scheme: String) -> String? {
        progIDs[scheme]
    }

    func openBrowserURI(_ uri: String, using progID: String) -> Bool {
        opened.append((uri, progID))
        return accept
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

private final class FakeBaseWorkspace: PlatformWorkspace {
    var observedEvents: [PlatformWorkspaceEvent] = []
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { nil }
    func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> CGImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> CGImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        observedEvents.append(event)
        return PlatformBlockObservation {}
    }
}
