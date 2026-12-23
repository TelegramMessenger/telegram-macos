import Foundation
import PlatformServices
import XCTest

final class NotificationObservationTests: XCTestCase {
    private let names = [Notification.Name("org.telegram.test.first"), Notification.Name("org.telegram.test.second")]

    func testEveryNameCallsTheHandlerUntilCancelled() {
        let center = NotificationCenter()
        var calls = 0
        let observation = center.observe(names) { calls += 1 }
        names.forEach { center.post(name: $0, object: nil) }
        center.post(name: Notification.Name("org.telegram.test.other"), object: nil)
        XCTAssertEqual(calls, 2)
        observation.cancel()
        names.forEach { center.post(name: $0, object: nil) }
        XCTAssertEqual(calls, 2)
    }

    func testAnObjectLimitsTheNotificationsAndReleasingTheTokenStopsThem() {
        final class Sender {}
        let center = NotificationCenter(), sender = Sender()
        var calls = 0
        var observation: PlatformObservation? = center.observe(names, object: sender) { calls += 1 }
        XCTAssertNotNil(observation)
        center.post(name: names[0], object: Sender())
        center.post(name: names[0], object: nil)
        XCTAssertEqual(calls, 0)
        center.post(name: names[1], object: sender)
        XCTAssertEqual(calls, 1)
        observation = nil
        center.post(name: names[1], object: sender)
        XCTAssertEqual(calls, 1)
    }
}
