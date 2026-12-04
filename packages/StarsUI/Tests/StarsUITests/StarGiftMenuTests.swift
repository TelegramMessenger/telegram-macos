import XCTest
import TGUIKit
@testable import StarsUI

final class StarGiftMenuTests: XCTestCase {
    func testNamedCollectionAddsDetailPinWithoutReplacingSharedItems() {
        var calls: [String] = []
        let collection = ContextMenuItem("collection", handler: { calls.append("collection") })
        let pin = ContextMenuItem("pin", handler: { calls.append("pin") })
        let result = starGiftDetailMenuItems([collection], includeDetailPin: true, pinItem: pin)
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result[0] === pin)
        XCTAssertTrue(result[1] === collection)
        XCTAssertTrue(calls.isEmpty)
        result[0].handler?()
        XCTAssertEqual(calls, ["pin"])
    }

    func testAllCollectionDoesNotDuplicatePin() {
        let shared = ContextMenuItem("shared")
        let detail = ContextMenuItem("detail")
        let result = starGiftDetailMenuItems([shared], includeDetailPin: false, pinItem: detail)
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(result[0] === shared)
    }

    func testMissingEligibilityOrGiftCannotCreatePinOnlyMenu() {
        let shared = ContextMenuItem("shared")
        let pin = ContextMenuItem("pin")
        XCTAssertTrue(starGiftDetailMenuItems([], includeDetailPin: true, pinItem: pin).isEmpty)
        let result = starGiftDetailMenuItems([shared], includeDetailPin: true, pinItem: nil)
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(result[0] === shared)
    }

    func testDetailWrapperRunsBeforeEveryNestedLeaf() {
        var calls: [String] = []
        let collection = ContextMenuItem("collection")
        let submenu = ContextMenu()
        let leaf = ContextMenuItem("leaf", handler: { calls.append("leaf") })
        submenu.items = [leaf, ContextSeparatorItem()]
        collection.submenu = submenu
        let visibility = ContextMenuItem("visibility", handler: { calls.append("visibility") })
        prepareStarGiftDetailMenu([collection, visibility], perform: { action in
            calls.append("close")
            action()
            calls.append("presentationEnd")
        })
        XCTAssertTrue(calls.isEmpty)
        leaf.handler?()
        visibility.handler?()
        XCTAssertEqual(calls, ["close", "leaf", "presentationEnd", "close", "visibility", "presentationEnd"])
        (submenu.items[1] as? ContextMenuItem)?.handler?()
        XCTAssertEqual(calls, ["close", "leaf", "presentationEnd", "close", "visibility", "presentationEnd"])
        XCTAssertNil(collection.handler)
    }

    func testDetailWrapperCanRejectStaleOwnerWithoutCallingAction() {
        var calls = 0
        let item = ContextMenuItem("leaf", handler: { calls += 1 })
        prepareStarGiftDetailMenu([item], perform: { _ in })
        item.handler?()
        XCTAssertEqual(calls, 0)
    }

    func testNestedDetailWrappersPreservePresentationLifetimeAndOrder() {
        var calls: [String] = []
        let item = ContextMenuItem("leaf", handler: { calls.append("action") })
        prepareStarGiftDetailMenu([item], perform: { action in
            calls.append("clearPresentedGift")
            action()
        })
        prepareStarGiftDetailMenu([item], perform: { action in
            calls.append("beginPresentation")
            calls.append("close")
            action()
            calls.append("endPresentation")
        })
        item.handler?()
        XCTAssertEqual(calls, ["beginPresentation", "close", "clearPresentedGift", "action", "endPresentation"])
    }
}
