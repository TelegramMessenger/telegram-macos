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

    private let transport = FakeTransport()
    private lazy var sharing = DesktopSharing(transport: transport)
    private var results: [Bool] = []

    func testSharePickerIsAvailableOnlyWithATransport() {
        XCTAssertFalse(Platform.headless().sharing.isAvailable)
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

    func testShowPickerDropsAllInvalidItemsWithoutContactingTransport() {
        sharing.showPicker(
            items: [.text(""), .file(URL(string: "https://example.com/x")!)],
            relativeTo: CGRect(x: 0, y: 0, width: 10, height: 10),
            in: FakeWindow(),
            preferredEdge: .minY,
            completion: { self.results.append($0) }
        )
        XCTAssertEqual(results, [false])
        XCTAssertTrue(transport.records.isEmpty)
    }

    func testEachRequestAnswersOnlyItsOwnPicker() {
        var first: [Bool] = []
        var second: [Bool] = []
        let windows = [FakeWindow(), FakeWindow()]
        sharing.showPicker(items: [.text("one")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: windows[0], preferredEdge: .minX) { first.append($0) }
        sharing.showPicker(items: [.text("two")], relativeTo: CGRect(x: 0, y: 0, width: 1, height: 1), in: windows[1], preferredEdge: .maxX) { second.append($0) }

        XCTAssertEqual(transport.records.count, 2)
        XCTAssertEqual(transport.records.map(\.request.items), [[.text("one")], [.text("two")]])
        XCTAssertTrue(transport.records[0].window === windows[0] && transport.records[1].window === windows[1])

        transport.finish(1, shared: true)
        XCTAssertEqual(second, [true])
        XCTAssertTrue(first.isEmpty)

        transport.finish(0, shared: false)
        XCTAssertEqual(first, [false])
    }
}
