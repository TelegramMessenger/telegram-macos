import Foundation
import FoundationUtils
import SwiftSignalKit
import XCTest
@testable import DataUsageUI

final class LowDiskSpaceTests: XCTestCase {
    private let space = ValuePromise<UInt64?>(nil, ignoreRepeated: false), isReady = ValuePromise(true)
    private var now = 1_000_000.0, warnings: [UInt64] = []

    private func start(_ last: Atomic<TimeInterval?> = Atomic(value: nil)) -> Disposable {
        LowDiskSpace.warnings(space.get(), isReady: isReady.get(), last: last, now: { [unowned self] in now }).start(next: { [unowned self] in warnings.append($0) })
    }

    func testItWarnsBelowFiveGigabytesAndAtMostEveryThreeHours() {
        let disposable = start()
        defer { disposable.dispose() }
        for free in [nil, 5, 100] as [UInt64?] { space.set(free) }
        XCTAssertEqual(warnings, [])
        space.set(4)
        XCTAssertEqual(warnings, [4])
        for _ in 0 ..< 6 {
            now += 30 * 60
            space.set(3)
        }
        XCTAssertEqual(warnings, [4])
        now += 1
        space.set(0)
        XCTAssertEqual(warnings, [4, 0])
    }

    func testItWaitsUntilTheAppIsActive() {
        isReady.set(false)
        let disposable = start()
        defer { disposable.dispose() }
        space.set(2)
        XCTAssertEqual(warnings, [])
        isReady.set(true)
        XCTAssertEqual(warnings, [2])
        isReady.set(false)
        now += 4 * 60 * 60
        space.set(1)
        XCTAssertEqual(warnings, [2])
        isReady.set(true)
        XCTAssertEqual(warnings, [2, 1])
    }

    func testAnotherAccountDoesNotRepeatTheWarning() {
        let last = Atomic<TimeInterval?>(value: nil)
        start(last).dispose()
        space.set(1)
        let disposables = [start(last), start(last)]
        defer { disposables.forEach { $0.dispose() } }
        XCTAssertEqual(warnings, [1])
    }

    func testTheFreeSpaceOfAFolderIsKnown() {
        XCTAssertNotNil(freeSystemGigabytes())
        XCTAssertNotNil(freeSystemGigabytes(at: FileManager.default.temporaryDirectory.path))
        XCTAssertNil(freeSystemGigabytes(at: "/no/such/folder"))
    }
}
