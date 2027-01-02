import UITestSupport
import XCTest
@testable import LockdownDialogs

final class ConfirmationParticlesTests: XCTestCase {
    func testEveryNumberReachesTheParticles() {
        let size = CGSize(width: 330, height: 46), particles = ConfirmationParticles()
        let progress: [CGFloat] = (0 ..< 60).map { CGFloat($0) / 120 } + (1 ..< 13).map { max(0, 0.5 - CGFloat($0) / 30) }
        let held = progress.map { particles.advance(size: size, progress: $0, steps: 1) }[71]
        XCTAssertEqual(held.values.count, 242)
        XCTAssertEqual(held.spriteBuffer.count, 11_520 * 8)
        let expected: [Int: [Float]] = [2247: [114.94637, 66.09383, 0.54142296, 0.58075535, 0.7878906], 8934: [107.6889, 41.16324, 0.29850435, 0.83449495, 0.67022705]]
        for (place, sprite) in expected {
            for (index, value) in sprite.enumerated() { XCTAssertEqual(held.spriteBuffer[place * 8 + index], value, accuracy: 0.0001) }
        }
        let frames = [(3, false, true), (1, true, true), (1, false, false)].map { ConfirmationParticles().advance(size: size, progress: 0.8, steps: $0.0, delta: 0.01, reduced: $0.1, emitting: $0.2) }
        XCTAssertEqual(frames.map { $0[0].y }, [0.03, 0.01, 0.01])
        XCTAssertEqual(frames.map { $0[0].w }, [0, 1, 0])
        XCTAssertEqual(frames.map { $0[1].w }, [1, 0, 0])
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
        _ = TestTheme.systemGlassOnce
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
