import Foundation
import PlatformServices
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
            if let immediate = immediateReply {
                reply(immediate)
            }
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
    private let base = FakeBaseWorkspace()
    private var closed: [String] = []
    private lazy var workspace = WindowsWorkspace(shell: shell, base: base, deliver: { $0() })
    private lazy var previews = WindowsFilePreviews(bus: bus, workspace: workspace, deliver: { $0() })

    private func fileURL(_ raw: String) throws -> URL {
        try XCTUnwrap(URL(string: raw))
    }

    private func show(_ url: URL, original: URL? = nil, title: String) {
        previews.show { PlatformFilePreview(file: url, original: original, title: title, closed: { self.closed.append(title) }) }
    }

    func testValidLocalFileShowsPreviewAndClosesOnceOnVisibilityDrop() throws {
        let url = try fileURL("file:///C:/Docs/a%20%231.pdf")
        show(url, title: "Report\0\u{0301}\r\n1")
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
        let url = try fileURL("file://localhost/D:/Media/photo.png")
        show(url, title: "photo.png")
        XCTAssertEqual(bus.shown.map(\.path), ["D:\\Media\\photo.png"])
        XCTAssertEqual(closed, [])
    }

    func testReplacingPreviewClosesPreviousAndIgnoresStaleFailure() throws {
        let first = try fileURL("file:///C:/Docs/a.pdf")
        let second = try fileURL("file:///C:/Docs/b.txt")
        show(first, title: "a")
        bus.changeVisibility?(true)
        show(second, title: "b")
        XCTAssertEqual(closed, ["a"])
        XCTAssertEqual(bus.hides, 0)
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testHideClosesActivePreviewNotifiesBusAndSuppressesStaleReply() throws {
        let url = try fileURL("file:///C:/Docs/a.pdf")
        previews.hide()
        XCTAssertEqual(bus.hides, 0)
        show(url, title: "a")
        previews.hide()
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a"])
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        previews.hide()
        XCTAssertEqual(bus.hides, 1)
    }

    func testClosingTheHiddenWindowDoesNotEndTheNextPreview() throws {
        show(try fileURL("file:///C:/Docs/a.pdf"), title: "a")
        bus.changeVisibility?(true)
        previews.hide()
        show(try fileURL("file:///C:/Docs/b.pdf"), title: "b")
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["a"])
        previews.hide()
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testFallbackRevealsFileOnlyWhenPreviewerDeclines() throws {
        let url = try fileURL("file:///C:/Docs/b.txt")
        show(url, title: "b")
        bus.replies[0](false)
        bus.replies[0](false)
        XCTAssertEqual(shell.revealed.count, 1)
        XCTAssertEqual(shell.revealed.first?.folder, "C:\\Docs")
        XCTAssertEqual(shell.revealed.first?.paths, ["C:\\Docs\\b.txt"])
        XCTAssertEqual(closed, [])
    }

    func testFallbackRevealsTheDownloadedFileInsteadOfThePictureMadeFromIt() throws {
        let original = try fileURL("file:///C:/Docs/plan.svg")
        show(try fileURL("file:///C:/Temp/1.png"), original: original, title: "declined")
        bus.replies[0](false)
        show(try fileURL("file://server/temp/1.png"), original: original, title: "network")
        XCTAssertEqual(bus.shown.map(\.path), [#"C:\Temp\1.png"#])
        XCTAssertEqual(shell.revealed.map(\.paths), [[#"C:\Docs\plan.svg"#], [#"C:\Docs\plan.svg"#]])
    }

    func testLateFailureAfterAcceptanceDoesNotFallback() throws {
        let url = try fileURL("file:///C:/Docs/c.txt")
        show(url, title: "c")
        bus.replies[0](true)
        bus.replies[0](false)
        XCTAssertTrue(shell.revealed.isEmpty)
        XCTAssertEqual(closed, [])
    }

    func testSynchronousFailureFallsBackImmediately() throws {
        bus.immediateReply = false
        let url = try fileURL("file:///C:/Docs/sync.txt")
        show(url, title: "sync")
        XCTAssertEqual(shell.revealed.count, 1)
        XCTAssertEqual(shell.revealed.first?.paths, ["C:\\Docs\\sync.txt"])
        XCTAssertEqual(closed, [])
    }

    func testNetworkFileIsSelectedWithoutOpeningOrPreviewingIt() throws {
        var files = try ["file://Mac/Home/Downloads/a%20b.pdf", "file:////Mac/Home/Downloads/a%20b.pdf"].map(fileURL)
        #if os(Windows)
        files += ["//Mac/Home/Downloads", #"\\Mac\Home\Downloads"#].map { URL(fileURLWithPath: ($0 as NSString).appendingPathComponent("a b.pdf"), isDirectory: false) }
        #endif
        show(try fileURL("file:///C:/Docs/a.pdf"), title: "local")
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
        show(try fileURL("file:///C:/Docs/b.pdf"), title: "next")
        bus.changeVisibility?(false)
        XCTAssertEqual(closed, ["local"])
    }

    func testInvalidDirectoriesSharesAndRemoteURLsAreRejectedImmediately() throws {
        previews.show { nil }
        let rejected = [
            "https://telegram.org/a.pdf",
            "file:///C:/",
            "file:///C:/Docs/",
            "file://server/share",
            "file://server/share/folder/",
            "file://server/share/CON.txt",
            "file://server/pipe/a.pdf",
            "file://server/share/../a.pdf",
            "file://server/share/a%2Fb.pdf",
            "file://server/share/a.pdf:stream",
            "file:///tmp/a.pdf",
            "file:///C:/Docs/CON.txt",
            "file:///C:/Docs/a%00b.pdf",
            "file:///C:/Docs/a%7Fb.pdf",
            "file:///C:/Docs/a%2Fb.pdf",
            "file:///C:/Docs/a%5Cb.pdf",
            "file:///C:/Docs/../a.pdf",
            "file:///C:/Docs/%2e%2e/a.pdf",
            "file:///C:/Docs/./a.pdf",
            "file:///C:/Docs/a.pdf?x=1",
            "file:///C:/Docs/a.pdf#top",
        ]
        for raw in rejected {
            show(try fileURL(raw), title: raw)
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
        show(try fileURL("file:///C:/Docs/a.pdf"), title: "a")
        show(try fileURL("file://server/mailslot/b.pdf"), title: "b")
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testDeliveryRunsOnInjectedDeliverClosureAndDeinitCancelsObserver() throws {
        var queue: [() -> Void] = []
        let bus = FakePreviewBus()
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
