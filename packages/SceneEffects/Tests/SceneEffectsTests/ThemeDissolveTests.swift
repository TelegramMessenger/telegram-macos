import InputDataUI
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest
@testable import SceneEffects

final class ThemeDissolveTests: XCTestCase {
    func testChatStyleSelectsTheSweepDirectionInEitherPalette() throws {
        let (window, view) = try dissolveWindow(), image = try dissolveImage(16, 16)
        for dark in [false, true] {
            for bubbled: Bool? in [true, false, nil] {
                let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: dark, bubbled: bubbled, radial: false))
                XCTAssertEqual(run.host.value(of: "mirrored"), .bool(bubbled ?? !dark))
            }
        }
    }

    func testTheOverlayHoldsTheSnapshotOverTheWindowThroughAStallUntilTheEffectShowsThenDissolvesAndLeaves() throws {
        let (window, view) = try dissolveWindow(size: CGSize(width: 64, height: 48))
        defer { ThemeDissolve.cancel(in: window) }
        window.orderFront(nil)
        let image = try dissolveImage(Int(64 * window.backingScaleFactor), Int(48 * window.backingScaleFactor))
        let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: true, bubbled: nil, radial: false))
        run.attach(to: view, in: window)
        XCTAssertTrue(run.host.layer.superlayer === view.layer)
        XCTAssertEqual(run.host.layer.frame, view.bounds)
        XCTAssertGreaterThanOrEqual(run.host.layer.zPosition, 10_000)
        XCTAssertEqual(run.host.value(of: "covered"), .bool(true))
        XCTAssertNotNil(run.host.element(id: "effect"))
        XCTAssertNotNil(run.host.element(id: "still"))
        run.reveal()
        Thread.sleep(forTimeInterval: ThemeDissolveRun.longestWait + 0.2)
        let shown = Date(timeIntervalSinceNow: ThemeDissolveRun.longestWait)
        while run.host.value(of: "covered") == .bool(true), Date() < shown { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(run.host.value(of: "covered"), .bool(false))
        XCTAssertEqual(run.host.value(of: "fading"), .bool(false))
        let deadline = Date(timeIntervalSinceNow: 3)
        while run.host.layer.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(run.host.layer.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }

    func testOverlaysOfRapidTogglesLeaveAndReduceMotionEndsTheRun() throws {
        let (window, view) = try dissolveWindow(), image = try dissolveImage(16, 16)
        defer { ThemeDissolve.cancel(in: window) }
        func attach(_ bubbled: Bool) throws -> ThemeDissolveRun {
            let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: false, bubbled: bubbled, radial: false))
            run.attach(to: view, in: window)
            return run
        }
        for bubbled in [true, false, true, false] {
            let run = try attach(bubbled)
            XCTAssertEqual(view.layer?.sublayers?.count, 1)
            XCTAssertTrue(view.layer?.sublayers?.first === run.host.layer)
            XCTAssertTrue(ThemeDissolve.cancel(in: window))
            XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
        }
        let interrupted = try attach(false)
        interrupted.displayOptionsChanged(reduceMotion: false)
        XCTAssertTrue(interrupted.host.layer.superlayer === view.layer)
        interrupted.displayOptionsChanged(reduceMotion: true)
        XCTAssertNil(interrupted.host.layer.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }

    #if !canImport(AppKit)
    private func shownWindow() throws -> (window: PortableWindow, view: LoomHostView) {
        let (window, view) = try dissolveWindow(size: CGSize(width: 64, height: 48))
        addTeardownBlock { ThemeDissolve.cancel(in: window) }
        view.background = PlatformColor(0xff0000).cgColor
        window.makeKeyAndOrderFront(nil)
        return (window, view)
    }

    private func wait(_ seconds: Double, until isDone: () -> Bool = { false }) {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !isDone(), Date() < limit {
            LoomHostMotion.advance(to: LoomHostMotion.now())
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    func testOnlyAnAnimatedChangeOfAShownWindowDissolvesAndTheNextOneEndsIt() throws {
        let (window, view) = try shownWindow()
        func prepare(animated: Bool = true) -> (() -> Void)? { ThemeDissolve.prepare(in: window, animated: animated, intoDark: true, bubbled: nil) }
        XCTAssertNil(prepare(animated: false))
        LoomSkinHost.tokens["themeDissolve"] = 0
        XCTAssertNil(prepare())
        LoomSkinHost.tokens["themeDissolve"] = nil
        window.orderOut(nil)
        XCTAssertNil(prepare())
        window.makeKeyAndOrderFront(nil)
        let reveal = try XCTUnwrap(prepare())
        XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
        reveal()
        XCTAssertEqual(view.layer?.sublayers?.count, 1)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertNil(prepare())
        XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
        XCTAssertNotNil(prepare())
    }

    func testWithoutTheEffectTheOldColorsFadeOverTheWindow() throws {
        let (window, view) = try shownWindow()
        LoomView.makeSurface = nil
        try XCTUnwrap(ThemeDissolve.prepare(in: window, animated: true, intoDark: true, bubbled: nil))()
        let cover = try XCTUnwrap(view.subviews.last)
        XCTAssertEqual(cover.frame, view.bounds)
        XCTAssertNotNil(cover.layer?.contents)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        wait(3) { view.subviews.isEmpty }
        XCTAssertTrue(view.subviews.isEmpty)
    }

    func testTheSignInScreenStaysOverTheWindowUntilTheAccountIsShown() throws {
        let (window, view) = try shownWindow(), dissolve = SignInDissolve()
        dissolve.accountShown()
        dissolve.begin(in: window, showsAccount: false)
        wait(0.3)
        XCTAssertEqual(view.layer?.sublayers?.count, 1)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        dissolve.accountShown()
        wait(0.3)
        XCTAssertTrue(ThemeDissolve.cancel(in: window))
        XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
        dissolve.begin(in: window, showsAccount: true)
        wait(0.3)
        XCTAssertTrue(ThemeDissolve.cancel(in: window))
        dissolve.begin(in: window, showsAccount: false)
        dissolve.begin(in: window, showsAccount: false)
        XCTAssertTrue(ThemeDissolve.cancel(in: window))
        XCTAssertEqual(view.layer?.sublayers?.count, 1)
    }

    func testTheSignInScreenLeavesAfterFourSecondsWithoutAnAccount() throws {
        let (window, view) = try shownWindow(), dissolve = SignInDissolve()
        dissolve.begin(in: window, showsAccount: false)
        wait(3.5)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        XCTAssertEqual(view.layer?.sublayers?.count, 1)
        wait(1)
        XCTAssertTrue(ThemeDissolve.cancel(in: window))
        XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
    }
    #endif
}
