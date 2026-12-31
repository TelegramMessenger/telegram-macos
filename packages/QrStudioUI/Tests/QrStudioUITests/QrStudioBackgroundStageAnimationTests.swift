import Dispatch
import Foundation
import XCTest
@testable import QrStudioUI

extension QrStudioBackgroundStageTests {
    func testStageUsesOneAbsoluteStartTime() throws {
        let (stage, compositor, factory) = fixture()
        update(stage, 1)
        let before = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        XCTAssertGreaterThan(before, 1)
        update(stage, 2)
        let after = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        let mask = try XCTUnwrap(factory.items[1].layer.mask)
        let key: String
        if #available(macOS 10.14, *) { key = "reveal.endPoint" }
        else { key = "reveal.bounds" }
        let animation = try XCTUnwrap(mask.animation(forKey: key))
        XCTAssertGreaterThanOrEqual(animation.beginTime, mask.convertTime(before, from: nil) - 0.0001)
        XCTAssertLessThanOrEqual(animation.beginTime, mask.convertTime(after, from: nil) + 0.0001)
        if #available(macOS 10.14, *) {
            let ring = try XCTUnwrap(stage.layer.sublayers?.first { $0 !== factory.items[0].layer && $0 !== factory.items[1].layer })
            let ringAnimation = try XCTUnwrap(ring.animation(forKey: key))
            XCTAssertEqual(ringAnimation.beginTime, animation.beginTime, accuracy: 0.0001)
        }
        compositor.callbacks[0]()
        assertSettled(stage, on: factory.items[1])
    }
}
