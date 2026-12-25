import PlatformServices
import XCTest

final class PlatformNetworkTests: XCTestCase {
    private let queue = DispatchQueue(label: "network")
    private var paths: [PlatformNetworkPath] = []
    private let home = PlatformNetworkPath(isConnected: true, isMetered: false)
    private let phone = PlatformNetworkPath(isConnected: true, isMetered: true)

    private func makeWatch() -> PlatformWatch<PlatformNetworkPath> {
        PlatformWatch(queue: queue) { [unowned self] in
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

    func testAnAddressIsAWayOutWhateverTheSystemSays() {
        let paths = [(true, nil), (false, Data([10, 0, 0, 2])), (false, nil)].map { PlatformNetworkPath(isConnected: $0, isMetered: false, address: $1) }
        XCTAssertEqual(paths.map(\.hasWayOut), [true, true, false])
    }

    func testTheServiceOfTheSystemReplacesTheFallback() {
        final class Network: PlatformNetwork {
            func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
        }
        let network = Network()
        XCTAssertTrue(Platform.headless(network: network).network === network)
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
        watch.refresh { _ in XCTFail("Read after cancel") }
        queue.resume()
        XCTAssertEqual(reported(), [])
        XCTAssertEqual(stopped, 1)
        watch.follow(PlatformBlockObservation { stopped += 1 })
        XCTAssertEqual(stopped, 2)
    }

    func testReleasingTheHandlerCanCancelTheSameWatch() {
        let stopped = expectation(description: "cancelled")
        weak var observation: PlatformObservation?
        let watch = PlatformWatch<PlatformNetworkPath>(queue: queue) { [token = PlatformBlockObservation { observation?.cancel() }] _ in
            token.cancel()
        }
        observation = watch
        queue.async { watch.cancel(); stopped.fulfill() }
        wait(for: [stopped], timeout: 3)
    }

    func testDroppingTheWatchStopsFollowing() {
        final class Changes: PlatformObservation {
            var isCancelled = false
            func cancel() { isCancelled = true }
        }
        let changes = Changes()
        var watch: PlatformWatch<PlatformNetworkPath>? = makeWatch()
        watch?.follow(changes)
        XCTAssertFalse(changes.isCancelled)
        watch = nil
        XCTAssertTrue(changes.isCancelled)
    }
}
