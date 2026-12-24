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

    private func prepared(_ source: String, _ options: LottieRenderOptions) -> String? {
        prepareLottieInput(Data(source.utf8), options: options) { _, _ in nil }
    }

    func testRecoloringReplacesOnlyWholeColors() {
        let color = LottieRenderOptions(color: [0.1, 0.2, 0.3]), blue = #""k":[0.1,0.2,0.3,1]"#
        for source in [#""k":[1,0,0.5,1]"#, #" "k" : [ 1 , 0 , 0 .5, 1 ] "#, #""k":[.,..,1.2.3,٣]"#] {
            XCTAssertEqual(prepared("{\(source)}", color), "{\(blue)}", source)
        }
        let untouched = [
            #""k":[1,0,0]"#, #""k":[1,0,0,1,1]"#, #""k":[1,,0,1]"#, #""k":[1,0,-1,1]"#, #""k":[1,0,0,1"#, #""k":["#, #""s":[1,0,0,1]"#,
            #""ok":[1,0,0,1]"#, #""k":[{"s":[1,0,0,1]}]"#, #""nm":"é"#
        ]
        for source in untouched { XCTAssertEqual(prepared(source, color), source) }
        XCTAssertEqual(prepared(untouched[0] + #""k"k":[1,0,0,1]"# + untouched[1], color), untouched[0] + #""k"\#(blue.dropFirst())"# + untouched[1])
    }

    func testRecoloringKeepsASpaceThatBelongsToACharacter() {
        let color = LottieRenderOptions(color: [0.1, 0.2, 0.3])
        XCTAssertEqual(prepared(#"{"nm": "a 👍 é b"}"#, color), #"{"nm":"a👍éb"}"#)
        XCTAssertEqual(prepared("{\"nm\": \"a \u{301} b\"}", color).map { Array($0.unicodeScalars) }, Array("{\"nm\":\"a \u{301}b\"}".unicodeScalars))
    }

    func testASkinToneChangesOnlyTheColorsOfThePalette() {
        let tone = LottieRenderOptions(fitzModifier: 4)
        let source = #"[{"k":[1,0.6941,0.2235,1]},{"k":[1,0.6941,0.2235,0.5]},{"k":[0,0,0,1]},{"k":[1,0.8196,0.251,1.0]}]"#
        let first = "\"k\":[\(71.0 / 255),\(42.0 / 255),\(34.0 / 255),1]", second = "\"k\":[\(87.0 / 255),\(59.0 / 255),\(48.0 / 255),1]"
        XCTAssertEqual(prepared(source, tone), #"[{\#(first)},{"k":[1,0.6941,0.2235,0.5]},{"k":[0,0,0,1]},{\#(second)}]"#)
    }
}
