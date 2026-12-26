import AppUpdates
import Foundation
@testable import TelegramStart
import XCTest

final class StartUpdatesTests: XCTestCase {
    private let key = Data(repeating: 7, count: 32)

    private func source(_ feed: String?, key: String? = nil, build: Any? = "100") -> AppUpdater.Source? {
        StartUpdates.source(["SUFeedURL": feed, "SUPublicEDKey": key ?? self.key.base64EncodedString(), "CFBundleVersion": build].compactMapValues { $0 })
    }

    func testOnlyASafeFeedWithAKeyAndABuildIsAsked() {
        let feed = source("https://example.org/feed.xml")
        XCTAssertEqual(feed?.feed.absoluteString, "https://example.org/feed.xml")
        XCTAssertEqual(feed?.publicKey, key)
        XCTAssertEqual(feed?.build, "100")
        XCTAssertNil(source(nil))
        XCTAssertNil(source("http://example.org/feed.xml"))
        XCTAssertNil(source("https://example.org/feed.xml", key: "c2hvcnQ="))
        XCTAssertNil(source("https://example.org/feed.xml", build: nil))
    }

    func testTheDocumentsGetEveryStateOfAnUpdate() {
        XCTAssertEqual(StartUpdates.shown(.checking).status, "checking")
        XCTAssertEqual(StartUpdates.shown(.upToDate).status, "uptodate")
        let failed = StartUpdates.shown(.failed("no network"))
        XCTAssertEqual([failed.status, failed.error], ["failed", "no network"])
    }
}
