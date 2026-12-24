#if !canImport(AppKit)
import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
@testable import MediaPlayerVideo
import PlatformServices
import XCTest

final class PortableSampleBuffersTests: XCTestCase {
    private let buffers = PortableSampleBuffers()

    private func position(_ sample: AnyObject?) -> Double? {
        sample.flatMap(PortableSample.read)?.buffer.position.seconds
    }

    func testMarksTravelWithTheSampleAndSurviveShifting() throws {
        let picture = SampleFilm.picture(30)
        let hidden = try XCTUnwrap(buffers.sampleMarkedDoNotDisplay(picture))
        XCTAssertEqual(PortableSample.read(hidden)?.display, .hidden)
        XCTAssertEqual(PortableSample.read(try XCTUnwrap(buffers.sampleForImmediateDisplay(hidden)))?.display, .immediate)
        let shifted = try XCTUnwrap(buffers.sampleShifted(hidden, bySeconds: 2.5))
        XCTAssertEqual(PortableSample.read(shifted)?.display, .hidden)
        XCTAssertEqual(position(shifted), 3.5)
        XCTAssertEqual(position(buffers.sampleShifted(picture, bySeconds: -1)), 0)
        XCTAssertNil(buffers.sampleShifted(picture, bySeconds: .nan))
        XCTAssertNil(buffers.sampleForImmediateDisplay(NSObject()))
        XCTAssertEqual(buffers.videoPresentationDimensions(hidden), CGSize(width: 2, height: 1))
        XCTAssertTrue(buffers.hasVideoImageBuffer(hidden))
        XCTAssertFalse(buffers.hasVideoImageBuffer(SampleFilm.sound(from: 0)))
        XCTAssertEqual(buffers.sampleTimescale(picture), 30)
    }

    func testPicturesBeforeTheSeekTimeArePreroll() {
        let picture = SampleFilm.picture(30)
        XCTAssertFalse(buffers.isVideoPreroll(picture, before: nil, seekingVideo: true))
        XCTAssertFalse(buffers.isVideoPreroll(picture, before: 1, seekingVideo: false))
        XCTAssertTrue(buffers.isVideoPreroll(picture, before: 1.01, seekingVideo: false))
        XCTAssertFalse(buffers.isVideoPreroll(picture, before: 1.01, seekingVideo: true))
        XCTAssertTrue(buffers.isVideoPreroll(picture, before: 1.04, seekingVideo: true))
    }

    func testSoundIsCutExactlyAtTheSeekTime() throws {
        let sound = SampleFilm.sound(from: 44100)
        XCTAssertTrue(buffers.audioSampleAfterSeek(sound, from: nil) === sound)
        XCTAssertTrue(buffers.audioSampleAfterSeek(sound, from: 1) === sound)
        XCTAssertNil(buffers.audioSampleAfterSeek(sound, from: 2))
        let cut = try XCTUnwrap(buffers.audioSampleAfterSeek(sound, from: 1 + 100.5 / 44100).flatMap(PortableSample.read)?.buffer)
        let audio = try XCTUnwrap(PortableSample.audio(cut))
        XCTAssertEqual(audio.frames, 1024 - 101)
        XCTAssertEqual(cut.position, MediaTime(value: 44201, timescale: 44100))
        XCTAssertEqual(cut.duration, MediaTime(value: 923, timescale: 44100))
        XCTAssertEqual(audio.data, PortableSample.audio(SampleFilm.sound(from: 44201, count: 923))?.data)
    }

    func testSoundTimesThatAlmostJoinAreJoined() throws {
        let normalizer = buffers.makeAudioNormalizer()
        func place(_ start: Int) -> Double? { position(normalizer.normalize(SampleFilm.sound(from: start))) }
        XCTAssertEqual(place(0), 0)
        XCTAssertEqual(place(1030), 1024.0 / 44100)
        XCTAssertEqual(place(2040), 2048.0 / 44100)
        XCTAssertEqual(place(3200), 3200.0 / 44100)
        XCTAssertEqual(place(4230), 4224.0 / 44100)
        normalizer.reset()
        XCTAssertEqual(place(5254), 5254.0 / 44100)
    }

    func testADisplayThatIsNotAQueueShowsThePictureItself() {
        let layer = LoomEffects.videoLayer()
        buffers.enqueueSample(SampleFilm.picture(7), on: layer)
        XCTAssertEqual((layer.contents as? LoomPixelImage)?.pixels.first, 7)
        buffers.enqueueSample(buffers.sampleMarkedDoNotDisplay(SampleFilm.picture(9))!, on: layer)
        XCTAssertEqual((layer.contents as? LoomPixelImage)?.pixels.first, 7)
    }
}
#endif
