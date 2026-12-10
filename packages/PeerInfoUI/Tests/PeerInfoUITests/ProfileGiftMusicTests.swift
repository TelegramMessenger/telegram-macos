import SwiftSignalKit
@testable import TelegramMedia
import XCTest
@testable import PeerInfoUI

final class ProfileGiftMusicTests: XCTestCase {
    func testDecodedAudioDrivesOrbitAndStopsAcrossPlaybackChanges() throws {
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

        music.updateStatus(status(.playing))
        XCTAssertEqual(music.step(dt: 1 / 60, now: 100).on, 0)
        tap.feed(pcm, sampleIndex: 0, restart: true)
        wait(for: [received], timeout: 5)
        XCTAssertEqual(try XCTUnwrap(music.analysis.tempo), 120, accuracy: 3)

        let idle = ProfileOrbit(ids: ["gift"])
        let dancing = ProfileOrbit(ids: ["gift"])
        var peakRadius: CGFloat = 0
        var peakGlow = 0.0
        var peakLighting = 0.0
        for tick in 0 ..< 120 {
            let time = 100 + Double(tick) / 60
            var pulse = music.step(dt: 1 / 60, now: time)
            pulse.on *= music.club
            let still = try XCTUnwrap(idle.step(dt: 1 / 60, now: time, pulse: .silence).first)
            let moved = try XCTUnwrap(dancing.step(dt: 1 / 60, now: time, pulse: pulse).first)
            peakRadius = max(peakRadius, moved.radius - still.radius)
            peakGlow = max(peakGlow, moved.glow)
            peakLighting = max(peakLighting, music.lightingPulse.bass)
        }
        XCTAssertGreaterThan(peakRadius, 1)
        XCTAssertGreaterThan(peakGlow, 0.05)
        XCTAssertGreaterThan(abs(dancing.satellites[0].angle - idle.satellites[0].angle), 0.02)
        XCTAssertGreaterThan(peakLighting, 0.05)

        let steadyClub = music.club
        let lightingBeforeGap = music.lightingPulse
        music.analysis.reset()
        XCTAssertEqual(music.step(dt: 1 / 60, now: 102), .silence)
        XCTAssertEqual(music.club, steadyClub, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(music.lightingPulse.bass, lightingBeforeGap.bass * 0.85)
        XCTAssertGreaterThanOrEqual(music.lightingPulse.beat, lightingBeforeGap.beat * 0.85)
        for tick in 1 ..< 12 {
            _ = music.step(dt: 1 / 60, now: 102 + Double(tick) / 60)
        }
        XCTAssertEqual(music.club, steadyClub, accuracy: 0.01)
        try XCTUnwrap(replayDecodedFrames)()
        XCTAssertGreaterThan(music.step(dt: 1 / 60, now: 102.2).on, 0)
        XCTAssertEqual(music.club, steadyClub, accuracy: 0.01)

        music.updateStatus(status(.paused))
        for tick in 0 ..< 168 {
            _ = music.step(dt: 1 / 60, now: 102.2 + Double(tick) / 60)
        }
        XCTAssertEqual(music.club, 0, accuracy: 0.001)
        XCTAssertEqual(music.lightingPulse.bass, 0, accuracy: 0.001)

        music.updateStatus(status(.playing, generation: 0))
        XCTAssertEqual(music.step(dt: 1 / 60, now: 105).on, 0)
        music.updateStatus(status(.buffering(initial: false, whilePlaying: true), seek: 1))
        XCTAssertNil(music.analysis.tempo)
        music.updateStatus(status(.playing, seek: 1, generation: 105))
        XCTAssertEqual(music.step(dt: 1 / 60, now: 105).on, 0)
    }

    func testThrowVelocityUsesReleasePointAndExpiresAfterHoldingStill() {
        var drag = ProfileGiftDrag(at: .zero, time: 0)
        _ = drag.record(CGPoint(x: 20, y: 10), at: 0.06)
        let flick = drag.record(CGPoint(x: 40, y: 20), at: 0.08)
        XCTAssertEqual(flick.width, 500, accuracy: 0.001)
        XCTAssertEqual(flick.height, 250, accuracy: 0.001)
        XCTAssertEqual(drag.record(CGPoint(x: 40, y: 20), at: 0.21), .zero)
    }
}
