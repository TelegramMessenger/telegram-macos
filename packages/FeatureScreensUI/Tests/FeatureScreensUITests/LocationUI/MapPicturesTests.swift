import Foundation
import LoomApp
import PlatformServices
import XCTest
@testable import FeatureScreensUI

final class MapPicturesTests: XCTestCase {
    private let time = MapTestTime(), tiles = MapTestTiles()
    private var shown: [String: [LoomPixelImage?]] = [:], requests: [String: LoomImageRequest] = [:], wanted: [String] = []
    private lazy var pictures = MapPictures(time.timing)
    private lazy var theme = pictures.use(tiles)

    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    private func want(_ tile: DesktopMapTile) {
        let name = "map:\(theme)\(tile.zoom)/\(tile.x)/\(tile.y)"
        XCTAssertTrue(pictures.handles(name))
        requests[name] = pictures.loadImage(name, size: CGSize(width: 256, height: 256), scale: 1) { [unowned self] image, _ in shown["\(tile.zoom)/\(tile.x)/\(tile.y)", default: []].append(image) }
        show(wanted + ["\(tile.zoom)/\(tile.x)/\(tile.y)"])
    }

    private func show(_ names: [String]) {
        wanted = names
        pictures.want(names)
    }

    private func drop(_ tile: DesktopMapTile) {
        requests.removeValue(forKey: "map:\(theme)\(tile.zoom)/\(tile.x)/\(tile.y)")?.cancel()
        show(wanted.filter { $0 != "\(tile.zoom)/\(tile.x)/\(tile.y)" })
    }

    private func sizes(_ tile: DesktopMapTile) -> [Int] { shown["\(tile.zoom)/\(tile.x)/\(tile.y)", default: []].map { $0?.width ?? 0 } }

    private func load(_ tile: DesktopMapTile, red: UInt8 = 9) {
        want(tile)
        tiles.reply(tile, red: red)
        drop(tile)
    }

    func testALateTileKeepsThePartOfTheWiderOneUntilItComes() {
        let wide = DesktopMapTile(zoom: 3, x: 2, y: 5), sharp = DesktopMapTile(zoom: 5, x: 9, y: 22)
        load(wide)
        want(sharp)
        XCTAssertEqual(sizes(sharp), [64])
        tiles.reply(sharp, red: 7)
        XCTAssertEqual(sizes(sharp), [64, 256])
        #if !canImport(CoreGraphics)
        XCTAssertEqual(shown["5/9/22"]?.last??.pixels.prefix(4), [255, 255, 7, 255])
        #endif
    }

    func testATileThatFailsKeepsTheWiderOneAndIsAskedForAgain() {
        let wide = DesktopMapTile(zoom: 3, x: 2, y: 5), sharp = DesktopMapTile(zoom: 4, x: 4, y: 10)
        load(wide)
        want(sharp)
        for (wait, count) in [(2.0, 2), (4, 3), (8, 4)] {
            tiles.reply(sharp, red: nil)
            time.advance(wait - 0.5)
            XCTAssertEqual(tiles.asked.filter { $0 == sharp }.count, count - 1)
            time.advance(0.5)
            XCTAssertEqual(tiles.asked.filter { $0 == sharp }.count, count)
        }
        XCTAssertEqual(sizes(sharp), [128])
        tiles.reply(sharp, red: 1)
        XCTAssertEqual(sizes(sharp), [128, 256])
        time.advance(100)
        XCTAssertEqual(tiles.waiting.count, 0)
    }

    func testAWiderTileIsMadeOfTheFourFinerOnes() {
        for index in 0 ..< 4 { load(DesktopMapTile(zoom: 4, x: 6 + index % 2, y: 8 + index / 2), red: UInt8(index)) }
        let wide = DesktopMapTile(zoom: 3, x: 3, y: 4)
        want(wide)
        XCTAssertEqual(sizes(wide), [256])
        #if !canImport(CoreGraphics)
        let pixels = shown["3/3/4"]?.last??.pixels ?? []
        let corners = [0, 255, 255 * 256, 255 * 256 + 255]
        XCTAssertEqual(corners.map { pixels[$0 * 4 + 2] }, [0, 1, 2, 3])
        #endif
    }

    func testSixTilesLoadAtOnceAndADroppedOneMakesRoom() {
        let wanted = (0 ..< 9).map { DesktopMapTile(zoom: 6, x: $0, y: 1) }
        wanted.forEach(want)
        XCTAssertEqual(tiles.asked, Array(wanted.prefix(6)))
        drop(wanted[0])
        XCTAssertEqual(tiles.cancelled, [wanted[0]])
        XCTAssertEqual(tiles.asked, Array(wanted.prefix(7)))
        drop(wanted[8])
        tiles.reply(wanted[1], red: 1)
        XCTAssertEqual(tiles.asked, Array(wanted.prefix(8)))
    }

    func testATileOfAnOlderSetDoesNotLoadAndShowsTheWiderOneWhenItIsBack() {
        let wide = DesktopMapTile(zoom: 3, x: 2, y: 5), sharp = DesktopMapTile(zoom: 5, x: 9, y: 22)
        want(sharp)
        show(["3/2/5"])
        XCTAssertEqual(tiles.cancelled, [sharp])
        tiles.reply(wide, red: 1)
        XCTAssertEqual(sizes(sharp), [])
        show(["5/9/22"])
        XCTAssertEqual(tiles.asked, [sharp, wide, sharp])
        tiles.reply(sharp, red: 2)
        XCTAssertEqual(sizes(sharp), [64, 256])
    }

    func testTheOldestTilesGoFirst() {
        for x in 0 ..< 129 { load(DesktopMapTile(zoom: 9, x: x, y: 1)) }
        want(DesktopMapTile(zoom: 9, x: 1, y: 1))
        want(DesktopMapTile(zoom: 9, x: 0, y: 1))
        XCTAssertEqual(tiles.asked.count, 130)
        XCTAssertEqual(tiles.waiting.keys.map(\.x), [0])
    }

    func testAnotherThemeStopsTheOldTiles() {
        let tile = DesktopMapTile(zoom: 3, x: 2, y: 5)
        want(tile)
        XCTAssertNotEqual(pictures.use(nil), theme)
        XCTAssertEqual(tiles.cancelled, [tile])
        XCTAssertNil(pictures.loadImage("map:\(theme)3/2/5", size: .zero, scale: 1) { _, _ in XCTFail("no picture") })
    }
}
