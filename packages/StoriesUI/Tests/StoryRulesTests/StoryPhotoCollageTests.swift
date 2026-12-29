import Foundation
import LoomCore
import XCTest
@testable import StoryRules

final class StoryPhotoCollageTests: XCTestCase {
    private let photo = CGSize(width: 1600, height: 900), tile = CGSize(width: 90, height: 160)

    func testGesturesHitTheTilesWhereTheyAreDrawn() throws {
        let stage = try StoryStageDocument()
        let bounds = CGRect(x: 0, y: 0, width: 360, height: 640)
        for rows in [[2, 2], [1], [1, 2], [2, 1], [3, 3], [1, 1, 1], [2, 2, 2]] {
            let grid = StoryPhotoCollage(rows: rows), frames = grid.frames(in: bounds)
            XCTAssertEqual(frames.count, grid.count)
            for (index, frame) in frames.enumerated() {
                stage.publish("collageGuides", grid.guides(filled: grid.count, trim: index, dragTarget: nil))
                func hit(_ point: CGPoint) -> Value {
                    stage.decide("resizeTile", ["x": .double(Double(point.x)), "y": .double(Double(point.y)), "w": .double(Double(bounds.width)), "h": .double(Double(bounds.height))])
                }
                guard case let .record(middle) = hit(CGPoint(x: frame.midX, y: frame.midY)) else { return XCTFail("\(rows) \(index)") }
                XCTAssertEqual(try XCTUnwrap(middle["w"]?.asDouble), Double(frame.width), accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(middle["h"]?.asDouble), Double(frame.height), accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(middle["x"]?.asDouble), 0, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(middle["y"]?.asDouble), 0, accuracy: 0.001)
                for other in frames where other != frame { XCTAssertEqual(hit(CGPoint(x: other.midX, y: other.midY)), [:]) }
            }
        }
    }

    func testGuidesAreARecordOfTheGrid() {
        XCTAssertEqual(StoryPhotoCollage(rows: [1, 2]).guides(filled: 2, trim: nil, dragTarget: 1), ["rows": [1, 2], "count": 2, "trim": .null, "dragTarget": 1, "framing": .null])
        XCTAssertEqual(StoryPhotoCollage(rows: [2]).guides(filled: 0, trim: 0, dragTarget: nil, framing: .init(zoom: 2, offset: CGPoint(x: 0.25, y: 0))),
                       ["rows": [2], "count": 0, "trim": 0, "dragTarget": .null, "framing": [2.0, 0.25, 0.0]])
    }

    func testTheKeyOfALayoutListsItsRows() {
        XCTAssertEqual(StoryPhotoCollage(rowsKey: "1-2").rows, [1, 2])
        XCTAssertEqual(StoryPhotoCollage(rowsKey: "3").count, 3)
        XCTAssertEqual(StoryPhotoCollage(rowsKey: "").rows, [])
        XCTAssertEqual(StoryPhotoCollage(rowsKey: "rows").rows, [])
    }

    func testAStoredGridHoldsItsTiles() {
        let grids: [([Int], Int, Bool)] = [([2, 2], 4, true), ([1], 1, true), ([3, 3], 6, true), ([2, 2, 2], 6, true), ([2, 2], 3, false), ([], 0, false),
                                           ([3, 3, 1], 7, false), ([1, 1, 1, 1], 4, false), ([4], 4, false), ([0, 2], 2, false), ([.max, .max], 2, false)]
        for (rows, tiles, holds) in grids { XCTAssertEqual(StoryPhotoCollage(rows: rows).holds(tiles), holds, "\(rows) \(tiles)") }
    }

