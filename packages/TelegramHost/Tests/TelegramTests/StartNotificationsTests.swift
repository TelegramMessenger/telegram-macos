import AppWiring
import Foundation
import LoomSignalBridge
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class StartNotificationsTests: XCTestCase {
    private final class LockedWorkspace: PlatformWorkspace {
        let isScreenLocked: Bool? = true, frontmostApplication: PlatformRunningApplication? = nil
        private(set) var handlers: [PlatformWorkspaceEvent: () -> Void] = [:]

        func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
            handlers[event] = handler
            return PlatformBlockObservation {}
        }
        func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
        func open(_ url: URL) -> Bool { false }
        func open(_ urls: [URL], withApplicationAt application: URL) {}
        func openFile(_ path: String) -> Bool { false }
        func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
        func activateFileViewerSelecting(_ urls: [URL]) {}
        func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
        func urlForApplication(toOpen url: URL) -> URL? { nil }
        func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
        func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
        func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {}
        func markDownloaded(_ file: URL) {}
        func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    }

    func testAScreenThatIsLockedAtTheStartHidesMessagesUntilTheUnlock() {
        let previous = Platform.current, workspace = LockedWorkspace(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-notifications-" + UUID().uuidString)
        Platform.install(Platform.headless(workspace: workspace))
        defer { Platform.install(previous) }
        initializeAccountManagement()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let shared = AppShared(accountManager: manager)
        shared.lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
        var states: [Bool] = []
        let isLocked = shared.lock.states.start(next: { states.append($0.isLocked) })
        defer { isLocked.dispose() }
        for event in [.screenDidUnlock, .screenDidLock, .sessionDidResignActive, .screenDidUnlock, .sessionDidBecomeActive] as [PlatformWorkspaceEvent] { workspace.handlers[event]?() }
        XCTAssertEqual(states, [true, false, true, false])

        let opened = expectation(description: "The account manager is open")
        let request = combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()).start(completed: { opened.fulfill() })
        wait(for: [opened], timeout: 10)
        request.dispose()
        try? FileManager.default.removeItem(at: folder)
        withExtendedLifetime(shared) {}
    }
}
