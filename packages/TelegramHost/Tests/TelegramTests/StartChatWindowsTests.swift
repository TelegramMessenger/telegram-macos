@testable import AppWiring
import ChatListUI
import ChatModeTypes
import ChatUI
import Foundation
import InputDataUI
import LoomCompiler
import LoomCore
import LoomDesktop
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import XCTest

class ShownWindows: LoomWindowPresenter {
    private(set) var shown: [LoomPresentedWindow] = [], carried: [LoomPresentedWindow] = [], frame = CGRect.zero
    private(set) weak var raised: LoomPresentedWindow?
    var opened: [LoomPresentedWindow] = []
    func present(_ window: LoomPresentedWindow) {
        if !opened.contains(where: { $0 === window }) { opened.append(window) }
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
        frame = window.frame
    }

    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func activate(_ window: LoomPresentedWindow) { raised = window }
    func place(_: LoomPresentedWindow, _: CGRect) {}
    func setFullScreen(_: LoomPresentedWindow, _: Bool) {}
    func hidesInTray(_ window: LoomPresentedWindow) -> Bool { !shown.contains { $0 === window } }
    func drag(_ window: LoomPresentedWindow) { carried.append(window) }
}

final class StartChatWindowsTests: XCTestCase {
    private static let friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))
    private static var started: (TelegramStart, Logger)?

    func testAChatOpensInAWindowOfItsOwnWhereTheHostShowsMoreThanOne() throws {
        let folder = try newFolder()
        _ = try LoomHostProgram([], size: TelegramStart.size)
        addTeardownBlock { LoomPresentedWindow.presenter = nil }
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.started = (start, .shared)
        start.start(sample: folder.path)
        let app = try XCTUnwrap(start.app)
        XCTAssertTrue(wait { app.context != nil }, "the account is not open")
        let main = try XCTUnwrap(app.context), id = main.account.id
        XCTAssertEqual(start.window.perform(shortcut: "lock_passcode"), .invoked)

        LoomPresentedWindow.presenter = nil
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))

        let presenter = ShownWindows(); LoomPresentedWindow.presenter = presenter
        AppActions.perform(.chatListOpenPeerInNewWindow, main, Self.friend)
        let own = try XCTUnwrap(app.chats.context(peerId: Self.friend, accountId: id)), window = try XCTUnwrap(own.hostWindow as? PortableWindow)
        XCTAssertFalse(window === start.window)
        XCTAssertTrue(StartContext.current === main)
        XCTAssertTrue(wait { presenter.shown.map(ObjectIdentifier.init) == [ObjectIdentifier(window)] && window.title.contains(" @ ") && !window.title.hasPrefix(appName) }, window.title)
        XCTAssertEqual(ChatController<StartContext>.binding(own.bindings.rootNavigation().controller)?.chatLocation.peerId, Self.friend)
        let pages = own.bindings.rootNavigation(), message = EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 1), whole = ChatLocation.peer(Self.friend), topic = ChatLocation.makeSaved(Self.friend, threadId: 1), inTopic = ChatMode.thread(mode: .topic(origin: message))
        for (location, mode, target, depth) in [(whole, ChatMode.history, EngineMessage.Id?.none, 1), (whole, .history, message, 1), (topic, inTopic, nil, 2), (topic, inTopic, nil, 2), (whole, .scheduled, nil, 3)] {
            var opened: LoomScreenHost?
            main.openChat(location, mode: mode, focus: .init(messageId: target)) { opened = $0 }
            XCTAssertTrue(wait { opened === pages.controller } && pages.stack.count == depth, "\(location) \(mode): \(pages.stack.count)")
        }
        XCTAssertEqual(own.bindings.rootNavigation().view.frame.size, CGSize(width: 500, height: 600))
        XCTAssertTrue(own.bindings.mainController() === main.bindings.mainController())
        start.window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: start.window, keyPress: KeyboardKey.W.rawValue, modifiers: .meta, location: .zero))
        XCTAssertTrue(start.window.isVisible)

        let libraries = LoomTelegramLibraries.registry(), asking = try LoomScreenController(.binary(LoomCompiler.compile("Rect()").encoded()), environment: main.loomUI)
        StartLibraries.connectInterface(libraries, window: start.window); window.contentView?.addSubview(asking.view)
        libraries.callAction("ui.confirm", [.string("yes"), .string("Title"), .string("Text")], LoomCall(origin: try XCTUnwrap(asking.loomView), trust: .app) { _, _ in })
        XCTAssertEqual(LoomModals.controllers(in: window).count, 1, "a question opens in the window that asks it"); LoomModals.closeAll(in: window)

        let ask = LoomAsk.presentProvider, unsaved = try ["one", "two"].map { try LoomScreenController(.binary(LoomCompiler.compile("Text(\"\($0)\")").encoded()), environment: main.loomUI) }
        var quits = 0, questions: [(PlatformWindow, (Value) -> Void)] = []
        LoomAsk.presentProvider = { window, _, _, _, _, _, _, reply in questions.append((window, reply)) }
        for (page, pages) in zip(unsaved, [try XCTUnwrap(app.main?.pages), pages]) { pages.push(page, false); page.hasUnsavedInput = true }
        AppQuit.asking { quits += 1 }
        for (window, page) in zip([start.window, window], unsaved) {
            XCTAssertTrue(quits == 0 && questions.last?.0 === window, "every window with something unsaved asks")
            questions.last?.1(["button": "ok"])
            page.hasUnsavedInput = false
        }
        AppQuit.asking { quits += 1 }
        XCTAssertTrue(quits == 2 && questions.count == 2, "nothing is unsaved")
        try checkTheLock(of: main.sharedContext, over: [start.window, window], titled: window)
        XCTAssertTrue(wait { questions.count == 3 })
        questions.last?.1(["button": "cancel"])
        LoomAsk.presentProvider = ask

        let draft = LoomScreenModal(try LoomScreenController(.binary(LoomCompiler.compile("meta holdsInput = true\non close() {}\nRect()").encoded()), environment: main.loomUI))
        XCTAssertTrue(LoomScreens.present(draft, for: window, style: .overlay.animated(false)))
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: KeyboardKey.W.rawValue, modifiers: .meta, location: .zero))
        XCTAssertNotNil(app.chats.context(peerId: Self.friend, accountId: id), "the box with the draft is closed as Escape closes it, and it stays to ask")
        LoomAppUI.ask("Discard Changes", for: window)
        window.close()
        XCTAssertNotNil(app.chats.context(peerId: Self.friend, accountId: id), "a second close takes the question down, not the window with the draft")
        LoomModals.closeAll(in: window)

        window.close()
        XCTAssertFalse(presenter.shown.contains { $0 === window })
        XCTAssertNil(app.chats.context(peerId: Self.friend, accountId: id))
        let viewer = try XCTUnwrap(Hosts.current.galleryWindow(CGRect(x: 0, y: 0, width: 300, height: 200), title: "", on: nil) as? PortableWindow)
        addTeardownBlock { [quit = AppQuit.asking] in AppQuit.asking = quit }
        AppQuit.asking = { _ in quits += 1 }
        viewer.makeKeyAndOrderFront(nil)
        for key in [KeyboardKey.Q, .W] { sendKeyPress(key, .meta, in: viewer) }
        XCTAssertTrue(quits == 3 && !viewer.isVisible, "the keys of the menu bar work in the media viewer too")
    }

    private func checkTheLock(of shared: StartShared, over windows: [PortableWindow], titled window: PortableWindow) throws {
        let title = window.title
        XCTAssertTrue(wait { shared.lock.isResolved } && shared.appEncryptionValue.change("1234"))
        _ = shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) }.start()
        let shell = try XCTUnwrap(StartContext.current?.mainShell as? AppShell<StartContext>), comma = DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: KeyboardKey.Comma.rawValue, modifiers: .meta, location: .zero)
        let opensSettings = { shell.showChatList(); window.sendEvent(comma); return windows[0].isKeyWindow && shell.tabController.current === shell.settings }
        XCTAssertTrue(opensSettings())
        let boxes = try ["", "", "meta holdsInput = true\n"].map { LoomScreenModal(try LoomScreenController(.binary(LoomCompiler.compile($0 + "Rect()").encoded()), environment: XCTUnwrap(StartContext.current).loomUI)) }
        boxes[1].screen.hasUnsavedInput = true
        for (box, window) in zip(boxes, [window] + windows) { XCTAssertTrue(LoomScreens.present(box, for: window, style: .overlay.animated(false))) }
        let shown = { boxes.map { $0.modal.map { !$0.isClosing && !$0.rootView.view.isHidden } ?? false } }
        let covers = { windows.map { LoomModals.controllers(in: $0).filter { shared.lock.isLockScreen($0) }.count } }
        XCTAssertEqual(covers(), [0, 0])
        let viewer = Hosts.current.galleryWindow(window.frame, title: "", on: nil); viewer.makeKeyAndOrderFront(nil)
        XCTAssertTrue(wait { viewer.perform(shortcut: "lock_passcode") == .invoked })
        XCTAssertTrue(wait { covers() == [1, 1] && shared.lock.state.isPasscodeLocked }, "the lock screen covers \(covers())")
        XCTAssertFalse(opensSettings())
        XCTAssertTrue(wait { window.title.hasPrefix(appName + " @ ") && window.title != title }, window.title)
        shared.lock.update { $0.isPasscodeLocked = false }
        shared.lock.lock()
        XCTAssertFalse(Self.wait(1) { covers() != [1, 1] || shown() != [false, false, false] }, "a second signal adds nothing, and nothing typed is seen over the lock")
        shared.lock.update { $0.isPasscodeLocked = true }
        AppQuit.asking { XCTFail("quit with a locked draft") }
        windows.forEach { (LoomModals.controllers(in: $0).last as? LoomScreenModal)?.screen.onResult?(.bool(true)) }
        XCTAssertTrue(wait { !shared.lock.state.isPasscodeLocked && shown() == [false, true, true] }, "what was typed or chosen is there again: \(shown())")
    }
}
