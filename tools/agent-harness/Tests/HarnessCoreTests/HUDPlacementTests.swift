import CoreGraphics
import XCTest
@testable import HarnessCore

final class HUDPlacementTests: XCTestCase {
    let content = HUDContent(window: CGSize(width: 320, height: 128), plate: CGSize(width: 112, height: 26), islandSpread: 28)

    func notched() -> HUDScreen {
        HUDScreen(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visible: CGRect(x: 0, y: 70, width: 1512, height: 950),
            safeTop: 32,
            auxLeft: 663.5,
            auxRight: 663.5,
            bar: 24
        )
    }

    func flat() -> HUDScreen {
        HUDScreen(
            frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440),
            visible: CGRect(x: -2560, y: 0, width: 2560, height: 1416),
            bar: 24
        )
    }

    func plate(_ placed: HUDPlaced) -> CGPoint {
        CGPoint(
            x: Double(placed.topLeft.x) + Double(content.window.width) / 2 + Double(placed.layout.center.x),
            y: Double(placed.topLeft.y) - Double(content.window.height) / 2 - Double(placed.layout.center.y)
        )
    }

    func testLiveTextHangsJustPastThePlateWhereverItSits() {
        let flat = HUDScreen(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 60, width: 1440, height: 816),
            bar: 24
        )
        func beside(_ placement: DotScopePlacement, _ screen: HUDScreen, _ bottom: Bool) -> (bottom: Bool, margin: Double) {
            let placed = HUDPlacement.place(placement, screen: screen, content: content, bottom: bottom)
            return HUDPlacement.besidePlate(placed, screen: screen, content: content, gap: 4)
        }
        func close(_ got: (bottom: Bool, margin: Double), _ want: (Bool, Double), line: UInt = #line) {
            XCTAssertEqual(got.bottom, want.0, line: line)
            XCTAssertEqual(got.margin, want.1, accuracy: 0.01, line: line)
        }
        let plateHeight = Double(content.plate.height)
        close(beside(.below, flat, false), (false, 24 + HUDPlacement.topOffset + plateHeight + 4))
        close(beside(.below, flat, true), (true, 60 + 24 + plateHeight + 4))
        close(beside(.menuBar, flat, true), (false, 24 - HUDPlacement.barInset + 4))
        let notched = notched()
        close(beside(.notch, notched, false), (false, notched.safeTop + 2 * HUDPlacement.islandPad + plateHeight + 4))
    }

    func testBelowHangs6PointsUnderTheMenuBarOrAboveTheDock() {
        var placed = HUDPlacement.place(.below, screen: flat(), content: content, bottom: false)
        XCTAssertEqual(plate(placed), CGPoint(x: -1280, y: 1416 - 6 - 13))
        XCTAssertFalse(placed.overMenuBar)
        XCTAssertEqual(placed.windowLevel, 25)
        XCTAssertEqual(placed.layout, HUDLayout())
        XCTAssertEqual(placed.topLeft, CGPoint(x: -1280 - 160, y: 1416 - 6 - 13 + 64))
        placed = HUDPlacement.place(.below, screen: notched(), content: content, bottom: true)
        XCTAssertEqual(plate(placed), CGPoint(x: 756, y: 70 + 24 + 13))
    }

    func testBelowClearsTheNotchWhenFullscreenHidesTheMenuBar() {
        var fullscreen = notched()
        fullscreen.visible = fullscreen.frame
        let placed = HUDPlacement.place(.below, screen: fullscreen, content: content, bottom: false)
        XCTAssertEqual(plate(placed).y, 982 - 32 - 6 - 13)
    }

    func testTheMenuBarCentresAFittedPlateInAFlatBar() {
        let placed = HUDPlacement.place(.menuBar, screen: flat(), content: content, bottom: true)
        XCTAssertEqual(plate(placed), CGPoint(x: -1280, y: 1440 - 12))
        XCTAssertEqual(placed.layout.fit, 18.0 / 26.0, accuracy: 1e-6)
        XCTAssertTrue(placed.overMenuBar)
        XCTAssertNil(placed.layout.island)
        XCTAssertEqual(placed.windowLevel, 26)
        XCTAssertEqual(placed.topLeft.y, 1440)
    }

    func testTheMenuBarSitsBesideANotch() {
        let placed = HUDPlacement.place(.menuBar, screen: notched(), content: content, bottom: false)
        XCTAssertTrue(placed.layout.anchorLeft)
        let point = plate(placed)
        XCTAssertEqual(point.x, 756 + 92.5 + 10)
        XCTAssertEqual(point.y, 982 - 16)
        let widest = Double(content.plate.width) * Double(placed.layout.fit)
        XCTAssertTrue(Double(placed.topLeft.x) < Double(point.x))
        XCTAssertTrue(Double(placed.topLeft.x) + 320 > Double(point.x) + widest + 10)
        XCTAssertEqual(Double(point.x) - Double(placed.topLeft.x), 20)
    }

    func testTheNotchGrowsAnIslandAndAFlatScreenUsesTheMenuBar() throws {
        let placed = HUDPlacement.place(.notch, screen: notched(), content: content, bottom: true)
        let island = try XCTUnwrap(placed.layout.island)
        XCTAssertEqual(island.notch, SIMD2<Float>(185, 32))
        XCTAssertEqual(island.top, -64)
        XCTAssertEqual(island.width, 241)
        XCTAssertEqual(island.plateWidth, 227)
        var wide = content
        wide.islandSpread = 500
        XCTAssertEqual(HUDPlacement.place(.notch, screen: notched(), content: wide, bottom: false).layout.island?.width, 318)
        XCTAssertEqual(plate(placed), CGPoint(x: 756, y: 982 - 32 - HUDPlacement.islandPad - 13))
        XCTAssertEqual(
            HUDPlacement.place(.notch, screen: flat(), content: content, bottom: false),
            HUDPlacement.place(.menuBar, screen: flat(), content: content, bottom: false)
        )
        let pretend = flat().pretendingNotch
        let notch = try XCTUnwrap(pretend.notch)
        XCTAssertEqual([notch.x, notch.width, notch.height], [-1280, 185, 24])
        XCTAssertEqual(notched().pretendingNotch, notched())
    }

    func testScreenMetricsFromTheAuxiliaryAreas() {
        let screen = HUDScreen(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visible: CGRect(x: 0, y: 0, width: 1512, height: 950),
            safeAreaTop: 32,
            auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
            statusBarThickness: 0,
            backingScale: 2
        )
        XCTAssertEqual(screen.notch, HUDNotch(x: 756, width: 185, height: 32))
        XCTAssertEqual(screen.barHeight, 32)
        XCTAssertEqual(screen.drawableSize(window: HUDContent.window), CGSize(width: 640, height: 256))
        XCTAssertEqual(flat().barHeight, 24)
    }
}

