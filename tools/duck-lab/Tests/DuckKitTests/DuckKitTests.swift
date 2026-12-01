import XCTest
@testable import DuckKit

final class DuckPlannerTests: XCTestCase {
    private var raws: [String: [Int]] = [:]

    private func raw(_ clip: String) -> [Int] {
        if let cached = raws[clip] {
            return cached
        }
        let value = makeRaw(clip)
        raws[clip] = value
        return value
    }

    private func makeRaw(_ clip: String) -> [Int] {
        let layout = AIDuckClipLayout.of(clip)
        let n = layout.loopLength
        let outroEnd = 88 + n + layout.outroLength - 1
        var result = [0]
        result += Array(28 ... 87)
        result += Array(88 ... 88 + n - 1)
        result += Array((89 ... 88 + n - 2).reversed())
        result += Array(88 + n ... outroEnd)
        result += Array((28 ... 87).reversed())
        XCTAssertEqual(result.count, layout.count)
        return result
    }

    private func frames(_ program: AIDuckProgram, loops: Int = 1) -> [AIDuckPosition] {
        var runs = program.runs
        for _ in 0 ..< loops {
            runs += program.loop
        }
        return runs.flatMap { run in run.range.map { AIDuckPosition(clip: run.clip, index: $0) } }
    }

    private func isBase(_ position: AIDuckPosition) -> Bool {
        let value = raw(position.clip)[position.index]
        let layout = AIDuckClipLayout.of(position.clip)
        return value == 0 || value == 28 || value == 88 + layout.loopLength + layout.outroLength - 1
    }

    private func assertSmooth(_ path: [AIDuckPosition], from start: AIDuckPosition?, file: StaticString = #filePath, line: UInt = #line) {
        var previous = start
        for position in path {
            if let last = previous {
                let a = raw(last.clip)[last.index]
                let b = raw(position.clip)[position.index]
                if isBase(last) && isBase(position) {
                } else if last.clip == position.clip {
                    XCTAssertLessThanOrEqual(abs(a - b), 2, "jump \(last) → \(position) raw \(a) → \(b)", file: file, line: line)
                } else {
                    XCTFail("clip switch away from a non-base pose \(last) raw \(a) → \(position) raw \(b)", file: file, line: line)
                }
            }
            previous = position
        }
    }

    func testEveryPoseChangeContinuesFromTheShownFrame() {
        let styles: [AIDuckStyle] = [.blue]
        let poses: [AIDuckPose] = [.rest, .chat, .laptop, .detective]
        for style in styles {
            for from in poses {
                let clip = from.key(style)
                for index in stride(from: 0, to: AIDuckClipLayout.of(clip).count, by: 3) {
                    let position = AIDuckPosition(clip: clip, index: index)
                    for to in poses {
                        let program = AIDuckPlanner.program(from: position, style: style, pose: to)
                        assertSmooth(frames(program, loops: 2), from: position)
                        if !to.loops {
                            XCTAssertTrue(program.loop.isEmpty)
                        }
                    }
                }
            }
        }
    }

    func testExitTakesTheShorterWayHome() {
        let clip = AIDuckPose.laptop.key(.blue)
        let layout = AIDuckClipLayout.of(clip)
        let early = AIDuckPlanner.exit(AIDuckPosition(clip: clip, index: layout.loopForward.lowerBound + 5))
        let late = AIDuckPlanner.exit(AIDuckPosition(clip: clip, index: layout.loopForward.upperBound - 5))
        XCTAssertLessThan(early.reduce(0) { $0 + $1.range.count }, layout.loopLength / 2 + AIDuckClipLayout.introLength)
        XCTAssertEqual(early.last?.range.upperBound, layout.introBackward.upperBound)
        XCTAssertEqual(late.last?.range.upperBound, layout.outro.upperBound)
    }

    func testPingPlaysOnceAndHolds() {
        let program = AIDuckPlanner.ping(style: .blue)
        XCTAssertTrue(program.loop.isEmpty)
        assertSmooth(frames(program), from: AIDuckPosition(clip: "blue-chat", index: 0))
    }
}

