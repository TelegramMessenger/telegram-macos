import Foundation
import XCTest
@testable import GalleryRules

final class GallerySponsorMenuClockTests: XCTestCase {
    func testDismissalRestoresTheTimeHeldAtOpening() {
        var clock = GallerySponsorMenuClock()
        clock.replaceAd(deadline: 115)
        let token = UUID()

        clock.open(token, adId: clock.adId, at: 105)
        clock.open(token, adId: clock.adId, at: 106)
        XCTAssertTrue(clock.isOpen)
        XCTAssertEqual(clock.pausedAt, 105)

        XCTAssertTrue(clock.close(token, at: 120))
        XCTAssertEqual(clock.deadline, 130)
        XCTAssertNil(clock.pausedAt)
        XCTAssertFalse(clock.isOpen)
        XCTAssertFalse(clock.close(token, at: 121))
    }

    func testStaleMenuCannotRetargetAReplacementAdOrAlterItsPause() {
        var clock = GallerySponsorMenuClock()
        clock.replaceAd(deadline: 115)
        let firstAd = clock.adId
        let firstMenu = UUID()
        clock.open(firstMenu, adId: firstAd, at: 105)

        clock.replaceAd(deadline: 125)
        XCTAssertFalse(clock.isCurrentAd(firstAd))
        XCTAssertNil(clock.pausedAt)
        XCTAssertFalse(clock.close(firstMenu, at: 111))
        XCTAssertEqual(clock.deadline, 125)
        XCTAssertFalse(clock.isOpen)

        let replacementMenu = UUID()
        clock.open(replacementMenu, adId: clock.adId, at: 112)
        clock.open(firstMenu, adId: firstAd, at: 113)
        XCTAssertFalse(clock.close(firstMenu, at: 114))
        XCTAssertTrue(clock.isOpen)
        XCTAssertEqual(clock.pausedAt, 112)
        XCTAssertTrue(clock.close(replacementMenu, at: 116))
        XCTAssertEqual(clock.deadline, 129)
    }

    func testSamplingSchedulesOnlyTheNextVisibleTransition() throws {
        var clock = GallerySponsorMenuClock()
        clock.replaceAd(deadline: 115)
        XCTAssertEqual(try XCTUnwrap(clock.nextUpdateDelay(at: 100, minDuration: 15)), 1.001, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(clock.nextUpdateDelay(at: 104.75, minDuration: 15)), 0.251, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(clock.nextUpdateDelay(at: 114.75, minDuration: 15)), 0.25, accuracy: 0.0001)
        XCTAssertNil(clock.nextUpdateDelay(at: 115, minDuration: 15))

        let menu = UUID()
        clock.open(menu, adId: clock.adId, at: 104.75)
        XCTAssertNil(clock.nextUpdateDelay(at: 120, minDuration: 15))
        XCTAssertTrue(clock.close(menu, at: 120))
        XCTAssertEqual(try XCTUnwrap(clock.nextUpdateDelay(at: 120, minDuration: 15)), 0.251, accuracy: 0.0001)

        clock.replaceAd(deadline: nil)
        XCTAssertNil(clock.nextUpdateDelay(at: 121, minDuration: 15))
    }

    func testExpiredAndRemovedAdsDoNotRestartOnDismissal() {
        var clock = GallerySponsorMenuClock()
        clock.replaceAd(deadline: 115)
        let expiredMenu = UUID()
        clock.open(expiredMenu, adId: clock.adId, at: 115)
        XCTAssertTrue(clock.isOpen)
        XCTAssertNil(clock.pausedAt)
        XCTAssertFalse(clock.close(expiredMenu, at: 121))
        XCTAssertFalse(clock.isOpen)
        XCTAssertEqual(clock.deadline, 115)

        clock.replaceAd(deadline: 135)
        let liveAd = clock.adId
        let liveMenu = UUID()
        clock.open(liveMenu, adId: liveAd, at: 125)
        clock.replaceAd(deadline: nil)
        XCTAssertFalse(clock.isCurrentAd(liveAd))
        XCTAssertFalse(clock.close(liveMenu, at: 140))
        XCTAssertNil(clock.deadline)
        XCTAssertNil(clock.pausedAt)
        XCTAssertFalse(clock.isOpen)
    }
}
