import Foundation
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

    func testAnObserverCancelledByAnotherIsNotTold() {
        let observers = PlatformObservers()
        var observations: [PlatformObservation] = [], told = 0
        for other in [1, 0] {
            observations.append(observers.add {
                told += 1
                observations[other].cancel()
            })
        }
        observers.notify()
        XCTAssertEqual(told, 1)
    }

    func testCancellingAnObserverCanReleaseAnotherObservation() {
        let observers = PlatformObservers(), cancelled = expectation(description: "cancelled")
        let observation = observers.add { [other = observers.add {}] in other.cancel() }
        DispatchQueue.global().async {
            observation.cancel()
            cancelled.fulfill()
        }
        wait(for: [cancelled], timeout: 10)
    }
}
