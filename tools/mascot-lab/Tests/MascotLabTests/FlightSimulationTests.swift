import XCTest
import simd
@testable import MascotLab

final class FlightSimulationTests: XCTestCase {
    func testBoundedFlightAcrossSpeeds() {
        for speed: Float in [0.15,0.65,1.5] {
            var flight = FlightSimulation()
            for _ in 0..<7200 {
                flight.advance(delta: 1/120, speed: speed)
                XCTAssertTrue(flight.position.x.isFinite && flight.position.y.isFinite && flight.position.z.isFinite)
                XCTAssertLessThan(simd_length(flight.position),0.8)
                XCTAssertLessThan(simd_length(flight.velocity),1.5)
                XCTAssertEqual(simd_length(flight.forward),1,accuracy: 0.0001)
                XCTAssertEqual(simd_dot(flight.forward,flight.right),0,accuracy: 0.0001)
                XCTAssertLessThanOrEqual(abs(flight.bank),0.8)
            }
        }
    }

    func testFixedStepIsIndependentOfDisplayRefresh() {
        var slow = FlightSimulation()
        var fast = FlightSimulation()
        for _ in 0..<300 { slow.advance(delta: 1/30,speed: 0.65) }
        for _ in 0..<1200 { fast.advance(delta: 1/120,speed: 0.65) }
        XCTAssertLessThan(simd_distance(slow.position,fast.position),0.005)
        XCTAssertLessThan(simd_distance(slow.velocity,fast.velocity),0.005)
    }

    func testPauseAndLongFrameRemainStable() {
        var flight = FlightSimulation()
        let initial = flight.position
        flight.advance(delta: 0, speed: 1)
        XCTAssertEqual(flight.position,initial)
        flight.advance(delta: 20, speed: 1)
        XCTAssertLessThan(simd_distance(initial,flight.position),0.1)
    }
}
