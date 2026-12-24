import Foundation
import XCTest
@testable import StoryRules

final class StoryAudioTimingTests: XCTestCase {
    private let timing = StoryAudioTiming(start: 2, trim: 1...5)

    func testTheTrackPlaysItsTrimmedPart() {
        XCTAssertEqual(timing.selectedDuration, 4)
    }

    func testTheVolumeStaysBetweenSilenceAndOneAndAHalf() {
        XCTAssertEqual(StoryAudioTiming(start: 0, trim: 0...1).playbackVolume, 1)
        XCTAssertEqual(StoryAudioTiming(start: 0, trim: 0...1, volume: -1).playbackVolume, 0)
        XCTAssertEqual(StoryAudioTiming(start: 0, trim: 0...1, volume: 9).playbackVolume, 1.5)
        XCTAssertEqual(StoryAudioTiming(start: 0, trim: 0...1, volume: .nan).playbackVolume, 1)
    }

    func testAStoredTimingIsCutToTheFile() {
        let restored = StoryAudioTiming(start: 3, trim: 2...20, volume: 0.5).fitted(to: 10)
        XCTAssertEqual(restored?.start, 3)
        XCTAssertEqual(restored?.trim, 2...10)
        XCTAssertEqual(restored?.volume, 0.5)
    }

    func testAStoredTimingThatCannotPlayIsRefused() {
        XCTAssertNil(StoryAudioTiming(start: -1, trim: 0...5).fitted(to: 10))
        XCTAssertNil(StoryAudioTiming(start: .infinity, trim: 0...5).fitted(to: 10))
        XCTAssertNil(StoryAudioTiming(start: 0, trim: 12...15).fitted(to: 10))
    }

    func testTheTrackIsPlacedInsideTheStory() {
        XCTAssertEqual(timing.clip(in: 0...20, sourceStart: 0.5), StoryAudioClip(sourceTime: 1.5, duration: 4, storyTime: 2))
    }

    func testAStoryThatStartsLaterSkipsTheBeginningOfTheTrack() {
        XCTAssertEqual(timing.clip(in: 3...5, sourceStart: 0), StoryAudioClip(sourceTime: 2, duration: 2, storyTime: 0))
    }

    func testATrackOutsideTheStoryIsNotPlaced() {
        XCTAssertNil(timing.clip(in: 0...2, sourceStart: 0))
        XCTAssertNil(timing.clip(in: 6...9, sourceStart: 0))
    }

    func testDraftsKeepTheirStoredFormat() throws {
        let stored = Data(#"{"start":2,"trim":[1,5],"volume":0.5}"#.utf8)
        let opened = try JSONDecoder().decode(StoryAudioTiming.self, from: stored)
        XCTAssertEqual(opened.start, 2)
        XCTAssertEqual(opened.trim, 1...5)
        XCTAssertEqual(opened.volume, 0.5)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? NSDictionary
        XCTAssertNotNil(written)
        XCTAssertEqual(written, try JSONSerialization.jsonObject(with: stored) as? NSDictionary)
    }
}

final class StoryWaveformTests: XCTestCase {
    private func bytes(_ values: [Int16]) -> [UInt8] {
        values.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
    }

    func testTheLoudestSampleOfEachPartSetsItsLevel() {
        var waveform = StoryWaveform(duration: 4, sampleRate: 1, count: 4)
        waveform.add(bytes([100, -400, 200, 0]), at: 0)
        XCTAssertEqual(waveform.levels, [0.25, 1, 0.5, 0])
    }

    func testBlocksAreAddedAtTheirOwnTime() {
        var waveform = StoryWaveform(duration: 4, sampleRate: 1, count: 4)
        waveform.add(bytes([100]), at: 3)
        waveform.add(bytes([50]), at: 0)
        XCTAssertEqual(waveform.levels, [0.5, 0, 0, 1])
    }

    func testSamplesOutsideTheTrackCountForItsEdges() {
        var waveform = StoryWaveform(duration: 4, sampleRate: 1, count: 4)
        waveform.add(bytes([10]), at: -2)
        waveform.add(bytes([20]), at: 9)
        XCTAssertEqual(waveform.levels, [0.5, 0, 0, 1])
    }

    func testTheLowestSampleDoesNotOverflow() {
        var waveform = StoryWaveform(duration: 1, sampleRate: 1, count: 1)
        waveform.add(bytes([.min]), at: 0)
        XCTAssertEqual(waveform.levels, [1])
    }

    func testABlockWithoutATimeOrSamplesIsIgnored() {
        var waveform = StoryWaveform(duration: 2, sampleRate: 1, count: 2)
        waveform.add(bytes([10]), at: .nan)
        waveform.add([7], at: 0)
        XCTAssertEqual(waveform.levels, [0, 0])
    }
}

final class StoryPhotoVideoSizeTests: XCTestCase {
    func testThePhotoVideoIsNineBySixteenWithEvenSides() {
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 1080), StoryPhotoVideoSize(width: 1080, height: 1920))
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 1000), StoryPhotoVideoSize(width: 990, height: 1760))
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 5), StoryPhotoVideoSize(width: 18, height: 32))
    }

    func testAVideoHasAtLeastOneFrame() {
        XCTAssertEqual(StoryPhotoVideoSize.frameCount(duration: 0.001), 1)
        XCTAssertEqual(StoryPhotoVideoSize.frameCount(duration: 2), 60)
        XCTAssertEqual(StoryPhotoVideoSize.frameCount(duration: 2.01), 61)
    }
}
