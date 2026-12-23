import XCTest
@testable import LockdownDialogs

final class ConfirmationParticlesTests: XCTestCase {
    func testFramesStayBoundedAcrossEdgeInputsAndTheRingWraps() {
        let particles = ConfirmationParticles()
        let inputs: [(CGSize, CGFloat, Int)] = [(.zero, 0, 1), (CGSize(width: 1, height: 1), 1, 1), (CGSize(width: 46, height: 40), 0.5, 3), (CGSize(width: 10_000, height: 40), 0.999, 100)]
        let frames = (inputs + Array(repeating: (CGSize(width: 300, height: 40), 0.5, 1), count: 500)).map { particles.advance(size: $0.0, progress: $0.1, steps: $0.2) }
        XCTAssertTrue(frames.allSatisfy { $0.count == 242 && $0[121] == ConfirmationParticleValue(0, -100, 0, 0) })
        XCTAssertTrue(frames.allSatisfy { $0.sprites.count == ConfirmationParticles.instanceCount })
        XCTAssertTrue(frames.allSatisfy { $0.sprites.allSatisfy { $0.alpha >= 0 && $0.alpha <= 1 } })
        XCTAssertEqual(frames.prefix(4).map { $0[0].z }, inputs.map { Float($0.1) })
        XCTAssertTrue(frames[503][1...120].allSatisfy { $0.w == 1 })
        XCTAssertEqual(ConfirmationParticles.instanceCount, 11_520)
    }

    func testForwardReversalResizeReducedMotionLargeStepAndCancellation() {
        let particles = ConfirmationParticles()
        let steps: [(width: CGFloat, progress: CGFloat, delta: Double, reduced: Bool, edge: Float, elapsed: Float, emits: Float, restored: Range<Int>)] = [
            (300, 0.8, 0.01, false, 226.2, 0.01, 1, 0..<0), (300, 0.2, 0.01, false, 73.8, 0.01, 1, 152..<212), (300, 0.5, 0.01, false, 150, 0.01, 1, 0..<0),
            (100, 0.5, 0.01, false, 50, 0.01, 1, 182..<242), (300, 0.6, 10, true, 175.4, 0.05, 0, 0..<0), (300, 0, 0.01, false, 0, 0.01, 0, 122..<192),
        ]
        let inputs = steps.map { ConfirmationParticleInput(size: CGSize(width: $0.width, height: 40), progress: $0.progress, delta: $0.delta, reducedMotion: $0.reduced) }
        let frames = inputs.map { particles.advance($0) }
        var time: Float = 0
        for (index, (step, frame)) in zip(steps, frames).enumerated() {
            time += step.elapsed
            XCTAssertEqual(frame[0], ConfirmationParticleValue(step.edge, time, Float(step.progress), step.reduced ? 1 : 0))
            XCTAssertEqual(frame[1 + index], ConfirmationParticleValue(step.edge, time, Float(step.progress), step.emits))
            XCTAssertEqual((122..<242).filter { frame[$0] == ConfirmationParticleValue(time, 1, 0, 0) }, Array(step.restored))
            XCTAssertEqual(frame.sprites.count, 11_520)
            XCTAssertTrue(frame.sprites.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.radius.isFinite && $0.alpha.isFinite && $0.shade.isFinite })
            XCTAssertTrue(frame.sprites.allSatisfy { $0.alpha >= 0 && $0.alpha <= 1 })
            XCTAssertEqual(frame.spriteBuffer.count, frame.sprites.count * 8)
            for index in frame.sprites.indices {
                XCTAssertEqual(frame.spriteBuffer[index * 8], frame.sprites[index].x)
                XCTAssertEqual(frame.spriteBuffer[index * 8 + 1], frame.sprites[index].y)
                XCTAssertEqual(frame.spriteBuffer[index * 8 + 2], frame.sprites[index].radius)
                XCTAssertEqual(frame.spriteBuffer[index * 8 + 3], frame.sprites[index].alpha)
                XCTAssertEqual(frame.spriteBuffer[index * 8 + 4], frame.sprites[index].shade)
            }
        }

        let forward = frames[0].sprites
        XCTAssertGreaterThan(forward[0..<7680].filter { $0.alpha > 0 }.count, 0)
        XCTAssertEqual(forward[7680...].filter { $0.alpha > 0 }.count, 0)

