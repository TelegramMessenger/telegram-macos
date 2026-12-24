import XCTest
import RadialDust

final class RadialDustTests: XCTestCase {
    func testOffsetOriginAndResize() {
        let panel = CGRect(x: 10, y: -4, width: 6, height: 8)
        let program = RadialDustProgram(panel: panel, origin: CGPoint(x: 13, y: 0), cellSize: 2)
        XCTAssertEqual(program?.instances, 13)
        for width in [100, 200] {
            let frame = program?.uniforms(size: CGSize(width: width, height: 50), elapsed: 0.25)
            XCTAssertEqual(frame, [SIMD4(Float(width), 50, 0.25, 5), SIMD4(10, -4, 6, 8), SIMD4(13, 0, 3, 4)])
        }
    }

    func testBudgetAndInvalidGeometry() {
        let panel = CGRect(x: 0, y: 0, width: 65536, height: 65536)
        let program = RadialDustProgram(panel: panel, origin: .zero, cellSize: 1)
        XCTAssertEqual(program?.instances, 1_048_577)
        XCTAssertNil(program?.uniforms(size: .zero, elapsed: 0))
        XCTAssertNil(program?.uniforms(size: panel.size, elapsed: .nan))
        XCTAssertNil(RadialDustProgram(panel: panel, origin: CGPoint(x: CGFloat.nan, y: 0), cellSize: 1))
        XCTAssertEqual(RadialDustProgram.opacity(elapsed: 0.2, animated: false), 0)
        XCTAssertGreaterThan(RadialDustProgram.opacity(elapsed: 0.2, animated: true), 0)
    }
}
