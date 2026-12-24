import XCTest
@testable import GalleryUI

final class GalleryNavigationArrowsTests: XCTestCase {
    func testGalleryPrefetchKeepsRequestOrderIncludingEdgesAndAnimatedTargets() {
        func requests(_ count: Int, selected: Int, target: Int? = nil) -> [Int] {
            var result: [Int] = []
            let items: [Any] = (0 ..< count).map { $0 }
            GalleryPageController.requestNeighbors(in: items, selectedIndex: selected, including: target) { item in
                if let index = item as? Int {
                    result.append(index)
                } else {
                    XCTFail()
                }
            }
            return result
        }

        XCTAssertEqual(requests(0, selected: 0), [])
        XCTAssertEqual(requests(1, selected: 0, target: 0), [])
        XCTAssertEqual(requests(2, selected: 0), [0, 1])
        XCTAssertEqual(requests(3, selected: 2, target: 2), [1, 2, 2])
        XCTAssertEqual(requests(6000, selected: 0, target: 0), [0, 0, 1])
        XCTAssertEqual(requests(6000, selected: 3200), [3199, 3201])
        XCTAssertEqual(requests(6000, selected: 3200, target: 5999), [3199, 5999, 3201])
    }
}
