import AppWiring
import ChatListUI
import ChatModeTypes
import ChatUI
@testable import ChatExportUI
import Foundation
import HiddenChats
import InputDataUI
import Localization
import LoomCore
import LoomNavigation
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import XCTest

final class ContextWiringTests: WiringTestCase {
    private let first = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), second = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6))

    private func updateHidden(_ context: WiredAccount, _ change: @escaping (HiddenChatsSettings) -> HiddenChatsSettings) {
        _ = HiddenChatsStorage.update(postbox: context.account.postbox, userId: context.peerId, change).start()
    }

    func testTheBannerOfARunningExportFollowsTheNextWindow() throws {
        let first = try account(), other = PortableWindow(size: CGSize(width: 900, height: 640)), next = LoomNavigationHost(LoomScreenHost(frame: CGRect(x: 0, y: 0, width: 520, height: 640)), other)
        next.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 520, height: 640))
        startChatExport(context: first, peerId: first.peerId, peerTitle: "", settings: ChatExportSettings(mediaTypes: [], sizeLimit: 0, path: try folder().path, encrypted: false))
        LoomModals.closeAll(in: window)
        let second = WiredAccount(first.account, shared: first.sharedContext, window: other, environment: environment)
        second.bindings = AccountContextBindings(rootNavigation: { next })
        addTeardownBlock { second.cleanup() }
        second.sharedContext.showRunning(in: second)
        weak var session = runningExport.session as? ExportSession, banner = next.headerOwners[.additional] as? LoomEmbeddedScreen
        session.map(runningExport.release)
        banner?.onEvent?("showProgress", [])
        XCTAssertTrue(LoomModals.controllers(in: other).last is LoomScreenModal)
        XCTAssertTrue(navigation.hasHeader(.additional) && next.hasHeader(.additional))
        session?.end()
        XCTAssertFalse(navigation.hasHeader(.additional) || next.hasHeader(.additional))
        waitUntil("The banner is freed") { banner == nil }
    }

    func testARunningExportAsksBeforeItIsStopped() throws {
        let context = try account()
        var left: [Int] = [], replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        XCTAssertFalse(context.sharedContext.asksBeforeStoppingExport(in: window) { left.append(0) }, "nothing runs")
        startChatExport(context: context, peerId: context.peerId, peerTitle: "", settings: ChatExportSettings(mediaTypes: [], sizeLimit: 0, path: try folder().path, encrypted: false))
        try XCTUnwrap(runningExport.session as? ExportSession).askToStop(in: window)
        XCTAssertTrue(replies.count == 1 && runningExport.session != nil, "Cancel asks")
        replies[0](["button": "cancel"])
        for index in 1...2 { XCTAssertTrue(context.sharedContext.asksBeforeStoppingExport(in: window) { left.append(index) }) }
        XCTAssertTrue(replies.count == 2 && left.isEmpty && runningExport.session != nil, "one question at a time")
        replies[1](["button": "ok"])
        XCTAssertTrue(left == [2] && runningExport.session == nil)
        XCTAssertFalse(navigation.hasHeader(.additional))
    }

    func testAHiddenChatLeavesTheRecentOnesUntilItIsShownAgain() throws {
        let context = try account()
        var listed: [EnginePeer.Id] = []
        let disposable = (context.recentlyUserPeerIds |> deliverOnMainQueue).start(next: { listed = $0 })
        defer { disposable.dispose() }
        context.addRecentlyUsedPeer(peerId: first)
        context.addRecentlyUsedPeer(peerId: second)
        waitUntil("Both chats are recent") { listed == [second, first] }

        updateHidden(context) { $0.adding([self.first]) }
        waitUntil("The hidden chat leaves the list") { listed == [second] }
        XCTAssertEqual(context.visibleRecentlyPeerUsed, [second])
        XCTAssertEqual(context.recentlyPeerUsed, [second, first])

        updateHidden(context) { $0.removing([self.first]) }
        waitUntil("The chat comes back") { listed == [second, first] }
        XCTAssertEqual(context.visibleRecentlyPeerUsed, [second, first])
    }

    func testAClickedNotificationOpensItsChatOrItsStoryAndNoPageOfTheSettings() throws {
        watch("chat.screen")
        let context = try account(), friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777_003))
        XCTAssertTrue(NotificationNavigation.perform(.chat(friend, necessary: true), in: context))
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["peerId"] }, [.int(Int(friend.toInt64()))])
        XCTAssertFalse(NotificationNavigation.perform(.settings, in: context))
        XCTAssertEqual(OpenedScreen.opened.count, 1)
    }

    func testALinkStoresTheChoiceOfLogsAfterTheAnswerAndItHoldsAtTheNextStart() throws {
        let context = try account(), manager = context.sharedContext.accountManager
        for stored in [false, true] {
            LoomAsk.presentProvider = { $7(["button": stored ? "ok" : "cancel"]) }
            execute(inapp: .route(.settings(link: "", section: .enable_log), context), window: window)
            settle()
            waitUntil("The choice is stored") { Logger.shared.logToFile == stored }
        }
        Logger.shared.logToFile = false
        _ = WiredShared(accountManager: manager)
        waitUntil("The log is written to a file") { Logger.shared.logToFile }
        Logger.shared.logToFile = false
    }

    func testAClosedAccountProtectsNoPartOfTheWindow() throws {
        let context = try account(), system = CaptureSystem(), view = LoomHostView(frame: CGRect(x: 10, y: 20, width: 30, height: 40))
        window.system = system
        window.contentView?.addSubview(view)
        _ = context.captureExclusionManager.addExclusion(for: window, view: view)
        waitUntil("The region is protected") { system.regions.last??.size == view.frame.size }
        context.cleanup()
        waitUntil("The region is released") { system.regions.last == .some(nil) }
    }

    func testATestAccountUsesTheRepliesOfTheTestServer() throws {
        _ = try account()
        XCTAssertEqual(repliesPeerId, test_repliesPeerId)
    }

    func testARefusedChangeOfATopicIsSaid() throws {
        let context = try account()
        let said = expectation(description: "the person is told")
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in
            XCTAssertTrue("\(spec)".contains(translate(key: "UnknownError", [])))
            said.fulfill()
        }
        let unknown = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(404_404))
        ChatListRowItem.toggleTopic(context: context, peerId: unknown, threadId: 5, isClosed: false)
        wait(for: [said], timeout: 5)
    }

    func testLinksOfAFolderThatTelegramRefusesAreSaid() throws {
        let server = PendingPageServer("getExportedInvites"), context = try account(server: server)
        context.shareFolder(.allChats)
        waitUntil("The server is asked") { server.requestCount == 1 }
        server.refuse("FILTER_ID_INVALID")
        waitUntil("The refusal is said") { notices == 1 }
    }

    func testCommentsOrATopicThatAreGoneAreSaidWhereverTheyAreOpened() throws {
        ChatLoomScreens.register()
        let context = try account()
        var said: [String] = []
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in said.append("\(spec)") }
        let unknown = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(404_404)), post = EngineMessage.Id(peerId: unknown, namespace: Namespaces.Message.Cloud, id: 5)
        var restored = 0
        let places: [(String, () -> Void)] = [
            ("Chat.Discussion.MessageDeleted", { AppActions.perform(.chatOpenComments, context, (post, nil)) }),
            ("Chat.Discussion.MessageDeleted", { NotificationNavigation.perform(.thread(post, post, nil, necessary: true), in: context) }),
            ("ChatSend.Failure.TopicDeleted", { _ = ForumUI.openTopic(5, peerId: unknown, context: context) }),
            ("ChatSend.Failure.TopicDeleted", { PeerListSession(context).open(with: .chatId(.forum(5), unknown, 0), close: false, cancelled: { restored += 1 }) }),
            ("ChatSend.Failure.TopicDeleted", { ChatListRowItem.previewTopic(peerId: unknown, threadId: 5, context: context) }),
        ]
        for (index, place) in places.enumerated() {
            place.1()
            waitUntil("Place \(index) says it") { said.count == index + 1 }
            XCTAssertTrue(said.last?.contains(translate(key: place.0, [])) == true, "place \(index)")
        }
        waitUntil("The missing topic restores the previous selection") { restored == 1 }
        AppActions.perform(.chatOpenComments, context, (post, { false }))
        settle()
        XCTAssertEqual(said.count, places.count)
    }
}

private final class CaptureSystem: LoomWindowSystem {
    private(set) var regions: [CGRect?] = []
    func isOccluded(_ window: LoomViewWindow) -> Bool? { nil }
    func visibleScreenFrame(of window: LoomViewWindow) -> CGRect? { nil }
    func isFullScreen(_ window: LoomViewWindow) -> Bool? { nil }
    func titleChanged(of window: LoomViewWindow) {}
    func hasSheetOrMenu(_ window: LoomViewWindow) -> Bool { false }
    func setCaptureExclusion(_ rect: CGRect?, of window: LoomViewWindow) -> Bool {
        regions.append(rect)
        return true
    }
}
