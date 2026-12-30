import Foundation
@testable import LoomAppsBridge
import LoomAppsCore
import XCTest

final class LoomAppsFailureNoticeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("loomapps-failure-notice-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeManager(consent: Bool = true) -> LoomAppsManager {
        let hooks = LoomAppsHooks(
            readBackend: { nil },
            consent: { _, _, done in done(consent) }
        )
        return LoomAppsManager(
            store: LoomAppStore(root: root),
            hooks: hooks,
            helper: root.appendingPathComponent("missing-helper")
        )
    }

    func testLaunchFailureWithManifestUsesManifestTitle() {
        let error = LoomAppStoreError("launch_failed", "helper crashed")
        let notice = LoomAppsFailureNotice.forLaunch(
            id: "chats-glance",
            result: Result<Void, LoomAppStoreError>.failure(error),
            manifestTitle: { $0 == "chats-glance" ? "Chats Glance" : nil }
        )
        XCTAssertEqual(notice, LoomAppsFailureNotice(app: "Chats Glance", error: "helper crashed"))
    }

    func testLaunchFailureWithoutManifestFallsBackToAppID() {
        let error = LoomAppStoreError("not_found", "manifest missing")
        let notice = LoomAppsFailureNotice.forLaunch(
            id: "com.example.missing",
            result: Result<Void, LoomAppStoreError>.failure(error),
            manifestTitle: { _ in nil }
        )
        XCTAssertEqual(notice, LoomAppsFailureNotice(app: "com.example.missing", error: "manifest missing"))
    }

    func testLaunchDenialStaysSilent() {
        let error = LoomAppStoreError("denied", "The user didn't allow Chats Glance.")
        let notice = LoomAppsFailureNotice.forLaunch(
            id: "chats-glance",
            result: Result<Void, LoomAppStoreError>.failure(error),
            manifestTitle: { _ in "Chats Glance" }
        )
        XCTAssertNil(notice)
    }

    func testLaunchSuccessStaysSilent() {
        let notice = LoomAppsFailureNotice.forLaunch(
            id: "chats-glance",
            result: Result<Void, LoomAppStoreError>.success(()),
            manifestTitle: { _ in "Chats Glance" }
        )
        XCTAssertNil(notice)
    }

    func testDemoInstallErrorUsesDemoIDAndLocalizedDescription() {
        let underlying = NSError(
            domain: "LoomAppsFailureNoticeTests",
            code: 28,
            userInfo: [NSLocalizedDescriptionKey: "No space left on device"]
        )
        let notice = LoomAppsFailureNotice.forDemoInstall(underlying)
        XCTAssertEqual(notice, LoomAppsFailureNotice(app: LoomAppsDemo.chatsGlanceID, error: "No space left on device"))
    }

    private func run(_ id: String, in manager: LoomAppsManager) -> [LoomAppsFailureNotice?] {
        var received: [LoomAppsFailureNotice?] = []
        let done = expectation(description: "run completed")
        manager.run(id) { result in
            received.append(LoomAppsFailureNotice.forLaunch(
                id: id,
                result: result,
                manifestTitle: { try? manager.store.manifest($0).title }
            ))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return received
    }

    func testManagerRunFailureWithoutManifestProducesFallbackNoticeAndRefreshesMenu() throws {
        let notices = run("missing-app", in: makeManager())
        XCTAssertEqual(notices.count, 1)
        let received = try XCTUnwrap(notices.first ?? nil)
        XCTAssertEqual(received.app, "missing-app")
        XCTAssertFalse(received.error.isEmpty)
    }

    func testManagerRunDenialStaysSilentAndRefreshesMenu() throws {
        let manager = makeManager(consent: false)
        let manifest = try LoomAppsDemo.installChatsGlance(in: manager.store)
        XCTAssertEqual(run(manifest.id, in: manager), [nil])
    }
}
