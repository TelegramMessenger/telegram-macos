import XCTest
import CoreGraphics
@testable import PanelWindowing

private struct BlockGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        self.state = seed &+ 0x9E3779B97F4A7C15
    }
    mutating func next() -> UInt64 {
        self.state &+= 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

final class EmojiBlockGeometryTests: XCTestCase {
    private func legacyFrames(perLine: Int, count: Int) -> [CGRect] {
        var frames: [CGRect] = []
        var point = CGPoint(x: 10, y: 0)
        var index = 0
        while index < count {
            for _ in 0 ..< perLine where index < count {
                frames.append(CGRect(origin: point, size: CGSize(width: 41, height: 34)))
                point.x += 41
                index += 1
            }
            point.y += 34
            point.x = 10
        }
        return frames
    }

    func testFramesMatchTheLayoutRowsUsedBeforeWindowing() {
        for perLine in [1, 7, 9, 12] {
            for count in [0, 1, 5, 9, 10, 463, 1900] {
                let geometry = EmojiBlockGeometry(perLine: perLine, count: count)
                let legacy = self.legacyFrames(perLine: perLine, count: count)
                for index in 0 ..< count {
                    XCTAssertEqual(geometry.frame(index), legacy[index], "perLine \(perLine) count \(count) index \(index)")
                }
            }
        }
    }

    func testIndexAtPointRoundTripsEveryCellAndRejectsGaps() {
        let geometry = EmojiBlockGeometry(perLine: 9, count: 463)
        for index in 0 ..< geometry.count {
            let frame = geometry.frame(index)
            XCTAssertEqual(geometry.index(at: CGPoint(x: frame.midX, y: frame.midY)), index)
            XCTAssertEqual(geometry.index(at: CGPoint(x: frame.minX, y: frame.minY)), index)
            XCTAssertEqual(geometry.index(at: CGPoint(x: frame.maxX - 0.5, y: frame.maxY - 0.5)), index)
        }
        XCTAssertNil(geometry.index(at: CGPoint(x: 9.9, y: 5)))
        XCTAssertNil(geometry.index(at: CGPoint(x: 20, y: -0.1)))
        XCTAssertNil(geometry.index(at: CGPoint(x: 10 + 9 * 41 + 1, y: 5)))
        let lastLineY = CGFloat(462 / 9) * 34 + 10
        XCTAssertEqual(geometry.index(at: CGPoint(x: 15, y: lastLineY)), 459)
        XCTAssertNil(geometry.index(at: CGPoint(x: 10 + 4 * 41 + 5, y: lastLineY)))
        XCTAssertNil(geometry.index(at: CGPoint(x: 15, y: lastLineY + 34)))
        XCTAssertNil(EmojiBlockGeometry(perLine: 9, count: 0).index(at: CGPoint(x: 15, y: 5)))
    }

    func testGridCellsCoverEveryCellIntersectingTheViewport() {
        var random = BlockGenerator(seed: 41)
        for _ in 0 ..< 400 {
            let perLine = Int.random(in: 1 ... 14, using: &random)
            let count = Int.random(in: 0 ... 2000, using: &random)
            let geometry = EmojiBlockGeometry(perLine: perLine, count: count)
            let grid = geometry.grid
            let height = CGFloat(grid.lineCount) * 34
            let minY = CGFloat.random(in: -200 ... max(-199, height + 100), using: &random)
            let maxY = minY + CGFloat.random(in: 1 ... 600, using: &random)
            let cells = grid.cells(minY: minY, maxY: maxY)
            for index in 0 ..< count {
                let frame = geometry.frame(index)
                if frame.maxY > minY && frame.minY < maxY {
                    XCTAssertTrue(cells.contains(index), "perLine \(perLine) count \(count) index \(index) viewport \(minY)...\(maxY)")
                }
            }
            XCTAssertLessThanOrEqual(cells.upperBound, count)
        }
    }

    func testPolicyKeepsSystemEmojiLayersToAFewScreens() {
        let geometry = EmojiBlockGeometry(perLine: 9, count: 463)
        let viewport = PanelLayerViewport(minY: 1000, maxY: 1340)
        let plan = PanelLayerWindowPolicy().plan(grid: geometry.grid, viewport: viewport, direction: .none)
        XCTAssertTrue(plan.create.coversCells(plan.visible))
        XCTAssertTrue(plan.keep.coversCells(plan.create))
        XCTAssertLessThan(plan.keep.count, 300)
        XCTAssertLessThan(plan.create.count, 200)
        for index in 0 ..< geometry.count where geometry.frame(index).intersects(CGRect(x: 0, y: 1000, width: 400, height: 340)) {
            XCTAssertTrue(plan.visible.contains(index))
        }
    }
}
