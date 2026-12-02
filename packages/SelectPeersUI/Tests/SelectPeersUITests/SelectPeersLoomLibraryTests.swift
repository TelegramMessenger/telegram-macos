import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import XCTest
@testable import SelectPeersUI
import LoomCompiler

final class SelectPeersLoomLibraryTests: XCTestCase {
    func testModalQueryResetsScrollWithResultsAndSameQueryRefreshKeepsOffset() throws {
        try checkSearchPosition(screen: "app.peer_picker", topInset: 46, searchY: 60, searchScrollsWithResults: true)
    }

    func testPushedQueryResetsScrollWithResultsAndSameQueryRefreshKeepsOffset() throws {
        try checkSearchPosition(screen: "create.group.members", topInset: 0, searchY: 74, searchScrollsWithResults: false)
    }

    private func checkSearchPosition(screen: String, topInset: CGFloat, searchY: CGFloat, searchScrollsWithResults: Bool) throws {
        _ = NSApplication.shared
        let entries = ValuePipe<(Value, Bool)>()
        let libraries = LoomLibraries([LoomTelegramLibraries.selectPeers])
        SelectPeersLoomLibrary.installEntriesSource(in: libraries, entriesOnMainQueue: entries.signal)
        var requests: [String] = []
        libraries.implementAction("selectPeers.search") { args, _ in
            requests.append(args[0].text)
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: screen, withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 360, height: 400), trust: .app)
        view.hostedViewsFollowScroll = true
        view.setScrollInsets(top: topInset, bottom: 0)

        func publish(revision: Int, rows: Range<Int>, updatedSearch: Bool) {
            let items: [Value] = rows.map { .record(["id": .string("row-\($0)"), "kind": .string("separator"), "title": .string("Contact \($0)")]) }
            entries.putNext((.record(["ready": .bool(true), "revision": .int(revision), "items": .list(items)]), updatedSearch))
        }

        publish(revision: 1, rows: 0..<40, updatedSearch: true)
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let search = try XCTUnwrap(view.element(id: "search"))
        XCTAssertEqual(view.absoluteFrame(search).minY, searchY)
        view.scroll(scroll, by: 47)
        XCTAssertEqual(scroll.scrollOffset.y, 47)

        view.handle("searchChanged", [.string("contact")])
        publish(revision: 2, rows: 1..<41, updatedSearch: true)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(view.absoluteFrame(search).minY, searchY)
        XCTAssertNil(view.element(id: "row-0"))
        XCTAssertNotNil(view.element(id: "row-1"))

        view.scroll(scroll, by: 47)
        XCTAssertEqual(scroll.scrollOffset.y, 47)
        publish(revision: 2, rows: 1..<42, updatedSearch: false)
        view.updateNow()
        let refreshed = expectation(description: "Same-query refresh settled")
        DispatchQueue.main.async { refreshed.fulfill() }
        wait(for: [refreshed], timeout: 1)
        XCTAssertEqual(scroll.scrollOffset.y, 47)
        let scrolledSearchY = searchScrollsWithResults ? searchY - 47 : searchY
        XCTAssertEqual(view.absoluteFrame(search).minY, scrolledSearchY)

        view.handle("searchChanged", [.string("")])
        publish(revision: 3, rows: 0..<0, updatedSearch: true)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(view.absoluteFrame(search).minY, searchY)
        XCTAssertEqual(requests, ["contact", ""])
    }
}
