import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ConicPathMaskTests: WindowTestCase {
    func testTheModelParsesListTracksAlone() throws {
        let k = try XCTUnwrap(LoomKeyframes.parse(.record([
            "path": .list([.string("M0 0 L1 1"), .string("M0 1 L1 0"), .int(3)]),
            "gradientColors": .list([.list([.string("#ff0000"), .string("#00ff00")]), .list([.string("#00ff00"), .string("#ff0000")])]),
            "gradientStops": .list([.list([.int(0), .int(1)]), .string("x"), .list([.double(0.2), .int(1)])]),
            "times": .list([.int(0), .int(1)]),
            "pathCurve": .string("easeIn"),
        ])))
        XCTAssertTrue(k.values.isEmpty)
        XCTAssertEqual(k.lists["path"]?.count, 2)
        XCTAssertEqual(k.lists["gradientColors"]?.count, 2)
        XCTAssertEqual(k.lists["gradientStops"]?.count, 2)
        XCTAssertEqual(k.times, [0, 1])
        XCTAssertEqual(k.trackCurves["path"], .named("easeIn"))
        XCTAssertEqual(k.trackCount, 3)
    }

    func testTracksTakeUpToTheFrameCap() throws {
        let many = Value.list((0..<(LoomKeyframes.maxFrames * 2)).map { Value.int($0) })
        let k = try XCTUnwrap(LoomKeyframes.parse(.record(["lineWidth": many, "startAngle": many])))
        XCTAssertEqual(k.values["lineWidth"]?.count, LoomKeyframes.maxFrames)
        XCTAssertEqual(k.values["startAngle"]?.count, LoomKeyframes.maxFrames)
        XCTAssertTrue(LoomKeyframes.shapeTracks.contains("lineWidth"))
    }
}
