import XCTest
@testable import SceneEffectsCore

final class BurstSimulationTests: XCTestCase {
    private let size = CGSize(width: 720, height: 480)

    func testSeededBurstsReplayUntilCompletion() {
        for effect in [BurstSimulation.Effect.confetti, .strike] {
            var a = BurstSimulation(effect, size: size, reduceMotion: false, seed: 42)
            var b = BurstSimulation(effect, size: size, reduceMotion: false, seed: 42)
            XCTAssertEqual(a.particles.count, effect == .strike ? 7 : 150)
            XCTAssertEqual(a.particles, b.particles)
            var finished = false
            for _ in 0..<600 {
                finished = a.advance(1.0 / 60, reduceMotion: false)
                XCTAssertEqual(finished, b.advance(1.0 / 60, reduceMotion: false))
                XCTAssertEqual(a.particles, b.particles)
                XCTAssertTrue(a.particles.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && (0...1).contains($0.opacity) })
                if finished { break }
            }
            XCTAssertTrue(finished)
        }
    }

    func testEmptyStrikeDoesNotFinishInsideLayout() {
        for reduced in [true, false] {
            XCTAssertNil(BurstSimulation(.strike, size: .zero, reduceMotion: reduced, seed: 42).firstStep)
        }
        XCTAssertNil(BurstSimulation(.confetti, size: size, reduceMotion: false, seed: 42).firstStep)
    }

    func testReducedStrikeKeepsStickerLifetimeWithoutSprites() throws {
        for hz in [30, 60, 120, 144] {
            for reducedFrom in [0, 10] {
                var visible = BurstSimulation(.strike, size: size, reduceMotion: false, seed: 42)
                var quiet = BurstSimulation(.strike, size: size, reduceMotion: reducedFrom == 0, seed: 42)
                let step = try XCTUnwrap(visible.firstStep)
                XCTAssertEqual(step, 1.0 / 60)
                XCTAssertFalse(visible.advance(step, reduceMotion: false))
                let initial = try XCTUnwrap(quiet.firstStep)
                XCTAssertFalse(quiet.advance(initial, reduceMotion: reducedFrom == 0))
                var done = false
                for frame in 0..<(hz * 12) {
                    done = visible.advance(1 / Double(hz), reduceMotion: false)
                    let finished = quiet.advance(1 / Double(hz), reduceMotion: frame >= reducedFrom)
                    XCTAssertEqual(finished, done)
                    if frame >= reducedFrom { XCTAssertTrue(quiet.particles.isEmpty) }
                    if frame == 0 { XCTAssertFalse(finished) }
                    if done { break }
                }
                XCTAssertTrue(done)
                XCTAssertTrue(visible.particles.allSatisfy { $0.position.y >= size.height })
            }
        }
    }

    func testEmissionAndMotionPolicy() {
        var burst = BurstSimulation(.confetti, size: size, reduceMotion: false, seed: 17)
        XCTAssertTrue(burst.particles.prefix(70).allSatisfy { $0.position.y < 0 })
        XCTAssertTrue(burst.particles[70..<110].allSatisfy { $0.position.x < 0 && $0.velocity.x > 0 })
        XCTAssertTrue(burst.particles.suffix(40).allSatisfy { $0.position.x > size.width && $0.velocity.x < 0 })
        let initial = burst.particles
        XCTAssertFalse(burst.advance(0, reduceMotion: false))
        XCTAssertTrue(burst.advance(0.1, reduceMotion: true))
        XCTAssertEqual(burst.particles, initial)
        XCTAssertTrue(BurstSimulation(.strike, size: size, reduceMotion: true, seed: 0).particles.isEmpty)
        XCTAssertTrue(BurstSimulation(.confetti, size: .zero, reduceMotion: false, seed: 0).particles.isEmpty)
    }

    func testStrikeAppearsOverTheFormerEaseInOutScale() {
        XCTAssertEqual(BurstSimulation.appearance(time: 0), 0.1, accuracy: 1e-6)
        XCTAssertEqual(BurstSimulation.appearance(time: 0.05), 0.55, accuracy: 1e-4)
        XCTAssertEqual(BurstSimulation.appearance(time: 0.1), 1)
        XCTAssertEqual(BurstSimulation.appearance(time: 0.5), 1)
        XCTAssertLessThan(BurstSimulation.appearance(time: 0.02), 0.1 + 0.9 * 0.2)
    }

    func testInlineReactionTracksAt120Hz() {
        let tracks = ReactionBurstPattern.tracks
        XCTAssertEqual(tracks.count, ReactionBurstPattern.copyCount)
        for (copy, track) in tracks.enumerated() {
            XCTAssertEqual(track.count, 183)
            XCTAssertTrue(track.contains { $0.opacity > 0 })
            for (index, sample) in track.enumerated() {
                let expected = ReactionBurstPattern.sample(copy: copy, frame: CGFloat(index) / 2)
                XCTAssertEqual(sample.position, expected.position)
                XCTAssertEqual(sample.scale, expected.scale)
                XCTAssertEqual(sample.opacity, expected.opacity)
            }
        }
    }
}
