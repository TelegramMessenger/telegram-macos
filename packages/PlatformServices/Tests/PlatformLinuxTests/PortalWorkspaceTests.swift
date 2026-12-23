import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalWorkspaceTests: XCTestCase {
    private let bus = WorkspaceBus()
    private lazy var workspace = PortalWorkspace(bus: bus, base: Platform.current.workspace)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("Отчёт #1% \(UUID()).txt")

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

    func testMailtoDraftWithoutRecipientPreservesTheQuery() throws {
        let draft = "mailto:?subject=Release%20notes&body=Ready%20for%20review"
        XCTAssertTrue(workspace.open(try XCTUnwrap(URL(string: draft))))
        for empty in ["mailto:", "mailto:?", "mailto:?subject", "mailto://host?subject=Malformed", "tel:?subject=NoNumber"] {
            XCTAssertFalse(workspace.open(try XCTUnwrap(URL(string: empty))))
        }
        XCTAssertEqual(bus.links, [draft])
    }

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
    func testRevealFallbackTreatsDotPathAsSameFolder() throws {
        let other = file.appendingPathExtension("bak")
        for item in [file, other] { try Data().write(to: item) }
        defer { for item in [file, other] { try? FileManager.default.removeItem(at: item) } }
        let dotted = URL(fileURLWithPath: other.deletingLastPathComponent().path + "/./" + other.lastPathComponent)
        bus.accept = false
        workspace.activateFileViewerSelecting([file, dotted])
        XCTAssertEqual(bus.fallback, [file.path])
    }
    func testRevealFallbackTreatsSymlinkAliasAsSameFolder() throws {
        let root = file.appendingPathExtension("dir")
        let folder = root.appendingPathComponent("real", isDirectory: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        let distinct = root.appendingPathComponent("distinct", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: distinct, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let item = folder.appendingPathComponent("a")
        let aliasItem = alias.appendingPathComponent("a")
        let distinctItem = distinct.appendingPathComponent("a")
        for path in [item, distinctItem] { try Data().write(to: path) }

        bus.accept = false
        workspace.activateFileViewerSelecting([aliasItem, item, distinctItem])
        XCTAssertEqual(bus.selection, [aliasItem, item, distinctItem].map(\.absoluteString))
        XCTAssertEqual(bus.fallback, [aliasItem.path, distinctItem.path])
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
    func showItems(_ uris: [String]) -> Bool { selection = uris; return accept }
    func openDirectory(containing path: String) { fallback.append(path) }
}
