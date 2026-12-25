import SwiftSignalKit
import XCTest
@testable import TelegramContext

final class AccountServerEventsTests: XCTestCase {
    private let notices = ValuePipe<[(text: String, isDropAuth: Bool)]>(), hasNewTerms = ValuePromise(false)
    private var events: [String] = [], logOut: (() -> Void)?

    private func observe() -> Disposable {
        observeServer(notices: notices.signal(), hasNewTerms: hasNewTerms.get(), logOut: { self.events.append("log out") }, showTerms: { self.events.append("terms") }, showNotice: { text, logOut in
            self.events.append(logOut == nil ? text : text + " (log out?)")
            self.logOut = logOut
        })
    }

    func testNothingHappensWithoutAnEvent() {
        let subscription = observe()
        defer { subscription.dispose() }
        notices.putNext([])
        XCTAssertEqual(events, [])
    }

    func testNoticesAreShownInOrderAndOnlyOneThatEndsTheSessionOffersToLogOut() {
        let subscription = observe()
        defer { subscription.dispose() }
        notices.putNext([("Welcome", false), ("Too many tries", true)])
        XCTAssertEqual(events, ["Welcome", "Too many tries (log out?)"])
        logOut?()
        XCTAssertEqual(events.last, "log out")
    }

    func testNewTermsAreShownAndAcceptedOnesAreNot() {
        let subscription = observe()
        defer { subscription.dispose() }
        hasNewTerms.set(true)
        hasNewTerms.set(false)
        XCTAssertEqual(events, ["terms"])
    }

    func testNothingIsShownAfterTheAccountIsClosed() {
        observe().dispose()
        notices.putNext([("Welcome", false)])
        hasNewTerms.set(true)
        XCTAssertEqual(events, [])
    }
}
