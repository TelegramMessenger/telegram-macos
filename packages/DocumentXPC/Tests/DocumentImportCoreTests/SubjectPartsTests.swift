@testable import DocumentImportCore
import XCTest

final class SubjectPartsTests: XCTestCase {
    private var noise: UInt64 = 88_172_645_463_325_252

    private func next(_ limit: Int) -> Int {
        noise ^= noise << 13
        noise ^= noise >> 7
        noise ^= noise << 17
        return Int(noise >> 33) % limit
    }

    private func value() -> Float { Float(next(2000)) / 1000 - 1 }

    func testOpenDirectionsLeadToPixelsOfThePicture() {
        for (width, height) in [(1, 1), (1, 5), (4, 1), (2, 2), (7, 5)] {
            let grid = SubjectGrid(width: width, height: height), open = grid.openDirections(), offsets = grid.offsets
            for index in 0 ..< grid.count {
                for (direction, step) in SubjectGrid.steps.enumerated() {
                    let expected = grid.index(index % width + step.x, index / width + step.y)
                    XCTAssertEqual(open[index] >> UInt8(direction) & 1 == 1 ? index + offsets[direction] : nil, expected)
                }
            }
        }
    }

    func testRegionsAreTheTouchingPixelsOfOneValue() {
        let grid = SubjectGrid(width: 4, height: 3)
        let (labels, members) = grid.regions(of: [1, 1, 0, 1, 0, 1, 0, 1, 1, 0, 0, 0])
        XCTAssertEqual(labels, [0, 0, 1, 2, 3, 0, 1, 2, 4, 1, 1, 1])
        XCTAssertEqual(members, [[0, 1, 5], [2, 6, 10, 11, 9], [3, 7], [4], [8]])
    }

    func testPlanesSmoothedTogetherAreTheSameAsAlone() {
        for (width, height, radius) in [(9, 6, 2), (3, 8, 4), (20, 5, 8), (1, 7, 1)] {
            let grid = SubjectGrid(width: width, height: height)
            let planes = (0 ..< grid.count).map { _ in SIMD8<Float>((0 ..< 8).map { _ in value() }) }
            let together = grid.smoothed(planes, radius: radius)
            for lane in 0 ..< 8 { XCTAssertEqual(together.map { $0[lane] }, grid.smoothed(planes.map { $0[lane] }, radius: radius)) }
        }
    }

    func testTheCostOfAColorIsTheOneOfTheMixture() throws {
        let middles: [SIMD3<Float>] = [SIMD3(20, 30, -10), SIMD3(80, -20, 40), SIMD3(50, 0, 0)]
        let samples = (0 ..< 300).map { middles[$0 % 3] + SIMD3(value(), value(), value()) * 5 }
        let colors = try XCTUnwrap(SubjectColors(samples))
        for (index, middle) in middles.enumerated() {
            XCTAssertLessThan(colors.cost(middle), colors.cost(middle + SIMD3(25, 25, 25)), "\(index)")
        }
        XCTAssertNil(SubjectColors(Array(samples.prefix(19))))
    }

    func testRowsAreInverted() {
        let rows: SubjectRows = (SIMD3(4, 1, 0), SIMD3(1, 3, 1), SIMD3(0, 1, 5))
        let (inverse, size) = SubjectColors.inverted(rows)
        XCTAssertEqual(size, 51, accuracy: 1e-3)
        for (row, unit) in [(rows.0, SIMD3<Float>(1, 0, 0)), (rows.1, SIMD3<Float>(0, 1, 0)), (rows.2, SIMD3<Float>(0, 0, 1))] {
            let product = SIMD3(row.dot(inverse.0), row.dot(inverse.1), row.dot(inverse.2))
            XCTAssertLessThan(product.distance(to: unit), 1e-5)
        }
    }
}
