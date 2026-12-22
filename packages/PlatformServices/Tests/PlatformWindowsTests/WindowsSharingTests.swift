import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsSharingTests: XCTestCase {
    private final class Transport: WindowsShareTransport {
        var requests: [(WindowsShareRequest, AnyObject, (Bool) -> Void)] = []

        func showShareUI(
            _ request: WindowsShareRequest,
            for window: AnyObject,
            completion: @escaping (Bool) -> Void
        ) {
            requests.append((request, window, completion))
        }

        func reply(at index: Int, shared: Bool) {
            requests[index].2(shared)
        }
    }

    private final class DummyWindow {}

    func testSanitizesItemsAndRejectsUnsafeInputs() {
        let validURL = URL(string: "https://telegram.org/faq")!
        let mailURL = URL(string: "mailto:support@example.com")!
        let telURL = URL(string: "tel:+15550100")!
        let localFile = URL(fileURLWithPath: "/tmp/photo.png")
        let javascriptURL = URL(string: "javascript:alert(1)")!
        let emptyHostURL = URL(string: "https:///path")!
        let remoteFileURL = URL(string: "file://evil.example/share/a.txt")!
        let queryFileURL = URL(string: "file:///tmp/a.txt?x=1")!
        let nulFileURL = URL(string: "file:///tmp/a%00b.txt")!

        let items: [PlatformShareItem] = [
            .text("hello\0world"),
            .text(""),
            .text("\0"),
            .url(validURL),
            .url(mailURL),
            .url(telURL),
            .url(javascriptURL),
            .url(emptyHostURL),
            .file(localFile),
            .file(validURL),
            .file(remoteFileURL),
            .file(queryFileURL),
            .file(nulFileURL),
        ]

        let sanitized = WindowsSharing.sanitize(items)
        XCTAssertEqual(sanitized, [
            .text("helloworld"),
            .uri(validURL),
            .uri(mailURL),
            .uri(telURL),
            .file(localFile),
        ])
    }

    func testCapsItemsAndFailsImmediatelyWhenNothingRemains() {
        let items = (0..<5).map { PlatformShareItem.text("item-\($0)") }
        XCTAssertEqual(WindowsSharing.sanitize(items, maxItems: 2), [.text("item-0"), .text("item-1")])

        let transport = Transport()
        let sharing = WindowsSharing(transport: transport)
        var results: [Bool] = []
        sharing.showPicker(
            items: [.url(URL(string: "javascript:void(0)")!)],
            relativeTo: CGRect(x: 1, y: 2, width: 3, height: 4),
            in: DummyWindow(),
            preferredEdge: .maxY
        ) { results.append($0) }

        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(results, [false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testMapsEdgesAndClampsAnchorRect() {
        XCTAssertEqual(WindowsShareAnchorEdge(.minX), .left)
        XCTAssertEqual(WindowsShareAnchorEdge(.minY), .top)
        XCTAssertEqual(WindowsShareAnchorEdge(.maxX), .right)
        XCTAssertEqual(WindowsShareAnchorEdge(.maxY), .bottom)

        let rect = WindowsShareRect(CGRect(x: CGFloat.nan, y: 12, width: -10, height: CGFloat.infinity))
        XCTAssertEqual(rect, WindowsShareRect(x: 0, y: 12, width: 0, height: 0))
    }

    func testCompletesExactlyOnceAndIsolatesConcurrentRequests() {
        let transport = Transport()
        let sharing = WindowsSharing(transport: transport)
        let firstWindow = DummyWindow()
        let secondWindow = DummyWindow()
        var firstResults: [Bool] = []
        var secondResults: [Bool] = []

        sharing.showPicker(
            items: [.text("first")],
            relativeTo: CGRect(x: 10, y: 20, width: 30, height: 40),
            in: firstWindow,
            preferredEdge: .minX
        ) { firstResults.append($0) }

        sharing.showPicker(
            items: [.text("second")],
            relativeTo: CGRect(x: 50, y: 60, width: 70, height: 80),
            in: secondWindow,
            preferredEdge: .maxX
        ) { secondResults.append($0) }

        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertNotEqual(transport.requests[0].0.token, transport.requests[1].0.token)
        XCTAssertTrue(transport.requests[0].1 === firstWindow)
        XCTAssertTrue(transport.requests[1].1 === secondWindow)
        XCTAssertEqual(sharing.pendingRequestCount, 2)

        transport.reply(at: 1, shared: true)
        transport.reply(at: 1, shared: false)
        XCTAssertEqual(secondResults, [true])
        XCTAssertTrue(firstResults.isEmpty)
        XCTAssertEqual(sharing.pendingRequestCount, 1)

        transport.reply(at: 0, shared: false)
        transport.reply(at: 0, shared: true)
        XCTAssertEqual(firstResults, [false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }

    func testTeardownCancelsPendingRequestsAndIgnoresLateReplies() {
        let transport = Transport()
        var sharing: WindowsSharing? = WindowsSharing(transport: transport)
        var results: [Bool] = []
        for item in ["first", "second"] {
            sharing?.showPicker(items: [.text(item)], relativeTo: .zero, in: DummyWindow(), preferredEdge: .maxX) {
                results.append($0)
            }
        }
        transport.reply(at: 0, shared: true)
        sharing = nil
        XCTAssertEqual(results, [true, false])
        transport.reply(at: 1, shared: true)
        XCTAssertEqual(results, [true, false])
    }

    func testCancelAndCancelAllCompleteOnceWithFalse() {
        let transport = Transport()
        let sharing = WindowsSharing(transport: transport)
        var results: [Int: [Bool]] = [:]

        for index in 0..<3 {
            sharing.showPicker(
                items: [.text("item-\(index)")],
                relativeTo: .zero,
                in: DummyWindow(),
                preferredEdge: .minY
            ) { results[index, default: []].append($0) }
        }

        sharing.cancel(token: transport.requests[0].0.token)
        transport.reply(at: 0, shared: true)
        XCTAssertEqual(results[0], [false])
        XCTAssertEqual(sharing.pendingRequestCount, 2)

        sharing.cancelAll()
        transport.reply(at: 1, shared: true)
        transport.reply(at: 2, shared: true)
        XCTAssertEqual(results[1], [false])
        XCTAssertEqual(results[2], [false])
        XCTAssertEqual(sharing.pendingRequestCount, 0)
    }
}
