import Foundation
import MediaPlayerCore
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import GalleryPlayer

final class HLSVideoNativeContentViewTests: GalleryPlayerTestCase {
    private func makeView(_ file: TelegramMediaFile, quality: UniversalVideoContentVideoQuality = .auto) -> HLSVideoNativeContentView? {
        HLSVideoNativeContentView(engine: engine, userLocation: .other, fileReference: .standalone(media: file), baseRate: 1.5, volume: 0.25, initialQuality: quality, readTiming: probe.read)
    }

    private func assertQuality(_ view: HLSVideoNativeContentView, _ current: Int, _ preferred: UniversalVideoContentVideoQuality, _ available: [Int], line: UInt = #line) {
        let state = view.videoQualityState()
        XCTAssertEqual(state?.current, current, line: line)
        XCTAssertEqual(state?.preferred, preferred, line: line)
        XCTAssertEqual(state?.available, available, line: line)
    }

    func testTheSavedQualityPicksTheNearestOne() throws {
        let file = adaptiveFile()
        assertQuality(try XCTUnwrap(makeView(file, quality: .quality(700))), 720, .quality(720), [720, 480])
        assertQuality(try XCTUnwrap(makeView(file, quality: .quality(144))), 480, .quality(480), [720, 480])
        assertQuality(try XCTUnwrap(makeView(file)), 720, .auto, [720, 480])
    }

    func testAChosenQualityReplacesTheBuffer() throws {
        let view = try XCTUnwrap(makeView(adaptiveFile(), quality: .quality(480)))
        wait("the video is buffered") { probe.paths.count == 2 }
        view.setVideoQuality(.quality(720))
        wait("the other quality is buffered") { probe.paths.count == 4 }
        wait("the other quality is played") { view.videoQualityState()?.current == 720 }
        view.setVideoQuality(.quality(1080))
        assertQuality(view, 720, .quality(720), [720, 480])
        view.setVideoQuality(.auto)
        assertQuality(view, 720, .auto, [720, 480])
    }

    func testAQualityWithABrokenPlaylistIsNotOffered() throws {
        let view = try XCTUnwrap(makeView(adaptiveFile(broken: [720])))
        wait("the broken quality is hidden") { view.videoQualityState()?.available == [480] }
        let broken = try XCTUnwrap(makeView(adaptiveFile(broken: [480, 720])))
        settle()
        assertQuality(broken, 720, .auto, [720, 480])
    }

    func testTheBufferCoversEveryPart() throws {
        let view = try XCTUnwrap(makeView(adaptiveFile()))
        var states: [(ranges: RangeSet<Int64>, duration: Int64)?] = []
        let buffering = view.bufferingStatus.start(next: { states.append($0.map { ($0.0, $0.1) }) })
        defer { buffering.dispose() }
        wait("the whole video is buffered") { states.last??.ranges == RangeSet(0 ..< 10000) }
        XCTAssertEqual(states.last??.duration, 10000)
        XCTAssertNil(states[0])
        XCTAssertTrue(states.contains { $0?.ranges == RangeSet(0 ..< 5200) })
    }

    func testPlayShowsThatTheVideoLoads() throws {
        let view = try XCTUnwrap(makeView(adaptiveFile()))
        var states: [MediaPlayerStatus] = []
        let status = view.status.start(next: { states.append($0) })
        defer { status.dispose() }
        XCTAssertEqual(view.duration, 10)
        view.play()
        let shown = try XCTUnwrap(states.last)
        guard case .buffering(_, whilePlaying: true) = shown.status else { return XCTFail("\(shown.status)") }
        XCTAssertEqual([shown.baseRate, Double(shown.volume)], [1.5, 0.25])
        XCTAssertEqual(view.duration, 10)
    }

    func testAFileWithoutQualitiesHasNoAdaptivePlayer() {
        XCTAssertNil(makeView(file(1)))
    }

    func testClosingWhileAPartIsMadeLeavesNothingBehind() throws {
        probe.isPaused = true
        var view = try XCTUnwrap(makeView(adaptiveFile())) as HLSVideoNativeContentView?
        view?.play()
        wait("a part is being made") { !probe.paths.isEmpty }
        weak var closed = view
        view = nil
        wait("the player is gone") { closed == nil }
        probe.resume()
        wait("the files leave the disk") { probe.paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) } }
    }

    func testTheNextVideoStartsCleanAfterTheFirstIsClosed() throws {
        var first = try XCTUnwrap(makeView(adaptiveFile(), quality: .quality(480))) as HLSVideoNativeContentView?
        wait("the first video is buffered") { probe.paths.count == 2 }
        let files = probe.paths
        first?.play()
        let second = try XCTUnwrap(makeView(adaptiveFile(), quality: .quality(720)))
        first = nil
        wait("the next video is buffered") { probe.paths.count == 4 }
        wait("the first files leave the disk") { files.allSatisfy { !FileManager.default.fileExists(atPath: $0) } }
        assertQuality(second, 720, .quality(720), [720, 480])
        XCTAssertEqual(probe.paths.dropFirst(2).map { FileManager.default.fileExists(atPath: $0) }, [true, true])
    }

    func testAPauseWhileLoadingDoesNotStopTheLoading() throws {
        probe.isPaused = true
        let view = try XCTUnwrap(makeView(adaptiveFile()))
        var states: [RangeSet<Int64>] = []
        let buffering = view.bufferingStatus.start(next: { if let value = $0 { states.append(value.0) } })
        defer { buffering.dispose() }
        view.play()
        wait("a part is being made") { !probe.paths.isEmpty }
        view.pause()
        probe.resume()
        wait("the whole video is buffered during the pause") { states.last == RangeSet(0 ..< 10000) }
        view.play()
        settle()
        XCTAssertEqual(states.last, RangeSet(0 ..< 10000))
        XCTAssertEqual(probe.paths.count, 2)
    }

    #if os(macOS)
    func testAPauseWhileLoadingIsShown() throws {
        probe.isPaused = true
        let view = try XCTUnwrap(makeView(adaptiveFile()))
        var waitsToPlay: Bool?
        let statuses = view.status.start(next: { status in
            if case let .buffering(_, whilePlaying) = status.status { waitsToPlay = whilePlaying } else { waitsToPlay = nil }
        })
        defer { statuses.dispose() }
        view.play()
        wait("a part is being made") { !probe.paths.isEmpty && waitsToPlay == true }
        view.pause()
        wait("the pause is shown") { waitsToPlay != true }
        view.play()
        wait("the return is shown") { waitsToPlay == true }
        view.togglePlayPause()
        wait("the same button pauses") { waitsToPlay != true }
        view.togglePlayPause()
        wait("the same button goes on") { waitsToPlay == true }
        probe.resume()
    }
    #endif

    func testABrokenVideoStaysEmptyAndLeavesNoFiles() throws {
        let file = adaptiveFile(bytes: Data(repeating: 0xff, count: 2100))
        let view = try XCTUnwrap(makeView(file))
        var ranges: [RangeSet<Int64>] = []
        let buffering = view.bufferingStatus.start(next: { if let value = $0 { ranges.append(value.0) } })
        defer { buffering.dispose() }
        view.play()
        wait("a part is tried") { !probe.paths.isEmpty }
        settle()
        XCTAssertTrue(ranges.allSatisfy(\.isEmpty))
        wait("the files leave the disk") { probe.paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) } }
    }
}