    func testTheEditorShowsTheGridOfItsVideo() {
        let filling = StoryPhotoCollage(rows: [1, 2]), finished = StoryPhotoCollage(rows: [3, 3])
        func state(_ collage: StoryPhotoCollage?, _ tiles: Int, _ finished: StoryPhotoCollage?) -> Value { .record(StoryPhotoCollage.state(filling: collage, tiles: tiles, finished: finished)) }
        XCTAssertEqual(state(nil, 0, nil), ["hasCollage": false, "collageIsEditorMode": false, "collageTotalCount": 0, "hasCollageTiles": false, "collageTileCount": 0, "collageRows": [2, 2]])
        XCTAssertEqual(state(filling, 1, nil), ["hasCollage": true, "collageIsEditorMode": false, "collageTotalCount": 3, "hasCollageTiles": true, "collageTileCount": 1, "collageRows": [1, 2]])
        XCTAssertEqual(state(nil, 0, finished), ["hasCollage": false, "collageIsEditorMode": true, "collageTotalCount": 0, "hasCollageTiles": false, "collageTileCount": 0, "collageRows": [3, 3]])
        XCTAssertEqual(state(filling, 3, finished), ["hasCollage": true, "collageIsEditorMode": true, "collageTotalCount": 3, "hasCollageTiles": true, "collageTileCount": 3, "collageRows": [3, 3]])
    }

    private func assertEqual(_ framing: StoryCollageFraming, _ zoom: CGFloat, _ x: CGFloat, _ y: CGFloat, line: UInt = #line) {
        XCTAssertEqual(framing.zoom, zoom, accuracy: 0.0001, line: line)
        XCTAssertEqual(framing.offset.x, x, accuracy: 0.0001, line: line)
        XCTAssertEqual(framing.offset.y, y, accuracy: 0.0001, line: line)
    }

    func testAPictureCoversItsTile() {
        func moved(_ x: CGFloat, _ y: CGFloat) -> StoryCollageFraming {
            StoryCollageFraming().moved(by: CGPoint(x: x, y: y), scale: 1, anchor: .zero, imageSize: photo, in: tile)
        }
        assertEqual(moved(0.5, 0.5), 1, 0.5, 0)
        assertEqual(moved(9, 0), 1, (1600.0 / 900 * 160 / 90 - 1) / 2, 0)
        assertEqual(moved(-9, 0), 1, -(1600.0 / 900 * 160 / 90 - 1) / 2, 0)
        assertEqual(StoryCollageFraming(zoom: 3).moved(by: CGPoint(x: 0, y: 9), scale: 1, anchor: .zero, imageSize: photo, in: tile), 3, 0, 1)
        XCTAssertEqual(StoryCollageFraming(zoom: 9).constrained(imageSize: photo, in: tile), StoryCollageFraming(zoom: 4))
        XCTAssertEqual(StoryCollageFraming(zoom: 0.5).constrained(imageSize: photo, in: tile), StoryCollageFraming())
        XCTAssertEqual(StoryCollageFraming(zoom: .nan, offset: CGPoint(x: CGFloat.infinity, y: 1)).constrained(imageSize: photo, in: tile), StoryCollageFraming())
        XCTAssertEqual(StoryCollageFraming(zoom: 3).constrained(imageSize: .zero, in: tile), StoryCollageFraming())
    }

    func testAPinchKeepsThePointUnderTheFingers() {
        let anchor = CGPoint(x: 0.25, y: -0.25)
        let start = StoryCollageFraming(zoom: 1.5, offset: CGPoint(x: 0.1, y: 0.05))
        let pinched = start.moved(by: .zero, scale: 2, anchor: anchor, imageSize: photo, in: tile)
        assertEqual(pinched, 3, 0.25 + (0.1 - 0.25) * 2, -0.25 + (0.05 + 0.25) * 2)
        assertEqual(start.moved(by: .zero, scale: 100, anchor: .zero, imageSize: photo, in: tile), 4, 0.1 * 4 / 1.5, 0.05 * 4 / 1.5)
        assertEqual(start.moved(by: .zero, scale: 0.01, anchor: .zero, imageSize: photo, in: tile), 1, 0.1 / 1.5, 0)
    }

    func testAPictureIsPlacedFromEitherEdge() {
        let framing = StoryCollageFraming(zoom: 2, offset: CGPoint(x: 0, y: 0.25)), bounds = CGRect(x: 10, y: 20, width: 90, height: 160)
        let down = framing.imageFrame(size: CGSize(width: 90, height: 160), in: bounds, topDown: true), up = framing.imageFrame(size: CGSize(width: 90, height: 160), in: bounds, topDown: false)
        XCTAssertEqual(down, CGRect(x: -35, y: -20, width: 180, height: 320))
        XCTAssertEqual(up, CGRect(x: -35, y: -100, width: 180, height: 320))
    }
}
