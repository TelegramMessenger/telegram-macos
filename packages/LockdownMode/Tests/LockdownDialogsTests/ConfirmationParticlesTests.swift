import XCTest
@testable import LockdownDialogs

final class ConfirmationParticlesTests: XCTestCase {
    func testFramesKeepTheirSizeAcrossEdgeInputs() {
        let particles = ConfirmationParticles()
        let inputs: [(CGSize, CGFloat, Int)] = [(.zero, 0, 1), (CGSize(width: 1, height: 1), 1, 1), (CGSize(width: 46, height: 40), 0.5, 3), (CGSize(width: 10_000, height: 40), 0.999, 100)]
        for (size, progress, steps) in inputs {
            let frame = particles.advance(size: size, progress: progress, steps: steps)
            XCTAssertEqual(frame.count, 242)
            XCTAssertEqual(frame[0][2], Float(progress))
        }
    }

    func testCursorWrapsInsideTheBirthRing() {
        let particles = ConfirmationParticles()
        var frame: [SIMD4<Float>] = []
        for _ in 0..<500 {
            frame = particles.advance(size: CGSize(width: 300, height: 40), progress: 0.5, steps: 1)
        }
        XCTAssertEqual(frame.count, 242)
        XCTAssertTrue(frame[1...120].contains { $0[3] == 1 })
    }

    func testReturnedFrameIsASnapshot() {
        let particles = ConfirmationParticles()
        let first = particles.advance(size: CGSize(width: 300, height: 40), progress: 0.2, steps: 1)
        _ = particles.advance(size: CGSize(width: 300, height: 40), progress: 0.8, steps: 1)
        XCTAssertEqual(first[0][2], 0.2, accuracy: 0.0001)
    }
}
