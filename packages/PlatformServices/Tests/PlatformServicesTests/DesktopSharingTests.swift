import Foundation
import PlatformServices
import XCTest

final class DesktopSharingTests: XCTestCase {
    private final class FakeTransport: DesktopShareTransport {
        struct Record {
            let request: DesktopShareRequest
            let window: AnyObject
            let completion: (Bool) -> Void
        }

        var records: [Record] = []

        func showShareUI(
            _ request: DesktopShareRequest,
            for window: AnyObject,
            completion: @escaping (Bool) -> Void
        ) {
            records.append(Record(request: request, window: window, completion: completion))
        }

        func finish(_ index: Int, shared: Bool) {
            records[index].completion(shared)
        }
    }

    private final class FakeWindow {}

    func testSharePickerIsAvailableOnlyWithATransport() {
        XCTAssertFalse(Platform.headless().sharing.isAvailable)
        let sharing = DesktopSharing(transport: FakeTransport())
        XCTAssertTrue(Platform.headless(sharing: sharing).sharing.isAvailable)
    }

    func testTextSanitizationStripsNULAndDropsEmptyStrings() {
        let items: [PlatformShareItem] = [
            .text("hello\0world"),
            .text("\0"),
            .text(""),
            .text("plain"),
        ]
        XCTAssertEqual(DesktopSharing.sanitize(items), [.text("helloworld"), .text("plain")])
    }

    func testURISanitizationAllowsOnlyWellFormedSchemes() {
        func check(_ string: String) -> Bool {
            guard let url = URL(string: string) else { return false }
            return !DesktopSharing.sanitize([.url(url)]).isEmpty
        }

        XCTAssertTrue(check("https://telegram.org/share"))
        XCTAssertTrue(check("http://example.com"))
        XCTAssertTrue(check("mailto:user@example.com"))
        XCTAssertTrue(check("tel:+123456"))
        XCTAssertFalse(check("https://"))
        XCTAssertFalse(check("https:///path"))
        XCTAssertFalse(check("ftp://example.com/file"))
        XCTAssertFalse(check("javascript:alert(1)"))
        XCTAssertFalse(check("https://example.com/%00"))
        for link in ["mailto:", "mailto:?subject=Test", "tel:?context=Office"] { XCTAssertFalse(check(link), link) }
    }

    func testFileSanitizationRequiresCleanLocalAbsoluteFileURLs() {
        func check(_ string: String) -> Bool {
            guard let url = URL(string: string) else { return false }
            return !DesktopSharing.sanitize([.file(url)]).isEmpty
        }

        XCTAssertTrue(check("file:///tmp/photo.png"))
        XCTAssertTrue(check("file:///home/user/a%20b.png"))
        XCTAssertFalse(check("file://server/share/photo.png"))
        XCTAssertFalse(check("https://example.com/photo.png"))
        XCTAssertFalse(check("file:///tmp/photo.png?x=1"))
        XCTAssertFalse(check("file:///tmp/photo.png#frag"))
        XCTAssertFalse(check("file:///tmp/photo%00.png"))
        XCTAssertFalse(check("file://user@localhost/tmp/photo.png"))
    }

    func testItemCapAndCustomCap() {
        let items = (0 ..< 100).map { PlatformShareItem.text("item \($0)") }
        XCTAssertEqual(DesktopSharing.sanitize(items).count, DesktopSharing.defaultMaxItems)
        XCTAssertEqual(DesktopSharing.sanitize(items, maxItems: 3).count, 3)
        XCTAssertEqual(DesktopSharing.sanitize(items, maxItems: 0), [])
        XCTAssertEqual(DesktopSharing.sanitize(items).first, .text("item 0"))
        XCTAssertEqual(DesktopSharing.sanitize(items).last, .text("item 63"))
    }

    func testAnchorRectIsNormalizedToNonNegativeFiniteValues() {
        let rect = DesktopShareRect(CGRect(x: .nan, y: -.infinity, width: -10, height: .infinity))
        XCTAssertEqual(rect, DesktopShareRect(x: 0, y: 0, width: 0, height: 0))

        let normal = DesktopShareRect(CGRect(x: 1.5, y: 2.5, width: 30, height: 40))
        XCTAssertEqual(normal, DesktopShareRect(x: 1.5, y: 2.5, width: 30, height: 40))
    }

    func testAnchorEdgeMapping() {
        XCTAssertEqual(DesktopShareAnchorEdge(.minX), .left)
        XCTAssertEqual(DesktopShareAnchorEdge(.minY), .top)
        XCTAssertEqual(DesktopShareAnchorEdge(.maxX), .right)
        XCTAssertEqual(DesktopShareAnchorEdge(.maxY), .bottom)
    }

    func testShowPickerDropsAllInvalidItemsWithoutContactingTransport() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(
            items: [.text(""), .file(URL(string: "https://example.com/x")!)],
            relativeTo: CGRect(x: 0, y: 0, width: 10, height: 10),
            in: FakeWindow(),
            preferredEdge: .minY,
            completion: { results.append($0) }
        )
        XCTAssertEqual(results, [false])
        XCTAssertTrue(transport.records.isEmpty)
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testConcurrentRequestsAreIsolatedByToken() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        var first: [Bool] = []
        var second: [Bool] = []
        let windows = [FakeWindow(), FakeWindow()]
        sharing.showPicker(items: [.text("one")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: windows[0], preferredEdge: .minX) { first.append($0) }
        sharing.showPicker(items: [.text("two")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: windows[1], preferredEdge: .maxX) { second.append($0) }

        XCTAssertEqual(transport.records.count, 2)
        XCTAssertNotEqual(transport.records[0].request.token, transport.records[1].request.token)
        XCTAssertTrue(transport.records[0].window === windows[0] && transport.records[1].window === windows[1])
        XCTAssertEqual(transport.records[0].request.preferredEdge, .left)
        XCTAssertEqual(transport.records[1].request.preferredEdge, .right)
        XCTAssertEqual(sharing.pendingRequestCount, 2)

        transport.finish(1, shared: true)
        XCTAssertEqual(second, [true])
        XCTAssertTrue(first.isEmpty)
        XCTAssertEqual(sharing.pendingRequestCount, 1)

        transport.finish(0, shared: false)
        XCTAssertEqual(first, [false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testCompletionFiresExactlyOnceEvenIfTransportCompletesTwice() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(items: [.text("x")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        transport.finish(0, shared: true)
        transport.finish(0, shared: false)
        XCTAssertEqual(results, [true])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testCancelCompletesWithFalseAndExactlyOnce() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(items: [.text("x")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        let token = transport.records[0].request.token
        sharing.cancel(token: token)
        transport.finish(0, shared: true)
        XCTAssertEqual(results, [false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testCancelAllCompletesEveryPendingRequestWithFalse() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(items: [.text("a")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing.showPicker(items: [.text("b")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing.cancelAll()
        XCTAssertEqual(results, [false, false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testReleasingProviderCompletesOutstandingPickerOnce() {
        let transport = FakeTransport()
        var sharing: DesktopSharing? = DesktopSharing(transport: transport)
        var results: [Bool] = []
        sharing?.showPicker(items: [.text("message")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing = nil
        XCTAssertEqual(results, [false])
        transport.finish(0, shared: true)
        XCTAssertEqual(results, [false])
    }

    func testNilCompletionDoesNotTrackPendingState() {
        let transport = FakeTransport()
        let sharing = DesktopSharing(transport: transport)
        sharing.showPicker(items: [.text("x")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY, completion: nil)
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }
}
