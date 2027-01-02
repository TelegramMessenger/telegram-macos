import XCTest
import AlbumGeometry

final class ChatAlbumGridTests: XCTestCase {
    func testOnlyAdjacentPhotosShareASend() {
        let photos = [true, false, false, true, true, false, true, true, true]
        XCTAssertEqual(ChatAlbumGrid.batches(photos) { $0 && $1 }, [0 ..< 1, 1 ..< 2, 2 ..< 3, 3 ..< 5, 5 ..< 6, 6 ..< 9])
    }

    func testAlbumsSplitAtTenAndKeepTheLastPhoto() {
        func batches(_ count: Int) -> [Range<Int>] { ChatAlbumGrid.batches(Array(repeating: true, count: count)) { $0 && $1 } }
        XCTAssertEqual(batches(0), [])
        XCTAssertEqual(batches(1), [0 ..< 1])
        XCTAssertEqual(batches(10), [0 ..< 10])
        XCTAssertEqual(batches(11), [0 ..< 10, 10 ..< 11])
        XCTAssertEqual(batches(22), [0 ..< 10, 10 ..< 20, 20 ..< 22])
    }

    func testDifferentAlbumsAndSingleMessagesStaySeparate() {
        let keys: [Int?] = [1, 1, 2, 2, nil, nil, 1]
        XCTAssertEqual(ChatAlbumGrid.batches(keys) { $0 != nil && $0 == $1 }, [0 ..< 2, 2 ..< 4, 4 ..< 5, 5 ..< 6, 6 ..< 7])
    }

    func testMissingDimensionsAndScaleUseSquareTilesAtOneX() {
        let grid = ChatAlbumGrid(sizes: [.zero, CGSize(width: 100, height: 0)], maxSize: CGSize(width: 303, height: 300), spacing: 2, scale: 0)
        XCTAssertEqual(grid.cells.map(\.aspectRatio), [1, 1])
        XCTAssertEqual(grid.cells.map(\.layoutFrame), [CGRect(x: 0, y: 0, width: 150, height: 150), CGRect(x: 152, y: 0, width: 150, height: 150)])
    }

    func testFramesAndOuterCorners() {
        let cases: [([CGFloat], Bool, CGFloat, [CGFloat], [[CGFloat]])] = [
            ([], false, 2, [0, 0], []),
            ([0.5, 1, 1.69, 3, 0.7], true, 1, [302, 251], [[0, 0, 150, 150, 1], [152, 0, 150, 150, 2], [0, 152, 99, 99, 4], [101, 152, 99, 99, 0], [202, 152, 99, 99, 8]]),
        ]
        for (ratios, preview, scale, size, cells) in cases {
            let grid = ChatAlbumGrid(sizes: ratios.map { CGSize(width: $0 * 100, height: 100) }, maxSize: CGSize(width: 302, height: 300), spacing: 2, preview: preview, scale: scale)
            XCTAssertEqual([grid.size.width, grid.size.height], size)
            XCTAssertEqual(grid.cells.map { [$0.layoutFrame.minX, $0.layoutFrame.minY, $0.layoutFrame.width, $0.layoutFrame.height, CGFloat($0.corners.rawValue)] }, cells)
        }
    }
}
