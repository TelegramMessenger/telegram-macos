import Cocoa
import XCTest
import SwiftSignalKit
@testable import TGUIKit
@testable import LoomNative

final class ContextMenuItemsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    private func makeItems(_ count: Int) -> [ContextMenuItem] {
        (0..<count).map { ContextMenuItem("Item \($0)") }
    }

    private func assertNativeItems(_ menu: ContextMenu, are expected: [NSMenuItem], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(menu.numberOfItems, expected.count, file: file, line: line)
        XCTAssertEqual(menu.items.count, expected.count, file: file, line: line)
        for (index, item) in expected.enumerated() where index < menu.numberOfItems {
            XCTAssertTrue(menu.item(at: index) === item, "native item \(index)", file: file, line: line)
            XCTAssertTrue(menu.items[index] === item, "stored item \(index)", file: file, line: line)
        }
    }

    func testAddItemKeepsNativeItemsInOrder() {
        let menu = ContextMenu()
        let items = makeItems(5)
        items.forEach(menu.addItem)
        assertNativeItems(menu, are: items)
    }

    func testAddItemInsertsEachItemOnce() {
        let menu = ContextMenu()
        var insertions = 0
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: menu, queue: nil) { _ in
            insertions += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        makeItems(100).forEach(menu.addItem)

        XCTAssertEqual(insertions, 100)
    }

    func testAddItemNotifiesItemsObservers() {
        let menu = ContextMenu()
        var observedCounts: [Int] = []
        let observation = menu.observe(\._items, options: [.new]) { _, change in
            observedCounts.append(change.newValue?.count ?? 0)
        }
        defer { observation.invalidate() }

        makeItems(3).forEach(menu.addItem)

        XCTAssertEqual(observedCounts, [1, 2, 3])
    }

    func testItemsSetterReplacesNativeItems() {
        let menu = ContextMenu()
        makeItems(3).forEach(menu.addItem)
        let replacement = makeItems(2)

        menu.items = replacement

        assertNativeItems(menu, are: replacement)
    }

    func testAddItemAfterItemsSetterAppends() {
        let menu = ContextMenu()
        let initial = makeItems(2)
        menu.items = initial
        let appended = ContextMenuItem("Appended")

        menu.addItem(appended)

        assertNativeItems(menu, are: initial + [appended])
    }

    func testAsyncItemsProviderStartsOnceAndFillsMenuWhenLoaded() {
        let menu = ContextMenu()
        let items = makeItems(3)
        var calls = 0
        var complete: (([NSMenuItem]) -> Void)?
        menu.asyncItemsProvider = { completion in
            calls += 1
            complete = completion
            return EmptyDisposable
        }

        XCTAssertEqual(calls, 0)

        menu.loadAsyncItems()
        menu.loadAsyncItems()

        XCTAssertEqual(calls, 1)
        XCTAssertNil(menu.asyncItemsProvider)
        XCTAssertTrue(menu.isLoadingAsyncItems)
        XCTAssertEqual(menu.numberOfItems, 0)

        var loadedCalls = 0
        menu.asyncItemsLoaded = {
            loadedCalls += 1
        }
        complete?(items)

        XCTAssertFalse(menu.isLoadingAsyncItems)
        XCTAssertEqual(loadedCalls, 1)
        XCTAssertNil(menu.asyncItemsLoaded)
        assertNativeItems(menu, are: items)
    }

    func testAsyncItemsProviderCompletingSynchronouslyIsNotLoading() {
        let menu = ContextMenu()
        let items = makeItems(2)
        menu.asyncItemsProvider = { completion in
            completion(items)
            return EmptyDisposable
        }

        menu.loadAsyncItems()

        XCTAssertFalse(menu.isLoadingAsyncItems)
        assertNativeItems(menu, are: items)
    }

    func testAppMenuShowRoutesThroughExternalPresenterAndAppMenuAdapter() throws {
        let previousExternal = AppMenu.externalPresenter
        let previousPresenter = AppMenu.presenter
        defer {
            AppMenu.externalPresenter = previousExternal
            AppMenu.presenter = previousPresenter
        }

        var externalCalls: [ContextMenu] = []
        var legacyCalls: [(ContextMenu, AppMenu.AppearMode)] = []
        AppMenu.externalPresenter = { menu, _, _ in
            externalCalls.append(menu)
            return true
        }
        AppMenu.presenter = (
            activeMenu: { nil },
            present: { menu, _, _, mode in legacyCalls.append((menu, mode)) },
            closeAll: {},
            keepOpen: {}
        )

        let view = NSView(frame: NSMakeRect(0, 0, 40, 40))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSMakePoint(5, 5), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))

        let clickMenu = ContextMenu()
        clickMenu.addItem(ContextMenuItem("Copy"))
        AppMenu.show(menu: clickMenu, event: event, for: view, appearMode: .click)
        XCTAssertEqual(externalCalls.count, 1)
        XCTAssertTrue(externalCalls[0] === clickMenu)
        XCTAssertTrue(legacyCalls.isEmpty)

        let hoverMenu = ContextMenu()
        hoverMenu.addItem(ContextMenuItem("Hover"))
        AppMenu.show(menu: hoverMenu, event: event, for: view, appearMode: .hover)
        XCTAssertEqual(externalCalls.count, 1)
        XCTAssertEqual(legacyCalls.count, 1)
        XCTAssertTrue(legacyCalls[0].0 === hoverMenu)
        XCTAssertEqual(legacyCalls[0].1, .hover)

        AppMenu.externalPresenter = { _, _, _ in false }
        let fallbackMenu = ContextMenu()
        fallbackMenu.addItem(ContextMenuItem("Fallback"))
        AppMenu.show(menu: fallbackMenu, event: event, for: view, appearMode: .click)
        XCTAssertEqual(legacyCalls.count, 2)
        XCTAssertTrue(legacyCalls[1].0 === fallbackMenu)
        XCTAssertEqual(legacyCalls[1].1, .click)
    }

    func testAsyncItemsLoadingIsDisposedWithMenu() {
        var disposed = false
        autoreleasepool {
            let menu = ContextMenu()
            menu.asyncItemsProvider = { _ in
                ActionDisposable {
                    disposed = true
                }
            }
            menu.loadAsyncItems()
            XCTAssertFalse(disposed)
        }
        XCTAssertTrue(disposed)
    }
}
