import LoomApp
import SwiftSignalKit
@testable import TelegramMedia
import XCTest
@testable import PeerInfoUI

final class ProfileGiftMusicTests: XCTestCase {
    func testDecodedAudioBecomesTheSongAndStopsAcrossPlaybackChanges() throws {
        let music = ProfileGiftMusic()
        let tap = MediaPlayerAudioFeatureTap()
        let received = expectation(description: "The tap extracted timestamped audio features")
        var replayDecodedFrames: (() -> Void)?
        let audio = (tap.frames |> deliverOnMainQueue).start(next: { frames in
            replayDecodedFrames = { music.analysis.append(frames) }
            music.analysis.append(frames)
            received.fulfill()
        })
        defer { audio.dispose() }

        let rate = 44100.0
        var samples: [Int16] = []
        samples.reserveCapacity(44100 * 7 * 2)
        for index in 0 ..< 44100 * 7 {
            let time = Double(index) / rate
            let beatTime = time.truncatingRemainder(dividingBy: 0.5)
            let kick = max(0, 1 - beatTime / 0.035) * 0.8 * sin(2 * .pi * 80 * time)
            let hum = 0.02 * sin(2 * .pi * 220 * time)
            let sample = Int16((kick + hum) * 32767)
            samples.append(sample)
            samples.append(sample)
        }
        let pcm = samples.withUnsafeBytes { Data($0) }

        func status(_ state: MediaPlayerPlaybackStatus, seek: Int = 0, generation: Double = 100) -> MediaPlayerStatus {
            MediaPlayerStatus(generationTimestamp: generation, duration: 7, dimensions: .zero,
                              timestamp: 3, baseRate: 1, volume: 1, seekId: seek, status: state)
        }

        func song(_ now: Double) -> LoomRecord {
            guard case let .record(fields) = music.song(at: now) else { return [:] }
            return fields
        }
        var changes = 0
        music.changed = { changes += 1 }
        music.updateStatus(status(.playing))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(song(100)["playing"], .bool(false))
        tap.feed(pcm, sampleIndex: 0, restart: true)
        wait(for: [received], timeout: 5)
        XCTAssertEqual(try XCTUnwrap(music.analysis.sample(at: 3)?.step) - XCTUnwrap(music.analysis.sample(at: 2.5)?.step), 1, accuracy: 0.025)

        let heard = song(100), rows = heard["rows"]?.asList ?? [], hits = (heard["hits"]?.asList ?? []).compactMap { $0.asList?.first?.asDouble }.sorted()
        XCTAssertEqual(heard["playing"], .bool(true))
        XCTAssertEqual(rows.count, 66)
        let beats = rows.compactMap { $0.asList?.first?.asDouble }
        XCTAssertGreaterThan((beats.max() ?? 0) - (beats.min() ?? 0), 0.2)
        XCTAssertGreaterThanOrEqual(hits.count, 6)
        for (hit, next) in zip(hits, hits.dropFirst()) { XCTAssertEqual(next - hit, 0.5, accuracy: 0.04) }

        music.analysis.reset()
        XCTAssertEqual(song(102)["playing"], .bool(false))
        try XCTUnwrap(replayDecodedFrames)()
        XCTAssertEqual(song(102)["playing"], .bool(true))
        music.updateStatus(status(.paused))
        XCTAssertEqual(song(102)["playing"], .bool(false))
        music.updateStatus(status(.playing, generation: 0))
        XCTAssertEqual(song(105)["playing"], .bool(false))
        music.updateStatus(status(.buffering(initial: false, whilePlaying: true), seek: 1))
        XCTAssertNil(music.analysis.sample(at: 3))
        music.updateStatus(status(.playing, seek: 1, generation: 105))
        XCTAssertEqual(song(105)["playing"], .bool(false))
    }
}
