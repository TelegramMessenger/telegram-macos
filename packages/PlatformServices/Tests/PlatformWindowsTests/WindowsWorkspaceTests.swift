import Foundation
import PlatformServices
import PlatformTestSupport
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

    private let sessionBus = FakeSessionBus()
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

    func testOpenRoutesAllowedLinksAndLocalWindowsPaths() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org/a%20b?q=1#c"))
        let local = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/%D0%9E%D1%82%D1%87%D1%91%D1%82%201.txt"))
        let localhost = try XCTUnwrap(URL(string: "file://localhost/C:/Users/Alice/note.txt"))

        for url in [link, local, localhost] { XCTAssertTrue(workspace.open(url), url.absoluteString) }
        workspace.open([local, link], withApplicationAt: local)

        XCTAssertEqual(shell.links, [link.absoluteString, link.absoluteString])
        XCTAssertEqual(shell.files, [
            "C:\\Users\\Alice\\Отчёт 1.txt",
            "C:\\Users\\Alice\\note.txt",
            "C:\\Users\\Alice\\Отчёт 1.txt",
        ])

        shell.accept = false
        XCTAssertFalse(workspace.open(link))
        XCTAssertFalse(workspace.open(local))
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
            "file://user@localhost/C:/test.txt",
            "file://server:8080/share/doc.txt",
        ].map { try XCTUnwrap(URL(string: $0)) }
        for url in rejectedURLs {
            XCTAssertFalse(workspace.open(url), url.absoluteString)
        }
        XCTAssertTrue(shell.links.isEmpty)
        XCTAssertTrue(shell.files.isEmpty)
    }

    func testRunningProgramsAndIconsComeFromTheBaseWorkspace() {
        let base = NamedBaseWorkspace(), workspace = WindowsWorkspace(shell: shell, base: base)
        XCTAssertTrue(workspace.runningApplication(processIdentifier: 42) === base.app)
        XCTAssertTrue(workspace.frontmostApplication === base.app)
        _ = workspace.iconImage(forFile: "file", pixelSize: CGSize(width: 24, height: 20))
        _ = workspace.iconImage(forFileExtension: ".TXT", pixelSize: CGSize(width: 24, height: 20))
        XCTAssertEqual(base.lookups, [42, nil])
        XCTAssertEqual(base.iconRequests, ["file", ".TXT"])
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

private final class NamedBaseWorkspace: FakeBaseWorkspace {
    final class Application: PlatformRunningApplication {
        let localizedName: String? = "base", bundleIdentifier: String? = "base"
        let isCurrent = false, isTerminated = false, canActivate = false
        func activate() {}
    }

    let app = Application()
    var lookups: [Int32?] = []

    override func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        lookups.append(processIdentifier)
        return app
    }

    override var frontmostApplication: PlatformRunningApplication? {
        lookups.append(nil)
        return app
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

    func openURI(_ uri: String) -> Bool {
        links.append(uri)
        return accept
    }

    func openFile(_ path: String) -> Bool {
        files.append(path)
        return accept
    }
}

class FakeBaseWorkspace: StandInWorkspace, PlatformWorkspace {
    var observedEvents: [PlatformWorkspaceEvent] = []
    var downloaded: [URL] = []
    var iconRequests: [String] = []
    override func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { iconRequests.append(path); return nil }
    override func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { iconRequests.append(fileExtension); return nil }
    override func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
    override func markDownloaded(_ file: URL) { downloaded.append(file) }
    var defaultSchemes: [String] = []
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) { defaultSchemes.append(scheme) }
    override func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        observedEvents.append(event)
        return super.observe(event, handler)
    }
}
