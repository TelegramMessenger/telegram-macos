import XCTest
@testable import DataUsageUI

final class StorageUsageHostPolicyTests: XCTestCase {
    func testTabRouteAcceptsAllowedTabsAndRejectsOthers() {
        for tab in ["peers", "media", "files", "music", "voice"] {
            XCTAssertEqual(StorageUsageTabRoute.tab(from: "storageUsage:page:\(tab)"), tab)
        }
        XCTAssertNil(StorageUsageTabRoute.tab(from: "storageUsage:page:unknown"))
        XCTAssertNil(StorageUsageTabRoute.tab(from: "storageUsage:page:"))
        XCTAssertNil(StorageUsageTabRoute.tab(from: "other:page:peers"))
    }

    func testVideoKeyStripsPrefix() {
        XCTAssertEqual(StorageUsageTabRoute.videoKey(from: "storage-video:12345"), "12345")
        XCTAssertEqual(StorageUsageTabRoute.videoKey(from: "storage-video:"), "")
        XCTAssertNil(StorageUsageTabRoute.videoKey(from: "storage:12345"))
    }

    func testScrollHandoffPlansAllBranches() {
        XCTAssertEqual(
            StorageUsageScrollHandoff.plan(paneTop: 100, topInset: 64, innerOffsetY: 0, outerOffsetY: 20, scrollingDeltaY: -5),
            .forwardToOuter(scrollOuterToY: nil)
        )
        XCTAssertEqual(
            StorageUsageScrollHandoff.plan(paneTop: 64.5, topInset: 64, innerOffsetY: 0, outerOffsetY: 20, scrollingDeltaY: 4),
            .forwardToOuter(scrollOuterToY: 20.5)
        )
        XCTAssertEqual(
            StorageUsageScrollHandoff.plan(paneTop: 64, topInset: 64, innerOffsetY: 0, outerOffsetY: 20, scrollingDeltaY: 0),
            .ignore
        )
        XCTAssertEqual(
            StorageUsageScrollHandoff.plan(paneTop: 64, topInset: 64, innerOffsetY: 0, outerOffsetY: 20, scrollingDeltaY: -3),
            .ignore
        )
        XCTAssertEqual(
            StorageUsageScrollHandoff.plan(paneTop: 100, topInset: 64, innerOffsetY: 12, outerOffsetY: 20, scrollingDeltaY: 4),
            .ignore
        )
    }

    func testShownCounterTransitionsAndClampsAtZero() {
        let first = StorageUsageShownCounter.step(current: 0, shown: true)
        XCTAssertEqual(first.next, 1)
        XCTAssertEqual(first.transition, .appear)

        let second = StorageUsageShownCounter.step(current: 1, shown: true)
        XCTAssertEqual(second.next, 2)
        XCTAssertEqual(second.transition, .none)

        let third = StorageUsageShownCounter.step(current: 2, shown: false)
        XCTAssertEqual(third.next, 1)
        XCTAssertEqual(third.transition, .none)

        let fourth = StorageUsageShownCounter.step(current: 1, shown: false)
        XCTAssertEqual(fourth.next, 0)
        XCTAssertEqual(fourth.transition, .disappear)

        let clamped = StorageUsageShownCounter.step(current: 0, shown: false)
        XCTAssertEqual(clamped.next, 0)
        XCTAssertEqual(clamped.transition, .none)
    }
}