final class DictationIndicatorTests: XCTestCase {
    func run(_ model: inout DictationIndicatorModel, _ from: Double, _ seconds: Double) -> [DotFrame] {
        (0..<Int(seconds * 60)).map { n in
            model.step(now: from + Double(n) / 60, dt: 1.0 / 60.0, reduceMotion: false)
        }
    }

    func lit(_ frame: DotFrame) -> UInt64 {
        frame.dots.reduce(0) { $0 + UInt64($1.x) }
    }

    func testAnIslandSpreadsTheFieldAcrossItAtTheSameSpacing() {
        let tuning = DotScopeTuning()
        XCTAssertEqual(DictationIndicatorModel.fillIsland(tuning, nil), tuning)
        let island = HUDIsland(notch: SIMD2<Float>(185, 32), width: 241, top: -64)
        let filled = DictationIndicatorModel.fillIsland(tuning, island).clamped()
        XCTAssertEqual(filled.columns, 84)
        XCTAssertEqual(filled.rows, tuning.rows)
        XCTAssertEqual(filled.width, filled.processingWidth)
        XCTAssertEqual(filled.width, 226.2, accuracy: 1e-3)
        let side = (filled.width - (filled.columns - 1) * filled.spacing) / 2
        XCTAssertEqual(side, DictationIndicatorModel.fieldEdge(filled), accuracy: 1e-3)
        XCTAssertEqual(DictationIndicatorModel.fieldEdge(filled), 5.2, accuracy: 1e-3)
        XCTAssertTrue(filled.width <= island.plateWidth && island.plateWidth - filled.width < filled.spacing)
    }

    func testMeterHelperReportsRMSAndPeak() {
        XCTAssertEqual(DictationIndicatorEvent.meter(samples: [-0.5, 0.5]), .meter(average: 0.5, peak: 0.5))
        XCTAssertNil(DictationIndicatorEvent.meter(samples: []))
    }

