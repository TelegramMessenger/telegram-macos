import Foundation
import XCTest
@testable import VideoTrimCore

final class VideoTrimModelTests: XCTestCase {
    private func model(trimStart: Double = 0, trimEnd: Double = 10, position: Double = 0, duration: Double = 10, width: CGFloat = 400) -> VideoTrimModel {
        var model = VideoTrimModel()
        model.width = width
        model.update(duration: duration, trimStart: trimStart, trimEnd: trimEnd, position: position)
        return model
    }

    func testThumbnailRequestFitsTheStripAndUsesTheDisplayScale() throws {
        let landscape = try XCTUnwrap(model().thumbnailRequest(displaySize: CGSize(width: 1920, height: 1080), scale: 2))
        XCTAssertEqual(landscape.size, CGSize(width: 72, height: 40))
        XCTAssertEqual(landscape.pixels, CGSize(width: 144, height: 80))
        XCTAssertEqual(landscape.count, 6)
        let portrait = CGSize(width: 1, height: 4)
        XCTAssertEqual(model().thumbnailRequest(displaySize: portrait, scale: 1)?.size.width, 20)
        let wide = try XCTUnwrap(model(width: 2048).thumbnailRequest(displaySize: portrait, scale: 1))
        XCTAssertEqual(wide.size.width, 32)
        XCTAssertEqual(wide.count, 64)
    }

    func testThumbnailRequestRejectsInvalidOrOversizedFrames() {
        let square = CGSize(width: 1, height: 1)
        XCTAssertNil(model(width: 1).thumbnailRequest(displaySize: square, scale: 1))
        XCTAssertNil(model().thumbnailRequest(displaySize: .zero, scale: 1))
        XCTAssertNil(model().thumbnailRequest(displaySize: square, scale: .nan))
        XCTAssertNil(model().thumbnailRequest(displaySize: CGSize(width: 52, height: 1), scale: 2))
    }

    private func seekTime(_ effects: [VideoTrimModel.Effect]) -> Double? {
        for effect in effects {
            if case let .seek(time) = effect {
                return time
            }
        }
        return nil
    }

    private func trim(_ effects: [VideoTrimModel.Effect]) -> (start: Double, end: Double, isRight: Bool)? {
        for effect in effects {
            if case let .trim(start, end, isRight) = effect {
                return (start, end, isRight)
            }
        }
        return nil
    }

    func testMappingBetweenTimeAndPoints() {
        let model = self.model()
        XCTAssertEqual(model.timelineRect, CGRect(x: 12, y: 4, width: 376, height: 40))
        XCTAssertEqual(model.x(for: 0), 12, accuracy: 0.0001)
        XCTAssertEqual(model.x(for: 5), 200, accuracy: 0.0001)
        XCTAssertEqual(model.x(for: 10), 388, accuracy: 0.0001)
        XCTAssertEqual(model.x(for: 50), 388, accuracy: 0.0001)
        XCTAssertEqual(model.value(for: 200), 5, accuracy: 0.0001)
        XCTAssertEqual(model.value(for: -50), 0)
        XCTAssertEqual(model.value(for: 1000), 10, accuracy: 0.0001)
    }

    func testEmptyDurationMapsToTheStart() {
        let model = self.model(trimEnd: 0, duration: 0)
        XCTAssertEqual(model.x(for: 3), 12)
    }

    func testCollapsedStripIsFourPointsShorter() {
        var model = self.model()
        XCTAssertEqual(model.stripRect, CGRect(x: 0, y: 4, width: 400, height: 40))
        model.isCollapsedTrack = true
        XCTAssertEqual(model.stripRect, CGRect(x: 0, y: 2, width: 400, height: 44))
    }

