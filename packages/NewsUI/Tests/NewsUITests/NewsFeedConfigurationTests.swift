import TelegramCore
import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedConfigurationTests: XCTestCase {
    func testNewsNeedsAKnownNewsFeedValue() {
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: .defaultValue, isPremium: true, apiIsAvailable: true))
        for value in [JSON.bool(true), .number(1), .string("dev"), .string("true"), .string("Enabled")] {
            let configuration = self.configuration([newsFeedAppConfigurationKey: value])
            XCTAssertNil(newsFeedAccess(appConfiguration: configuration))
            XCTAssertFalse(isNewsFeedEnabled(appConfiguration: configuration, isPremium: true, apiIsAvailable: true))
        }
    }

    func testNewsFollowsTheNewsFeedValue() {
        for (value, isPremium, expected) in [("enabled", false, true), ("enabled", true, true), ("premium", false, false), ("premium", true, true), ("disabled", false, false), ("disabled", true, false)] {
            let configuration = self.configuration([newsFeedAppConfigurationKey: .string(value)])
            XCTAssertEqual(isNewsFeedEnabled(appConfiguration: configuration, isPremium: isPremium, apiIsAvailable: true), expected, "\(value) premium: \(isPremium)")
        }
    }

    func testTheOldSwitchesNoLongerCount() {
        let configuration = self.configuration(["dev": .number(1), "news_feed_enabled": .bool(true)])
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: configuration, isPremium: true, apiIsAvailable: true))
    }

    func testTheGateRequiresTheFeedAPI() {
        let configuration = self.configuration([newsFeedAppConfigurationKey: .string("enabled")])
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: configuration, isPremium: true, apiIsAvailable: false))
        XCTAssertEqual(isNewsFeedEnabled(appConfiguration: configuration, isPremium: true), newsFeedApiIsAvailable)
    }

    func testAvailabilityTellsPremiumApart() {
        for (value, isPremium, expected) in [("enabled", false, NewsFeedAvailability.available), ("enabled", true, .available), ("premium", false, .needsPremium), ("premium", true, .available), ("disabled", false, .unavailable), ("disabled", true, .unavailable)] {
            let configuration = self.configuration([newsFeedAppConfigurationKey: .string(value)])
            let availability = newsFeedAvailability(appConfiguration: configuration, isPremium: isPremium, apiIsAvailable: true)
            XCTAssertEqual(availability, expected, "\(value) premium: \(isPremium)")
            XCTAssertEqual(isNewsFeedEnabled(appConfiguration: configuration, isPremium: isPremium, apiIsAvailable: true), availability == .available)
        }
        XCTAssertEqual(newsFeedAvailability(appConfiguration: .defaultValue, isPremium: false, apiIsAvailable: true), .unavailable)
        let premium = self.configuration([newsFeedAppConfigurationKey: .string("premium")])
        XCTAssertEqual(newsFeedAvailability(appConfiguration: premium, isPremium: false, apiIsAvailable: false), .unavailable)
    }

    func testNoAccessNeverStartsTheFeeds() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertFalse(gate.didPreload)
    }

    func testUntilTheLiveValueThePreloadFollowsTheFallback() {
        var refused = NewsFeedAccessGate()
        XCTAssertFalse(refused.beginPreload(fallback: { false }))
        XCTAssertFalse(refused.didPreload)
        var allowed = NewsFeedAccessGate()
        XCTAssertTrue(allowed.beginPreload(fallback: { true }))
        XCTAssertFalse(allowed.beginPreload(fallback: { true }))
        XCTAssertEqual(allowed.update(true, forYouFailed: false, addedFailed: false), [])
    }

    func testTheFirstGrantWaitsForTheHostsPreload() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.didPreload)
        XCTAssertTrue(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
    }

    func testAGrantAfterTheHostsPreloadStartsTheFeedsOnce() {
        var gate = NewsFeedAccessGate()
        XCTAssertFalse(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [.preload])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [])
        var unknown = NewsFeedAccessGate()
        XCTAssertFalse(unknown.beginPreload(fallback: { false }))
        XCTAssertEqual(unknown.update(true, forYouFailed: false, addedFailed: false), [.preload])
    }

    func testALossBeforeTheHostsPreloadKeepsTheFeedsOff() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertFalse(gate.beginPreload(fallback: { true }))
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [.preload])
    }

    func testARegainRetriesEachFailedFeedOnce() {
        var gate = NewsFeedAccessGate()
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
        XCTAssertTrue(gate.beginPreload(fallback: { false }))
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: false), [.retryForYou])
        XCTAssertEqual(gate.update(true, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(false, forYouFailed: true, addedFailed: true), [])
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: true), [.retryAdded])
        XCTAssertEqual(gate.update(false, forYouFailed: false, addedFailed: false), [])
        XCTAssertEqual(gate.update(true, forYouFailed: false, addedFailed: false), [])
    }

    func testFlipFlopsNeverRepeatThePreload() {
        var gate = NewsFeedAccessGate()
        XCTAssertFalse(gate.beginPreload(fallback: { false }))
        var actions: [NewsFeedAccessGate.Action] = []
        for isEnabled in [true, false, true, false, true, false, true] {
            actions += gate.update(isEnabled, forYouFailed: true, addedFailed: false)
        }
        XCTAssertEqual(actions, [.preload, .retryForYou, .retryForYou, .retryForYou])
    }

    private func configuration(_ values: [String: JSON]) -> AppConfiguration {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(values)
        return configuration
    }
}
