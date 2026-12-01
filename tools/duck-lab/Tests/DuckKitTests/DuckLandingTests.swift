import XCTest
@testable import DuckKit

final class DuckLandingTests: XCTestCase {
    struct Landing {
        let last: CGRect
        let settled: [CGRect]
    }

    static func land(members: [Int64], busy: Bool) -> Landing {
        let renderer = AIDuckChatBubbleRenderer()
        let duck = CGPoint(x: 230, y: 80)
        renderer.configure(members: members, duckCenter: duck, duckRadius: 26, bounds: CGRect(x: 0, y: 0, width: 400, height: 360), busy: busy)
        let landing = renderer.avatarFrames()
        let header = CGRect(x: 40, y: 300, width: 66, height: 32)
        var clock = 0.0
        let duration = 0.46 + Double(max(0, members.count - 1)) * AIDuckChatBubbleRenderer.closeStagger
        renderer.morphMembrane(opening: false, capsule: { header }, fallback: header, duration: duration, now: clock)
        var pending = members.count
        for (index, id) in members.enumerated() {
            let to = landing[id]!
            let from = CGRect(x: header.minX + CGFloat(index) * 17, y: header.minY, width: 32, height: 32)
            renderer.fly(id, from: from, to: { to }, fallback: to, duration: 0.46, delay: Double(index) * AIDuckChatBubbleRenderer.closeStagger, holds: false, now: clock) {
                pending -= 1
            }
        }
        var last = renderer.membraneBounds
        while pending > 0 || renderer.isMorphing {
            clock += 1.0 / 60
            if renderer.isMorphing {
                last = renderer.membraneBounds
            }
            renderer.advancePhysics(1.0 / 60)
            renderer.advanceFlights(clock)
            if clock > 3 {
                break
            }
        }
        var settled: [CGRect] = []
        for _ in 0 ..< 6 {
            renderer.advance(1.0 / 60)
            settled.append(renderer.membraneBounds)
        }
        return Landing(last: last, settled: settled)
    }

    func testTheCloseFlightLandsAtTheSettledSize() {
        let cases: [[Int64]] = [[1], [1, 2], [1, 2, 3], [1, 2, AIDuckChatBubbleRenderer.overflowId]]
        for members in cases {
            for busy in [false, true] {
                let result = DuckLandingTests.land(members: members, busy: busy)
                let first = result.settled[0]
                let widthJump = abs(first.width - result.last.width)
                let heightJump = abs(first.height - result.last.height)
                XCTAssertLessThan(widthJump, 0.6, "members \(members.count) busy \(busy): landed \(result.last.size) → settled \(first.size)")
                XCTAssertLessThan(heightJump, 0.6, "members \(members.count) busy \(busy): landed \(result.last.size) → settled \(first.size)")
                for (a, b) in zip(result.settled, result.settled.dropFirst()) {
                    XCTAssertLessThan(abs(a.width - b.width), 0.6, "members \(members.count) busy \(busy) keeps changing size after landing")
                }
            }
        }
    }
}
