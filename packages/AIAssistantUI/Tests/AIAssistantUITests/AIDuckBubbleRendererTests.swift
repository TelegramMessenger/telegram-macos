import Foundation
import XCTest
@testable import AIAssistantUI

final class AIDuckBubbleRendererTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1512, height: 945)
    private let middle = CGPoint(x: 700, y: 400)

    func testRendererIsCalmOnlyWithoutMorphOrFlights() {
        let renderer = AIDuckChatBubbleRenderer()
        XCTAssertFalse(renderer.isCalm)
        renderer.configure(members: [1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 { renderer.advance(1.0 / 120) }
        XCTAssertTrue(renderer.isCalm)
        renderer.morphMembrane(opening: true, capsule: { CGRect(x: 600, y: 600, width: 80, height: 30) }, fallback: CGRect(x: 600, y: 600, width: 80, height: 30), duration: 0.4, now: 0)
        XCTAssertFalse(renderer.isCalm)
        let restingLayers = renderer.front.sublayers?.count ?? 0
        renderer.popMembrane()
        XCTAssertEqual(renderer.front.sublayers?.suffix(9).map { $0.bounds.width }, [3, 2, 2, 3, 2, 2, 3, 2, 2])
        XCTAssertEqual(renderer.front.sublayers?.count, restingLayers + 9)
        renderer.clearFlights()
        XCTAssertEqual(renderer.front.sublayers?.count, restingLayers)
        XCTAssertTrue(renderer.isCalm)
        renderer.fly(1, from: CGRect(x: 0, y: 0, width: 26, height: 26), to: { CGRect(x: 10, y: 10, width: 26, height: 26) }, fallback: .zero, duration: 0.3, delay: 0, holds: true, now: 0, completion: nil)
        XCTAssertFalse(renderer.isCalm)
    }

    func testAvatarSyncSkipsTransactionWhenNothingChanges() {
        let renderer = AIDuckChatBubbleRenderer()
        renderer.configure(members: [1, 2, 3], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 1)
        for _ in 0 ..< 240 { renderer.advance(1.0 / 120) }
        XCTAssertEqual(renderer.avatarTransactions, 1)
        renderer.configure(members: [3, 1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 2)
        renderer.configure(members: [3, 1, 2, 4], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 3)
        renderer.configure(members: [3, 4], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 4)
        for _ in 0 ..< 240 { renderer.advance(1.0 / 120) }
        XCTAssertEqual(renderer.avatarTransactions, 5)
        XCTAssertEqual(renderer.members, [3, 4])
    }
}
