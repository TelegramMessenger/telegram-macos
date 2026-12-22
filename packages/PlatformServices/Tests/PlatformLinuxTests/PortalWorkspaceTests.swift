import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalWorkspaceTests: XCTestCase {
    private let bus = WorkspaceBus()
    private lazy var workspace = PortalWorkspace(bus: bus, base: Platform.current.workspace)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("Отчёт #1% \(UUID()).txt")

    #if !os(Windows)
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

    func testInvalidInputsNeverReachTheBus() throws {
        XCTAssertFalse(workspace.openFile(""))
        XCTAssertFalse(workspace.openFile(file.path))
        let invalid = try ["relative", "javascript:alert(1)", "https:/missing", "file://remote/etc", "file:///etc%00x"].map { try XCTUnwrap(URL(string: $0)) }
        for url in invalid { XCTAssertFalse(workspace.open(url)) }
        workspace.activateFileViewerSelecting(invalid + [file])
        XCTAssertEqual(bus.links + bus.files + bus.selection + bus.fallback, [])
    }

    func testSupportedSchemesPreserveTheirPayload() throws {
        let links = ["http://example.org", "mailto:me@example.org?subject=A%20B", "tel:+123"]
        for link in links { XCTAssertTrue(workspace.open(try XCTUnwrap(URL(string: link)))) }
        XCTAssertEqual(bus.links, links)
    }

    #if !os(Windows)
    func testViewerUsesRegisteredHTTPSHandlerWithEncodedLocalURI() throws {
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: probe))
        XCTAssertEqual(browser.absoluteString, "linux-browser://https/firefox.desktop")
        workspace.open([file, probe], withApplicationAt: browser)
        let encoded = URL(fileURLWithPath: file.path).absoluteString
        XCTAssertTrue(encoded.contains("%20") && encoded.contains("%23") && encoded.contains("%25"))
        XCTAssertEqual(bus.browserCalls.count, 1)
        XCTAssertEqual(bus.browserCalls.first?.desktopID, "firefox.desktop")
        XCTAssertEqual(bus.browserCalls.first?.uris, [encoded, probe.absoluteString])
        XCTAssertTrue(bus.links.isEmpty && bus.files.isEmpty)
    }

    func testBrowserDropsMissingFilesFoldersUnsupportedSchemesAndUserinfo() throws {
        let browser = try XCTUnwrap(workspace.urlForApplication(toOpen: XCTUnwrap(URL(string: "http://example.org"))))
        let missing = URL(fileURLWithPath: file.path)
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let invalid = try [missing, folder, XCTUnwrap(URL(string: "file://remote/etc/passwd")),
                           XCTUnwrap(URL(string: "https://user@example.org")), XCTUnwrap(URL(string: "mailto:me@example.org")),
                           XCTUnwrap(URL(string: "tel:+123")), XCTUnwrap(URL(string: "javascript:void(0)"))]
        let valid = try XCTUnwrap(URL(string: "https://example.org/a%20b#c"))
        workspace.open(invalid + [valid], withApplicationAt: browser)
        XCTAssertEqual(bus.browserCalls.flatMap(\.uris), [valid.absoluteString])
        XCTAssertTrue(bus.links.isEmpty && bus.files.isEmpty)
    }

    func testStaleForgedAndMalformedBrowserTargetsCannotOpenItems() throws {
        let probe = try XCTUnwrap(URL(string: "https://example.org"))
        let stale = try XCTUnwrap(workspace.urlForApplication(toOpen: probe))
        bus.desktopID = "chromium.desktop"
        workspace.open([probe], withApplicationAt: stale)
        let forged = try XCTUnwrap(URL(string: "linux-browser://https/chromium.desktop?args"))
        workspace.open([probe], withApplicationAt: forged)
        XCTAssertTrue(bus.browserCalls.isEmpty && bus.links.isEmpty && bus.files.isEmpty)
        workspace.open([probe], withApplicationAt: try XCTUnwrap(workspace.urlForApplication(toOpen: probe)))
        XCTAssertEqual(bus.browserCalls.map(\.desktopID), ["chromium.desktop"])
    }

    func testMalformedProbesAndDesktopIDsHaveNoBrowserTarget() throws {
        for raw in ["https:/missing", "https://user@example.org", "mailto:a@b", "file:///tmp/viewer.html"] {
            XCTAssertNil(workspace.urlForApplication(toOpen: try XCTUnwrap(URL(string: raw))))
        }
        let probe = try XCTUnwrap(URL(string: "https://telegram.org"))
        for id in [nil, "", "..", "bad/id", "bad id", "firefox.desktop\0", ".hidden.desktop", "firefox.", String(repeating: "a", count: 256)] {
            bus.desktopID = id
            XCTAssertNil(workspace.urlForApplication(toOpen: probe))
        }
    }
    #endif

    #if !os(Windows)
    func testRevealBatchesEncodedURIsAndFallsBackOncePerFolder() throws {
        let other = file.appendingPathExtension("bak")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: other)
        defer { try? FileManager.default.removeItem(at: other) }
        workspace.activateFileViewerSelecting([file, other])
        XCTAssertEqual(bus.selection, [file.absoluteString, other.absoluteString])
        XCTAssertEqual(bus.fallback, [])
        bus.accept = false
        workspace.activateFileViewerSelecting([file, other])
        XCTAssertEqual(bus.fallback, [file.path])
    }
    #endif
}

private final class WorkspaceBus: LinuxBrowserBus {
    var accept = true
    var desktopID: String? = "firefox.desktop"
    var links: [String] = []
    var files: [String] = []
    var selection: [String] = []
    var fallback: [String] = []
    var browserCalls: [(desktopID: String, uris: [String])] = []

    func openURI(_ uri: String) -> Bool { links.append(uri); return accept }
    func openFile(_ path: String) -> Bool { files.append(path); return accept }
    func showItems(_ uris: [String]) -> Bool { selection = uris; return accept }
    func openDirectory(containing path: String) { fallback.append(path) }
    func defaultDesktopID(forURLScheme scheme: String) -> String? { desktopID }
    func openBrowserItems(_ uris: [String], desktopID: String) { browserCalls.append((desktopID, uris)) }
}
