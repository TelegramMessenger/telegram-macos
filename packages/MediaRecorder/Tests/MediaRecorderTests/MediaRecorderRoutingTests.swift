import Foundation
import XCTest
@testable import MediaRecorder

private final class MediaRecorderRoutingAsset: VideoRecorderAsset {
    let durationSeconds = 2.25
    let hasVideoTrack = true
}

final class MediaRecorderRoutingTests: XCTestCase {
    func testCompositionRoutesSegmentToRecorder() {
        let asset = MediaRecorderRoutingAsset()
        let segmentPath = FileManager.default.temporaryDirectory.appendingPathComponent("segment-\(UUID().uuidString).mp4")
        var hooks = MediaRecorderHooks(setPendingRecording: { _, _, _, _ in }, clearRecordingState: { _ in })
        hooks.makeVideoAsset = { $0 == segmentPath ? asset : nil }
        hooks.makeVideoComposition = { $0.count == 1 ? $0.first : nil }
        XCTAssertEqual(recordingVideoDuration(asset), asset.durationSeconds)
        XCTAssertTrue(recordingVideoComposition([segmentPath], hooks: hooks) === asset)
    }
}
