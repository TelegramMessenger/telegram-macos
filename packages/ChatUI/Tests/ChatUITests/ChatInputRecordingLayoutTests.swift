import XCTest
import Cocoa
@testable import ChatUI

final class ChatInputRecordingLayoutTests: XCTestCase {
    func testRecordingFrameUsesTheCurrentContentOriginWidthAndTranscriptionHeight() {
        let firstContent = NSRect(x: 0, y: 132, width: 600, height: 40)
        let firstFrame = ChatInputDocumentLayout.recordingFrame(content: firstContent, height: 40)
        XCTAssertEqual(firstFrame, NSRect(x: 12, y: 132, width: 576, height: 40))
        XCTAssertEqual(ChatInputDocumentLayout.container(firstFrame, height: 172), NSRect(x: 12, y: 0, width: 576, height: 40))

        let resizedContent = NSRect(x: 0, y: 132, width: 480, height: 40)
        XCTAssertEqual(ChatInputDocumentLayout.recordingFrame(content: resizedContent, height: 40), NSRect(x: 12, y: 132, width: 456, height: 40))

        let transcribingContent = NSRect(x: 0, y: 132, width: 480, height: 96)
        let transcribingFrame = ChatInputDocumentLayout.recordingFrame(content: transcribingContent, height: transcribingContent.height)
        XCTAssertEqual(transcribingFrame, NSRect(x: 12, y: 132, width: 456, height: 96))
        XCTAssertEqual(ChatInputDocumentLayout.container(transcribingFrame, height: 228), NSRect(x: 12, y: 0, width: 456, height: 96))
    }

    func testRecordingBarFillsThePanelBottomUntilPaused() {
        let inset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 52)
        let recording = ChatInputRecordingLayout(size: NSMakeSize(400, 40), glassInset: inset, isPaused: false, isTranscribing: false, sendCenterX: 368)
        XCTAssertNil(recording.deleteFrame)
        XCTAssertEqual(recording.glassFrame, NSMakeRect(0, 0, 348, 40))
        XCTAssertNil(recording.trimFrame)

