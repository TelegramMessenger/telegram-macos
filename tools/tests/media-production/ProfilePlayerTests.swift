import AVFoundation
import Foundation
import SwiftSignalKit
import XCTest
@testable import ProfilePlayer

final class ProfilePlayerTests: XCTestCase {
    private func audioFixture() throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200)!
        buffer.frameLength = 88200
        let samples = buffer.int16ChannelData![0]
        for index in 0..<88200 {
            let amplitude = Int16(sin(Double(index) * 2 * .pi * 440 / 44100) * 3000)
            samples[2 * index] = amplitude
            samples[2 * index + 1] = amplitude
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    func testExpiredProfileReferenceRefetchPlaysAndSeeksWhilePaused() throws {
        let data = try audioFixture()
        let postbox = Postbox()
        let trace = Atomic<[String]>(value: [])
        postbox.mediaBox.fetchedReference = { reference in
            trace.modify { events in
                guard events.isEmpty else { return events }
                guard reference.savedMusicPeer == 42 else { return ["missing saved music peer"] }
                return ["FILE_REFERENCE_EXPIRED", "getSavedMusicByID:42", "upload.getFile:fresh"]
            }
        }
        postbox.mediaBox.requested = { range, publish in
            if trace.with({ $0.last }) == "upload.getFile:fresh" {
                publish((data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)), true))
            }
        }
        let reference = MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "saved-track"), size: Int64(data.count)), savedMusicPeer: 42)
        let player = MediaPlayer(postbox: postbox, userLocation: .other, userContentType: .audio, reference: reference, streamable: true, video: false, preferSoftwareDecoding: true, enableSound: true, fetchAutomatically: false)

        let firstPlaying = expectation(description: "decoded audio started")
        let advanced = expectation(description: "playhead advanced")
        let seeked = expectation(description: "paused seek settled")
        let stages = Atomic(value: 0)
        let clock = Atomic<CMTimebase?>(value: nil)
        let clockSubscription = player.timebase.start(next: { clock.swap($0) })
        let subscription = player.status.start(next: { status in
            switch (stages.with({ $0 }), status.status) {
            case (0, .playing) where status.generationTimestamp > 0:
                stages.swap(1)
                firstPlaying.fulfill()
            case (3, .paused) where abs(status.timestamp - 1) < 0.06:
                stages.swap(4)
                seeked.fulfill()
            case (3, .playing):
                stages.swap(4)
                XCTFail("Audio restarted even though playback was paused before the flush finished")
                seeked.fulfill()
            default: break
            }
        })
        defer { subscription.dispose(); clockSubscription.dispose() }
        player.play()
        wait(for: [firstPlaying], timeout: 4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
            let position = clock.with { $0.map { CMTimebaseGetTime($0).seconds } ?? 0 }
            XCTAssertGreaterThan(position, 0.15)
            advanced.fulfill()
        }
        wait(for: [advanced], timeout: 1)
        XCTAssertGreaterThan(MediaPlayerAudioRenderer.renderedFrames.with { $0 }, 0)
        XCTAssertEqual(trace.with { $0 }, ["FILE_REFERENCE_EXPIRED", "getSavedMusicByID:42", "upload.getFile:fresh"])
        let flushReady = expectation(description: "the decoder finished while the audio output flush is pending")
        let releaseFlush = Atomic<(() -> Void)?>(value: nil)
        MediaPlayerAudioRenderer.awaitFlush = { completion in
            releaseFlush.swap(completion)
            flushReady.fulfill()
        }
        defer { MediaPlayerAudioRenderer.awaitFlush = nil }
        player.seek(timestamp: 1)
        wait(for: [flushReady], timeout: 3)
        stages.swap(3)
        player.pause()
        player.getVolume { _ in releaseFlush.swap(nil)?() }
        wait(for: [seeked], timeout: 3)
    }
}
