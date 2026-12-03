import XCTest
@testable import ChatUI

final class ChatReadingSpaceGlideTests: XCTestCase {
    private typealias Glide = ChatReadingSpace.Glide

    private func integrate(offset: CGFloat, velocity: CGFloat, until time: CFTimeInterval) -> (offset: CGFloat, velocity: CGFloat) {
        var x = Double(offset), v = Double(velocity)
        let k = Double(Glide.stiffness), c = Double(Glide.damping), m = Double(Glide.mass)
        let step = 1.0 / 20000.0
        var t = 0.0
        while t < time {
            let h = min(step, time - t)
            func acceleration(_ x: Double, _ v: Double) -> Double { (-k * x - c * v) / m }
            let k1x = v, k1v = acceleration(x, v)
            let k2x = v + 0.5 * h * k1v, k2v = acceleration(x + 0.5 * h * k1x, v + 0.5 * h * k1v)
            let k3x = v + 0.5 * h * k2v, k3v = acceleration(x + 0.5 * h * k2x, v + 0.5 * h * k2v)
            let k4x = v + h * k3v, k4v = acceleration(x + h * k3x, v + h * k3v)
            x += h / 6 * (k1x + 2 * k2x + 2 * k3x + k4x)
            v += h / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
            t += h
        }
        return (CGFloat(x), CGFloat(v))
    }

    func testAnalyticStateMatchesTheSpringEquation() {
        for (offset, velocity) in [(CGFloat(570), CGFloat(0)), (-240, 1800), (40, -3000), (-12, 0)] {
            let glide = Glide(offset: offset, velocity: velocity, begin: 10)
            for time in [0.0, 0.016, 0.05, 0.12, 0.3, 0.6] {
                let analytic = glide.state(at: 10 + time)
                let numeric = integrate(offset: offset, velocity: velocity, until: time)
                XCTAssertEqual(analytic.offset, numeric.offset, accuracy: 0.01, "offset \(offset) v \(velocity) t \(time)")
                XCTAssertEqual(analytic.velocity, numeric.velocity, accuracy: 0.2, "velocity \(offset) v \(velocity) t \(time)")
            }
        }
    }

    func testStateBeforeTheBeginHoldsTheStart() {
        let glide = Glide(offset: 300, velocity: 0, begin: 5)
        XCTAssertEqual(glide.state(at: 4.9).offset, 300)
        XCTAssertEqual(glide.state(at: 4.9).velocity, 0)
    }

    func testRetargetKeepsPositionAndVelocityContinuous() {
        let first = Glide(offset: 500, velocity: 0, begin: 0)
        let now: CFTimeInterval = 0.07
        let current = first.state(at: now)
        let retargeted = Glide(offset: current.offset + 120, velocity: current.velocity, begin: now)
        let after = retargeted.state(at: now)
        XCTAssertEqual(after.offset, current.offset + 120, accuracy: 0.0001)
        XCTAssertEqual(after.velocity, current.velocity, accuracy: 0.0001)
        let moved = retargeted.state(at: now + 0.008).offset - first.state(at: now + 0.008).offset
        XCTAssertLessThan(abs(moved - 120), 1.5, "the added offset starts from rest instead of jumping")
    }

    func testSettlesWithinTheReportedDuration() {
        for offset in [CGFloat(1), 40, 570, -900] {
            let glide = Glide(offset: offset, velocity: 0, begin: 0)
            let duration = glide.duration
            XCTAssertTrue(glide.isSettled(at: duration))
            XCTAssertLessThan(duration, 1.0)
            XCTAssertLessThan(abs(glide.state(at: duration).offset), Glide.restOffset)
        }
    }

    func testContentGlideFollowsTheEaseOutCurve() {
        let curve = CAMediaTimingFunction(name: .easeOut)
        var first: [Float] = [0, 0]
        var second: [Float] = [0, 0]
        curve.getControlPoint(at: 1, values: &first)
        curve.getControlPoint(at: 2, values: &second)
        func point(_ u: CGFloat) -> (x: CGFloat, y: CGFloat) {
            let v = 1 - u
            let x = 3 * v * v * u * CGFloat(first[0]) + 3 * v * u * u * CGFloat(second[0]) + u * u * u
            let y = 3 * v * v * u * CGFloat(first[1]) + 3 * v * u * u * CGFloat(second[1]) + u * u * u
            return (x, y)
        }
        var samples: [(x: CGFloat, y: CGFloat)] = []
        for step in 0 ... 20000 {
            samples.append(point(CGFloat(step) / 20000))
        }
        for x in stride(from: CGFloat(0), through: 1, by: 0.05) {
            let reference = samples.min(by: { abs($0.x - x) < abs($1.x - x) })!.y
            XCTAssertEqual(ChatReadingSpace.ContentGlide.progress(x), reference, accuracy: 0.001, "x \(x)")
        }
    }

    func testContentGlideHoldsBeforeItsBeginAndEndsAfterItsDuration() {
        let glide = ChatReadingSpace.ContentGlide(offset: -60, begin: 3)
        XCTAssertEqual(glide.offset(at: 2.9), -60)
        XCTAssertEqual(glide.offset(at: 3 + ChatReadingSpace.ContentGlide.duration), 0)
        XCTAssertTrue(glide.isFinished(at: 3 + ChatReadingSpace.ContentGlide.duration))
        XCTAssertLessThan(glide.offset(at: 3.05), -10)
        XCTAssertGreaterThan(glide.offset(at: 3.05), -60)
        XCTAssertGreaterThan(glide.offset(at: 3.15), glide.offset(at: 3.05))
    }