    func testPressOnTheStripSeeksAndDragFollowsThePointer() throws {
        var model = self.model()
        let press = model.press(x: 200)
        XCTAssertEqual(press.first, .beginSeeking)
        XCTAssertEqual(try XCTUnwrap(seekTime(press)), 5, accuracy: 0.0001)
        let moved = model.move(dx: 20)
        XCTAssertEqual(try XCTUnwrap(seekTime(moved)), 5.5319, accuracy: 0.001)
        XCTAssertEqual(model.position, 5.5319, accuracy: 0.001)
        XCTAssertEqual(model.release(x: 220), [.endSeeking])
        XCTAssertNil(model.drag)
    }

    func testSeekIsClampedToTheTrimmedRange() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        _ = model.press(x: 200)
        XCTAssertEqual(try XCTUnwrap(seekTime(model.move(dx: 500))), 8, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(seekTime(model.move(dx: -500))), 2, accuracy: 0.0001)
    }

    func testPressOutsideEverythingDoesNothing() {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        XCTAssertTrue(model.press(x: 30).isEmpty)
        XCTAssertNil(model.drag)
    }

    func testLeftHandleDragTrimsTheStart() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        XCTAssertEqual(model.press(x: 80), [.beginTrimming])
        XCTAssertEqual(model.drag, .left(value: 2))
        let effects = model.move(dx: 37.6)
        let result = try XCTUnwrap(trim(effects))
        XCTAssertEqual(result.start, 3, accuracy: 0.0001)
        XCTAssertEqual(result.end, 8)
        XCTAssertFalse(result.isRight)
    }

    func testLeftHandleKeepsTheMinimumDuration() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        _ = model.press(x: 80)
        let result = try XCTUnwrap(trim(model.move(dx: 1000)))
        XCTAssertEqual(result.start, 7, accuracy: 0.0001)
        let before = try XCTUnwrap(trim(model.move(dx: -1000)))
        XCTAssertEqual(before.start, 0, accuracy: 0.0001)
    }

    func testMaximumDurationLimitsTheLeftHandle() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        model.maximumDuration = 4
        _ = model.press(x: 80)
        let result = try XCTUnwrap(trim(model.move(dx: -1000)))
        XCTAssertEqual(result.start, 4, accuracy: 0.0001)
    }

    func testRightHandleDragTrimsTheEnd() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        XCTAssertEqual(model.press(x: 314), [.beginTrimming])
        XCTAssertEqual(model.drag, .right(value: 8))
        let result = try XCTUnwrap(trim(model.move(dx: -37.6)))
        XCTAssertEqual(result.end, 7, accuracy: 0.0001)
        XCTAssertTrue(result.isRight)
        let lowest = try XCTUnwrap(trim(model.move(dx: -1000)))
        XCTAssertEqual(lowest.end, 3, accuracy: 0.0001)
    }

    func testReleaseSnapsTheStartToTheBeginning() throws {
        var model = self.model()
        XCTAssertEqual(model.press(x: 6), [.beginTrimming])
        _ = model.move(dx: 2)
        XCTAssertGreaterThan(model.trimStart, 0)
        let effects = model.release(x: 8)
        let result = try XCTUnwrap(trim(effects))
        XCTAssertEqual(result.start, 0)
        XCTAssertEqual(effects.last, .endTrimming)
        XCTAssertEqual(model.trimStart, 0)
    }

    func testReleaseDoesNotSnapFarFromTheBeginning() {
        var model = self.model()
        _ = model.press(x: 6)
        _ = model.move(dx: 6)
        let effects = model.release(x: 12)
        XCTAssertNil(trim(effects))
        XCTAssertEqual(effects, [.endTrimming])
        XCTAssertGreaterThan(model.trimStart, 0.1)
    }

    func testReleaseSnapsTheEndToTheDuration() throws {
        var model = self.model()
        XCTAssertEqual(model.press(x: 392), [.beginTrimming])
        _ = model.move(dx: -2)
        XCTAssertLessThan(model.trimEnd, 10)
        let effects = model.release(x: 390)
        let result = try XCTUnwrap(trim(effects))
        XCTAssertEqual(result.end, 10)
        XCTAssertTrue(result.isRight)
        XCTAssertEqual(model.trimEnd, 10)
    }

    func testStoryTrimmingMovesTheWholeRangeAfterTheThreshold() throws {
        var model = self.model(trimStart: 0, trimEnd: 4, position: 0)
        model.usesStoryTrimming = true
        model.maximumDuration = 4
        model.minimumDuration = 0.5
        XCTAssertTrue(model.press(x: 100).isEmpty)
        XCTAssertEqual(model.drag, .pendingRange(start: 0, end: 4))
        XCTAssertTrue(model.move(dx: 2).isEmpty)
        let effects = model.move(dx: 10)
        XCTAssertEqual(effects.first, .beginTrimming)
        let result = try XCTUnwrap(trim(effects))
        XCTAssertEqual(result.start, 0.2660, accuracy: 0.001)
        XCTAssertEqual(result.end - result.start, 4, accuracy: 0.0001)
        XCTAssertEqual(model.release(x: 110), [.endTrimming])
    }

    func testStoryRangeStaysInsideTheDuration() throws {
        var model = self.model(trimStart: 0, trimEnd: 4, position: 0)
        model.usesStoryTrimming = true
        model.maximumDuration = 4
        _ = model.press(x: 100)
        _ = model.move(dx: 4)
        let result = try XCTUnwrap(trim(model.move(dx: 5000)))
        XCTAssertEqual(result.start, 6, accuracy: 0.0001)
        XCTAssertEqual(result.end, 10, accuracy: 0.0001)
    }

    func testStoryPressWithoutDragSeeksOnRelease() throws {
        var model = self.model(trimStart: 0, trimEnd: 4, position: 0)
        model.usesStoryTrimming = true
        model.maximumDuration = 4
        _ = model.press(x: 100)
        let effects = model.release(x: 100)
        XCTAssertEqual(effects.first, .beginSeeking)
        XCTAssertEqual(effects.last, .endSeeking)
        XCTAssertEqual(try XCTUnwrap(seekTime(effects)), 2.3404, accuracy: 0.001)
    }

    func testStoryRightHandleKeepsTheMaximumDuration() throws {
        var model = self.model(trimStart: 0, trimEnd: 4, position: 0)
        model.usesStoryTrimming = true
        model.maximumDuration = 4
        model.minimumDuration = 0.5
        XCTAssertEqual(model.press(x: 170), [.beginTrimming])
        let result = try XCTUnwrap(trim(model.move(dx: 100)))
        XCTAssertEqual(result.end - result.start, 4, accuracy: 0.0001)
        XCTAssertEqual(result.end, 6.6596, accuracy: 0.001)
    }

    func testStoryPlayheadWinsOverAHandle() {
        var model = self.model(trimStart: 0, trimEnd: 4, position: 0)
        model.usesStoryTrimming = true
        let effects = model.press(x: 11)
        XCTAssertEqual(effects.first, .beginSeeking)
        XCTAssertEqual(model.drag, .seek(originX: 11))
    }

    func testDisabledTimelineIgnoresInput() {
        var model = self.model()
        model.isEnabled = false
        XCTAssertTrue(model.press(x: 200).isEmpty)
        model.isEnabled = true
        _ = model.press(x: 200)
        XCTAssertNotNil(model.drag)
        model.isEnabled = false
        XCTAssertNil(model.drag)
    }

    func testHandlesAreInertWhileTrimmingIsDisabled() {
        var model = self.model()
        model.isTrimmingEnabled = false
        let effects = model.press(x: 6)
        XCTAssertTrue(effects.isEmpty)
        XCTAssertFalse(model.layout.showsFrame)
    }

    func testUpdateKeepsTheTrimWhileDragging() {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        _ = model.press(x: 80)
        model.update(duration: 10, trimStart: 0, trimEnd: 5, position: 1)
        XCTAssertEqual(model.trimStart, 2)
        XCTAssertEqual(model.trimEnd, 8)
        XCTAssertEqual(model.position, 1)
    }

    func testCollapsedMovableTrackSelectsOrMoves() {
        var model = self.model()
        model.isCollapsedTrack = true
        model.canMoveCollapsedTrack = true
        XCTAssertTrue(model.press(x: 100).isEmpty)
        XCTAssertEqual(model.drag, .pendingTrack)
        XCTAssertTrue(model.move(dx: 2).isEmpty)
        XCTAssertEqual(model.move(dx: 5), [.beginTrimming, .moveCollapsedTrack(5)])
        XCTAssertEqual(model.move(dx: 9), [.moveCollapsedTrack(4)])
        XCTAssertEqual(model.release(x: 109), [.endTrimming])

        XCTAssertTrue(model.press(x: 100).isEmpty)
        XCTAssertEqual(model.release(x: 100), [.selectTrack])
    }

    func testCollapsedFixedTrackSelectsOnPress() {
        var model = self.model()
        model.isCollapsedTrack = true
        XCTAssertEqual(model.press(x: 100), [.selectTrack])
        XCTAssertEqual(model.activation(), [.selectTrack])
        XCTAssertTrue(self.model().activation().isEmpty)
    }

    func testKeyboardStepsByAQuarterSecond() throws {
        var model = self.model(position: 5)
        let forward = model.step(forward: true)
        XCTAssertEqual(forward.first, .beginSeeking)
        XCTAssertEqual(forward.last, .endSeeking)
        XCTAssertEqual(try XCTUnwrap(seekTime(forward)), 5.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(seekTime(model.step(forward: false))), 5, accuracy: 0.0001)
    }

    func testKeyboardStepStaysInsideTheTrim() throws {
        var model = self.model(trimStart: 2, trimEnd: 8, position: 2)
        XCTAssertEqual(try XCTUnwrap(seekTime(model.step(forward: false))), 2, accuracy: 0.0001)
        var end = self.model(trimStart: 2, trimEnd: 8, position: 8)
        XCTAssertEqual(try XCTUnwrap(seekTime(end.step(forward: true))), 8, accuracy: 0.0001)
    }

    func testKeyboardIsIgnoredWithoutADurationOrWhenCollapsed() {
        var empty = self.model(trimEnd: 0, duration: 0)
        XCTAssertTrue(empty.step(forward: true).isEmpty)
        var collapsed = self.model()
        collapsed.isCollapsedTrack = true
        XCTAssertTrue(collapsed.step(forward: true).isEmpty)
    }

    func testLayoutOfATrimmedRange() {
        let layout = self.model(trimStart: 2, trimEnd: 8, position: 2).layout
        XCTAssertTrue(layout.showsFrame)
        XCTAssertEqual(layout.frame.minX, 75.2, accuracy: 0.0001)
        XCTAssertEqual(layout.frame.width, 249.6, accuracy: 0.0001)
        XCTAssertEqual(layout.frame.minY, 4)
        XCTAssertEqual(layout.frame.height, 40)
        XCTAssertEqual(layout.curtainLeftWidth, 86.2, accuracy: 0.0001)
        XCTAssertEqual(layout.curtainRightX, 313.8, accuracy: 0.0001)
        XCTAssertEqual(layout.curtainRightWidth, 86.2, accuracy: 0.0001)
        XCTAssertEqual(layout.leftGripX, 4.5)
        XCTAssertEqual(layout.rightGripX, 243.1, accuracy: 0.0001)
        XCTAssertEqual(layout.gripY, 14)
        XCTAssertEqual(layout.leftHandle.width, 24)
        XCTAssertEqual(layout.leftHandle.minX, 69.2, accuracy: 0.0001)
        XCTAssertEqual(layout.rightHandle.minX, 306.8, accuracy: 0.0001)
        XCTAssertEqual(layout.color, "#f8d74a")
    }

    func testColorFollowsTrimmingState() {
        var model = self.model()
        XCTAssertEqual(model.layout.color, "#ffffff")
        _ = model.press(x: 6)
        XCTAssertEqual(model.layout.color, "#f8d74a")
        var story = self.model(trimStart: 0, trimEnd: 4)
        story.usesStoryTrimming = true
        XCTAssertEqual(story.layout.color, "#ffffff")
        _ = story.press(x: 168)
        XCTAssertEqual(story.layout.color, "#ffd300")
    }

    func testFramePathIsARoundedRingWithAHole() {
        let path = VideoTrimModel.framePath(width: 400, height: 40)
        XCTAssertTrue(path.hasPrefix("M9 0 H391 C395.971 0 400 4.029 400 9"))
        XCTAssertEqual(path.components(separatedBy: "Z").count - 1, 2)
        XCTAssertTrue(path.contains("M13 1.5"))
    }

    func testFramePathDropsTheHoleWhenItWouldBeTooSmall() {
        XCTAssertEqual(VideoTrimModel.framePath(width: 20, height: 40).components(separatedBy: "Z").count - 1, 1)
        XCTAssertEqual(VideoTrimModel.framePath(width: 17, height: 40), "")
        XCTAssertEqual(VideoTrimModel.framePath(width: 400, height: 17), "")
    }

    func testPlayheadFollowsThePositionInsideTheTrim() {
        let model = self.model(position: 5)
        let head = model.playhead()
        XCTAssertEqual(head.frame, CGRect(x: 199, y: 0, width: 2, height: 48))
        XCTAssertFalse(head.isHidden)
        let trimmed = self.model(trimStart: 2, trimEnd: 8, position: 9)
        XCTAssertEqual(trimmed.playhead().frame.minX, 311)
        XCTAssertEqual(trimmed.playhead(at: 0).frame.minX, 86)
    }

    func testPlayheadSpansAnAdjoiningTrack() {
        let model = self.model(position: 5)
        let adjoining = CGRect(x: 150, y: 48, width: 100, height: 48)
        XCTAssertEqual(model.playhead(adjoining: adjoining).frame.height, 96)
        XCTAssertEqual(model.playhead(adjoining: CGRect(x: 300, y: 48, width: 50, height: 48)).frame.height, 48)
    }

    func testPlayheadHidesWhileTrimmingAndWhenCollapsed() {
        var model = self.model(position: 5)
        _ = model.press(x: 6)
        XCTAssertTrue(model.playhead().isHidden)
        var collapsed = self.model(position: 5)
        collapsed.isCollapsedTrack = true
        XCTAssertTrue(collapsed.playhead().isHidden)
    }

    func testMappedRunStartsAfterAHoldWhenTheTrackBeginsLater() {
        let run = VideoTrimModel.mappedRun(at: 1, until: 10, offset: 3, trim: 1...5)
        XCTAssertEqual(run, VideoTrimModel.MappedRun(start: 1, end: 5, delay: 2))
    }

    func testMappedRunStartsInsideTheTrackAndStopsAtItsTrimEnd() {
        let run = VideoTrimModel.mappedRun(at: 4, until: 10, offset: 3, trim: 1...5)
        XCTAssertEqual(run, VideoTrimModel.MappedRun(start: 2, end: 5, delay: 0))
    }

    func testMappedRunAfterTheTrackHasNothingLeftToMove() {
        let run = VideoTrimModel.mappedRun(at: 9, until: 10, offset: 3, trim: 1...5)
        XCTAssertEqual(run.start, run.end)
        XCTAssertEqual(run.delay, 0)
    }

    func testMappedRunEndsWhereTheMainTrimEndsInsideTheTrack() {
        let run = VideoTrimModel.mappedRun(at: 4, until: 5, offset: 3, trim: 1...5)
        XCTAssertEqual(run, VideoTrimModel.MappedRun(start: 2, end: 3, delay: 0))
    }
}
