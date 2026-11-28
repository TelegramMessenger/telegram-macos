import XCTest
@testable import HarnessCore

final class DotSpringTests: XCTestCase {
    let snap = DotSpringSpec(0.25, 0)
    let settle = DotSpringSpec(0.3, 0)
    let morph = DotSpringSpec(0.3, 0.16)

    func testSpecMapsDurationAndBounceLikeSwiftUI() {
        XCTAssertEqual(snap.omega, 2 * Float.pi / 0.25, accuracy: 1e-4)
        XCTAssertEqual(snap.zeta, 1)
        XCTAssertEqual(morph.zeta, 0.84, accuracy: 1e-5)
        XCTAssertGreaterThan(DotSpringSpec(0.3, -0.2).zeta, 1)
    }

    func testStepPreservesSemigroupAcrossDampingRegimes() {
        for spec in [snap, morph, DotSpringSpec(0.25, 0.15), DotSpringSpec(0.35, -0.25)] {
            var split = DotSpring(x: -2.5, v: 4, target: 6)
            var direct = split
            split.step(spec, 0.013)
            split.step(spec, 0.021)
            direct.step(spec, 0.034)
            XCTAssertEqual(split.x, direct.x, accuracy: 2e-4, "\(spec)")
            XCTAssertEqual(split.v, direct.v, accuracy: 2e-4, "\(spec)")
        }
    }

    func testTrajectoriesMatchAt60And120And240Hz() {
        func simulate(_ hz: Int, _ spec: DotSpringSpec) -> (Float, Float) {
            var s = DotSpring.at(0)
            let dt = 1 / Float(hz)
            for _ in 0..<(hz / 2) {
                s.step(to: 1, spec, dt)
            }
            return (s.x, s.v)
        }
        for spec in [snap, settle, morph] {
            let s60 = simulate(60, spec)
            let s120 = simulate(120, spec)
            let s240 = simulate(240, spec)
            XCTAssertEqual(s60.0, s120.0, accuracy: 1e-4)
            XCTAssertEqual(s120.0, s240.0, accuracy: 1e-4)
            XCTAssertEqual(s60.1, s120.1, accuracy: 1e-3)
        }
    }

    func testRetargetingMidFlightPreservesPositionAndVelocity() {
        var s = DotSpring.at(0)
        s.step(to: 1, settle, 0.08)
        let before = s.x
        XCTAssertTrue(before > 0.1 && before < 0.9)
        XCTAssertGreaterThan(s.v, 0.5)
        s.step(to: 0, settle, 0.001)
        XCTAssertGreaterThan(s.x, before)
    }
}

final class DotScopeTuningTests: XCTestCase {
    func testDefaultsAreThePrototypes() {
        let t = DotScopeTuning()
        XCTAssertEqual([t.columns, t.rows, t.spacing], [43, 9, 2.6])
        XCTAssertEqual([t.width, t.processingWidth, t.height], [112, 76, 26])
        XCTAssertEqual([t.response, t.release, t.historySpeed], [6.5, 0.15, 150])
        XCTAssertEqual([t.phosphor, t.shimmerPass, t.transition, t.bounce], [0.6, 0.55, 0.3, 0.15])
        XCTAssertEqual(t.clamped(), t)
        XCTAssertEqual(DotScopeKnob.all.count, 22)
        XCTAssertEqual(Set(DotScopeKnob.all.map(\.key)).count, 22)
    }

