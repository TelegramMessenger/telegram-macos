import AppWiring
import BuildConfig
import ChatListUI
import ChatUI
import Foundation
import InputDataUI
import LoomDesktop
import LoomSignalBridge
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import XCTest

final class ShownWindows: LoomWindowPresenter {
    private(set) var shown: [LoomPresentedWindow] = [], carried: [LoomPresentedWindow] = [], opened = CGRect.zero
    func present(_ window: LoomPresentedWindow) {
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
        opened = window.frame
    }

    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func place(_: LoomPresentedWindow, _: CGRect) {}
    func setFullScreen(_: LoomPresentedWindow, _: Bool) {}
    func setTitle(_: LoomPresentedWindow, _: String) {}
    func drag(_ window: LoomPresentedWindow) { carried.append(window) }
}

final class StartChatWindowsTests: XCTestCase {
    private static let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))
    private static var started: TelegramStart?

    func testAChatOpensInAWindowOfItsOwnWhereTheHostShowsMoreThanOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try LoomHostProgram([], size: TelegramStart.size)
        addTeardownBlock { LoomPresentedWindow.presenter = nil }
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.started = start
        start.start(sample: folder.path)
        let app = try XCTUnwrap(start.app)
        XCTAssertTrue(wait { app.context != nil }, "the account is not open")
        let main = try XCTUnwrap(app.context), id = main.account.id
        XCTAssertEqual(start.window.perform(shortcut: "lock_passcode"), .invoked)

        LoomPresentedWindow.presenter = nil
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))

        let presenter = ShownWindows()
        LoomPresentedWindow.presenter = presenter
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        let own = try XCTUnwrap(app.chats.context(peerId: Self.friend, accountId: id)), window = try XCTUnwrap(own.hostWindow as? PortableWindow)
        XCTAssertFalse(window === start.window)
        XCTAssertTrue(StartContext.current === main)
        XCTAssertTrue(wait { presenter.shown.map(ObjectIdentifier.init) == [ObjectIdentifier(window)] && window.title.contains(" @ ") && !window.title.hasPrefix(appName) }, window.title)
        XCTAssertEqual(ChatController<StartContext>.binding(own.bindings.rootNavigation().controller)?.chatLocation.peerId, Self.friend)
        XCTAssertEqual(own.bindings.rootNavigation().view.frame.size, CGSize(width: 500, height: 600))
        XCTAssertTrue(own.bindings.mainController() === main.bindings.mainController())

        try checkTheLock(of: main.sharedContext, over: [start.window, window], titled: window)

        window.close()
        XCTAssertFalse(presenter.shown.contains { $0 === window })
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))
    }

    private func checkTheLock(of shared: StartShared, over windows: [PortableWindow], titled window: PortableWindow) throws {
        let title = window.title
        XCTAssertTrue(wait { shared.lock.isResolved })
        XCTAssertTrue(shared.appEncryptionValue.change("1234"))
        _ = shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) }.start()
        let isCovered = { windows.map { LoomModals.controllers(in: $0).contains { shared.lock.isLockScreen($0) } } }
        XCTAssertEqual(isCovered(), [false, false])
        let viewer = Hosts.current.galleryWindow(window.frame, title: "", on: nil)
        viewer.makeKeyAndOrderFront(nil)
        XCTAssertTrue(wait { viewer.perform(shortcut: "lock_passcode") == .invoked })
        XCTAssertTrue(wait { isCovered() == [true, true] && shared.lock.state.isPasscodeLocked }, "the lock screen covers \(isCovered())")
        XCTAssertTrue(wait { window.title.hasPrefix(appName + " @ ") }, window.title)
        XCTAssertNotEqual(window.title, title)
    }
}
