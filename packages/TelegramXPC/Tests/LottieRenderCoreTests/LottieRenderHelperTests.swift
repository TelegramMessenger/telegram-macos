import XCTest
import LottieRenderCore
import LottieRenderHelper

final class LottieRenderHelperTests: XCTestCase {
    func testOpeningAndLiveInstancesShareTheConnectionLimit() throws {
        var instances = LottieInstances<String>()
        let token = try XCTUnwrap(instances.beginOpen())
        let id = try XCTUnwrap(instances.finishOpen(token) { "active" })
        let pending = try (1 ..< LottieRenderLimits.maximumInstancesPerConnection).map { _ in
            try XCTUnwrap(instances.beginOpen())
        }
        XCTAssertNil(instances.beginOpen())
        XCTAssertEqual(instances.close(id), "active")
        XCTAssertNil(instances[id])
        let failed = try XCTUnwrap(instances.beginOpen())
        XCTAssertNil(instances.finishOpen(failed) { nil })
        let next = try XCTUnwrap(instances.beginOpen())
        XCTAssertNotNil(instances.finishOpen(next) { "next" })
        XCTAssertEqual(instances.closeAll(), ["next"])
        for stale in pending {
            XCTAssertNil(instances.finishOpen(stale) { XCTFail(); return "stale" })
        }
        XCTAssertEqual(instances.count, 0)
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
