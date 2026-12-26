import AppUpdates
import AppWiring
import FeatureScreensUI
import Foundation
import LoomSignalBridge
import PlatformServices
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

    func testABuildWithoutAFeedOpensTheSiteForTheDownload() {
        let previous = Platform.current, workspace = StartNotificationsTests.LockedWorkspace(), window = PortableWindow(size: CGSize(width: 1, height: 1)), updates = StartUpdates([:]) {}
        Platform.install(Platform.headless(workspace: workspace))
        defer { Platform.install(previous) }
        installLinks(AppLinks(window: { window }))
        updates.perform(.checkUpdate)
        XCTAssertEqual(workspace.opened, [])
        updates.perform(.downloadUpdate)
        XCTAssertEqual(workspace.opened, [websiteURL])
    }

    func testTheDocumentsGetEveryStateOfAnUpdate() {
        XCTAssertEqual(StartUpdates.shown(.checking).status, "checking")
        XCTAssertEqual(StartUpdates.shown(.upToDate).status, "uptodate")
        let failed = StartUpdates.shown(.failed("no network"))
        XCTAssertEqual([failed.status, failed.error], ["failed", "no network"])
    }
}
