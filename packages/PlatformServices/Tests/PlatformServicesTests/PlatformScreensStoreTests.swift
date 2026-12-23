import PlatformServices
import XCTest

final class PlatformScreensStoreTests: XCTestCase {
    func testObserverCancelledDuringRefreshIsSkipped() {
        var layout = 0
        let store = PlatformScreensStore(initial: layout, readLayout: { layout }, readScreens: { _ in [] },
                                         observeChanges: { _ in PlatformBlockObservation {} })
        var first: PlatformObservation?
        var second: PlatformObservation?
        var calls: [Int] = []
        first = store.observeParameters { calls.append(1); second?.cancel() }
        second = store.observeParameters { calls.append(2); first?.cancel() }

        layout = 1
        store.refresh()
        XCTAssertEqual(calls, [1])
        store.refresh()
        XCTAssertEqual(calls, [1])
        withExtendedLifetime((first, second)) {}
    }
}
