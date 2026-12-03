import XCTest
import QuartzCore
import ChatHistoryPosition
import ChatHistoryPositionLab

final class CurveTests: XCTestCase {
    private func controlPoints(_ function: CAMediaTimingFunction) -> (x1: Double, y1: Double, x2: Double, y2: Double) {
        var first: [Float] = [0, 0]
        var second: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &first)
        function.getControlPoint(at: 2, values: &second)
        return (Double(first[0]), Double(first[1]), Double(second[0]), Double(second[1]))
    }

    private var coreAnimationEaseOut: (x1: Double, y1: Double, x2: Double, y2: Double) {
        controlPoints(CAMediaTimingFunction(name: .easeOut))
    }

    private var loomNavigation: (x1: Double, y1: Double, x2: Double, y2: Double) {
        controlPoints(CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0))
    }

    func testControlPointsAreTheFloatValuesCoreAnimationRuns() {
        let ease = coreAnimationEaseOut
        XCTAssertEqual(ease.x2, Double(Float(0.58)))
        XCTAssertNotEqual(ease.x2, 0.58)
        let lab = PositionCurves.easeOutControlPoints
        XCTAssertEqual([lab.x1, lab.y1, lab.x2, lab.y2], [ease.x1, ease.y1, ease.x2, ease.y2])

        let navigation = loomNavigation
        XCTAssertNotEqual(navigation.y1, 1 + 0.4 / 3)
        let labNavigation = PositionCurves.navigationControlPoints
        XCTAssertEqual([labNavigation.x1, labNavigation.y1, labNavigation.x2, labNavigation.y2], [navigation.x1, navigation.y1, navigation.x2, navigation.y2])
        XCTAssertEqual(MotionCurve.navigation, .bezier(x1: navigation.x1, y1: navigation.y1, x2: navigation.x2, y2: navigation.y2, duration: 0.35))

        var x = 0.0
        while x <= 1 {
            let loomEase = min(max(PositionCurves.bezier(x, ease.x1, ease.y1, ease.x2, ease.y2), 0), 1)
            XCTAssertEqual(PositionCurves.easeOut(x), loomEase, "x \(x)")
            let elapsed = 0.2 * x
            let loomRowProgress = min(max(PositionCurves.bezier(min(max(elapsed / 0.2, 0), 1), ease.x1, ease.y1, ease.x2, ease.y2), 0), 1)
            XCTAssertEqual(PositionCurves.progress(.rows, elapsed: elapsed), loomRowProgress, "x \(x)")
            let loomGlide = min(max(PositionCurves.bezier(x, navigation.x1, navigation.y1, navigation.x2, navigation.y2), 0), 1)
            XCTAssertEqual(PositionCurves.navigation(x), loomGlide, "x \(x)")
            x += 0.0125
        }
    }

    func testEaseOutValues() {
        let expected: [(Double, Double)] = [(0, 0), (0.25, 0.3781381308), (0.5, 0.6846431874), (0.75, 0.9065353493), (1, 1)]
        for (x, value) in expected {
            XCTAssertEqual(PositionCurves.easeOut(x), value, accuracy: 1e-6, "x \(x)")
        }
        XCTAssertEqual(PositionCurves.progress(.easeOut(duration: 0.2), elapsed: 0.1), 0.6846431874, accuracy: 1e-6)
        XCTAssertEqual(PositionCurves.progress(.rows, elapsed: -0.1), 0)
        XCTAssertEqual(PositionCurves.progress(.rows, elapsed: 0.2), 1)
        XCTAssertEqual(PositionCurves.progress(.rows, elapsed: 5), 1)
    }

    func testNavigationValuesAreClamped() {
        let expected: [(Double, Double)] = [(0, 0), (0.25, 0.4711571874), (0.5, 0.7811162185), (0.75, 0.9571958270), (1, 1)]
        for (x, value) in expected {
            XCTAssertEqual(PositionCurves.navigation(x), value, accuracy: 1e-6, "x \(x)")
            XCTAssertEqual(PositionCurves.progress(.navigation, elapsed: 0.35 * x), value, accuracy: 1e-6, "x \(x)")
        }
        let raw = PositionCurves.bezier(0.95, 0.5, 1 + 0.4 / 3, 1, 1)
        XCTAssertGreaterThan(raw, 1)
        XCTAssertEqual(PositionCurves.navigation(0.95), 1)
        var x = 0.0
        while x <= 1 {
            let value = PositionCurves.navigation(x)
            XCTAssertGreaterThanOrEqual(value, 0)
            XCTAssertLessThanOrEqual(value, 1)
            x += 0.001
        }
    }

    func testNavigationArrivesAtFrameThirtyEightOfFortyTwo() {
        let arrival = 0.8892128280
        XCTAssertLessThan(PositionCurves.navigation(arrival - 2e-4), 1)
        XCTAssertEqual(PositionCurves.navigation(arrival + 2e-4), 1)
        let frames = Int((0.35 * 120).rounded())
        XCTAssertEqual(frames, 42)
        let firstFrameAtOne = (0...frames).first { PositionCurves.progress(.navigation, elapsed: Double($0) / 120) == 1 }
        XCTAssertEqual(firstFrameAtOne, 38)
        XCTAssertLessThan(PositionCurves.progress(.navigation, elapsed: 37.0 / 120), 1)
    }

    func testMaximumSlopes() {
        let ease = coreAnimationEaseOut
        let navigation = loomNavigation
        let easeOutBound = ease.y2 / ease.x2
        let navigationBound = navigation.y1 / navigation.x1
        XCTAssertEqual(easeOutBound, 1.7241, accuracy: 1e-4)
        XCTAssertEqual(easeOutBound, 6.0 / 3.48, accuracy: 1e-7)
        XCTAssertGreaterThan(easeOutBound, 1.723)
        XCTAssertEqual(navigationBound, 2.2667, accuracy: 1e-4)
        XCTAssertEqual(PositionCurves.easeOutMaxSlope, easeOutBound)
        XCTAssertEqual(PositionCurves.navigationMaxSlope, navigationBound)

        let steps = 4_000
        var easeOutMax = 0.0
        var navigationMax = 0.0
        for i in 0..<steps {
            let a = Double(i) / Double(steps)
            let b = Double(i + 1) / Double(steps)
            easeOutMax = max(easeOutMax, (PositionCurves.easeOut(b) - PositionCurves.easeOut(a)) * Double(steps))
            navigationMax = max(navigationMax, (PositionCurves.navigation(b) - PositionCurves.navigation(a)) * Double(steps))
        }
        XCTAssertLessThanOrEqual(easeOutMax, easeOutBound + 1e-3)
        XCTAssertGreaterThan(easeOutMax, easeOutBound - 0.02)
        XCTAssertLessThanOrEqual(navigationMax, navigationBound + 1e-3)
        XCTAssertGreaterThan(navigationMax, navigationBound - 0.02)
    }

    func testKeyStepIsTheCriticallyDampedSpring() {
        let omega = 9.23 / 0.35
        let curve = PositionCurves.keyStepCurve(duration: 0.35)
        XCTAssertEqual(curve, .spring(mass: 1, stiffness: omega * omega, damping: 2 * omega, duration: 0.35, delay: 0))
        let expected: [(Double, Double)] = [(0.25, 0.6708716172), (0.5, 0.9443992402), (0.75, 0.9921934581), (0.999, 1 - (1 + omega * 0.34965) * exp(-omega * 0.34965))]
        for (fraction, value) in expected {
            XCTAssertEqual(PositionCurves.progress(curve, elapsed: 0.35 * fraction), value, accuracy: 1e-9, "fraction \(fraction)")
        }
        XCTAssertEqual(PositionCurves.progress(curve, elapsed: 0.35), 1)
        XCTAssertEqual(PositionCurves.progress(curve, elapsed: 0), 0, accuracy: 1e-12)

        let delayed = MotionCurve.spring(mass: 1, stiffness: omega * omega, damping: 2 * omega, duration: 0.35, delay: 0.1)
        XCTAssertEqual(delayed.duration, 0.45, accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.progress(delayed, elapsed: 0.05), 0)
        XCTAssertEqual(PositionCurves.progress(delayed, elapsed: 0.1 + 0.0875), 0.6708716172, accuracy: 1e-9)
        XCTAssertEqual(PositionCurves.progress(delayed, elapsed: 0.45), 1)
    }

    func testUnderdampedSpringFollowsTheClosedForm() {
        let m = 1.0, k = 300.0, c = 10.0
        let w0 = (k / m).squareRoot()
        let zeta = c / (2 * (k * m).squareRoot())
        let wd = w0 * (1 - zeta * zeta).squareRoot()
        for t in [0.01, 0.1, 0.3] {
            let expected = 1 - exp(-zeta * w0 * t) * (cos(wd * t) + zeta * w0 / wd * sin(wd * t))
            XCTAssertEqual(PositionCurves.spring(mass: m, stiffness: k, damping: c, initialVelocity: 0, time: t), expected, accuracy: 1e-12)
        }
    }

    func testRubberBandAndSpringBack() {
        XCTAssertEqual(PositionCurves.rubber(100, dimension: 1_000), 9.9009900990, accuracy: 1e-9)
        XCTAssertEqual(PositionCurves.rubber(-250, dimension: 800), -24.2424242424, accuracy: 1e-9)
        XCTAssertEqual(PositionCurves.rubber(0, dimension: 800), 0)
        XCTAssertEqual(PositionCurves.rubber(50, dimension: 0), 0)
        for x in [-400.0, -3, 7, 120, 2_000] {
            XCTAssertEqual(PositionCurves.unrubber(PositionCurves.rubber(x, dimension: 900), dimension: 900), x, accuracy: 1e-6)
        }
        XCTAssertEqual(PositionCurves.springBack(from: 30, velocity: -200, time: 0.05), 17.4346450858, accuracy: 1e-9)
        XCTAssertEqual(PositionCurves.springBack(from: 30, velocity: 0, time: 0), 30)
        XCTAssertEqual(PositionCurves.lineScrollPoints, 24)
    }

    func testFocusKeyframesRiseToAThirdOfTheColourAndMirror() {
        let rise = [0, 0.0425, 0.0866, 0.1264, 0.1623, 0.1948, 0.2242, 0.2508, 0.2748, 0.2964, 0.3160]
        let frames = PositionCurves.focusKeyframes()
        XCTAssertEqual(frames.values.count, 21)
        XCTAssertEqual(frames.times.count, 21)
        for i in 0..<11 {
            XCTAssertEqual(frames.values[i], rise[i], accuracy: 6e-5, "rise \(i)")
            XCTAssertEqual(frames.times[i], 0.05 * Double(i), accuracy: 1e-12)
        }
        for i in 11..<21 {
            XCTAssertEqual(frames.values[i], rise[20 - i], accuracy: 6e-5, "fall \(i)")
            XCTAssertEqual(frames.times[i], 0.05 * Double(i), accuracy: 1e-12)
        }
        XCTAssertEqual(frames.values.max()!, 0.316, accuracy: 1e-3)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 0.5), frames.values[10], accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 0.25), rise[5], accuracy: 6e-5)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 0.275), (frames.values[5] + frames.values[6]) / 2, accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 0.75), rise[5], accuracy: 6e-5)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 1.0), 0, accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 1.5), 0)
        XCTAssertEqual(PositionCurves.focusOpacity(at: -0.1), 0)
        XCTAssertEqual(PositionCurves.focusOpacity(at: 0.5, colorAlpha: 0.5), frames.values[10] * 0.5, accuracy: 1e-12)
    }

    func testSupersessionFadeIsLinearOverFifteenHundredths() {
        XCTAssertEqual(PositionCurves.supersessionFade(from: 0.3, elapsed: 0), 0.3, accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.supersessionFade(from: 0.3, elapsed: 0.075), 0.15, accuracy: 1e-12)
        XCTAssertEqual(PositionCurves.supersessionFade(from: 0.3, elapsed: 0.15), 0)
        XCTAssertEqual(PositionCurves.supersessionFade(from: 0.3, elapsed: 1), 0)
        XCTAssertEqual(PositionCurves.supersessionFade(from: 0.3, elapsed: -1), 0.3)
    }
}
