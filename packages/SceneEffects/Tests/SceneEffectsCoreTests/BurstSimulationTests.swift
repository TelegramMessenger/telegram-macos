import XCTest
@testable import SceneEffectsCore

final class BurstSimulationTests: XCTestCase {
    private let size = CGSize(width: 720, height: 480)

    func testBurstBridgeReadsTheParticleRecordAndCopiesTheSession() throws {
        var burst = BurstSimulation(.confetti, size: size, reduceMotion: false, seed: 42)
        let initial = burst.particles
        XCTAssertEqual(initial.count, 150)
        XCTAssertNil(burst.firstStep)
        XCTAssertFalse(burst.hidden)
        var copy = burst
        XCTAssertFalse(copy.advance(1.0 / 60, reduceMotion: false))
        XCTAssertEqual(burst.particles, initial)
        XCTAssertNotEqual(copy.particles, initial)
        let particle = try XCTUnwrap(copy.particles.dropFirst(74).first)
        XCTAssertEqual(particle.sprite, 4)
        let geometry = [particle.size.width, particle.size.height, particle.position.x, particle.position.y, particle.scale]
        let expectedGeometry: [CGFloat] = [2.8721256256103516, 8.616376876831055, -6.3198108673095703, 415.4723434448242, 1]
        for (value, expected) in zip(geometry, expectedGeometry) { XCTAssertEqual(value, expected, accuracy: 0.001) }
        let fields = [particle.mass, particle.spin, particle.velocity.x, particle.velocity.y, particle.rotation, particle.opacity]
        let expectedFields: [Float] = [100.2957, 4.5882096, 1468.7573, -928.4833, 0.076470166, 1]
        for (value, expected) in zip(fields, expectedFields) { XCTAssertEqual(value, expected, accuracy: 0.001) }
        XCTAssertFalse(burst.advance(1.0 / 60, reduceMotion: false))
        XCTAssertEqual(copy.particles, burst.particles)
        XCTAssertTrue(copy.advance(0.1, reduceMotion: true))
        XCTAssertEqual(copy.particles, burst.particles)
        let stars = BurstSimulation(.confetti, size: size, stars: true, reduceMotion: false, seed: 42)
        XCTAssertEqual(stars.particles.first?.size.width, 15.055010318756104)
    }

    func testBurstBridgeReadsTheStatusAndEmptyAnswers() throws {
        var strike = BurstSimulation(.strike, size: size, reduceMotion: false, seed: 42)
        XCTAssertEqual(strike.firstStep, 1.0 / 60)
        XCTAssertEqual(strike.particles.count, 7)
        XCTAssertFalse(strike.hidden)
        XCTAssertFalse(strike.advance(1.0 / 60, reduceMotion: false))
        let first = try XCTUnwrap(strike.particles.first)
        XCTAssertEqual(first.scale, 0.1, accuracy: 0.001)
        XCTAssertEqual(first.opacity, 1)
        XCTAssertFalse(strike.advance(1.0 / 60, reduceMotion: true))
        XCTAssertTrue(strike.hidden)
        XCTAssertTrue(strike.particles.isEmpty)
        let quiet = BurstSimulation(.strike, size: size, reduceMotion: true, seed: 42)
        XCTAssertTrue(quiet.hidden)
        XCTAssertTrue(quiet.particles.isEmpty)
        XCTAssertEqual(quiet.firstStep, 1.0 / 60)
        var empty = BurstSimulation(.strike, size: .zero, reduceMotion: false, seed: 42)
        XCTAssertNil(empty.firstStep)
        XCTAssertTrue(empty.particles.isEmpty)
        XCTAssertTrue(empty.advance(1.0 / 60, reduceMotion: false))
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
