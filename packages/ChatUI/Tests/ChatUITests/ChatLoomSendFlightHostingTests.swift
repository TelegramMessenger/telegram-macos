import XCTest
import AppKit
@testable import ChatUI

final class ChatLoomSendFlightHostingTests: XCTestCase {
    func testASendFlightHostsTheDrawnRowWhileNativeInteractionsAreOn() {
        let interaction = ChatLoomDrawnRowInteraction()
        interaction.native = ChatLoomDrawnRowNative()
        interaction.hold([7], .focus)
        XCTAssertFalse(interaction.hosts(7))
        interaction.holdForFlight(7)
        XCTAssertTrue(interaction.hosts(7))
        XCTAssertFalse(interaction.hosts(8))
        XCTAssertTrue(interaction.releaseFlight(7))
        XCTAssertFalse(interaction.hosts(7))
        XCTAssertFalse(interaction.releaseFlight(7))
    }

    func testOverlappingFlightsKeepTheRowHostedUntilTheLastOneLands() {
        let interaction = ChatLoomDrawnRowInteraction()
        interaction.native = ChatLoomDrawnRowNative()
        interaction.holdForFlight(3)
        interaction.holdForFlight(3)
        XCTAssertFalse(interaction.releaseFlight(3))
        XCTAssertTrue(interaction.hosts(3))
        XCTAssertTrue(interaction.releaseFlight(3))
        XCTAssertFalse(interaction.hosts(3))
        XCTAssertTrue(interaction.flightHosts.isEmpty)
    }

    func testThePromotionTimerNeverReleasesAFlightHost() {
        let interaction = ChatLoomDrawnRowInteraction()
        interaction.holdForFlight(5)
        interaction.hold([5], .transition)
        let released = interaction.promotions.expire(now: CFAbsoluteTimeGetCurrent() + 60, buttonsPressed: false) { _ in nil }
        XCTAssertEqual(released, [5])
        XCTAssertTrue(interaction.hosts(5))
        XCTAssertEqual(interaction.flightHosts[5], 1)
    }
}
