import AVFoundation
import XCTest
@testable import StoriesUI

final class StoryCameraVideoRecorderTests: XCTestCase {
    func testAudioIsRecordedWhenTheSystemRecommendsNoSettings() throws {
        let settings = StoryCameraVideoRecorder.writerAudioSettings(recommended: nil)
        XCTAssertEqual(settings[AVFormatIDKey] as? AudioFormatID, kAudioFormatMPEG4AAC)
        let file = StoryDraftFile.temporary("mov")
        let writer = try AVAssetWriter(outputURL: file.url, fileType: .mov)
        XCTAssertTrue(writer.canApply(outputSettings: settings, forMediaType: .audio))
    }
}