    func testJSONRoundTripsAndFillsMissingValues() throws {
        var tuning = DotScopeTuning()
        tuning.glow = 2
        tuning.placement = .menuBar
        XCTAssertEqual(DotScopeTuning.decode(Data(tuning.json.utf8)), tuning)
        XCTAssertTrue(tuning.json.contains("\"placement\" : \"menu-bar\""))
        let partial = try XCTUnwrap(DotScopeTuning.decode(Data(#"{"rows": 11}"#.utf8)))
        XCTAssertEqual(partial.rows, 11)
        XCTAssertEqual(partial.columns, 43)
        XCTAssertEqual(partial.processing, .flow)
        let wild = try XCTUnwrap(DotScopeTuning.decode(Data(#"{"columns": 900, "rows": 4.4, "placement": "notch", "processing": "pulse"}"#.utf8)))
        XCTAssertEqual([wild.columns, wild.rows], [96, 4])
        XCTAssertEqual(wild.placement, .notch)
        XCTAssertEqual(wild.processing, .pulse)
    }

    func testAWideFieldGivesUpRowsToStayInTheDotBuffer() {
        var wide = DotScopeTuning()
        wide.columns = 96
        wide.rows = 15
        XCTAssertEqual(wide.clamped().rows, 10)
        var narrow = DotScopeTuning()
        narrow.rows = 15
        XCTAssertEqual(narrow.clamped().rows, 15)
    }

    func testKnobsRoundTripThroughSliderFractions() {
        var tuning = DotScopeTuning()
        for knob in DotScopeKnob.all {
            knob.setFraction(&tuning, 0.5)
            let tolerance = knob.whole ? 0.5 / (knob.max - knob.min) : 1e-4
            XCTAssertLessThanOrEqual(abs(knob.fraction(tuning) - 0.5), tolerance + 1e-4, knob.key)
        }
    }

    func testSaveAndLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dot-scope-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(DotScopeTuning.load(from: url), DotScopeTuning())
        var tuning = DotScopeTuning()
        tuning.gain = 2
        try tuning.save(to: url)
        XCTAssertEqual(DotScopeTuning.load(from: url), tuning)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testFixedLevelMapsMinus40ToMinus10dB() {
        func level(_ rms: Float) -> Float { DotScopeLevel.fixed(DotScopeLevel.loudness(rms: rms)) }
        XCTAssertEqual(level(0), 0)
        XCTAssertEqual(level(0.01), 0, accuracy: 1e-3)
        XCTAssertEqual(level(0.1), 2.0 / 3.0, accuracy: 1e-3)
        XCTAssertEqual(level(0.5), 1)
    }
}

final class DotScopeAutoLevelTests: XCTestCase {
    func speak(_ auto: inout DotScopeAutoLevel, _ peak: Float, _ room: Float, _ seconds: Float) -> [Float] {
        let h: Float = 1.0 / 240.0
        return (0..<Int(seconds / h)).map { i in
            let t = Float(i) * h
            let syllable = max(sin(2 * Float.pi * 4 * t), 0)
            let db = room + (peak - room) * pow(syllable, 0.5)
            return auto.step(db, h, release: 3, noiseFloor: -60)
        }
    }

    func high(_ levels: [Float]) -> Float {
        let sorted = levels.sorted()
        return sorted[sorted.count * 9 / 10]
    }

    func testAutoLevelMovesAQuietMicrophoneAsFarAsALoudOne() {
        var quiet = DotScopeAutoLevel()
        _ = speak(&quiet, -36, -58, 4)
        let q = high(speak(&quiet, -36, -58, 2))
        var loud = DotScopeAutoLevel()
        _ = speak(&loud, -14, -50, 4)
        let l = high(speak(&loud, -14, -50, 2))
        XCTAssertGreaterThan(q, 0.8)
        XCTAssertGreaterThan(l, 0.8)
        XCTAssertLessThan(DotScopeLevel.fixed(-36), 0.2)
    }

    func testAutoLevelNeverBoostsTheRoom() {
        var auto = DotScopeAutoLevel()
        _ = speak(&auto, -30, -55, 2)
        let h: Float = 1.0 / 240.0
        var last: Float = 1
        for _ in 0..<Int(20 / h) {
            last = auto.step(-48, h, release: 3, noiseFloor: -60)
        }
        XCTAssertLessThan(last, 0.05)
        XCTAssertGreaterThanOrEqual(auto.peak, auto.room + DotScopeAutoLevel.minSpan - 0.01)
        var silent = DotScopeAutoLevel()
        for _ in 0..<Int(20 / h) {
            last = silent.step(-90, h, release: 3, noiseFloor: -60)
        }
        XCTAssertEqual(last, 0)
        XCTAssertGreaterThanOrEqual(silent.peak, -60 + DotScopeAutoLevel.minSpan - 0.01)
    }
}

final class DotScopeSimulationTests: XCTestCase {
    func run(_ scope: inout DotScopeSimulation, _ seconds: Float, _ frame: DotScopeFrame) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            scope.advance(1.0 / 60.0, frame)
        }
    }

    func recording(_ level: Float) -> DotScopeFrame {
        DotScopeFrame(stage: .recording, visible: true, loudness: -40 + 30 * level, reduceMotion: false)
    }

    func processing() -> DotScopeFrame {
        DotScopeFrame(stage: .processing, visible: true, loudness: -40, reduceMotion: false)
    }

    func done(visible: Bool = true) -> DotScopeFrame {
        DotScopeFrame(stage: .done, visible: visible, loudness: -40, reduceMotion: false)
    }

    func fixed(_ processing: DotScopeProcessing = .sweep) -> DotScopeTuning {
        var tuning = DotScopeTuning()
        tuning.autoLevel = false
        tuning.processing = processing
        return tuning
    }

    func spread(_ scope: DotScopeSimulation) -> Float {
        let mid = (Float(scope.rows) - 1) / 2
        var sum: Float = 0
        var weight: Float = 0
        for (n, dot) in scope.dots.enumerated() {
            let row = Float(n / scope.columns)
            sum += dot.x * abs(row - mid)
            weight += dot.x
        }
        return sum / max(weight, 1e-6)
    }

    func lit(_ scope: DotScopeSimulation) -> Float {
        scope.dots.reduce(0) { $0 + $1.x }
    }

    func testSilenceDrawsARestingBraidAndTheVoiceWidensIt() {
        var quiet = DotScopeSimulation(tuning: fixed())
        run(&quiet, 1.5, recording(0))
        XCTAssertGreaterThan(lit(quiet), 20)
        var loud = DotScopeSimulation(tuning: fixed())
        run(&loud, 1.5, recording(0.8))
        XCTAssertGreaterThan(spread(loud), spread(quiet) * 1.3)
        let pose = loud.pose
        XCTAssertEqual(pose.width, 112, accuracy: 1)
        XCTAssertTrue(pose.opacity > 0.99 && pose.glow > 0.2)
    }

    func testProcessingIronsTheBraidFlatAndCoolsIt() {
        var scope = DotScopeSimulation(tuning: fixed())
        run(&scope, 1, recording(0.8))
        let voice = spread(scope)
        run(&scope, 1, processing())
        XCTAssertLessThan(spread(scope), voice * 0.6)
        XCTAssertGreaterThan(scope.pose.cool, 0.99)
        XCTAssertEqual(scope.pose.width, 76, accuracy: 1)
    }

    func testEveryProcessingLookSettlesDarkOnDone() {
        for look in DotScopeProcessing.allCases {
            for processed: Float in [0.05, 1.37] {
                var scope = DotScopeSimulation(tuning: fixed(look))
                run(&scope, 1, recording(0.5))
                run(&scope, processed, processing())
                run(&scope, 0.5, done())
                XCTAssertLessThan(lit(scope), 1, "\(look) after \(processed) s")
                XCTAssertFalse(scope.settled)
                run(&scope, 0.6, done(visible: false))
                XCTAssertTrue(scope.settled, "\(look)")
            }
        }
    }

    func testDoneClearsFromTheMiddleOutForEveryLook() {
        for look in DotScopeProcessing.allCases {
            var scope = DotScopeSimulation(tuning: fixed(look))
            run(&scope, 0.5, recording(0.5))
            run(&scope, 1, processing())
            run(&scope, 0.12, done())
            let columns = scope.columns
            let rows = scope.rows
            func column(_ i: Int) -> Float {
                (0..<rows).reduce(0) { $0 + scope.dots[$1 * columns + i].x }
            }
            let middle = column(columns / 2)
            let brightest = (0..<columns).map(column).max() ?? 0
            XCTAssertLessThan(middle, 0.5 * brightest, "\(look)")
        }
    }

    func testAutoLevelLightsAQuietVoiceTheFixedWindowMisses() {
        var auto = DotScopeSimulation(tuning: DotScopeTuning())
        var fixedWindow = DotScopeSimulation(tuning: fixed())
        var a: Float = 0
        var f: Float = 0
        for i in 0..<240 {
            var frame = recording(0)
            frame.loudness = DotScopeLevel.demoLoudness(Float(i) / 60)
            auto.advance(1.0 / 60.0, frame)
            fixedWindow.advance(1.0 / 60.0, frame)
            if i >= 120 {
                a += spread(auto)
                f += spread(fixedWindow)
            }
        }
        XCTAssertGreaterThan(a, f * 1.25)
        XCTAssertTrue(auto.level >= 0 && auto.level <= 1)
    }

    func testFrameRateDoesNotChangeThePicture() {
        var at60 = DotScopeSimulation(tuning: fixed())
        var at120 = DotScopeSimulation(tuning: fixed())
        for _ in 0..<90 {
            at60.advance(1.0 / 60.0, recording(0.6))
            at120.advance(1.0 / 120.0, recording(0.6))
            at120.advance(1.0 / 120.0, recording(0.6))
        }
        XCTAssertEqual(at60.dots, at120.dots)
        XCTAssertEqual(at60.pose, at120.pose)
    }

    func testReduceMotionHoldsAStillBraid() {
        var scope = DotScopeSimulation(tuning: fixed())
        var still = recording(0)
        still.reduceMotion = true
        scope.restart(reduceMotion: true)
        run(&scope, 3, still)
        let before = scope.dots
        run(&scope, 0.5, still)
        let drift = zip(before, scope.dots).map { abs($0.x - $1.x) }.max() ?? 0
        XCTAssertLessThan(drift, 1e-3)
        XCTAssertEqual(scope.pose.scale, 1)
        XCTAssertGreaterThan(lit(scope), 20)
    }

    func testRetuningTheGridResizesTheField() {
        var scope = DotScopeSimulation(tuning: fixed())
        run(&scope, 0.2, recording(0.3))
        var tuning = DotScopeTuning()
        tuning.columns = 64
        tuning.rows = 15
        scope.tune(tuning)
        run(&scope, 0.2, recording(0.3))
        XCTAssertEqual(scope.dots.count, 64 * 15)
    }

    func testAPulseRingSwellsInAsItLeavesTheMiddle() {
        func ring(_ time: Float) -> Float {
            DotWorking.pulse(time: time, period: 1, speed: 30).light(0, 40)
        }
        XCTAssertLessThan(ring(1), 0.05)
        XCTAssertLessThan(ring(1 + DotScopeSimulation.ringBirth / 2), ring(1 + DotScopeSimulation.ringBirth))
    }

    func testPaletteCoolsAndSaturates() {
        let pose = DotScopeSimulation(tuning: fixed()).pose
        XCTAssertEqual(DotScopePalette(dark: true, pose: pose, saturation: 1).base, SIMD3<Float>(0.86, 0.83, 0.77))
        let grey = DotScopePalette(dark: true, pose: pose, saturation: 0)
        XCTAssertEqual(grey.base.x, grey.base.z, accuracy: 1e-6)
        var cool = pose
        cool.cool = 1
        XCTAssertEqual(DotScopePalette(dark: false, pose: cool, saturation: 1).base, SIMD3<Float>(0.40, 0.47, 0.58))
    }
}