        let reversed = frames[1].sprites
        XCTAssertGreaterThan(reversed[7680...].filter { $0.alpha > 0 }.count, 0)
        let restoredColumns = (0..<120).filter { column in
            reversed[(7680 + column * 32)..<(7680 + (column + 1) * 32)].contains { $0.alpha > 0 }
        }
        XCTAssertEqual(restoredColumns, Array(30..<90))

        XCTAssertNotEqual(frames[2].sprites.map(\.x), frames[3].sprites.map(\.x))
        XCTAssertEqual(frames[3].width, 100)
        XCTAssertGreaterThan(frames[3].sprites[7680...].filter { $0.alpha > 0 }.count, 0)

        XCTAssertTrue(frames[4].sprites.allSatisfy { $0.alpha == 0 })
        XCTAssertEqual(frames[4][0].y - frames[3][0].y, 0.05, accuracy: 0.00001)

        XCTAssertEqual(frames[5][0].z, 0)
        XCTAssertEqual(frames[5][0].x, 0)
        XCTAssertEqual(frames[5][6].w, 0)
        XCTAssertGreaterThan(frames[5].sprites[7680...].filter { $0.alpha > 0 }.count, 0)
    }

    func testRepeatedInputsProduceTheSameSprites() {
        let input = ConfirmationParticleInput(size: CGSize(width: 330, height: 46), progress: 0.45, delta: 1 / 60)
        let first = ConfirmationParticles()
        let second = ConfirmationParticles()
        var left = first.advance(input)
        var right = second.advance(input)
        for progress in [0.5, 0.6, 0.3, 0.0] as [CGFloat] {
            let next = ConfirmationParticleInput(size: input.size, progress: progress, delta: 1 / 60)
            left = first.advance(next)
            right = second.advance(next)
            XCTAssertEqual(left, right)
        }
        XCTAssertEqual(left.sprites.count, ConfirmationParticles.instanceCount)
    }

    func testUniformsKeepTrackAndOverlayCoordinatesSeparate() {
        let size = CGSize(width: 330, height: 46)
        let frame = ConfirmationParticles().advance(size: size, progress: 0, steps: 1)
        let color = SIMD4<Float>(0.2, 0.4, 0.6, 1)
        let caption = CGRect(x: 82, y: 12, width: 166, height: 22)
        let track = frame.uniforms(color: color, scale: 2, phase: 0.75, caption: caption)
        XCTAssertEqual(track.0, color)
        XCTAssertEqual(track.1, SIMD4(330, 94, 2, 0.75))
        XCTAssertEqual(track.2, SIMD4(82, 12, 166, 22))
        XCTAssertEqual(track.3, SIMD4(0, 24, 330, 46))
        let overlay = frame.uniforms(color: color, scale: 1, phase: 0.25, caption: .zero,
                                     canvas: CGSize(width: 800, height: 600), origin: CGPoint(x: -2, y: 42))
        XCTAssertEqual(overlay.0, color)
        XCTAssertEqual(overlay.1, SIMD4(800, 600, 1, 0.25))
        XCTAssertEqual(overlay.2, .zero)
        XCTAssertEqual(overlay.3, SIMD4(-2, 42, 330, 46))
    }

    func testConfirmationStaysUsableWithoutDrawingParticles() {
        AlertsTestTheme.installIfNeeded()
        let slider = ConfirmationSlider()
        var landed: [CGFloat] = []
        slider.slide(to: 1, duration: 0.3) { landed.append(1) }
        slider.slide(to: 0, duration: 0.36) { landed.append(0) }
        XCTAssertEqual(landed, [1, 0])
        XCTAssertNotNil(slider.layer(for: "lockdownConfirm:particles"))
        XCTAssertNotNil(slider.layer(for: "lockdownConfirm:ash"))

        let session = LockdownConfirmationSession { _ in }
        var results: [Bool] = []
        let cancelling = LockdownConfirmationSession { results.append($0) }
        cancelling.finish(.bool(false))
        cancelling.finish(.bool(true))
        cancelling.close()
        XCTAssertEqual(results, [false])
        var confirmed: [Bool] = []
        let confirming = LockdownConfirmationSession { confirmed.append($0) }
        confirming.finish(.bool(true))
        confirming.close()
        XCTAssertEqual(confirmed, [true])
        session.close()
    }
}