    func testCoreAnimationParametersDescribeTheSameMotion() {
        let layer = CALayer()
        let glide = Glide(offset: 200, velocity: -900, begin: CACurrentMediaTime())
        let animation = glide.animation(keyPath: "position.y", sign: -1, layer: layer)
        XCTAssertEqual(animation.fromValue as? CGFloat, -200)
        XCTAssertEqual(animation.toValue as? CGFloat, 0)
        XCTAssertEqual(animation.initialVelocity, 4.5, accuracy: 0.0001, "moving toward rest at 900 pt/s over 200 pt is a normalised 4.5")
        XCTAssertTrue(animation.isAdditive)
        XCTAssertEqual(animation.mass, Glide.mass)
        XCTAssertEqual(animation.stiffness, Glide.stiffness)
        XCTAssertEqual(animation.damping, Glide.damping)
        XCTAssertEqual(animation.duration, glide.duration, accuracy: 0.0001)
    }

    func testMirrorCopiesEverySourceInPhaseWithTheTargetSign() {
        let document = CALayer(), row = CALayer(), target = CALayer()
        let begin = CACurrentMediaTime() - 0.05
        let glide = Glide(offset: 120, velocity: -300, begin: begin)
        document.add(glide.animation(keyPath: "position.y", sign: -1, layer: document), forKey: ChatReadingSpace.glideKey)
        let content = ChatReadingSpace.ContentGlide(offset: 18, begin: begin + 0.01)
        row.add(content.animation(keyPath: "position.y", sign: 1, layer: row, explicitBegin: true), forKey: ChatReadingSpace.rowContentKey + "7")
        ChatReadingSpace.mirror(target, sources: [(document, [ChatReadingSpace.glideKey], -1), (row, [ChatReadingSpace.rowContentKey + "7"], 1)], sign: 1, key: ChatReadingSpace.gradientKey)

        let mirroredGlide = target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.glideKey) as? CASpringAnimation
        XCTAssertEqual((mirroredGlide?.fromValue as? NSNumber)?.doubleValue, 120)
        XCTAssertEqual(mirroredGlide?.beginTime ?? 0, document.animation(forKey: ChatReadingSpace.glideKey)?.beginTime ?? -1, accuracy: 0.000001)
        XCTAssertEqual(mirroredGlide?.initialVelocity ?? 0, 2.5, accuracy: 0.0001)
        XCTAssertEqual(mirroredGlide?.stiffness, Glide.stiffness)
        XCTAssertEqual(mirroredGlide?.damping, Glide.damping)
        XCTAssertEqual(mirroredGlide?.isAdditive, true)

        let mirroredContent = target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.rowContentKey + "7") as? CABasicAnimation
        XCTAssertEqual((mirroredContent?.fromValue as? NSNumber)?.doubleValue, 18)
        XCTAssertEqual(mirroredContent?.beginTime ?? 0, row.animation(forKey: ChatReadingSpace.rowContentKey + "7")?.beginTime ?? -1, accuracy: 0.000001)
        XCTAssertEqual(mirroredContent?.duration ?? 0, ChatReadingSpace.ContentGlide.duration, accuracy: 0.000001)
    }

    func testMirrorKeepsUnchangedCopiesAndDropsFinishedSources() {
        let document = CALayer(), row = CALayer(), target = CALayer()
        let glide = Glide(offset: 80, velocity: 0, begin: CACurrentMediaTime())
        document.add(glide.animation(keyPath: "position.y", sign: -1, layer: document), forKey: ChatReadingSpace.glideKey)
        row.add(glide.animation(keyPath: "position.y", sign: 1, layer: row), forKey: ChatReadingSpace.rowGlideKey)
        let sources: [(layer: CALayer, keys: [String], sign: CGFloat)] = [(document, [ChatReadingSpace.glideKey], -1), (row, [ChatReadingSpace.rowGlideKey], 1)]
        target.add(CABasicAnimation(keyPath: "position.y"), forKey: ChatReadingSpace.gradientKey + "Stale")
        ChatReadingSpace.mirror(target, sources: sources, sign: -1, key: ChatReadingSpace.gradientKey)
        XCTAssertNil(target.animation(forKey: ChatReadingSpace.gradientKey + "Stale"))
        XCTAssertEqual(((target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.rowGlideKey) as? CABasicAnimation)?.fromValue as? NSNumber)?.doubleValue, -80)
        let kept = target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.glideKey)

        ChatReadingSpace.mirror(target, sources: sources, sign: -1, key: ChatReadingSpace.gradientKey)
        XCTAssertTrue(target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.glideKey) === kept)

        row.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
        ChatReadingSpace.mirror(target, sources: sources, sign: -1, key: ChatReadingSpace.gradientKey)
        XCTAssertNil(target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.rowGlideKey))
        XCTAssertNotNil(target.animation(forKey: ChatReadingSpace.gradientKey + ChatReadingSpace.glideKey))
    }
}
