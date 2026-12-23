import PlatformServices
import XCTest

final class PlatformNetworkTests: XCTestCase {
    private let queue = DispatchQueue(label: "network")
    private var paths: [PlatformNetworkPath] = []
    private let home = PlatformNetworkPath(isConnected: true, isMetered: false)
    private let phone = PlatformNetworkPath(isConnected: true, isMetered: true)

    private func makeWatch() -> PlatformNetworkWatch {
        PlatformNetworkWatch(queue: queue) { [unowned self] in
            dispatchPrecondition(condition: .onQueue(self.queue))
            self.paths.append($0)
        }
    }

    private func reported() -> [PlatformNetworkPath] { queue.sync { paths } }

    func testWithoutAProviderTheConnectionIsAssumedToCostMoney() {
        let observation = Platform.headless().network.observePath(on: queue) { [unowned self] in self.paths.append($0) }
        XCTAssertEqual(reported(), [PlatformNetworkPath(isConnected: true, isMetered: true)])
        observation.cancel()
    }

    func testOnlyADifferentPathIsReported() {
        let watch = makeWatch()
        for path in [home, home, phone, phone, home] {
            watch.refresh { $0(path) }
            _ = reported()
        }
        XCTAssertEqual(reported(), [home, phone, home])
    }

    func testAnAnswerToAnOlderRequestIsDropped() {
        let watch = makeWatch()
        var replies: [(PlatformNetworkPath) -> Void] = []
        watch.refresh { replies.append($0) }
        watch.refresh { replies.append($0) }
        replies[1](home)
        replies[0](phone)
        XCTAssertEqual(reported(), [home])
    }

    func testNothingIsReportedAfterCancelling() {
        let watch = makeWatch()
        var stopped = 0
        watch.follow(PlatformBlockObservation { stopped += 1 })
        queue.suspend()
        watch.refresh { [home] in $0(home) }
        watch.cancel()
        watch.refresh { _ in XCTFail("A cancelled watch started a new read") }
        queue.resume()
        XCTAssertEqual(reported(), [])
        XCTAssertEqual(stopped, 1)
        watch.follow(PlatformBlockObservation { stopped += 1 })
        XCTAssertEqual(stopped, 2)
    }

    func testReleasingTheHandlerCanCancelTheWatchAgain() {
        weak var subscription: PlatformObservation?
        let released = expectation(description: "handler released")
        func cleanUp() {
            subscription?.cancel()
            released.fulfill()
        }
        let watch = PlatformNetworkWatch(queue: queue) { [token = PlatformBlockObservation(cleanUp)] _ in
            withExtendedLifetime(token) {}
        }
        subscription = watch
        queue.async { watch.cancel() }
        wait(for: [released], timeout: 2)
    }

    func testDroppingTheWatchStopsFollowing() {
        final class Changes: PlatformObservation {
            var isCancelled = false
            func cancel() { isCancelled = true }
        }
        let changes = Changes()
        var watch: PlatformNetworkWatch? = makeWatch()
        watch?.follow(changes)
        XCTAssertFalse(changes.isCancelled)
        watch = nil
        XCTAssertTrue(changes.isCancelled)
    }
}
