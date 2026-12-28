import Foundation
import XCTest
@testable import StoryRules

final class StoryAudioTimingTests: XCTestCase {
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

    func testClipsUseOnlyTheOverlapWithTheStory() {
        let timing = StoryAudioTiming(start: 2, trim: 1...5)
        XCTAssertEqual(timing.selectedDuration, 4)
        let cases: [(ClosedRange<Double>, Double, StoryAudioClip?)] = [
            (0...20, 0.5, .init(sourceTime: 1.5, duration: 4, storyTime: 2)),
            (3...5, 0, .init(sourceTime: 2, duration: 2, storyTime: 0)),
            (0...2, 0, nil),
            (6...9, 0, nil)
        ]
        for (range, offset, expected) in cases {
            XCTAssertEqual(timing.clip(in: range, sourceStart: offset), expected, "\(range)")
        }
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

    func testWaveformNormalizesPeaksAtBlockTimes() {
        let cases: [(blocks: [(Double, [UInt8])], levels: [Double])] = [
            ([(0, bytes([100, -400, 200, 0]))], [0.25, 1, 0.5, 0]),
            ([(3, bytes([100])), (0, bytes([50]))], [0.5, 0, 0, 1]),
            ([(-2, bytes([10])), (9, bytes([20]))], [0.5, 0, 0, 1]),
            ([(0, bytes([.min]))], [1]),
            ([(.nan, bytes([10])), (0, [7])], [0, 0])
        ]
        for (blocks, levels) in cases {
            var waveform = StoryWaveform(duration: Double(levels.count), sampleRate: 1, count: levels.count)
            for (time, data) in blocks { waveform.add(data, at: time) }
            XCTAssertEqual(waveform.levels, levels, "\(blocks)")
        }
    }
}

final class StoryPhotoVideoSizeTests: XCTestCase {
    func testThePhotoVideoIsNineBySixteenWithEvenSides() {
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 1080), StoryPhotoVideoSize(width: 1080, height: 1920))
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 1000), StoryPhotoVideoSize(width: 990, height: 1760))
        XCTAssertEqual(StoryPhotoVideoSize(imageWidth: 5), StoryPhotoVideoSize(width: 18, height: 32))
    }
}
