import Foundation
import XCTest
@testable import PlatformServices

final class PlatformVideoEncoderTests: XCTestCase {
    func testFileExportRejectsInvalidRangesAndHeadlessHasNoExporter() throws {
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("video.mp4")
        let asset = NSObject()
        let composition = NSObject()
        XCTAssertNil(PlatformVideoFileExportRequest(asset: asset, composition: composition, output: output, start: 2, end: 1, maximumBytes: 1))
        XCTAssertNil(PlatformVideoFileExportRequest(asset: asset, composition: composition, output: output, start: .nan, end: 1, maximumBytes: 1))
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: asset, composition: composition, output: output, start: 0, end: 1, maximumBytes: 1024))
        XCTAssertNil(Platform.headless().makeVideoFileExport(request))
    }

    func testHeadlessGivesOnlyTheEncoderItWasHanded() throws {
        final class Idle: PlatformVideoEncoder {
            func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool, next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {}
            func cancel() {}
        }
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("video.mp4")
        let configuration = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: output, width: 64, height: 64, codec: .h264, bitRate: 1000, keyFrameInterval: 1))
        let encoder = Idle()
        XCTAssertTrue(Platform.headless(videoEncoder: { _ in encoder }).makeVideoEncoder(configuration) === encoder)
        XCTAssertNil(Platform.headless().makeVideoEncoder(configuration))
    }

    func testHeadlessHasNoEditSession() {
        XCTAssertNil(Platform.headless().makeVideoEditSession(url: URL(fileURLWithPath: NSTemporaryDirectory() + "no-such-video.mp4")))
    }

    func testFileExportRetainsExactMillisecondTicks() throws {
        let asset = NSObject()
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("video.mp4")
        let start = try XCTUnwrap(PlatformVideoTime(ticks: 1001, timescale: 1000))
        let end = try XCTUnwrap(PlatformVideoTime(ticks: 2003, timescale: 1000))
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: asset, composition: asset, output: output, startTime: start, endTime: end, maximumBytes: 1))
        XCTAssertEqual(request.startTime, start)
        XCTAssertEqual(request.endTime, end)
        XCTAssertEqual(PlatformVideoTime(seconds: 0.0685, timescale: 1000)?.ticks, 68)
        XCTAssertNil(PlatformVideoFileExportRequest(asset: asset, composition: asset, output: output, start: 0.0001, end: 0.0009, maximumBytes: 1))
    }

    func testTimelineEnforcesFrameOrderAndExactEnd() throws {
        var timeline = PlatformVideoEncodingTimeline()
        let zero = try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 30))
        let one = try XCTUnwrap(PlatformVideoTime(ticks: 1, timescale: 30))
        let duplicate = try XCTUnwrap(PlatformVideoTime(ticks: 2, timescale: 60))
        let end = try XCTUnwrap(PlatformVideoTime(ticks: 4, timescale: 60))
        XCTAssertFalse(timeline.finish(end))
        XCTAssertTrue(timeline.append(zero))
        XCTAssertTrue(timeline.append(one))
        XCTAssertFalse(timeline.append(duplicate))
        XCTAssertFalse(timeline.finish(duplicate))
        XCTAssertTrue(timeline.finish(end))
        XCTAssertEqual(timeline.frameCount, 2)
        XCTAssertEqual(timeline.endTime, end)
        XCTAssertFalse(timeline.append(end))
        XCTAssertFalse(timeline.finish(end))
    }

    func testTimelineCancellationRejectsFutureFramesAndFinish() throws {
        var timeline = PlatformVideoEncodingTimeline()
        let zero = try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 30))
        let end = try XCTUnwrap(PlatformVideoTime(ticks: 1, timescale: 30))
        XCTAssertTrue(timeline.append(zero))
        timeline.cancel()
        XCTAssertTrue(timeline.cancelled)
        XCTAssertFalse(timeline.append(end))
        XCTAssertFalse(timeline.finish(end))
        XCTAssertEqual(timeline.frameCount, 1)
    }

    func testTimeRejectsInvalidValues() {
        XCTAssertNil(PlatformVideoTime(ticks: -1, timescale: 30))
        XCTAssertNil(PlatformVideoTime(ticks: 0, timescale: 0))
        XCTAssertEqual(PlatformVideoTime(ticks: 3, timescale: 30)?.ticks, 3)
    }

    func testConfigurationBoundsAndHeadlessAvailability() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("video.mp4")
        XCTAssertNil(PlatformVideoEncoderConfiguration(output: url, width: 0, height: 1, codec: .h264, bitRate: 1, keyFrameInterval: 1))
        XCTAssertNil(PlatformVideoEncoderConfiguration(output: url, width: 1, height: 4097, codec: .h264, bitRate: 1, keyFrameInterval: 1))
        XCTAssertNil(PlatformVideoEncoderConfiguration(output: url, width: 1, height: 1, codec: .h264, bitRate: 0, keyFrameInterval: 1))
        let config = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: url, width: 640, height: 640, codec: .h264, bitRate: 1_500_000, keyFrameInterval: 3))
        XCTAssertNil(Platform.headless().makeVideoEncoder(config))
    }
}
