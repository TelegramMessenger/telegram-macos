import XCTest
@testable import GalleryRules

final class GalleryPagesTests: XCTestCase {
    private struct Page: Equatable {
        let id: Int
        let version: Int
    }

    func testAnInsertedPageReusesTheOneAlreadyKnown() {
        var items = [Page(id: 1, version: 10), Page(id: 1, version: 11)]
        let removed = [Page(id: 1, version: 12), Page(id: 2, version: 20), Page(id: 2, version: 21)]
        let additions = [(0, Page(id: 1, version: 13)), (1, Page(id: 2, version: 22)), (7, Page(id: 3, version: 30)), (3, Page(id: 3, version: 31))]
        var registered: [Page] = []
        GalleryPages.insertItems(additions, into: &items, removed: removed, id: { AnyHashable($0.id) }, register: { registered.append($0) })
        XCTAssertEqual(registered.map(\.version), [10, 20, 30, 30])
        XCTAssertEqual(items.map(\.version), [10, 20, 10, 30, 11, 30])
    }
}
