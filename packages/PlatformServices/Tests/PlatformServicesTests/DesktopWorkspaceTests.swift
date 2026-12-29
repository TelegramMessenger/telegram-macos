import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopWorkspaceTests: XCTestCase {
    func testValidExternalURIAcceptsSupportedSchemesAndRejectsUnsafeInputs() throws {
        let valid = [
            "http://example.org",
            "https://example.org/a%20b?q=1#c",
            "mailto:me@example.org?subject=A%20B",
            "tel:+123456",
        ]
        for raw in valid {
            XCTAssertEqual(DesktopWorkspace.validExternalURI(from: try XCTUnwrap(URL(string: raw))), raw)
        }

        let invalid = [
            "relative",
            "https:/missing",
            "mailto:?subject=Test",
            "tel:?context=Office",
            "javascript:alert(1)",
            "file:///tmp/a.txt",
            "https://example.org/%00",
        ]
        for raw in invalid {
            XCTAssertNil(DesktopWorkspace.validExternalURI(from: try XCTUnwrap(URL(string: raw))), raw)
        }
    }

    func testSessionEventsOverrideBaseLockAndObservation() {
        let base = RecordingBaseWorkspace()
        let session = FakeSessionSource()
        let workspace = DesktopWorkspace(base: base, sessionEvents: session)
        var events: [PlatformWorkspaceEvent] = []

        XCTAssertEqual(workspace.isScreenLocked, true)
        XCTAssertEqual(base.calls, ["locked"])
        base.calls.removeAll()
        session.locked = false
        XCTAssertEqual(workspace.isScreenLocked, false)
        let obs = workspace.observe(.screenDidLock) { events.append(.screenDidLock) }
        session.emit(.screenDidLock)
        XCTAssertEqual(events, [.screenDidLock])
        XCTAssertEqual(base.calls, [])
        obs.cancel()
        session.emit(.screenDidLock)
        XCTAssertEqual(events, [.screenDidLock])
    }

    func testOpenRoutesLocalFilesAndExternalURIsAndDispatchesBrowserScheme() throws {
        let base = RecordingBaseWorkspace()
        let workspace = RecordingDesktopWorkspace(base: base, browserScheme: "test-browser")
        let file = URL(fileURLWithPath: "/tmp/file.txt")
        let link = try XCTUnwrap(URL(string: "https://example.org/path"))
        let bad = try XCTUnwrap(URL(string: "javascript:alert(1)"))
        let browser = try XCTUnwrap(URL(string: "TEST-BROWSER://https/app"))
        let otherApp = try XCTUnwrap(URL(string: "file:///Applications/App"))

        XCTAssertTrue(workspace.open(file))
        XCTAssertTrue(workspace.open(link))
        XCTAssertFalse(workspace.open(bad))
        XCTAssertEqual(workspace.localFiles, [file])
        XCTAssertEqual(workspace.uris, [link.absoluteString])

        workspace.open([file, link, bad], withApplicationAt: browser)
        XCTAssertEqual(workspace.browserCalls.count, 1)
        XCTAssertEqual(workspace.browserCalls[0].application, browser)
        XCTAssertEqual(workspace.browserCalls[0].urls, [file, link, bad])
        XCTAssertEqual(workspace.localFiles.count, 1)
        XCTAssertEqual(workspace.uris.count, 1)

        workspace.open([file, link, bad], withApplicationAt: otherApp)
        XCTAssertEqual(workspace.localFiles, [file, file])
        XCTAssertEqual(workspace.uris, [link.absoluteString, link.absoluteString])
    }

    func testCurrentBrowserMatchesSchemeAndHostCaseInsensitively() throws {
        let workspace = DesktopWorkspace(base: RecordingBaseWorkspace(), browserScheme: "test-browser")
        var lookedUp: [String] = []
        let lookup: (String) -> String? = { scheme in
            lookedUp.append(scheme)
            return scheme == "https" ? "app" : nil
        }

        XCTAssertEqual(workspace.currentBrowser(try XCTUnwrap(URL(string: "test-browser://https/app")), lookup: lookup), "app")
        XCTAssertEqual(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS/app")), lookup: lookup), "app")
        XCTAssertEqual(workspace.currentBrowser(try XCTUnwrap(URL(string: "Test-Browser://HtTpS/app")), lookup: lookup), "app")
        XCTAssertEqual(lookedUp, ["https", "https", "https"])

        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "other://HTTPS/app")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS/APP")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS/app?x")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS/app?")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS/app#")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://user@HTTPS/app")), lookup: lookup))
        XCTAssertNil(workspace.currentBrowser(try XCTUnwrap(URL(string: "TEST-BROWSER://HTTPS:443/app")), lookup: lookup))
    }

    func testOnlyADocumentOpensItsProgramAndEverythingElseShowsTheFolder() throws {
        let base = RecordingBaseWorkspace(), workspace = RecordingDesktopWorkspace(base: base)
        let documents = ["a.pdf", "a.TXT", "a.docx", "a.xlsx", "a.pptx", "a.odt", "a.ods", "a.odp", "a.epub", "a.exe.pdf", "a.pdf. . "]
        let others = ["a.pdf.exe", "a.doc", "a.html", "a.svg", "a.slk", "pdf", ".pdf", "a.", "a.\u{202E}pdf", "a\u{202E}fdp.pdf"]
        let folder = temporaryFolder()
        for name in documents + others + ["plain.pdf", "protected.pdf", "failed.pdf"] { try Data().write(to: folder.appendingPathComponent(name)) }
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: folder.appendingPathComponent("directory.pdf"), withIntermediateDirectories: false))
        try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.pdf"), withDestinationURL: folder.appendingPathComponent("a.pdf.exe"))
        var refusals = 0
        func show(_ name: String, opens: Bool = true, refused: (() -> Void)? = nil) {
            PlatformFilePreview(file: URL(fileURLWithPath: "/shown"), original: folder.appendingPathComponent(name, isDirectory: false), title: name, refused: refused, opens: opens).showInFolder(workspace)
        }
        (documents + others + ["directory.pdf", "link.pdf", "gone.pdf"]).forEach { show($0) }
        show("plain.pdf", opens: false)
        show("protected.pdf", refused: { refusals += 1 })
        workspace.succeeds = false
        show("failed.pdf")
        XCTAssertEqual(workspace.localFiles.map(\.lastPathComponent), documents + ["failed.pdf"])
        XCTAssertEqual(base.calls, Array(repeating: "reveal:1", count: others.count + 5))
        XCTAssertEqual(refusals, 1)
    }

    func testGroupFileViewerItemsPreservesOrderAndRespectsKeyFunction() throws {
        let urls = [
            URL(fileURLWithPath: "/docs/a.txt"),
            URL(fileURLWithPath: "/DOCS/b.txt"),
            URL(fileURLWithPath: "/docs/A.txt"),
            URL(fileURLWithPath: "/media/p.png"),
            URL(fileURLWithPath: "/skip/x.txt"),
            try XCTUnwrap(URL(string: "file:///nfd/%C3%A9.txt")),
            try XCTUnwrap(URL(string: "file:///nfd/e%CC%81.txt")),
        ]
        let grouped = DesktopWorkspace.groupFileViewerItems(
            urls,
            item: { $0.path.hasPrefix("/skip") ? nil : $0.path },
            folder: { path in
                let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
                return parent.isEmpty ? nil : parent
            },
            key: { Array($0.lowercased().utf16) }
        )
        XCTAssertEqual(grouped.map(\.folder), ["/docs", "/media", "/nfd"])
        XCTAssertEqual(grouped[0].items, ["/docs/a.txt", "/DOCS/b.txt"])
        XCTAssertEqual(grouped[1].items, ["/media/p.png"])
        XCTAssertEqual(grouped[2].items.map { Array($0.utf16) }, ["/nfd/\u{e9}.txt", "/nfd/e\u{301}.txt"].map { Array($0.utf16) })
    }

    func testDefaultOverridesDelegateToBaseWorkspace() throws {
        let base = RecordingBaseWorkspace()
        let workspace = DesktopWorkspace(base: base)
        let file = URL(fileURLWithPath: "/tmp/item.txt")
        let link = try XCTUnwrap(URL(string: "https://example.org"))

        XCTAssertFalse(workspace.open(file))
        XCTAssertFalse(workspace.open(link))
        XCTAssertFalse(workspace.openSettings(.microphone))
        XCTAssertFalse(workspace.openFile(file.path))
        workspace.activateFileViewerSelecting([file])
        XCTAssertNil(workspace.runningApplication(processIdentifier: 42))
        XCTAssertNil(workspace.frontmostApplication)
        XCTAssertFalse(workspace.setIcon(nil, forFile: file.path))
        XCTAssertNil(workspace.urlForApplication(withBundleIdentifier: "org.example.app"))
        XCTAssertNil(workspace.urlForApplication(toOpen: link))
        XCTAssertNil(workspace.iconImage(forFile: file.path, pixelSize: CGSize(width: 16, height: 16)))
        XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 16, height: 16)))
        workspace.thumbnail(for: file, size: CGSize(width: 32, height: 32), scale: 2) { _ in }
        workspace.recycle([file], completion: nil)
        XCTAssertEqual(try workspace.trash(file), file)
        workspace.markDownloaded(file)
        workspace.launchApplication(at: file, activates: true, addsToRecentItems: false)
        workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        XCTAssertEqual(workspace.isScreenLocked, true)
        _ = workspace.observe(.willSleep) {}

        XCTAssertEqual(base.calls, [
            "open:\(file.path)",
            "settings:microphone",
            "openFile:\(file.path)",
            "reveal:1",
            "pid:42",
            "frontmost",
            "setIcon:\(file.path)",
            "bundle:org.example.app",
            "appFor:\(link.absoluteString)",
            "iconFile:\(file.path)",
            "iconExt:txt",
            "thumb:\(file.path)",
            "recycle:1",
            "trash:\(file.path)",
            "downloaded:\(file.path)",
            "launch:\(file.path)",
            "default:tg",
            "locked",
            "observe:willSleep",
        ])
    }
}

