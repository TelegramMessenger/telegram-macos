import Foundation
import PlatformServices
import PlatformTestSupport
@testable import PlatformWindows
import XCTest

final class WindowsFilePreviewsTests: XCTestCase {
    private final class FakePreviewBus: WindowsFilePreviewBus {
        var shown: [(path: String, title: String)] = []
        var replies: [(Bool) -> Void] = []
        var hides = 0
        var observerCancelled = false
        var changeVisibility: ((Bool) -> Void)?
        var immediateReply: Bool?

        func showPreview(path: String, title: String, reply: @escaping (Bool) -> Void) {
            shown.append((path, title))
            replies.append(reply)
            if let immediateReply { reply(immediateReply) }
        }

        func hidePreview() {
            hides += 1
        }

        func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation {
            changeVisibility = isVisible
            return PlatformBlockObservation { [weak self] in
                self?.observerCancelled = true
                self?.changeVisibility = nil
            }
        }
    }

    private let bus = FakePreviewBus()
    private let shell = FakeShellBus()
    private var mark: WindowsDownloadMark? = .system
    private var closed: [String] = []
    private lazy var workspace = WindowsWorkspace(shell: shell, base: FakeBaseWorkspace(), downloadMark: mark, deliver: { $0() })
    private lazy var previews = WindowsFilePreviews(bus: bus, workspace: workspace, deliver: { $0() })

    private func fileURL(_ raw: String) throws -> URL {
        try XCTUnwrap(URL(string: raw))
    }

    private func show(_ address: String, original: URL? = nil, title: String, opens: Bool = false) throws {
        show(try fileURL(address), original: original, title: title, opens: opens)
    }

    private func show(_ url: URL, original: URL? = nil, title: String, opens: Bool = false) {
        previews.show { PlatformFilePreview(file: url, original: original, title: title, closed: { self.closed.append(title) }, opens: opens) }
    }

