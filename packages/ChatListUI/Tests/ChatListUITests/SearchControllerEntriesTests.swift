import Foundation
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class SearchControllerEntriesTests: ChatListTestCase {
    func testSearchResultsBindTheirRowContentToTheScreen() {
        XCTAssertTrue((ChatListSearchLoomResults.self as Any.Type) is LoomScreenLibrary.Type)
    }

    func testStoryLoadingMarksOnlyThePressedRow() throws {
        let doc = try LoomScreenSource.bundled(id: "chatlist.search", bundle: .module).bundledDocument()
        let view = LoomPlatformView.openPage(document: doc, frame: CGRect(x: 0, y: 0, width: 320, height: 300), trust: .app)
        let rows: [Value] = ["local.10", "local.11"].map {
            .record(["id": .string($0), "kind": "peer", "height": 50, "title": .string($0), "ring": "chatlist-ring:2:1:0", "token": 1])
        }
        view.runtime.handle("setResults", [.list(rows)])
        view.updateNow()
        func loading(_ id: String) -> Bool? {
            guard view.element(withId: id) != nil else { return nil }
            let groups = view.elements(where: { $0.kind == .zstack && ($0.style.opacity == 0 || $0.style.keyframes != nil) && sequence(first: $0, next: \.parent).contains { $0.style.id == id } })
            return groups.count == 2 && groups.first?.style.opacity == 0 && groups.last?.style.keyframes != nil
        }
        XCTAssertEqual([loading("ring-local.10"), loading("ring-local.11")], [false, false])
        ChatListSearchLoomResults.updateStoryLoading(true, key: "local.10", valid: { true }, in: view)
        view.updateNow()
        XCTAssertEqual([loading("ring-local.10"), loading("ring-local.11")], [true, false])
        ChatListSearchLoomResults.updateStoryLoading(true, key: "local.11", valid: { false }, in: view)
        XCTAssertEqual(view.runtime.value(of: "storyLoading"), .string("local.10"))
        ChatListSearchLoomResults.updateStoryLoading(true, key: "local.11", valid: { true }, in: view)
        ChatListSearchLoomResults.updateStoryLoading(false, key: "local.10", valid: { true }, in: view)
        XCTAssertEqual(view.runtime.value(of: "storyLoading"), .string("local.11"))
        ChatListSearchLoomResults.updateStoryLoading(false, key: "local.11", valid: { true }, in: view)
        view.updateNow()
        XCTAssertEqual([loading("ring-local.10"), loading("ring-local.11")], [false, false])
    }
}
