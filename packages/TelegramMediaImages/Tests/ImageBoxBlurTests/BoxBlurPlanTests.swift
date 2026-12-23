import ImageBoxBlur
import XCTest

final class BoxBlurPlanTests: XCTestCase {
    func testOnePassWithBoxSize15() throws {
        let plan = try XCTUnwrap(BoxBlurPlan(radius: 15, iterations: 1))
        let pixels: [UInt8] = [0, 17, 120, 255, 255, 31, 43, 9, 213, 74]
        let expected: [UInt8] = [119, 24, 84, 140, 136, 24, 79, 124, 213, 74]

        XCTAssertEqual(plan.boxSize, 15)
        XCTAssertFalse(plan.isIdentity)
        XCTAssertEqual(plan.apply(to: pixels, width: 2, height: 1, rowBytes: 10), expected)
    }

    func testThreePassesWithRadius70RoundEachPass() throws {
        let plan = try XCTUnwrap(BoxBlurPlan(radius: 70, iterations: 3))
        let pixels: [UInt8] = [
            5, 17, 120, 255, 225, 31, 43, 9, 98, 255, 9, 223, 201,
            200, 220, 10, 189, 182, 77, 190, 67, 186, 0, 67, 140, 53,
        ]
        let expected: [UInt8] = [
            123, 122, 53, 200, 123, 122, 53, 200, 123, 122, 52, 199, 201,
            123, 122, 53, 200, 123, 122, 52, 199, 123, 122, 52, 199, 53,
        ]

        XCTAssertEqual(plan.boxSize, 71)
        XCTAssertFalse(plan.isIdentity)
        XCTAssertEqual(plan.apply(to: pixels, width: 3, height: 2, rowBytes: 13), expected)
    }

    func testPositiveRadiusTruncatesBeforeMakingBoxSizeOdd() throws {
        for (radius, boxSize) in [(7.9, 7), (8.9, 9)] {
            let plan = try XCTUnwrap(BoxBlurPlan(radius: radius, iterations: 1))
            XCTAssertEqual(plan.boxSize, boxSize)
        }
    }

    func testIdentityPreservesPixelsAndPadding() throws {
        let pixels: [UInt8] = [0, 17, 120, 255, 255, 31, 43, 9, 213]
        for (radius, iterations) in [(-2.0, 3), (0.0, 3), (0.9, 3), (1.0, 3), (70.0, 0)] {
            let plan = try XCTUnwrap(BoxBlurPlan(radius: radius, iterations: iterations))
            XCTAssertTrue(plan.isIdentity)
            XCTAssertEqual(plan.apply(to: pixels, width: 2, height: 1, rowBytes: 9), pixels)
        }
    }

    func testRejectsInvalidPlanParameters() {
        for radius in [Double.nan, .infinity, -.infinity, Double(UInt32.max) + 1] {
            XCTAssertNil(BoxBlurPlan(radius: radius, iterations: 1))
        }
        XCTAssertNil(BoxBlurPlan(radius: 0, iterations: -1))
    }

    func testRejectsInvalidBufferDimensions() throws {
        let plan = try XCTUnwrap(BoxBlurPlan(radius: 15, iterations: 1))
        let pixels: [UInt8] = [0, 17, 120, 255, 213]
        for (width, height, rowBytes) in [
            (0, 1, 5), (1, 0, 5), (-1, 1, 5), (1, -1, 5),
            (1, 1, 0), (1, 1, -1), (2, 1, 5), (1, 2, 5),
            (Int.max, 1, 5), (1, Int.max, 5),
        ] {
            XCTAssertNil(plan.apply(to: pixels, width: width, height: height, rowBytes: rowBytes))
        }
    }
}
