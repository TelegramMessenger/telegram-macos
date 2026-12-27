import AccountTestSupport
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
    final class LockedWorkspace: DesktopWorkspace {
        private(set) var handlers: [PlatformWorkspaceEvent: () -> Void] = [:], opened: [URL] = []
        override var isScreenLocked: Bool? { true }

        init() { super.init(base: Platform.headless().workspace) }

        override func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
            handlers[event] = handler
            return PlatformBlockObservation {}
        }
        override func openURI(_ uri: String) -> Bool {
            opened += [URL(string: uri)].compactMap { $0 }
            return true
        }
    }

    func testAScreenThatIsLockedAtTheStartHidesMessagesUntilTheUnlock() {
        let previous = Platform.current, workspace = LockedWorkspace(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-notifications-" + UUID().uuidString)
        Platform.install(Platform.headless(workspace: workspace))
        defer { Platform.install(previous) }
        let manager = OfflineAccount.manager(at: folder.path, folder: nil, isTemporary: true, useCaches: false)
        let shared = AppShared(accountManager: manager)
        shared.lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
        var states: [Bool] = []
        let isLocked = shared.lock.states.start(next: { states.append($0.isLocked) })
        defer { isLocked.dispose() }
        for event in [.screenDidUnlock, .screenDidLock, .sessionDidResignActive, .screenDidUnlock, .sessionDidBecomeActive] as [PlatformWorkspaceEvent] { workspace.handlers[event]?() }
        XCTAssertEqual(states, [true, false, true, false])

        _ = value(combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()))
        try? FileManager.default.removeItem(at: folder)
        withExtendedLifetime(shared) {}
    }
}