        let paused = ChatInputRecordingLayout(size: NSMakeSize(400, 40), glassInset: inset, isPaused: true, isTranscribing: false, sendCenterX: 368)
        XCTAssertEqual(paused.deleteFrame, NSMakeRect(0, 0, 40, 40))
        XCTAssertEqual(paused.glassFrame, NSMakeRect(50, 0, 368 - 20 - 10 - 50, 40))
        XCTAssertEqual(paused.trimFrame, paused.glassFrame.insetBy(dx: 3, dy: 3))
    }

    func testDescriptionNeverOverlapsTheTimer() {
        let timerWidth: CGFloat = 56
        let timerEnd = ChatInputRecordingLayout.timerLeading + timerWidth
        for glassWidth in stride(from: CGFloat(200), through: 900, by: 10) {
            let width = ChatInputRecordingLayout.descriptionWidth(layoutWidth: glassWidth, isTranscribing: false, timerWidth: timerWidth)
            for textWidth in [CGFloat(60), 190, 400] {
                let measured = min(textWidth, width)
                let x = ChatInputRecordingLayout.descriptionX(barMinX: 0, glassWidth: glassWidth, statusWidth: 20, descWidth: measured, timerWidth: timerWidth, scale: 2)
                XCTAssertGreaterThan(x, timerEnd, "glass \(glassWidth) text \(textWidth)")
                XCTAssertLessThanOrEqual(x + measured, glassWidth - ChatInputRecordingLayout.descriptionTrailingInset, "glass \(glassWidth) text \(textWidth)")
            }
        }
    }

    func testDescriptionKeepsReleaseCenteringWhenItFits() {
        let centered = ChatInputRecordingLayout.descriptionX(barMinX: 0, glassWidth: 700, statusWidth: 20, descWidth: 190, scale: 2)
        let withTimer = ChatInputRecordingLayout.descriptionX(barMinX: 0, glassWidth: 700, statusWidth: 20, descWidth: 190, timerWidth: 56, scale: 2)
        XCTAssertEqual(centered, withTimer)
        XCTAssertEqual(ChatInputRecordingLayout.descriptionWidth(layoutWidth: 700, isTranscribing: false, timerWidth: 56), 568)
    }

    func testTranscribingGlassGrowsToThePanelHeight() {
        let layout = ChatInputRecordingLayout(size: NSMakeSize(400, 96), glassInset: NSEdgeInsetsZero, isPaused: false, isTranscribing: true, sendCenterX: 380)
        XCTAssertEqual(layout.deleteFrame, NSMakeRect(0, 56, 40, 40))
        XCTAssertEqual(layout.glassFrame, NSMakeRect(50, 0, 350, 96))
    }

    func testFloatingStackFollowsTheLegacyOrder() {
        let unlocked = ChatInputRecordingFloatingLayout.stack(state: .voice, isTranscribing: false, canPause: true, canTranscribe: true, lockness: 0.5)
        XCTAssertEqual(unlocked.map(\.control), [.lock])
        XCTAssertEqual(unlocked.first?.height, 45)
        let fixed = ChatInputRecordingFloatingLayout.stack(state: .fixed, isTranscribing: false, canPause: true, canTranscribe: true, lockness: 0)
        XCTAssertEqual(fixed.map(\.control), [.pause, .once, .transcribe])
        XCTAssertTrue(ChatInputRecordingFloatingLayout.stack(state: .fixed, isTranscribing: true, canPause: true, canTranscribe: true, lockness: 0).isEmpty)
        let frames = ChatInputRecordingFloatingLayout.frames(center: NSMakePoint(100, 100), anchorTop: nil, stack: fixed)
        XCTAssertEqual(frames.map(\.frame), [NSMakeRect(80, 140, 40, 40), NSMakeRect(80, 190, 40, 40), NSMakeRect(80, 240, 40, 40)])
        XCTAssertEqual(ChatInputRecordingFloatingLayout.overlayFrame(center: NSMakePoint(100, 100), dragX: 6, dragY: 3), NSMakeRect(44, 53, 100, 100))
    }

    func testDragLocksPastTheThresholdAndTranscribesLeftwards() {
        XCTAssertEqual(ChatInputRecordingDrag.evaluate(dx: 0, dy: 111, canTranscribe: false, transcribeProgress: 0), .lock(transcribeProgress: nil))
        XCTAssertEqual(ChatInputRecordingDrag.evaluate(dx: 110, dy: 0, canTranscribe: true, transcribeProgress: 0), .transcribe)
        XCTAssertEqual(ChatInputRecordingDrag.evaluate(dx: 0, dy: 55, canTranscribe: false, transcribeProgress: 0), .update(lockness: 0.5, dragOffset: 16.5, transcribeProgress: nil))
        XCTAssertEqual(ChatInputRecordingDrag.evaluate(dx: 55, dy: 11, canTranscribe: true, transcribeProgress: 0), .update(lockness: 0.05, dragOffset: 3.3, transcribeProgress: 0.5))
    }

    func testPausedRecordingSendsOnlyInsideTheVisibleCircle() {
        let frame = ChatInputRecordingFloatingLayout.overlayFrame(center: NSMakePoint(100, 100), dragX: 6, dragY: 3)
        let center = NSMakePoint(frame.midX, frame.midY)
        let edge = NSMakePoint(center.x + 20, center.y)
        let outside = NSMakePoint(center.x + 20.5, center.y)
        let corner = NSMakePoint(center.x + 15, center.y + 15)
        let outsideOverlay = NSMakePoint(center.x + 60, center.y)

        XCTAssertTrue(ChatInputRecordingFloatingLayout.containsSendPoint(center, overlay: frame, isPaused: true))
        XCTAssertTrue(ChatInputRecordingFloatingLayout.containsSendPoint(edge, overlay: frame, isPaused: true))
        XCTAssertFalse(ChatInputRecordingFloatingLayout.containsSendPoint(outside, overlay: frame, isPaused: true))
        XCTAssertFalse(ChatInputRecordingFloatingLayout.containsSendPoint(corner, overlay: frame, isPaused: true))
        XCTAssertTrue(ChatInputRecordingFloatingLayout.containsSendPoint(outside, overlay: frame, isPaused: false))
        XCTAssertTrue(ChatInputRecordingFloatingLayout.containsSendPoint(corner, overlay: frame, isPaused: false))
        XCTAssertFalse(ChatInputRecordingFloatingLayout.containsSendPoint(outsideOverlay, overlay: frame, isPaused: false))
    }

    func testTrimDragKeepsTheMinimumDuration() {
        let width: CGFloat = 232
        let range = 0.0 ..< 10.0
        let minimum = RecordingTrimGeometry.minimumDuration(duration: 10, width: width)
        XCTAssertEqual(minimum, 2.8, accuracy: 1e-9)
        let start = RecordingTrimGeometry.dragged(range, dx: 1000, isEnd: false, duration: 10, width: width)
        XCTAssertEqual(start?.lowerBound ?? 0, 10 - minimum, accuracy: 1e-9)
        let end = RecordingTrimGeometry.dragged(range, dx: -40, isEnd: true, duration: 10, width: width)
        XCTAssertEqual(end?.upperBound ?? 0, 8, accuracy: 1e-9)
        XCTAssertNil(RecordingTrimGeometry.dragged(range, dx: 10, isEnd: true, duration: 0, width: width))
    }

    func testSeekValueClampsToTheTrimRange() {
        let range = 2.0 ..< 8.0
        XCTAssertEqual(RecordingTrimGeometry.value(forX: 0, range: range, duration: 10, width: 232, scale: 2), 2)
        XCTAssertEqual(RecordingTrimGeometry.value(forX: 232, range: range, duration: 10, width: 232, scale: 2), 8)
        XCTAssertEqual(RecordingTrimGeometry.value(forX: 116, range: range, duration: 10, width: 232, scale: 2), 5, accuracy: 1e-9)
    }

    func testPlayPillCollapsesWhenTheGapIsNarrow() {
        let wide = RecordingTrimGeometry.pill(gap: 200, leftX: 16, height: 34, icon: NSMakeSize(12, 12), text: NSMakeSize(30, 16), isVideo: false, scale: 2)
        XCTAssertFalse(wide.collapsed)
        XCTAssertEqual(wide.frame.width, 63)
        let narrow = RecordingTrimGeometry.pill(gap: 60, leftX: 16, height: 34, icon: NSMakeSize(12, 12), text: NSMakeSize(30, 16), isVideo: false, scale: 2)
        XCTAssertTrue(narrow.collapsed)
        XCTAssertEqual(narrow.frame.width, 27)
        XCTAssertTrue(RecordingTrimGeometry.pill(gap: 20, leftX: 16, height: 34, icon: NSMakeSize(12, 12), text: NSMakeSize(30, 16), isVideo: false, scale: 2).hidden)
    }

    func testActionChipsSitAboveTheField() {
        XCTAssertEqual(ChatActionChipsLoom.frame(field: NSMakeRect(60, 100, 300, 40)), NSMakeRect(60, 60, 300, 34))
    }
}
