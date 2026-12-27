import CoreLocation
import PlatformServices
import XCTest
@testable import PlatformMac

@available(macOS 11.0, *)
private final class FakeManager: CLLocationManager {
    var status = CLAuthorizationStatus.notDetermined
    var calls: [String] = []

    override var authorizationStatus: CLAuthorizationStatus { status }
    override func requestWhenInUseAuthorization() { calls.append("authorize") }
    override func requestLocation() { calls.append("request") }
    override func startUpdatingLocation() { calls.append("start") }
    override func stopUpdatingLocation() { calls.append("stop") }
}

extension XCTestCase {
    func drainMain() {
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}

@available(macOS 11.0, *)
final class MacLocationTests: XCTestCase {
    private let manager = FakeManager()
    private var isEnabled = true
    private var results: [Result<PlatformLocationFix, PlatformLocationError>] = []
    private var request: PlatformObservation?

    private func begin(_ status: CLAuthorizationStatus, accuracy: PlatformLocationAccuracy = .neighborhood) {
        manager.status = status
        manager.calls = []
        results = []
        request = MacLocation(isEnabled: { [unowned self] in self.isEnabled }, makeManager: { [unowned self] in self.manager }).requestFix(accuracy: accuracy) { [unowned self] in self.results.append($0) }
        XCTAssertEqual(results, [])
        drainMain()
    }

    private func authorize(_ status: CLAuthorizationStatus) {
        manager.status = status
        manager.delegate?.locationManagerDidChangeAuthorization?(manager)
    }

    private func place(_ latitude: Double = 50.45, accuracy: Double = 25) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 30.52), altitude: 120, horizontalAccuracy: accuracy, verticalAccuracy: 4,
                   course: 90, courseAccuracy: 5, speed: 1.5, speedAccuracy: 0.5, timestamp: Date(timeIntervalSince1970: 1_000))
    }

    func testAnAllowedRequestReturnsTheNewestValidPlaceOnce() throws {
        begin(.authorizedAlways)
        XCTAssertEqual(manager.calls, ["request"])
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyThreeKilometers)
        let delegate = try XCTUnwrap(manager.delegate)
        delegate.locationManager?(manager, didUpdateLocations: [place(1), place(2), place(3, accuracy: -1)])
        delegate.locationManager?(manager, didUpdateLocations: [place(4)])
        XCTAssertEqual(results, [.success(try XCTUnwrap(PlatformLocationFix(latitude: 2, longitude: 30.52, accuracy: 25, altitude: 120, altitudeAccuracy: 4, course: 90, courseAccuracy: 5, speed: 1.5, speedAccuracy: 0.5, date: Date(timeIntervalSince1970: 1_000))))])
        XCTAssertNil(manager.delegate)
        XCTAssertEqual(manager.calls, ["request", "stop"])
        begin(.authorizedAlways, accuracy: .street)
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyHundredMeters)
    }

    func testPermissionIsAskedForOnce() {
        begin(.notDetermined)
        authorize(.notDetermined)
        XCTAssertEqual(manager.calls, ["authorize"])
        authorize(.authorizedAlways)
        authorize(.authorizedAlways)
        XCTAssertEqual(manager.calls, ["authorize", "request"])
        XCTAssertEqual(results, [])
    }

    func testEveryRefusalHasItsReason() {
        for (status, error) in [(.denied, .denied), (.restricted, .restricted)] as [(CLAuthorizationStatus, PlatformLocationError)] {
            begin(status)
            XCTAssertEqual(results, [.failure(error)])
        }
        for (code, error) in [(.denied, .denied), (.locationUnknown, .unavailable), (.network, .unavailable)] as [(CLError.Code, PlatformLocationError)] {
            begin(.authorizedAlways)
            manager.delegate?.locationManager?(manager, didFailWithError: CLError(code))
            XCTAssertEqual(results, [.failure(error)])
        }
        begin(.authorizedAlways)
        manager.delegate?.locationManager?(manager, didUpdateLocations: [place(accuracy: -1)])
        XCTAssertEqual(results, [.failure(.unavailable)])
        isEnabled = false
        begin(.authorizedAlways)
        XCTAssertEqual(results, [.failure(.disabled)])
        XCTAssertEqual(manager.calls, [])
    }

    func testACancelledRequestStopsTheManager() {
        begin(.authorizedAlways)
        request = nil
        drainMain()
        XCTAssertNil(manager.delegate)
        XCTAssertEqual(manager.calls, ["request", "stop"])
        XCTAssertEqual(results, [])
    }

    func testARequestFromAnotherThreadStartsOnTheMainThread() {
        manager.status = .denied
        let finished = expectation(description: "finished")
        DispatchQueue.global().async { [self] in
            request = MacLocation(isEnabled: { true }, makeManager: { [unowned self] in self.manager }).requestFix(accuracy: .street) { result in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(result, .failure(.denied))
                finished.fulfill()
            }
        }
        wait(for: [finished], timeout: 5)
    }

    func testUnknownMeasurementsAreLeftOut() throws {
        let fix = try XCTUnwrap(PlatformLocationFix(CLLocation(latitude: 1, longitude: 2)))
        XCTAssertEqual([fix.altitude, fix.altitudeAccuracy, fix.course, fix.courseAccuracy, fix.speed, fix.speedAccuracy], [nil, nil, nil, nil, nil, nil])
    }

    func testAltitudeNeedsAFiniteNonnegativeAccuracy() throws {
        for (accuracy, isKnown) in [(0, true), (4, true), (-1, false), (.infinity, false), (.nan, false)] as [(Double, Bool)] {
            let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 2), altitude: 120, horizontalAccuracy: 25, verticalAccuracy: accuracy, timestamp: Date())
            let fix = try XCTUnwrap(PlatformLocationFix(location))
            XCTAssertEqual(fix.altitude, isKnown ? 120 : nil)
            XCTAssertEqual(fix.altitudeAccuracy, isKnown ? accuracy : nil)
        }
    }
}
