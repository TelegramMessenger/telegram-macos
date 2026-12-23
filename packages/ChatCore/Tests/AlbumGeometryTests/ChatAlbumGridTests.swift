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

    func testEachPhotoFillsItsCellWithoutStretching() {
        let sizes = [CGSize(width: 150, height: 300), CGSize(width: 300, height: 100), CGSize(width: 241, height: 219)]
        for width in [CGFloat(180), 492] {
            let grid = ChatAlbumGrid(sizes: sizes, maxSize: CGSize(width: width, height: width), spacing: 2, minWidth: width, scale: 2)
            for cell in grid.cells {
                let image = cell.imageFrame
                XCTAssertEqual(image.midX, cell.layoutFrame.width / 2, accuracy: 0.001)
                XCTAssertEqual(image.midY, cell.layoutFrame.height / 2, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(image.width, cell.layoutFrame.width)
                XCTAssertGreaterThanOrEqual(image.height, cell.layoutFrame.height)
                XCTAssertEqual(image.width / image.height, cell.aspectRatio, accuracy: 0.001)
            }
        }
    }

    func testMissingDimensionsAndScaleUseSquareTilesAtOneX() {
        let grid = ChatAlbumGrid(sizes: [.zero, CGSize(width: 100, height: 0)], maxSize: CGSize(width: 303, height: 300), spacing: 2, scale: 0)
        XCTAssertEqual(grid.cells.map(\.aspectRatio), [1, 1])
        XCTAssertEqual(grid.cells.map(\.layoutFrame), [CGRect(x: 0, y: 0, width: 150, height: 150), CGRect(x: 152, y: 0, width: 150, height: 150)])
    }

    func testWideLeadReservesSpaceForEveryBottomTile() {
        let sizes = [1.5, 2, 0.25, 0.25].map { CGSize(width: $0 * 100, height: 100) }
        for width: CGFloat in [160, 302, 360] {
            let grid = ChatAlbumGrid(sizes: sizes, maxSize: CGSize(width: width, height: 300), spacing: 2, scale: 2)
            let row = grid.cells.dropFirst().map(\.layoutFrame)
            XCTAssertEqual(grid.size.width, width)
            XCTAssertEqual(row[0].minX, 0)
            XCTAssertEqual(row[2].maxX, width, accuracy: 0.5)
            for frame in row { XCTAssertGreaterThanOrEqual(frame.size.width, min(70, (width - 4) / 3) - 0.5) }
            for (left, right) in zip(row, row.dropFirst()) {
                XCTAssertEqual(right.minX - left.maxX, 2, accuracy: 0.5)
            }
        }
    }

    func testNarrowAlbumWidensToMinimumAndKeepsSpacing() {
        let sizes = Array(repeating: CGSize(width: 180, height: 320), count: 4), limit = CGSize(width: 360, height: 320)
        let natural = ChatAlbumGrid(sizes: sizes, maxSize: limit, spacing: 2, scale: 2), widened = ChatAlbumGrid(sizes: sizes, maxSize: limit, spacing: 2, minWidth: 320, scale: 2)
        XCTAssertLessThan(natural.size.width, 250)
        XCTAssertEqual(widened.size, CGSize(width: 320, height: natural.size.height))
        XCTAssertEqual(widened.cells[1].layoutFrame.minX - widened.cells[0].layoutFrame.maxX, 2, accuracy: 0.5)
        XCTAssertEqual(widened.cells[1].layoutFrame.maxX, 320, accuracy: 0.5)
    }

    func testFramesAndOuterCorners() {
        let cases: [([CGFloat], Bool, CGFloat, [CGFloat], [[CGFloat]])] = [
            ([], false, 2, [0, 0], []),
            ([1.25], false, 2, [125, 100], [[0, 0, 125, 100, 0]]),
            ([1.5, 1.5], false, 2, [302, 300], [[0, 0, 302, 149, 3], [0, 151, 302, 149, 12]]),
            ([1, 1], false, 2, [302, 150], [[0, 0, 150, 150, 5], [152, 0, 150, 150, 10]]),
            ([0.5, 1], false, 2, [302, 200], [[0, 0, 100, 200, 5], [102, 0, 200, 200, 10]]),
            ([0.5, 1, 1], false, 2, [301, 300], [[0, 0, 150, 300, 5], [152, 0, 149, 149, 2], [152, 151, 149, 149, 8]]),
            ([1, 1, 1], false, 2, [302, 300], [[0, 0, 302, 196, 3], [0, 198, 150, 102, 4], [152, 198, 150, 102, 8]]),
            ([1.5, 1, 1, 1], false, 2, [302, 298], [[0, 0, 302, 196.5, 3], [0, 198.5, 99, 99, 4], [101, 198.5, 99, 99, 0], [202.5, 198.5, 99, 99, 8]]),
            ([0.6, 1, 1, 1], false, 2, [280.5, 300], [[0, 0, 180, 300, 5], [182, 0, 98.5, 98.5, 2], [182, 100.5, 98.5, 98.5, 0], [182, 201, 98.5, 98.5, 8]]),
            ([3, 1], false, 2, [302, 481.5], [[0, 0, 302, 177.5, 3], [0, 179.5, 302, 302, 12]]),
            ([0.4, 0.5, 0.6, 0.7, 0.8, 0.7, 0.6, 0.5, 0.4, 0.5], false, 2, [302, 405], [
                [0, 0, 99, 148.5, 1], [101, 0, 99, 148.5, 0], [202.5, 0, 99, 148.5, 2], [0, 150.5, 72, 103, 0], [74, 150.5, 82.5, 103, 0],
                [158.5, 150.5, 72, 103, 0], [233, 150.5, 68.5, 103, 0], [0, 256, 99, 148.5, 4], [101, 256, 99, 148.5, 0], [202.5, 256, 99, 148.5, 8]]),
            ([0.5, 1, 1.69, 3, 0.7], false, 1, [302, 443], [[0, 0, 150, 150, 1], [152, 0, 150, 150, 2], [0, 152, 302, 178, 0], [0, 332, 188, 111, 4], [190, 332, 111, 111, 8]]),
            ([0.5, 1, 1.69, 3, 0.7], true, 1, [302, 251], [[0, 0, 150, 150, 1], [152, 0, 150, 150, 2], [0, 152, 99, 99, 4], [101, 152, 99, 99, 0], [202, 152, 99, 99, 8]]),
        ]
        for (ratios, preview, scale, size, cells) in cases {
            let grid = ChatAlbumGrid(sizes: ratios.map { CGSize(width: $0 * 100, height: 100) }, maxSize: CGSize(width: 302, height: 300), spacing: 2, preview: preview, scale: scale)
            XCTAssertEqual([grid.size.width, grid.size.height], size)
            XCTAssertEqual(grid.cells.map { [$0.layoutFrame.minX, $0.layoutFrame.minY, $0.layoutFrame.width, $0.layoutFrame.height, CGFloat($0.corners.rawValue)] }, cells)
        }
    }
}
