import LoomCore
import LoomTelegram
import XCTest

final class LoomColorTests: XCTestCase {
    private let color = SIMD4(0.25, 0.5, 0.75, 1.0)

    func testHexRoundsClampsAndOmitsOpaqueAlpha() {
        XCTAssertEqual(LoomColorHex.clampedSRGB(SIMD4(1, 0.5, 0, 0.25), omittingOpaqueAlpha: true), "#ff800040")
        XCTAssertEqual(LoomColorHex.clampedSRGB(SIMD4(1.2, -0.1, 0.5, 1), omittingOpaqueAlpha: true), "#ff0080")
        XCTAssertEqual(LoomColorHex.clampedSRGB(SIMD4(1.2, -0.1, 0.5, 1), prefixed: false, omittingOpaqueAlpha: true), "ff0080")
        XCTAssertEqual(LoomColorHex.clampedSRGB(SIMD4(0, 0, 0, 0), prefixed: false), "00000000")
        XCTAssertEqual(LoomColorHex.clampedSRGB(color), ColorRef.rgba(0x4080bfff).string)
    }

    func testRecordsNameEveryChannel() {
        XCTAssertEqual(LoomColorComponents.rgbRecord(color), .record(["red": .double(0.25), "green": .double(0.5), "blue": .double(0.75)]))
        XCTAssertEqual(LoomColorComponents.rgbaRecord(color), .record(["red": .double(0.25), "green": .double(0.5), "blue": .double(0.75), "alpha": .double(1)]))
        XCTAssertEqual(LoomColorComponents.rgbaList(color), .list([.double(0.25), .double(0.5), .double(0.75), .double(1)]))
    }

    func testMaterialReadsSolidAndBlendedColors() {
        let from = LoomColorComponents.rgbaList(color)
        let to: Value = .list([.int(1), .int(0), .null, .double(0.5)])
        XCTAssertEqual(LoomColorComponents.material(from), .solid(color))
        XCTAssertEqual(LoomColorComponents.material(.record(["from": from, "to": to, "fraction": .double(0.3)])),
                       .blend(from: color, to: SIMD4(1, 0, 0, 0.5), fraction: 0.3))
    }

    func testMaterialRejectsIncompleteValues() {
        let list = LoomColorComponents.rgbaList(color)
        for value in [nil, .null, .list([.double(1)]), .record(["from": list, "to": list]),
                      .record(["from": list, "fraction": .double(0.5)]),
                      .record(["from": list, "to": list, "fraction": .double(.infinity)])] as [Value?] {
            XCTAssertNil(LoomColorComponents.material(value))
        }
    }
}