final class DuckBubbleTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1400, height: 900)

    private func world(_ members: [Int64] = [1, 2, 3], at center: CGPoint = CGPoint(x: 600, y: 400), busy: Bool = false) -> AIDuckBubblePhysics {
        return AIDuckBubblePhysics(duckCenter: center, duckRadius: 26, members: members, bounds: bounds, busy: busy)
    }

    private func crossings(_ points: [CGPoint]) -> Int {
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var result = 0
        let count = points.count
        for i in 0 ..< count {
            for j in stride(from: i + 2, to: count, by: 1) where !(i == 0 && j == count - 1) {
                let a = points[i], b = points[(i + 1) % count], c = points[j], d = points[(j + 1) % count]
                if cross(a, b, c) * cross(a, b, d) < 0, cross(c, d, a) * cross(c, d, b) < 0 {
                    result += 1
                }
            }
        }
        return result
    }

    func testTheSameInputsGiveTheSameMotion() {
        var a = world()
        var b = world()
        for _ in 0 ..< 600 {
            a.advance(1.0 / 60)
            b.advance(1.0 / 60)
        }
        XCTAssertEqual(a.nodes.map(\.position), b.nodes.map(\.position))
        XCTAssertEqual(a.avatars.map(\.position), b.avatars.map(\.position))
    }

    func testAvatarsShareOneSizeAndTheBubbleStaysBelowTheDuck() {
        for count in 1 ... 3 {
            for busy in [false, true] {
                let layout = AIDuckBubblePhysics.Layout.make(count: count, core: busy)
                XCTAssertLessThanOrEqual(layout.bubble * 2, 26 * 2 * 0.7)
                XCTAssertGreaterThan(layout.avatar, 5)
                XCTAssertLessThanOrEqual(layout.avatar * 2, layout.bubble * 2 - 2)
            }
        }
    }

    func testTheOrbitPassesBehindAndInFrontWithoutPoppingOverTheDuck() {
        var physics = world()
        var sawFront = false
        var sawBack = false
        var lastFront = physics.front
        for _ in 0 ..< 60 * 30 {
            physics.advance(1.0 / 60)
            if physics.front != lastFront {
                let center = physics.projected
                let gap = hypot(center.x - physics.duckCenter.x, center.y - physics.duckCenter.y)
                XCTAssertGreaterThan(gap, physics.radius + physics.duckRadius - 2.5, "z order flipped while overlapping the duck")
                lastFront = physics.front
            }
            sawFront = sawFront || physics.front
            sawBack = sawBack || !physics.front
        }
        XCTAssertTrue(sawFront)
        XCTAssertTrue(sawBack)
    }

    func testNearTheEdgeTheBubbleStaysOnScreen() {
        var physics = world(at: CGPoint(x: 40, y: 860))
        for _ in 0 ..< 60 * 20 {
            physics.advance(1.0 / 60)
            for node in physics.nodes {
                XCTAssertGreaterThan(node.position.x, -2)
                XCTAssertLessThan(node.position.y, bounds.maxY + 2)
            }
        }
    }

    func testFastDragsNeverTearTheMembraneOrLeakAvatars() {
        var physics = world([1, 2, 3, 4, 5])
        var worstCrossings = 0
        var escaped = 0
        let start = physics.duckCenter
        for frame in 0 ..< 60 * 12 {
            let t = Double(frame) / 60
            var center = CGPoint(x: start.x + CGFloat(420 * sin(t * 7.5)), y: start.y + CGFloat(260 * sin(t * 11.0)))
            if frame % 97 == 0 {
                center.x += 300
            }
            if (frame / 40) % 2 == 1 {
                center.x = start.x + CGFloat((frame % 40)) * 80 - 1600
            }
            physics.duckCenter = center
            physics.advance(1.0 / 60)
            worstCrossings = max(worstCrossings, crossings(physics.nodes.map(\.position)))
            for point in physics.avatarScreenPositions where !physics.contains(point) {
                escaped += 1
            }
            for node in physics.nodes {
                XCTAssertTrue(node.position.x.isFinite && node.position.y.isFinite)
            }
        }
        XCTAssertEqual(worstCrossings, 0)
        XCTAssertEqual(escaped, 0)
    }

    func testAChatSwitchKeepsTheBubbleAndTheStayingAvatars() {
        var physics = world([1, 2])
        for _ in 0 ..< 240 {
            physics.advance(1.0 / 60)
        }
        let kept = physics.avatars.first { $0.id == 2 }!.position
        let nodes = physics.nodes.map(\.position)
        physics.setMembers([2, 3, 4])
        XCTAssertEqual(physics.avatars.first { $0.id == 2 }!.position, kept)
        XCTAssertEqual(physics.nodes.map(\.position), nodes)
        XCTAssertEqual(physics.members, [2, 3, 4])
        for _ in 0 ..< 120 {
            physics.advance(1.0 / 60)
        }
        XCTAssertNil(physics.avatars.first { $0.id == 1 })
        XCTAssertEqual(physics.avatars.count, 3)
        XCTAssertGreaterThan(physics.avatars.first { $0.id == 4 }!.presence, 0.9)
    }

    func testTheCoreKeepsAvatarsAway() {
        var physics = world([1, 2, 3], busy: true)
        for _ in 0 ..< 60 * 10 {
            physics.advance(1.0 / 60)
        }
        for avatar in physics.avatars {
            let distance = hypot(avatar.position.x, avatar.position.y)
            XCTAssertGreaterThan(distance, physics.layout.core + physics.layout.avatar * 0.8)
        }
    }
}
