import PlatformServices
import XCTest

final class PlatformObserversTests: XCTestCase {
    func testOnlyCurrentObserversAreTold() {
        let observers = PlatformObservers()
        var first = 0, second = 0
        let one = observers.add { first += 1 }
        let two = observers.add { second += 1 }
        observers.notify()
        one.cancel()
        observers.notify()
        XCTAssertEqual([first, second], [1, 2])
        two.cancel()
        observers.notify()
        XCTAssertEqual([first, second], [1, 2])
    }
}
