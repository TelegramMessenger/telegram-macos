#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxFilePreviewsTests: XCTestCase {
    private let bus = PreviewerBus()
    private var files: [URL] = []
    private var closed: [String] = []
    private lazy var workspace = PortalWorkspace(bus: bus, base: Platform.current.workspace)
    private lazy var previews = LinuxFilePreviews(bus: bus, workspace: workspace, deliver: { $0() })

    override func setUpWithError() throws {
        files = ["a #1.pdf", "b.txt"].map { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + $0) }
        for file in files { try Data("text".utf8).write(to: file) }
    }

    override func tearDownWithError() throws {
        for file in files { try FileManager.default.removeItem(at: file) }
    }

    private func show(_ file: URL, _ title: String) {
        previews.show { PlatformFilePreview(file: file, title: title, closed: { self.closed.append(title) }) }
    }

    func testClosingThePreviewerEndsThePreviewOnce() {
        show(files[0], "a")
        XCTAssertEqual(bus.uris, [LinuxFileThumbnails.uri(forPath: files[0].path)])
        XCTAssertTrue(bus.uris[0].hasSuffix("a%20%231.pdf"))
        bus.changeVisibility(false)
        XCTAssertEqual(closed, [])
        bus.changeVisibility(true)
        bus.changeVisibility(false)
        bus.changeVisibility(false)
        previews.hide()
        XCTAssertEqual(bus.hides, 0)
        XCTAssertEqual(closed, ["a"])
    }

    func testHidingClosesTheNativePreviewWindowOnce() {
        show(files[0], "a")
        bus.changeVisibility(true)
        previews.hide()
        previews.hide()
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a"])
    }

    func testHidingAnInFlightPreviewClosesItBeforeALateReply() {
        show(files[0], "a")
        previews.hide()
        bus.replies[0](false)
        workspace.fileViewer.sync {}
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(bus.revealed, [])
        XCTAssertEqual(closed, ["a"])
    }

    func testAnOldWindowClosingDoesNotEndTheNextPreview() {
        show(files[0], "a")
        bus.changeVisibility(true)
        previews.hide()
        show(files[1], "b")
        bus.changeVisibility(false)
        XCTAssertEqual(closed, ["a"])
        XCTAssertEqual(bus.hides, 1)
        bus.changeVisibility(true)
        bus.changeVisibility(false)
        XCTAssertEqual(closed, ["a", "b"])
    }

    func testOlderHostKeepsTrackingTheVisibleWindowAfterHide() {
        bus.supportsHiding = false
        show(files[0], "a")
        bus.changeVisibility(true)
        previews.hide()
        show(files[1], "b")
        bus.changeVisibility(false)
        XCTAssertEqual(closed, ["a", "b"])
        XCTAssertEqual(bus.hides, 0)
    }

    func testAnotherFileReplacesThePreviewInTheOpenWindow() {
        show(files[0], "a")
        bus.changeVisibility(true)
        show(files[1], "b")
        XCTAssertEqual(closed, ["a"])
        bus.replies[0](false)
        XCTAssertEqual(bus.revealed, [])
        bus.changeVisibility(false)
        XCTAssertEqual(closed, ["a", "b"])
        XCTAssertEqual(bus.hides, 0)
    }

    func testMissingReplacementDismissesTheOldWindowBeforeAnotherFileOpens() {
        show(files[0], "a")
        bus.changeVisibility(true)
        show(files[1].appendingPathExtension("missing"), "missing")
        XCTAssertEqual(bus.uris.count, 1)
        XCTAssertEqual(bus.hides, 1)
        XCTAssertEqual(closed, ["a", "missing"])
        show(files[1], "b")
        bus.changeVisibility(false)
        XCTAssertEqual(closed, ["a", "missing"])
        previews.hide()
        XCTAssertEqual(bus.hides, 2)
        XCTAssertEqual(closed, ["a", "missing", "b"])
    }

    func testWithoutAPreviewerTheFileIsShownInItsFolderUnlessItMayNotBe() {
        previews.show { [files] in PlatformFilePreview(file: files[0], title: "a", refused: { self.closed.append("refused") }) }
        bus.replies[0](false)
        XCTAssertEqual(closed.removeLast(), "refused")
        show(files[1], "b")
        bus.replies[1](false)
        bus.replies[1](false)
        workspace.fileViewer.sync {}
        XCTAssertEqual(bus.revealed, [[files[1].absoluteString]])
        XCTAssertEqual(closed, [])
    }

    func testWithdrawnRemoteAndMissingFilesAreNotSent() {
        previews.show { nil }
        for file in [URL(string: "https://telegram.org/a.pdf")!, files[0].appendingPathExtension("missing"), files[0].deletingLastPathComponent()] { show(file, "x") }
        XCTAssertEqual(bus.uris, [])
        XCTAssertEqual(closed, ["x", "x", "x"])
    }
}

private final class PreviewerBus: LinuxPreviewerBus, PortalWorkspaceBus {
    var hides = 0
    var supportsHiding = true
    func hidePreview() -> Bool {
        guard supportsHiding else { return false }
        hides += 1
        return true
    }
    var uris: [String] = []
    var replies: [(Bool) -> Void] = []
    var revealed: [[String]] = []
    var changeVisibility: (Bool) -> Void = { _ in }

    func showPreview(uri: String, reply: @escaping (Bool) -> Void) {
        uris.append(uri)
        replies.append(reply)
    }

    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation {
        changeVisibility = isVisible
        return PlatformBlockObservation {}
    }

    func showItems(_ uris: [String]) -> Bool {
        revealed.append(uris)
        return true
    }

    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func openDirectory(containing path: String) {}
}
#endif
