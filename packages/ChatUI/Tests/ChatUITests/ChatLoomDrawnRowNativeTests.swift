import AppKit
import XCTest
import HostedRows
import TGUIKit
import LoomCore
import SwiftSignalKit
@testable import ChatUI

final class ChatLoomDrawnRowNativeTests: XCTestCase {
    private typealias Motion = ChatLoomDrawnRowMotion

    func testTheFocusFlashSamplesTheLegacyOverdampedSpringAndReversesIt() {
        XCTAssertEqual(Motion.springValue(0), 0, accuracy: 1e-9)
        XCTAssertLessThan(Motion.springValue(0.25), Motion.springValue(0.5))
        XCTAssertLessThan(Motion.springValue(0.5), 1)
        let frames = Motion.focusKeyframes()
        XCTAssertEqual(frames.values.count, frames.times.count)
        XCTAssertEqual(frames.values.count, 21)
        XCTAssertEqual(frames.times.first, 0)
        XCTAssertEqual(frames.times[10], 0.5, accuracy: 1e-9)
        XCTAssertEqual(frames.times.last, 1)
        XCTAssertEqual(frames.values.first ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(frames.values.last ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(frames.values[10], 0.5 * Motion.springValue(Motion.focusDuration), accuracy: 1e-9)
        XCTAssertEqual(Array(frames.values[0 ... 10]), Array(frames.values[10 ... 20].reversed()))
        XCTAssertEqual(frames.times, frames.times.sorted())
    }

    func testSwipeProgressUsesTheLegacyReplyThreshold() {
        XCTAssertEqual(Motion.replyThreshold, 100)
        XCTAssertEqual(Motion.revealActionInset, 4)
        XCTAssertEqual(Motion.controlSize, CGSize(width: 33, height: 33))
        XCTAssertEqual(Motion.swipeProgress(delta: 0), 0)
        XCTAssertEqual(Motion.swipeProgress(delta: 30), 0)
        XCTAssertEqual(Motion.swipeProgress(delta: -50), 0.5)
        XCTAssertEqual(Motion.swipeProgress(delta: -150), 1)
    }

    func testTheReplyArrowFollowsTheLegacyProgressCurves() {
        let start = Motion.arrow(progress: 0, succeeded: false)
        XCTAssertEqual(start, .init(scale: 0.65, foreground: 0, semi: 0, opacity: 1, ring: 0))
        let half = Motion.arrow(progress: 0.5, succeeded: false)
        XCTAssertEqual(half.foreground, 0.6, accuracy: 1e-9)
        XCTAssertEqual(half.scale, 0.65 + 0.6 * 0.35, accuracy: 1e-9)
        XCTAssertEqual(half.ring, 0.5)
        XCTAssertEqual(Motion.arrow(progress: 0.9, succeeded: false).foreground, 1)
        let after = Motion.arrow(progress: 0.4, succeeded: true)
        XCTAssertEqual(after, .init(scale: 0.4, foreground: 0.4, semi: 0.4, opacity: 0.4, ring: 0.4))
    }

    func testARevealTracksDeltaSuccessAndLeavesAfterCompletion() {
        let reveal = ChatLoomDrawnReveal(engine: nil, key: 7)
        XCTAssertNil(reveal.delta)
        reveal.initRevealState()
        XCTAssertEqual(reveal.delta, 0)
        reveal.moveReveal(delta: -40)
        XCTAssertEqual(reveal.delta, -40)
        XCTAssertFalse(reveal.succeeded)
        XCTAssertEqual(reveal.progress, 0.4, accuracy: 1e-9)
        reveal.moveReveal(delta: -120)
        XCTAssertTrue(reveal.succeeded)
        XCTAssertEqual(reveal.progress, 1)
        reveal.completeReveal(direction: .right(.success(delta: 120, controller: ViewController())))
        XCTAssertTrue(reveal.leaving)
        XCTAssertTrue(reveal.animated)
        XCTAssertEqual(reveal.delta, 0)
        reveal.completeReveal(direction: .right(.success(delta: 120, controller: ViewController())))
        XCTAssertTrue(reveal.leaving)
        reveal.moveReveal(delta: -10)
        XCTAssertFalse(reveal.leaving)
        XCTAssertFalse(reveal.succeeded)
        XCTAssertEqual(reveal.delta, -10)
        XCTAssertEqual(reveal.rightRevealWidth, 40)
    }

    func testSelectionRectsCoverTheSelectedGlyphsLineByLine() {
        let string = NSAttributedString(string: "Hello world, this wraps onto a second line", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let layout = TextViewLayout(string)
        layout.measure(width: 120)
        XCTAssertGreaterThan(layout.lines.count, 1)
        XCTAssertEqual(Motion.selectionRects(layout, size: layout.layoutSize), [])
        layout.selectedRange.range = NSRange(location: 0, length: 5)
        let first = Motion.selectionRects(layout, size: layout.layoutSize)
        XCTAssertEqual(first.count, 1)
        XCTAssertGreaterThan(first[0].width, 0)
        XCTAssertEqual(first[0].minX, layout.lines[0].frame.minX, accuracy: 0.5)
        layout.selectedRange.range = NSRange(location: 0, length: string.length)
        let all = Motion.selectionRects(layout, size: layout.layoutSize)
        XCTAssertEqual(all.count, layout.lines.count)
        XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.minY < $1.minY })
    }

    func testTheNativeSwitchStopsPromotionAndAssistiveHosting() {
        let interaction = ChatLoomDrawnRowInteraction()
        interaction.hold([3], .pointer)
        XCTAssertTrue(interaction.hosts(3))
        interaction.native = ChatLoomDrawnRowNative()
        XCTAssertFalse(interaction.hosts(3))
        XCTAssertFalse(interaction.hosts(4))
    }

    func testAnIdleEngineHasNoRevealOrOffset() {
        let native = ChatLoomDrawnRowNative()
        XCTAssertEqual(native.offset(for: 3), 0)
        XCTAssertNil(native.revealOffset(for: 3))
        XCTAssertFalse(native.hasActiveReveal)
        XCTAssertFalse(native.isMenuOpen)
    }

    func testTimingCurvesMatchCoreAnimationControlPoints() {
        XCTAssertEqual(Motion.easeOut(0), 0, accuracy: 1e-6)
        XCTAssertEqual(Motion.easeOut(1), 1, accuracy: 1e-6)
        XCTAssertEqual(Motion.easeInEaseOut(0.5), 0.5, accuracy: 1e-4)
        XCTAssertGreaterThan(Motion.easeOut(0.25), 0.25)
        XCTAssertLessThan(Motion.easeInEaseOut(0.25), 0.25)
    }

    func testTheSuccessShapesFollowTheLegacyLayerAnimations() {
        let start = Motion.success(at: 0)
        XCTAssertEqual(start.ring?.outer ?? 0, 17.5, accuracy: 1e-6)
        XCTAssertEqual(start.ring?.inner ?? 0, 15.5, accuracy: 1e-6)
        XCTAssertEqual(start.ring?.alpha ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(start.fill.outer, 17.5, accuracy: 1e-6)
        XCTAssertEqual(start.fill.inner, 15.5, accuracy: 1e-6)
        XCTAssertEqual(start.scale ?? 0, 1, accuracy: 1e-6)

        let peak = Motion.success(at: 0.2)
        XCTAssertEqual(peak.scale ?? 0, 1.1, accuracy: 1e-6)
        XCTAssertNotNil(peak.ring)
        let expected = 16.5 + 18.5 * Motion.springValue(0.2 * 0.5 / 0.3)
        let peakWidth = 2 * (1 - 0.2 / 0.3)
        XCTAssertEqual(Double(peak.ring?.outer ?? 0), expected + peakWidth / 2, accuracy: 1e-6)

        let done = Motion.success(at: nil)
        XCTAssertNil(done.ring)
        XCTAssertNil(done.scale)
        XCTAssertEqual(done.fill.outer, 16.5, accuracy: 1e-6)
        XCTAssertEqual(done.fill.inner, 0)
    }

    func testAnnulusPathsKeepTheLegacyProgressLayerBox() {
        let disc = Motion.annulusPath(outer: 16.5, inner: 0)
        XCTAssertTrue(disc.hasPrefix("M0 0 L0 0 M73.000 73.000 L73.000 73.000 "))
        XCTAssertEqual(disc.components(separatedBy: "Z").count, 2)
        let ring = Motion.annulusPath(outer: 17.5, inner: 15.5)
        XCTAssertEqual(ring.components(separatedBy: "Z").count, 3)
        XCTAssertTrue(ring.contains("M36.500 19.000 "))
    }

    func testAQuoteRangeIsKeptOnlyWhenItStillMatchesTheText() {
        let layout = TextViewLayout(NSAttributedString(string: "alpha beta gamma beta", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        layout.measure(width: 300)
        XCTAssertEqual(ChatLoomDrawnRowNative.quoteRange(in: layout, text: "beta", range: NSRange(location: 17, length: 4)), NSRange(location: 17, length: 4))
        XCTAssertEqual(ChatLoomDrawnRowNative.quoteRange(in: layout, text: "beta", range: NSRange(location: 0, length: 4)), NSRange(location: 6, length: 4))
        XCTAssertNil(ChatLoomDrawnRowNative.quoteRange(in: layout, text: "delta", range: nil))
    }

    func testARevealFreezesItsProgressWhileLeaving() {
        let reveal = ChatLoomDrawnReveal(engine: nil, key: 1)
        reveal.initRevealState()
        reveal.moveReveal(delta: -120)
        XCTAssertNotNil(reveal.successStart)
        XCTAssertNotNil(reveal.successPhase())
        reveal.completeReveal(direction: .right(.success(delta: 120, controller: ViewController())))
        XCTAssertEqual(reveal.progress, 1)
        XCTAssertNil(reveal.successPhase(at: CACurrentMediaTime() + 1))
    }

    func testForcePressRequiresTheOriginalRealizedRowAndGeometry() {
        typealias Row = ChatLoomDrawnRowNative.ForceRow
        let frame = CGRect(x: 0, y: 120, width: 400, height: 80)
        var original: HostedRowItem? = HostedRowItem(frame.size, stableId: 11)
        let replacement = HostedRowItem(frame.size, stableId: 11)
        let adjacent = HostedRowItem(frame.size, stableId: 12)
        let press = Row(key: 11, item: original, frame: frame, offset: 0)

        XCTAssertTrue(press.matches(Row(key: 11, item: original, frame: frame, offset: 0)))
        XCTAssertFalse(press.matches(Row(key: 12, item: adjacent, frame: frame, offset: 0)))
        XCTAssertFalse(press.matches(Row(key: 11, item: replacement, frame: frame, offset: 0)))
        XCTAssertFalse(press.matches(Row(key: 11, item: original, frame: frame.offsetBy(dx: 0, dy: 80), offset: 0)))
        XCTAssertFalse(press.matches(Row(key: 11, item: original, frame: frame, offset: 30)))
        original = nil
        XCTAssertNil(press.item)
    }

    func testDelayedPointerMenuDropsMovedAndRetiredRows() {
        typealias Row = ChatLoomDrawnRowNative.ForceRow
        typealias Request = ChatLoomDrawnRowNative.MenuRequest
        let frame = CGRect(x: 0, y: 100, width: 400, height: 50)
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 400)
        let item = HostedRowItem(frame.size, stableId: 11)
        let replacement = HostedRowItem(frame.size, stableId: 11)
        let original = Row(key: 11, item: item, frame: frame, offset: 0)
        let moved = Row(key: 11, item: item, frame: frame.offsetBy(dx: 0, dy: 55), offset: 0)
        let revealed = Row(key: 11, item: item, frame: frame, offset: 30)
        let replaced = Row(key: 11, item: replacement, frame: frame, offset: 0)
        let hidden = Row(key: 11, item: item, frame: frame.offsetBy(dx: 0, dy: 400), offset: 0)
        let point = CGPoint(x: frame.midX, y: frame.midY)

        for (current, shouldDeliver) in [(original, true), (moved, false), (revealed, false), (replaced, false), (hidden, false), (nil, false)] as [(Row?, Bool)] {
            let request = Request(row: original, window: nil, pointer: (point, point))
            let delayed = ValuePipe<Window?>()
            var delivered = false
            let disposable = ChatLoomDrawnRowNative.rowMenuSources(.single([]), addition: delayed.signal(), side: .single(nil)).start(next: { _ in
                delivered = request.accepts(current, visibleRect: viewport)
            })
            XCTAssertFalse(delivered)
            delayed.putNext(nil)
            XCTAssertEqual(delivered, shouldDeliver)
            disposable.dispose()
        }

        let accessibility = Request(row: original, window: nil, pointer: nil)
        XCTAssertTrue(accessibility.accepts(moved, visibleRect: viewport))
        XCTAssertFalse(accessibility.accepts(replaced, visibleRect: viewport))
        XCTAssertFalse(accessibility.accepts(hidden, visibleRect: viewport))
        XCTAssertFalse(accessibility.accepts(nil, visibleRect: viewport))
    }

    func testTheRowMenuAcceptsSideProvidersThatCompleteWithoutAValue() {
        var replies = 0
        let disposable = ChatLoomDrawnRowNative.rowMenuSources(.single([]), addition: .complete(), side: .complete()).start(next: { _, top, side in
            XCTAssertNil(top)
            XCTAssertNil(side)
            replies += 1
        })
        XCTAssertEqual(replies, 1)
        disposable.dispose()
    }

    func testTheRowMenuTakesOneValueFromEachSourceAndIgnoresLaterSideWindows() {
        let addition = ValuePipe<Window?>()
        let side = ValuePipe<Window?>()
        var emissions = 0
        var completed = false
        let disposable = ChatLoomDrawnRowNative.rowMenuSources(.single([]), addition: addition.signal(), side: side.signal()).start(next: { _ in
            emissions += 1
        }, completed: {
            completed = true
        })
        addition.putNext(nil)
        XCTAssertEqual(emissions, 0)
        side.putNext(nil)
        XCTAssertEqual(emissions, 1)
        XCTAssertTrue(completed)
        addition.putNext(nil)
        side.putNext(nil)
        XCTAssertEqual(emissions, 1)
        disposable.dispose()
    }
}
