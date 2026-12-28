@testable import AppUpdates
import AppWiring
import FeatureScreensUI
import Foundation
import LoomSignalBridge
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramEngineBackend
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

    func testTheWindowAfterACrashNamesTheUpdateAndWithoutAnUpdaterTheSite() throws {
        let enclosure = ["sparkle:version": "280000", "sparkle:shortVersionString": "12.4", "sparkle:os": "windows-x64", "url": "https://example.org/new.zip", "length": "4000", "sparkle:edSignature": Data(count: 64).base64EncodedString()]
        let item = try XCTUnwrap(UpdateItem(enclosure, notes: "", minimumSystem: ""))
        XCTAssertEqual([AppUpdater.State.checking, .upToDate, .downloading(item, received: 1000), .preparing(item), .ready(item), .failed("no network")].map(StartUpdates.recovery),
                       [.checking, .upToDate, .downloading(version: "12.4", current: 1000, total: 4000), .preparing(version: "12.4"), .readyToInstall(version: "12.4"), .failed])
        let updates = StartUpdates([:]) {}
        updates.start()
        guard case .website = updates.recovery else { return XCTFail("the window waits for an updater that does not run") }
    }

    func testInstallWithNotesWaitsForTheAccountsAndPlainInstallDoesNot() {
        let accounts = Promise<[Postbox]>(), done = expectation(description: "installed")
        done.expectedFulfillmentCount = 2
        var installed: [LoomAppDataAction] = []
        for action in [LoomAppDataAction.installUpdate, .installUpdateWithNotes] {
            let updates = StartUpdates([:]) {
                installed.append(action)
                done.fulfill()
            }
            updates.perform(action, accounts: accounts.get())
            updates.show(LoomAppUpdate(status: "ready", version: "Version 12.4 (280000)", text: "• Fixes"))
            updates.perform(action, accounts: accounts.get())
        }
        XCTAssertEqual(installed, [.installUpdate])
        accounts.set(.single([]))
        wait(for: [done], timeout: 10)
    }
}
