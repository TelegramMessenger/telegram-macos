import TelegramCore
import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedConfigurationTests: XCTestCase {
    func testRegularAccountsNeedAnExplicitOptIn() {
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: .defaultValue, apiIsAvailable: true))
        for (value, expected) in [(JSON.bool(false), false), (.number(0), false), (.string("true"), false), (.bool(true), true), (.number(1), true)] {
            let configuration = self.configuration(["news_feed_enabled": value])
            XCTAssertEqual(isNewsFeedEnabled(appConfiguration: configuration, apiIsAvailable: true), expected)
            XCTAssertFalse(isNewsFeedServerAvailable(appConfiguration: configuration, apiIsAvailable: true))
        }
    }

    func testDevAccountsKeepTheTabWhenTheServerFeedIsDisabled() {
        let defaultConfiguration = self.configuration(["dev": .number(1)])
        XCTAssertTrue(isNewsFeedEnabled(appConfiguration: defaultConfiguration, apiIsAvailable: true))
        XCTAssertTrue(isNewsFeedServerAvailable(appConfiguration: defaultConfiguration, apiIsAvailable: true))

        for (value, expected) in [(JSON.bool(false), false), (.number(0), false), (.string("false"), true), (.bool(true), true), (.number(1), true)] {
            let configuration = self.configuration(["dev": .number(1), "news_feed_enabled": value])
            XCTAssertTrue(isNewsFeedEnabled(appConfiguration: configuration, apiIsAvailable: true))
            XCTAssertEqual(isNewsFeedServerAvailable(appConfiguration: configuration, apiIsAvailable: true), expected)
        }
    }

    func testDevAccountRequiresNumericOne() {
        for value in [JSON.bool(true), .number(0), .number(2), .string("1")] {
            let configuration = self.configuration(["dev": value])
            XCTAssertFalse(isNewsFeedEnabled(appConfiguration: configuration, apiIsAvailable: true))
            XCTAssertFalse(isNewsFeedServerAvailable(appConfiguration: configuration, apiIsAvailable: true))
        }
    }

    func testBothGatesRequireTheFeedAPI() {
        let configuration = self.configuration(["dev": .number(1), "news_feed_enabled": .bool(true)])
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: configuration, apiIsAvailable: false))
        XCTAssertFalse(isNewsFeedServerAvailable(appConfiguration: configuration, apiIsAvailable: false))
        XCTAssertEqual(isNewsFeedEnabled(appConfiguration: configuration), newsFeedApiIsAvailable)
        XCTAssertEqual(isNewsFeedServerAvailable(appConfiguration: configuration), newsFeedApiIsAvailable)
    }

    private func configuration(_ values: [String: JSON]) -> AppConfiguration {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(values)
        return configuration
    }
}
