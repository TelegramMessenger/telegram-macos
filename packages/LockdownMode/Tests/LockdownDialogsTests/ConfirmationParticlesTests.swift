import XCTest
@testable import LockdownDialogs

final class ConfirmationParticlesTests: XCTestCase {
    func testFramesStayBoundedAcrossEdgeInputsAndTheRingWraps() {
        let particles = ConfirmationParticles()
        let inputs: [(CGSize, CGFloat, Int)] = [(.zero, 0, 1), (CGSize(width: 1, height: 1), 1, 1), (CGSize(width: 46, height: 40), 0.5, 3), (CGSize(width: 10_000, height: 40), 0.999, 100)]
        let frames = (inputs + Array(repeating: (CGSize(width: 300, height: 40), 0.5, 1), count: 500)).map { particles.advance(size: $0.0, progress: $0.1, steps: $0.2) }
        XCTAssertTrue(frames.allSatisfy { $0.count == 242 && $0[121] == SIMD4(0, -100, 0, 0) })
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
        let frames = steps.map { particles.advance(size: CGSize(width: $0.width, height: 40), progress: $0.progress, steps: 1, delta: $0.delta, reduced: $0.reduced) }
        var time: Float = 0
        for (index, (step, frame)) in zip(steps, frames).enumerated() {
            time += step.elapsed
            XCTAssertEqual(frame[0], SIMD4(step.edge, time, Float(step.progress), step.reduced ? 1 : 0))
            XCTAssertEqual(frame[1 + index], SIMD4(step.edge, time, Float(step.progress), step.emits))
            XCTAssertEqual((122..<242).filter { frame[$0] == SIMD4(time, 1, 0, 0) }, Array(step.restored))
        }
    }
}
