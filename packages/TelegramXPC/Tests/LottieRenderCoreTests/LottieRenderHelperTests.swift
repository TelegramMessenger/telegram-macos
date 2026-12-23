import XCTest
import LottieRenderCore
import LottieRenderHelper

final class LottieRenderHelperTests: XCTestCase {
    func testOpeningAndLiveInstancesShareTheLimit() throws {
        var instances = LottieInstances<String>()
        XCTAssertTrue(instances.beginOpen())
        let id = try XCTUnwrap(instances.finishOpen("active"))
        for _ in 1 ..< LottieRenderLimits.maximumInstances { XCTAssertTrue(instances.beginOpen()) }
        XCTAssertFalse(instances.beginOpen())
        XCTAssertEqual(instances.close(id), "active")
        XCTAssertNil(instances[id])
        XCTAssertTrue(instances.beginOpen())
        XCTAssertNil(instances.finishOpen(nil))
        XCTAssertTrue(instances.beginOpen())
        let next = try XCTUnwrap(instances.finishOpen("next"))
        XCTAssertFalse(instances.beginOpen())
        XCTAssertNotEqual(next, id)
        XCTAssertEqual(instances.count, 1)
    }

    func testPreparedInputRespectsTheByteLimitAfterInflationAndRecoloring() {
        let options = LottieRenderOptions(maximumOutputSize: 2)
        XCTAssertNil(prepareLottieInput(Data([0x1f, 0x8b]), options: options) { _, limit in
            XCTAssertEqual(limit, 2)
            return Data("123".utf8)
        })
        let source = Data(#"{"k":[0,0,0,1]}"#.utf8)
        let expected = #"{"k":[0.1,0.2,0.3,1]}"#
        func recolor(limit: Int) -> String? {
            let settings = LottieRenderOptions(color: [0.1, 0.2, 0.3], maximumOutputSize: limit)
            return prepareLottieInput(source, options: settings) { _, _ in XCTFail(); return nil }
        }
        XCTAssertEqual(recolor(limit: expected.utf8.count), expected)
        XCTAssertNil(recolor(limit: expected.utf8.count - 1))
    }
}
