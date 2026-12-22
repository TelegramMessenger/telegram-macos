import Foundation
import LoomCore
import XCTest
@testable import AIAssistantUI

final class AIDuckBubbleRendererTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1512, height: 945)
    private let middle = CGPoint(x: 700, y: 400)

    func testRendererIsCalmOnlyWithoutMorphOrFlights() {
        let renderer = AIDuckChatBubbleRenderer()
        var frame: LoomRecord = [:]
        renderer.onChange = { if case let .record(value) = $0 { frame = value } }
        XCTAssertFalse(renderer.isCalm)
        renderer.configure(members: [1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 {
            renderer.advance(1.0 / 120)
        }
        XCTAssertTrue(renderer.isCalm)
        renderer.morphMembrane(opening: true, capsule: { CGRect(x: 600, y: 600, width: 80, height: 30) }, fallback: CGRect(x: 600, y: 600, width: 80, height: 30), duration: 0.4, now: 0)
        XCTAssertFalse(renderer.isCalm)
        XCTAssertTrue(frame["membrane"] != .null && frame["avatars"]?.asList?.count == 2)
        renderer.popMembrane()
        XCTAssertTrue(frame["membrane"] == .null && frame["drops"]?.asList?.count == 9 && frame["popped"] == .bool(true))
        renderer.clearFlights()
        XCTAssertTrue(frame["drops"]?.asList?.isEmpty == true && frame["popped"] == .bool(false))
        XCTAssertTrue(renderer.isCalm)
        renderer.fly(1, from: CGRect(x: 0, y: 0, width: 26, height: 26), to: { CGRect(x: 10, y: 10, width: 26, height: 26) }, fallback: .zero, duration: 0.3, delay: 0, holds: true, now: 0, completion: nil)
        XCTAssertFalse(renderer.isCalm)
    }

    func testPositionsComeAndGoInTheHostsFlippedSpace() throws {
        let renderer = AIDuckChatBubbleRenderer()
        var frame: LoomRecord = [:]
        renderer.onChange = { if case let .record(value) = $0 { frame = value } }
        renderer.configure(members: [1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 { renderer.advance(1.0 / 120) }
        let physics = try XCTUnwrap(renderer.physics), center = try XCTUnwrap(renderer.avatarFrames()[1])
        guard case let .record(avatar)? = frame["avatars"]?.asList?.first else { return XCTFail() }
        XCTAssertEqual(center.midY, bounds.height - physics.avatarScreenPositions[0].y, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(avatar["y"]?.asDouble), center.midY, accuracy: 0.001)
        XCTAssertTrue(renderer.contains(CGPoint(x: physics.projected.x, y: bounds.height - physics.projected.y)))
        renderer.configure(members: [2, 4], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 { renderer.advance(1.0 / 120) }
        XCTAssertEqual(frame["avatars"]?.asList?.compactMap { if case let .record(avatar) = $0 { avatar["id"]?.asString } else { nil } }, ["2", "4"])
    }
}
