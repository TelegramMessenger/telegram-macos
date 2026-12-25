import AppWiring
import BuildConfig
import ChatListUI
import ChatUI
import Foundation
import InputDataUI
import LoomDesktop
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import XCTest

final class StartChatWindowsTests: XCTestCase {
    private final class Presenter: LoomWindowPresenter {
        var shown: [ObjectIdentifier] = []
        func present(_ window: LoomPresentedWindow) { if !shown.contains(ObjectIdentifier(window)) { shown.append(ObjectIdentifier(window)) } }
        func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 == ObjectIdentifier(window) } }
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

    private static let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))
    private static var started: TelegramStart?

    func testAChatOpensInAWindowOfItsOwnWhereTheHostShowsMoreThanOne() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testAChatOpensInAWindowOfItsOwnWhereTheHostShowsMoreThanOne") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try LoomHostProgram([], size: TelegramStart.size)
        Platform.install(Platform.headless())
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.started = start
        start.start(sample: folder.path)
        let app = try XCTUnwrap(start.app)
        XCTAssertTrue(wait { app.context != nil }, "the account is not open")
        let main = try XCTUnwrap(app.context), id = main.account.id

        LoomPresentedWindow.presenter = nil
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))

        let presenter = Presenter()
        LoomPresentedWindow.presenter = presenter
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        let own = try XCTUnwrap(app.chats.context(peerId: Self.friend, accountId: id)), window = try XCTUnwrap(own.hostWindow as? PortableWindow)
        XCTAssertFalse(window === start.window)
        XCTAssertTrue(StartContext.current === main)
        XCTAssertTrue(wait { presenter.shown == [ObjectIdentifier(window)] && window.title.contains(" @ ") && !window.title.hasPrefix(appName) }, window.title)
        XCTAssertEqual(ChatController<StartContext>.binding(own.bindings.rootNavigation().controller)?.chatLocation.peerId, Self.friend)
        XCTAssertEqual(own.bindings.rootNavigation().view.frame.size, CGSize(width: 500, height: 600))
        XCTAssertTrue(own.bindings.mainController() === main.bindings.mainController())

        try checkTheLock(of: main.sharedContext, over: [start.window, window], titled: window)

        window.close()
        XCTAssertFalse(presenter.shown.contains(ObjectIdentifier(window)))
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))
    }

    private func checkTheLock(of shared: StartShared, over windows: [PortableWindow], titled window: PortableWindow) throws {
        let title = window.title
        XCTAssertTrue(wait { shared.lock.isResolved })
        XCTAssertTrue(shared.appEncryptionValue.change("1234"))
        _ = shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) }.start()
        let isCovered = { windows.map { LoomModals.controllers(in: $0).contains { shared.lock.isLockScreen($0) } } }
        XCTAssertEqual(isCovered(), [false, false])
        XCTAssertEqual(window.perform(shortcut: "lock_passcode"), .invoked)
        XCTAssertTrue(wait { isCovered() == [true, true] && shared.lock.state.isPasscodeLocked }, "the lock screen covers \(isCovered())")
        XCTAssertTrue(wait { window.title.hasPrefix(appName + " @ ") }, window.title)
        XCTAssertNotEqual(window.title, title)
    }

    private func runAlone(_ test: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["TelegramTests.StartChatWindowsTests/" + test]
        process.environment = ProcessInfo.processInfo.environment.merging(["TELEGRAM_TEST_ALONE": "1"]) { $1 }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the app failed in its own process")
    }

    private func wait(until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 60)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }
}
