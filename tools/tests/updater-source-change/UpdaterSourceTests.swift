import Foundation
import XCTest
import SwiftSignalKit

final class SUAppcastItem: NSObject {}
final class AccountContext {}

final class FakeDriver {
    let source: UpdaterSource
    init(_ source: UpdaterSource) { self.source = source }
}
var driver: FakeDriver?
var checks = 0
func makeUpdateDriver(_ source: UpdaterSource) -> FakeDriver { FakeDriver(source) }
func resetUpdater() { checks += 1 }

__LOADING__
__SHARED__
__SOURCE__
__RESET__

final class UpdaterSourceTests: XCTestCase {
    let item = SUAppcastItem()
    let first = AccountContext()
    let second = AccountContext()

    override func setUp() {
        super.setUp()
        set(.uptodate)
        drain()
        updaterSource = nil
        driver = nil
        set(.nonInited)
        drain()
        updater_resetWithUpdaterSource(.internal(context: first))
        checks = 0
    }

    func set(_ state: AppUpdateLoadingState) {
        updateState { $0.withUpdatedLoadingState(state) }
    }

    func drain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    var loadingState: AppUpdateLoadingState { stateValue.with { $0.loadingState } }

    func testAccountSwitchDuringDownloadKeepsTheDownload() {
        set(.loading(item: item, current: 10, total: 100))
        let downloading = driver
        updater_resetWithUpdaterSource(.internal(context: second))
        drain()
        XCTAssertEqual(loadingState, .loading(item: item, current: 10, total: 100))
        XCTAssertTrue(driver === downloading)
        XCTAssertEqual(checks, 0)
    }

    func testAccountSwitchDuringUnarchiveOrInstallKeepsIt() {
        for state in [AppUpdateLoadingState.unarchiving(item), .installing] {
            set(state)
            let working = driver
            updater_resetWithUpdaterSource(.internal(context: second))
            drain()
            XCTAssertEqual(loadingState, state)
            XCTAssertTrue(driver === working)
            XCTAssertEqual(checks, 0)
        }
    }

    func testSameSourceDuringDownloadDoesNotRestartIt() {
        set(.loading(item: item, current: 10, total: 100))
        updater_resetWithUpdaterSource(.internal(context: first))
        drain()
        XCTAssertEqual(loadingState, .loading(item: item, current: 10, total: 100))
        XCTAssertEqual(checks, 0)
    }

    func testDeferredSourceAppliesWhenTheDownloadIsReady() {
        set(.loading(item: item, current: 10, total: 100))
        let downloading = driver
        updater_resetWithUpdaterSource(.internal(context: second))
        set(.readyToInstall(item))
        drain()
        XCTAssertEqual(updaterSource, .internal(context: second))
        XCTAssertTrue(driver === downloading)
        XCTAssertEqual(loadingState, .readyToInstall(item))
        XCTAssertEqual(checks, 1)
    }

    func testDeferredSourceAppliesWhenTheDownloadFails() {
        set(.loading(item: item, current: 10, total: 100))
        updater_resetWithUpdaterSource(.internal(context: second))
        set(.failed(NSError(domain: "test", code: 1)))
        drain()
        XCTAssertEqual(updaterSource, .internal(context: second))
        XCTAssertEqual(driver?.source, .internal(context: second))
        XCTAssertEqual(loadingState, .initializing)
        XCTAssertEqual(checks, 1)
    }

    func testSourceChangeWhileCheckingStartsTheNewDriversCheck() {
        XCTAssertEqual(loadingState, .initializing)
        updater_resetWithUpdaterSource(.internal(context: second))
        XCTAssertEqual(driver?.source, .internal(context: second))
        XCTAssertEqual(checks, 1)
    }

    func testSameSourceWhileCheckingDoesNotCheckTwice() {
        updater_resetWithUpdaterSource(.internal(context: first))
        XCTAssertEqual(checks, 0)
    }

    func testSourceChangeWhenIdleReplacesTheDriverAndChecks() {
        set(.uptodate)
        drain()
        updater_resetWithUpdaterSource(.internal(context: second))
        XCTAssertEqual(driver?.source, .internal(context: second))
        XCTAssertEqual(loadingState, .initializing)
        XCTAssertEqual(checks, 1)
    }

    func testNewerSourceSupersedesThePendingSourceBeforeQueuedApply() {
        set(.loading(item: item, current: 10, total: 100))
        updater_resetWithUpdaterSource(.internal(context: second))
        set(.uptodate)
        updater_resetWithUpdaterSource(.external(context: nil))
        drain()
        XCTAssertEqual(updaterSource, .external(context: nil))
        XCTAssertEqual(driver?.source, .external(context: nil))
        XCTAssertEqual(checks, 1)
    }
}