private final class RecordingDesktopWorkspace: DesktopWorkspace {
    var localFiles: [URL] = []
    var succeeds = true
    var uris: [String] = []
    var browserCalls: [(urls: [URL], application: URL)] = []

    override func openLocalFile(_ url: URL) -> Bool {
        localFiles.append(url)
        return succeeds
    }

    override func openURI(_ uri: String) -> Bool {
        uris.append(uri)
        return true
    }

    override func openWithBrowser(_ urls: [URL], application: URL) {
        browserCalls.append((urls, application))
    }
}

private final class FakeSessionSource: DesktopSessionSource {
    var locked: Bool?
    var isScreenLocked: Bool? { locked }
    private var handlers: [PlatformWorkspaceEvent: () -> Void] = [:]

    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        handlers[event] = handler
        return PlatformBlockObservation { [weak self] in self?.handlers.removeValue(forKey: event) }
    }

    func emit(_ event: PlatformWorkspaceEvent) { handlers[event]?() }
}

private final class RecordingBaseWorkspace: PlatformWorkspace {
    var calls: [String] = []
    var defaultDownloadDirectory: String { "/tmp" }
    var revealsFiles: Bool { true }
    private func record<T>(_ call: String, _ value: T) -> T {
        calls.append(call)
        return value
    }
    var isScreenLocked: Bool? { record("locked", true) }
    var frontmostApplication: PlatformRunningApplication? { record("frontmost", nil) }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { record("pid:\(processIdentifier)", nil) }
    func open(_ url: URL) -> Bool { record("open:\(url.path)", false) }
    func openSettings(_ page: PlatformSettingsPage) -> Bool { record("settings:\(page)", false) }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { record("openFile:\(path)", false) }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { record("setIcon:\(path)", false) }
    func activateFileViewerSelecting(_ urls: [URL]) {
        calls.append("reveal:\(urls.count)")
    }
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { record("bundle:\(bundleIdentifier)", nil) }
    func urlForApplication(toOpen url: URL) -> URL? { record("appFor:\(url.absoluteString)", nil) }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { record("iconFile:\(path)", nil) }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { record("iconExt:\(fileExtension)", nil) }
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        calls.append("thumb:\(url.path)")
        completion(nil)
    }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        calls.append("recycle:\(urls.count)")
    }
    func trash(_ item: URL) throws -> URL? { record("trash:\(item.path)", item) }
    func markDownloaded(_ file: URL) {
        calls.append("downloaded:\(file.path)")
    }
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        calls.append("launch:\(url.path)")
    }
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        calls.append("default:\(scheme)")
    }
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        record("observe:\(event)", PlatformBlockObservation {})
    }
}