    func testAHotMicrophoneStillMovesTheScope() {
        var model = DictationIndicatorModel(tuning: DotScopeTuning(), now: 0)
        model.handle(.started, now: 0, reduceMotion: false)
        var levels: [Float] = []
        for n in 0..<360 {
            let t = Float(n) / 60
            let db = -18 + 6 * sin(t * 4 * 2 * Float.pi)
            let rms = pow(10, db / 20)
            model.handle(.meter(average: rms, peak: min(rms * 3, 1)), now: Double(t), reduceMotion: false)
            _ = model.step(now: Double(t), dt: 1.0 / 60.0, reduceMotion: false)
            if t > 2 {
                levels.append(model.scope.level)
            }
        }
        let low = levels.min() ?? 0
        let high = levels.max() ?? 0
        XCTAssertGreaterThan(high - low, 0.35)
    }

    func testADictationRecordsProcessesFinishesAndSettles() throws {
        var model = DictationIndicatorModel(tuning: DotScopeTuning(), now: 0)
        model.handle(.started, now: 0, reduceMotion: false)
        model.handle(.demoVoice, now: 0, reduceMotion: false)
        let frame = try XCTUnwrap(run(&model, 0, 1).last)
        XCTAssertEqual(frame.dots.count, frame.columns * frame.rows)
        XCTAssertTrue(frame.dots.contains { $0.x > 30_000 })
        XCTAssertTrue(frame.pose.opacity > 0.98 && frame.pose.cool < 0.01)
        model.handle(.submitted(job: 1), now: 1, reduceMotion: false)
        model.handle(.jobCompleted(job: 1), now: 1, reduceMotion: false)
        _ = run(&model, 1, 0.15)
        XCTAssertEqual(model.stage, .processing)
        _ = run(&model, 1.15, 0.1)
        XCTAssertEqual(model.stage, .done)
        _ = run(&model, 1.25, 2)
        XCTAssertFalse(model.active)
    }

    func testProcessingThatRanLongEnoughFinishesAtOnce() {
        var model = DictationIndicatorModel(tuning: DotScopeTuning(), now: 0)
        model.handle(.started, now: 0, reduceMotion: false)
        model.handle(.submitted(job: 1), now: 0.5, reduceMotion: false)
        _ = run(&model, 0.5, 0.5)
        model.handle(.jobCompleted(job: 1), now: 1, reduceMotion: false)
        _ = run(&model, 1, 1.0 / 60.0)
        XCTAssertEqual(model.stage, .done)
    }

    func testAFailureTurnsCoralAndACancelJustFades() throws {
        var model = DictationIndicatorModel(tuning: DotScopeTuning(), now: 0)
        model.handle(.started, now: 0, reduceMotion: false)
        _ = run(&model, 0, 0.5)
        model.handle(.failed, now: 0.5, reduceMotion: false)
        let failed = run(&model, 0.5, 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(failed.last).pose.fail, 0.9)
        _ = run(&model, 1, 1.5)
        XCTAssertFalse(model.active)
        model.handle(.started, now: 3, reduceMotion: false)
        _ = run(&model, 3, 0.5)
        model.handle(.cancelled, now: 3.5, reduceMotion: false)
        let cancelled = run(&model, 3.5, 1.5)
        XCTAssertTrue(cancelled.allSatisfy { $0.pose.fail < 0.01 })
        XCTAssertTrue(lit(try XCTUnwrap(cancelled.last)) == 0 || !model.active)
        XCTAssertFalse(model.active)
    }

    func testUnknownJobsAreIgnoredAndRecordingBeatsPendingJobs() {
        XCTAssertEqual(DictationIndicatorPhase.active(capturing: true, pendingJobs: 0), .recording)
        XCTAssertEqual(DictationIndicatorPhase.active(capturing: true, pendingJobs: 2), .recording)
        XCTAssertEqual(DictationIndicatorPhase.active(capturing: false, pendingJobs: 2), .transcribing)
        XCTAssertNil(DictationIndicatorPhase.active(capturing: false, pendingJobs: 0))
        var model = DictationIndicatorModel(tuning: DotScopeTuning(), now: 0)
        model.handle(.started, now: 0, reduceMotion: false)
        model.handle(.submitted(job: 1), now: 0.5, reduceMotion: false)
        model.handle(.jobCompleted(job: 9), now: 0.6, reduceMotion: false)
        XCTAssertEqual(model.phase, .transcribing)
        model.handle(.started, now: 0.7, reduceMotion: false)
        model.handle(.jobCompleted(job: 1), now: 0.8, reduceMotion: false)
        XCTAssertEqual(model.phase, .recording)
        model.handle(.discarded, now: 0.9, reduceMotion: false)
        XCTAssertEqual(model.phase, .hidden)
    }
}
