import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalSharingTests: XCTestCase {
    private final class FakeTransport: LinuxShareTransport {
        struct Record {
            let request: LinuxShareRequest
            let completion: (Bool) -> Void
        }

        var records: [Record] = []

        func showShareUI(
            _ request: LinuxShareRequest,
            for window: AnyObject,
            completion: @escaping (Bool) -> Void
        ) {
            records.append(Record(request: request, completion: completion))
        }

        func finish(_ index: Int, shared: Bool) {
            records[index].completion(shared)
        }
    }

    private final class FakeWindow {}

    func testTextSanitizationStripsNULAndDropsEmptyStrings() {
        let items: [PlatformShareItem] = [
            .text("hello\0world"),
            .text("\0"),
            .text(""),
            .text("plain"),
        ]
        XCTAssertEqual(PortalSharing.sanitize(items), [.text("helloworld"), .text("plain")])
    }

    func testURISanitizationAllowsOnlyWellFormedSchemes() {
        func check(_ string: String) -> Bool {
            guard let url = URL(string: string) else { return false }
            return !PortalSharing.sanitize([.url(url)]).isEmpty
        }

        XCTAssertTrue(check("https://telegram.org/share"))
        XCTAssertTrue(check("http://example.com"))
        XCTAssertTrue(check("mailto:user@example.com"))
        XCTAssertTrue(check("tel:+123456"))
        XCTAssertFalse(check("https://"))
        XCTAssertFalse(check("ftp://example.com/file"))
        XCTAssertFalse(check("javascript:alert(1)"))
        XCTAssertFalse(check("https://example.com/%00"))
        for link in ["mailto:", "mailto:?subject=Test", "tel:?context=Office"] { XCTAssertFalse(check(link), link) }
    }

    func testFileSanitizationRequiresCleanLocalAbsoluteFileURLs() {
        func check(_ string: String) -> Bool {
            guard let url = URL(string: string) else { return false }
            return !PortalSharing.sanitize([.file(url)]).isEmpty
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
        XCTAssertEqual(PortalSharing.sanitize(items).count, PortalSharing.defaultMaxItems)
        XCTAssertEqual(PortalSharing.sanitize(items, maxItems: 3).count, 3)
        XCTAssertEqual(PortalSharing.sanitize(items, maxItems: 0), [])
        XCTAssertEqual(PortalSharing.sanitize(items).first, .text("item 0"))
        XCTAssertEqual(PortalSharing.sanitize(items).last, .text("item 63"))
    }

    func testAnchorRectIsNormalizedToNonNegativeFiniteValues() {
        let rect = LinuxShareRect(CGRect(x: .nan, y: -.infinity, width: -10, height: .infinity))
        XCTAssertEqual(rect, LinuxShareRect(x: 0, y: 0, width: 0, height: 0))

        let normal = LinuxShareRect(CGRect(x: 1.5, y: 2.5, width: 30, height: 40))
        XCTAssertEqual(normal, LinuxShareRect(x: 1.5, y: 2.5, width: 30, height: 40))
    }

    func testAnchorEdgeMapping() {
        XCTAssertEqual(LinuxShareAnchorEdge(.minX), .left)
        XCTAssertEqual(LinuxShareAnchorEdge(.minY), .top)
        XCTAssertEqual(LinuxShareAnchorEdge(.maxX), .right)
        XCTAssertEqual(LinuxShareAnchorEdge(.maxY), .bottom)
    }

    func testShowPickerDropsAllInvalidItemsWithoutContactingTransport() {
        let transport = FakeTransport()
        let sharing = PortalSharing(transport: transport)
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
        let sharing = PortalSharing(transport: transport)
        var first: [Bool] = []
        var second: [Bool] = []
        let window = FakeWindow()
        sharing.showPicker(items: [.text("one")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: window, preferredEdge: .minX) { first.append($0) }
        sharing.showPicker(items: [.text("two")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: window, preferredEdge: .maxX) { second.append($0) }

        XCTAssertEqual(transport.records.count, 2)
        XCTAssertNotEqual(transport.records[0].request.token, transport.records[1].request.token)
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
        let sharing = PortalSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(items: [.text("x")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        transport.finish(0, shared: true)
        transport.finish(0, shared: false)
        XCTAssertEqual(results, [true])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testCancelCompletesWithFalseAndExactlyOnce() {
        let transport = FakeTransport()
        let sharing = PortalSharing(transport: transport)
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
        let sharing = PortalSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(items: [.text("a")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing.showPicker(items: [.text("b")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing.cancelAll()
        XCTAssertEqual(results, [false, false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testReleasingProviderCompletesOutstandingPickerOnce() {
        let transport = FakeTransport()
        var sharing: PortalSharing? = PortalSharing(transport: transport)
        var results: [Bool] = []
        sharing?.showPicker(items: [.text("message")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY) { results.append($0) }
        sharing = nil
        XCTAssertEqual(results, [false])
        transport.finish(0, shared: true)
        XCTAssertEqual(results, [false])
    }

    func testNilCompletionDoesNotTrackPendingState() {
        let transport = FakeTransport()
        let sharing = PortalSharing(transport: transport)
        sharing.showPicker(items: [.text("x")], relativeTo: .zero, in: FakeWindow(), preferredEdge: .minY, completion: nil)
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }
}
