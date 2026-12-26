import AccountTestSupport
@testable import AppWiring
import ChatListUI
import Foundation
import GroupCallScreenUI
import InputDataUI
import Localization
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import TelegramUtils
import XCTest

final class ChatWindowsTests: WiringTestCase {
    private final class Window: PortableWindow {
        var fronts = 0
        override func makeKeyAndOrderFront(_ sender: Any?) {
            fronts += 1
            super.makeKeyAndOrderFront(sender)
        }
    }

    private let friend = ChatWindowsTests.person(13), other = ChatWindowsTests.person(14)
    private var parents: [WiredAccount] = [], made: [Window] = []
    private lazy var windows = ChatWindows<WiredShared, WiredAccount>(open: { [unowned self] parent, size, minimum in
        let window = Window(size: size)
        window.orderOut(nil)
        window.minSize = minimum
        made.append(window)
        return WiredAccount(parent.account, shared: parent.sharedContext, window: window, environment: environment, isExternal: true)
    }, show: { $0.context.hostWindow.contentHost?.attachSlot($0.split.view, below: nil) }, account: { [unowned self] id in parents.first { $0.account.id == id } })

    private static func person(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

    private func user(_ id: PeerId, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                     nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func open(accounts count: Int) throws {
        for number in 0 ..< count {
            let context = number == 0 ? try account() : WiredAccount(try OfflineAccount.open(at: folder().path), window: window, environment: environment, navigation: navigation)
            if number > 0 { addTeardownBlock { context.cleanup() } }
            parents.append(context)
            let shared = context.sharedContext, account = context.account
            shared.openAccounts(with: OpenAccounts.Host(open: { _ in .single(.authorized(account)) }, openSignIn: { _ in .never() }, setup: { _ in }, cleanup: { .never() }, signsInToTest: true))
            shared.openAccounts.start()
            waitUntil("The account is open") { shared.openAccounts.state?.primary === account }
        }
        windows.page = { [environment] _, _ in try! LoomScreenController(.source("Rect()"), environment: environment) }
        windows.register()
    }

    override func tearDown() {
        parents.forEach { windows.close(peerIds: [friend, other, $0.peerId], accountId: $0.account.id) }
        parents = []
        super.tearDown()
    }

    private func request(_ peerId: PeerId, from parent: Int = 0) { AppActions.perform(.chatListOpenPeerInNewWindow, parents[parent], peerId) }

    func testASecondRequestBringsTheOpenWindowToTheFront() throws {
        try open(accounts: 1)
        request(friend)
        XCTAssertEqual(made.count, 1)
        let own = made[0], fronts = own.fronts
        XCTAssertEqual(own.root.bounds.size, CGSize(width: 500, height: 600))
        XCTAssertEqual(own.minSize, CGSize(width: 400, height: 550))
        request(friend)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(own.fronts, fronts + 1)
        XCTAssertTrue(own.isVisible)
    }

    func testEveryChatOfEveryAccountHasItsOwnWindow() throws {
        try open(accounts: 2)
        request(friend)
        request(other)
        request(friend, from: 1)
        XCTAssertEqual(made.count, 3)
        let contexts = [(friend, 0), (other, 0), (friend, 1)].compactMap { windows.context(peerId: $0, accountId: parents[$1].account.id) }
        XCTAssertEqual(contexts.map { ObjectIdentifier($0.hostWindow) }, made.map { ObjectIdentifier($0) })
        XCTAssertNil(windows.context(peerId: other, accountId: parents[1].account.id))
        XCTAssertEqual(Set(contexts.map { ObjectIdentifier($0.bindings.rootNavigation()) } + [ObjectIdentifier(navigation)]).count, 4)

        windows.close(peerIds: [friend], accountId: parents[0].account.id)
        XCTAssertEqual(Set(windows.contexts.map { ObjectIdentifier($0.hostWindow) }), Set(made[1...].map { ObjectIdentifier($0) }))
    }

    func testTheKeyOfTheSearchOpensItInTheMainWindow() throws {
        try open(accounts: 1)
        var links = AppLinks(window: { [window] in window }), answer = KeyHandlerResult.rejected
        links.accounts = { [unowned self] in parents }
        installLinks(links)
        window.set(shortcut: "global_search", with: self) { _ in answer }
        request(friend)
        window.orderOut(nil)
        XCTAssertEqual(made[0].perform(shortcut: "global_search"), .rejected)
        XCTAssertFalse(window.isVisible)
        answer = .invoked
        XCTAssertEqual(made[0].perform(shortcut: "global_search"), .invoked)
        XCTAssertTrue(window.isVisible && window.isKeyWindow)
    }

    func testTheOwnerOfAChatIsTheContextOfItsWindowUntilItCloses() throws {
        try open(accounts: 1)
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        request(friend)
        let owner = try XCTUnwrap(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        XCTAssertTrue(owner.isExternal && owner.hostWindow === made[0])
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, owner), true)
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, parents[0]), false)
        made[0].close()
        XCTAssertFalse(made[0].isVisible)
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, owner), false)
        request(friend)
        XCTAssertEqual(made.count, 2)
    }

    func testLoggingOutClosesTheWindowsOfThatAccount() throws {
        try checkTheWindows { _ = logoutFromAccount(id: $0.account.id, accountManager: $0.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start() }
    }

    func testAServerThatEndsTheSessionClosesTheWindowsOfThatAccount() throws {
        try checkTheWindows { $0.account.network.loggedOut?() }
    }

    private func checkTheWindows(logOut: (WiredAccount) -> Void) throws {
        try open(accounts: 2)
        request(friend, from: 1)
        request(friend)
        settle()
        XCTAssertEqual(made.map(\.isVisible), [true, true])
        logOut(parents[1])
        waitUntil("The window closes") { windows.context(peerId: friend, accountId: parents[1].account.id) == nil }
        XCTAssertFalse(made[0].isVisible)
        XCTAssertNotNil(windows.context(peerId: friend, accountId: parents[0].account.id))
    }

    func testTheTitleNamesTheChatAndTheAccount() throws {
        try open(accounts: 1)
        let people = [user(OfflineAccount.ownId, "Owner", "One"), user(friend, "Ada", "Lovelace")]
        _ = parents[0].account.postbox.transaction { updatePeersCustom(transaction: $0, peers: people, update: { $1 }) }.start()
        request(friend)
        request(OfflineAccount.ownId)
        let account = " @ " + people[0].compactDisplayTitle
        waitUntil("The title names the friend") { made[0].title == "Ada Lovelace" + account }
        waitUntil("The title names the saved messages") { made[1].title == _NSLocalizedString("Peer.SavedMessages") + account }
        XCTAssertEqual(chatWindowTitle(chat: EnginePeer(people[1]), account: EnginePeer(people[0]), isSavedMessages: false, isLocked: true), appName + account)
    }
}