    func testValidLocalFileShowsPreviewAndClosesOnceOnVisibilityDrop() throws {
        try show("file:///C:/Docs/a%20%231.pdf", title: "Report\0\u{0301}\r\n1")
        XCTAssertEqual(bus.shown.map(\.path), ["C:\\Docs\\a #1.pdf"])
        XCTAssertEqual(bus.shown.map(\.title), ["Report\u{0301} 1"])
        bus.replies[0](true)
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, [])
        bus.changeVisibility?(true)
        bus.changeVisibility?(false)
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["Report\0\u{0301}\r\n1"])
        XCTAssertTrue(shell.revealed.isEmpty)
        XCTAssertEqual(bus.hides, 0)
    }

    func testLocalhostDriveURLIsAccepted() throws {
        try show("file://localhost/D:/Media/photo.png", title: "photo.png")
        XCTAssertEqual(bus.shown.map(\.path), ["D:\\Media\\photo.png"])
        XCTAssertEqual(closed, [])
    }

    func testReplacingPreviewClosesPreviousAndIgnoresStaleFailure() throws {
        try show("file:///C:/Docs/a.pdf", title: "a")
        bus.changeVisibility?(true)
        try show("file:///C:/Docs/b.txt", title: "b")
        XCTAssertEqual(closed, ["a"])
        XCTAssertEqual(bus.hides, 0)
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testHideClosesActivePreviewNotifiesBusAndSuppressesStaleReply() throws {
        previews.hide()
        XCTAssertEqual(bus.hides, 0)
        try show("file:///C:/Docs/a.pdf", title: "a")
        previews.hide()
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a"])
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        previews.hide()
        XCTAssertEqual(bus.hides, 1)
    }

    func testClosingTheHiddenWindowDoesNotEndTheNextPreview() throws {
        try show("file:///C:/Docs/a.pdf", title: "a")
        bus.changeVisibility?(true)
        previews.hide()
        try show("file:///C:/Docs/b.pdf", title: "b")
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["a"])
        previews.hide()
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testFallbackRevealsFileOnlyWhenPreviewerDeclines() throws {
        try show("file:///C:/Docs/b.txt", title: "b")
        bus.replies[0](false)
        bus.replies[0](false)
        XCTAssertEqual(shell.revealed.count, 1)
        XCTAssertEqual(shell.revealed.first?.folder, "C:\\Docs")
        XCTAssertEqual(shell.revealed.first?.paths, ["C:\\Docs\\b.txt"])
        XCTAssertEqual(closed, [])
    }

    func testFallbackRevealsTheDownloadedFileInsteadOfThePictureMadeFromIt() throws {
        let original = try fileURL("file:///C:/Docs/plan.svg")
        try show("file:///C:/Temp/1.png", original: original, title: "declined")
        bus.replies[0](false)
        try show("file://server/temp/1.png", original: original, title: "network")
        XCTAssertEqual(bus.shown.map(\.path), [#"C:\Temp\1.png"#])
        XCTAssertEqual(shell.revealed.map(\.paths), [[#"C:\Docs\plan.svg"#], [#"C:\Docs\plan.svg"#]])
    }

    func testLateFailureAfterAcceptanceDoesNotFallback() throws {
        try show("file:///C:/Docs/c.txt", title: "c")
        bus.replies[0](true)
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        XCTAssertEqual(closed, [])
    }

    func testSynchronousFailureFallsBackImmediately() throws {
        bus.immediateReply = false
        try show("file:///C:/Docs/sync.txt", title: "sync")
        XCTAssertEqual(shell.revealed.count, 1)
        XCTAssertEqual(shell.revealed.first?.paths, ["C:\\Docs\\sync.txt"])
        XCTAssertEqual(closed, [])
    }

    #if os(Windows)
    func testDeclinedDocumentReturnsBeforeWindowsReadsTheMarkAndRevealsOnOpenFailure() throws {
        let original = temporaryFolder().appendingPathComponent("Report.pdf")
        try Data().write(to: original)
        let returned = DispatchSemaphore(value: 0), revealed = expectation(description: "original revealed")
        let checked = expectation(description: "download mark read")
        mark = WindowsDownloadMark(isAllowed: { true }, write: { _, _, _ in }, read: { _ in
            XCTAssertFalse(Thread.isMainThread)
            checked.fulfill()
            XCTAssertEqual(returned.wait(timeout: .now() + 0.6), .success)
            return Data(WindowsDownloadMark.content)
        })
        shell.accept = false
        shell.onReveal = { revealed.fulfill() }
        bus.immediateReply = false
        try show("file:///C:/Temp/preview.png", original: original, title: "Report", opens: true)
        returned.signal()
        wait(for: [checked, revealed], timeout: 3, enforceOrder: true)
        XCTAssertEqual(shell.files, [try XCTUnwrap(WindowsFilePath.windowsPath(from: original))])
        XCTAssertEqual(shell.revealed.map(\.paths), [shell.files])
    }
    #endif

    func testNetworkFileIsSelectedWithoutOpeningOrPreviewingIt() throws {
        var files = try ["file://Mac/Home/Downloads/a%20b.pdf", "file:////Mac/Home/Downloads/a%20b.pdf"].map(fileURL)
        #if os(Windows)
        files += ["//Mac/Home/Downloads", #"\\Mac\Home\Downloads"#].map { URL(fileURLWithPath: ($0 as NSString).appendingPathComponent("a b.pdf"), isDirectory: false) }
        #endif
        try show("file:///C:/Docs/a.pdf", title: "local")
        bus.changeVisibility?(true)
        for file in files {
            show(file, title: "report")
            XCTAssertEqual(shell.revealed.count, 1)
            XCTAssertEqual(shell.revealed.first?.folder, #"\\Mac\Home\Downloads"#)
            XCTAssertEqual(shell.revealed.first?.paths, [#"\\Mac\Home\Downloads\a b.pdf"#])
            shell.revealed.removeAll()
        }
        XCTAssertEqual(bus.shown.map(\.title), ["local"])
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["local"])
        XCTAssertTrue(shell.files.isEmpty && shell.links.isEmpty)
        try show("file:///C:/Docs/b.pdf", title: "next")
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["local"])
    }

    func testInvalidDirectoriesSharesAndRemoteURLsAreRejectedImmediately() throws {
        previews.show { nil }
        let invalidItems = ["folder/", "CON.txt", "../a.pdf", "a%2Fb.pdf", "a.pdf:stream", "a%00b.pdf", "a%7Fb.pdf",
                            "a%5Cb.pdf", "%2e%2e/a.pdf", "./a.pdf", "a.pdf?x=1", "a.pdf#top"]
        let rejected = ["https://telegram.org/a.pdf", "file:///C:/", "file://server/share", "file://server/pipe/a.pdf",
                        "file:///tmp/a.pdf", "file:///C:/Docs/"] + ["file://server/share/", "file:///C:/Docs/"].flatMap { folder in
            invalidItems.map { folder + $0 }
        }
        for raw in rejected {
            try show(raw, title: raw)
            XCTAssertTrue(bus.shown.isEmpty, "expected rejected: \(raw)")
        }
        let dirURL = URL(fileURLWithPath: "/C:/Docs/Folder", isDirectory: true)
        show(dirURL, title: "dir")
        XCTAssertTrue(bus.shown.isEmpty)
        XCTAssertEqual(bus.hides, 0)
        XCTAssertTrue(shell.revealed.isEmpty)
        XCTAssertEqual(closed.count, rejected.count + 1)
    }

    func testInvalidReplacementClosesAndHidesPreviousPreview() throws {
        try show("file:///C:/Docs/a.pdf", title: "a")
        try show("file://server/mailslot/b.pdf", title: "b")
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testDeliveryRunsOnInjectedDeliverClosureAndDeinitCancelsObserver() throws {
        var queue: [() -> Void] = []
        var instance: WindowsFilePreviews? = WindowsFilePreviews(bus: bus, workspace: workspace, deliver: { queue.append($0) })
        let url = try fileURL("file:///C:/Docs/q.pdf")
        instance?.show { PlatformFilePreview(file: url, title: "q", closed: { self.closed.append("q") }) }
        XCTAssertTrue(bus.shown.isEmpty)
        queue.removeFirst()()
        XCTAssertEqual(bus.shown.map(\.path), ["C:\\Docs\\q.pdf"])
        bus.changeVisibility?(true)
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, [])
        while !queue.isEmpty { queue.removeFirst()() }
        XCTAssertEqual(closed, ["q"])
        instance = nil
        XCTAssertTrue(bus.observerCancelled)
    }
}
