import AccountTestSupport
@testable import AppWiring
import ChatHistoryModel
import ChatModeTypes
@testable import ChatUI
import Foundation
import HiddenChats
@testable import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
@_spi(Testing) @testable import TelegramCore
import TelegramUtils
import XCTest

final class ChatWindowsTests: WiringTestCase {
    private final class HiddenSlot: HiddenChatsSpaceSlot {
        let index = 1, directory: URL
        init(_ directory: URL) { self.directory = directory }
        func readPaddedSealedFile(name: String, label: String) -> Data? { nil }
        func writePaddedSealedFile(_ data: Data, name: String, label: String) throws {}
        func scrubFile(name: String) throws {}
    }

    private final class Window: PortableWindow {
        var fronts = 0, ended: XCTestExpectation?
        deinit { if Thread.isMainThread { ended?.fulfill() } }
        override func makeKeyAndOrderFront(_ sender: Any?) { fronts += 1; super.makeKeyAndOrderFront(sender) }
    }

    private let friend = ChatWindowsTests.person(13), other = ChatWindowsTests.person(14)
    private var parents: [WiredAccount] = [], made: [Window] = []
    private lazy var windows = ChatWindows<WiredShared, WiredAccount>(open: { [unowned self] parent, size, minimum in
        let window = Window(size: size)
        window.orderOut(nil); window.minSize = minimum
        made.append(window)
        return WiredAccount(parent.account, shared: parent.sharedContext, window: window, environment: environment, isExternal: true)
    }, show: { $0.context.hostWindow.contentHost?.attachSlot($0.split.view, below: nil) }, account: { [unowned self] id in parents.first { $0.account.id == id } })

    private static func person(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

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
        parents = []; super.tearDown()
    }

    private func request(_ peerId: EnginePeer.Id, from parent: Int = 0) { AppActions.perform(.chatListOpenPeerInNewWindow, parents[parent], peerId) }

    private func installDialogs(_ started: @escaping (DesktopFilePanel<[URL]>) -> Void) {
        Platform.install(Platform.headless(filePanels: DesktopFilePanels(startOpen: { _, _, panel in started(panel) })))
    }

    private func addSheet(_ id: String, _ meta: String = "") {
        LoomScreenIndex.added[id] = LoomScreenEntry(source: .screen(id: id, bundled: "meta presentation = \"modal\"\n\(meta)\nRect()"), header: LoomScreenHeader(id: id))
        addTeardownBlock { LoomScreenIndex.added[id] = nil }
    }

    func testAChatHasOneWindowThatOwnsItUntilItCloses() throws {
        try open(accounts: 1)
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        request(friend)
        XCTAssertEqual(made.count, 1)
        let own = made[0], fronts = own.fronts
        XCTAssertEqual(own.root.bounds.size, CGSize(width: 500, height: 600))
        XCTAssertEqual(own.minSize, CGSize(width: 400, height: 550))
        request(friend)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(own.fronts, fronts + 1)
        XCTAssertTrue(own.isVisible)
        let owner = try XCTUnwrap(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        XCTAssertTrue(owner.isExternal && owner.hostWindow === made[0])
        XCTAssertEqual([owner, parents[0]].map { AppActions.perform(.groupCallIsExternalChatOpen, $0) }, [true, false])
        (owner.bindings.rootNavigation().controller as? LoomScreenController)?.hasUnsavedInput = true
        made[0].close()
        XCTAssertTrue(made[0].isVisible)
        parents[0].sharedContext.lock.update { $0.isPasscodeLocked = true }
        made[0].close()
        parents[0].sharedContext.lock.update { $0.isPasscodeLocked = false }
        XCTAssertFalse(made[0].isVisible)
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], friend) ?? nil)
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, owner), false)
        request(friend)
        XCTAssertEqual(made.count, 2)
    }

    func testAGiftIsForgottenWithTheWindowOfItsChat() throws {
        let server = PendingPageServer("getStarGiftWithdrawalUrl")
        _ = try account(server: server)
        try open(accounts: 1)
        request(friend)
        sendToTheBlockchain(try giftPage(in: made[0], server), server)
        made[0].close()
        waitUntil("The request is ended") { server.cancellations.with { $0 } == 1 }
        server.refuse("PASSWORD_HASH_INVALID")
        settle()
        XCTAssertFalse(OpenedScreen.opened.contains { $0.id == "input.password" })
        XCTAssertFalse(made[0].isVisible)
    }

    func testAGiftIsForgottenWhenTheAppIsLocked() throws {
        let server = PendingPageServer("getStarGiftWithdrawalUrl", "account.getPassword"), page = try giftPage(in: window, server), lock = try account().sharedContext.lock
        func lockDuringTheRequest() {
            waitUntil("The server is asked") { server.requestCount == 1 }
            let ended = server.cancellations.with { $0 }
            lock.update { $0.isPasscodeLocked = true }
            waitUntil("The request is ended", timeout: 2) { server.cancellations.with { $0 } == ended + 1 }
            server.refuse("PASSWORD_HASH_INVALID")
            settle()
            lock.update { $0.isPasscodeLocked = false }
        }
        sendToTheBlockchain(page, server)
        lockDuringTheRequest()
        XCTAssertEqual(OpenedScreen.opened.map(\.id), ["stars.gift.transfer"])
        sendToTheBlockchain(page, server)
        server.refuse("PASSWORD_HASH_INVALID")
        waitUntil("The password page is there") { OpenedScreen.opened.last?.id == "input.password" }
        let check = try XCTUnwrap(OpenedScreen.opened.last?.native["check"] as? (String) -> Signal<Never, String>)
        var told: [String] = []
        _ = check("test").start(error: { told.append($0) }, completed: { told.append("accepted") })
        lockDuringTheRequest()
        XCTAssertEqual(told, [""])
    }

    func testAPaymentKeepsItsConfirmationWhenTheWindowOfItsChatCloses() throws {
        try open(accounts: 1)
        request(friend)
        let pages = try [("gift", ""), ("payment", "meta closable = false"), ("confirmation", "")].map { id, meta in
            addSheet(id, meta)
            return try XCTUnwrap(LoomScreens.present(id, context: parents[0], window: made[0]))
        }
        defer { pages.forEach { $0.close() } }
        made[0].close()
        XCTAssertFalse(made[0].isVisible)
        XCTAssertEqual(pages.map { $0.modal?.isClosing == false }, [false, true, !PlatformShareMessage.isWindows], "Windows closes the pages of a window with it")
    }

    @available(macOS 12, *)
    func testAChatWindowAsksBeforeItDropsTheChangesToASentMessage() throws {
        try open(accounts: 1)
        ChatLoomScreens.register()
        let context = parents[0], message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: friend, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Sent", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        var asked = 0, ui = LoomUIContext(theme: .light, localize: { $0 })
        ui.libraries = libraries
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [unowned self] _ in made.last }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        ui.libraries.implementAction("ui.confirm") { _, _ in asked += 1 }
        for changed in [false, true] {
            request(friend)
            let own = try XCTUnwrap(made.last), session = EditorSession(context: context, initialDocument: nil, initialDraft: nil, editing: EngineMessage(message))
            let sheet = try XCTUnwrap(LoomScreens.modal("chat.rich_editor", environment: LoomUIEnvironment { ui }, account: context, state: ["isEditing": true], native: ["session": session]))
            XCTAssertTrue(LoomScreens.present(sheet, for: own, style: .overlay.animated(false)))
            defer { LoomModals.closeAll(in: own) }
            session.handleAppear()
            if changed { session.editor.canvas.insert(" more", replacing: NSRange(location: NSNotFound, length: 0)) }
            own.close()
            XCTAssertTrue(own.isVisible == changed && asked == (changed ? 1 : 0), "Only the changes to a sent message are asked about")
        }
    }

    func testAWindowWithAnUnsentSheetStaysUntilTheRemovalIsFinal() throws {
        try open(accounts: 1)
        let removals = PendingChatRemovals.get(parents[0])
        defer { removals.undo() }
        for source in ["meta holdsInput = true\non close() {}\nRect()", "Rect()"] {
            request(friend)
            let own = try XCTUnwrap(made.last), sheet = try LoomScreenController(.source(source), environment: environment)
            waitUntil("The detached chat is visible") { own.isVisible }
            sheet.hasUnsavedInput = source == "Rect()"
            XCTAssertTrue(LoomScreens.present(LoomScreenModal(sheet), for: own, style: .overlay.animated(false)))
            defer { LoomModals.closeAll(in: own) }
            waitUntil("The unfinished sheet is attached") { sheet.hostModal?.window === own && LoomModals.controllers(in: own).contains { $0.holdsInput } }
            own.close()
            XCTAssertTrue(own.isVisible, "Close keeps the chat under the unfinished sheet \(source)")
            removals.schedule(peerId: friend, text: "") { .complete() }
            XCTAssertTrue(own.isVisible, "Neither a close nor a removal that Undo can take back drops the sheet")
            removals.undo()
            removals.schedule(peerId: friend, text: "") { .complete() }
            PendingChatRemovals.commitAll()
            XCTAssertFalse(own.isVisible)
            #if os(Windows)
            XCTAssertFalse(LoomModals.has(in: own), "A removed chat does not keep its sheet attached")
            #endif
        }
    }

    func testEveryChatOfEveryAccountHasItsOwnWindow() throws {
        try open(accounts: 2)
        request(friend)
        request(other)
        request(friend, from: 1)
        let contexts = [(friend, 0), (other, 0), (friend, 1)].compactMap { windows.context(peerId: $0, accountId: parents[$1].account.id) }
        XCTAssertEqual(contexts.map { ObjectIdentifier($0.hostWindow) }, made.map { ObjectIdentifier($0) })
        XCTAssertNil(windows.context(peerId: other, accountId: parents[1].account.id))
        XCTAssertEqual(Set(contexts.map { ObjectIdentifier($0.bindings.rootNavigation()) } + [ObjectIdentifier(navigation)]).count, 4)
        for (context, peer) in zip(contexts, [other, friend]) {
            context.bindings.rootNavigation().push(try XCTUnwrap(LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.toInt64()))]) as? LoomScreenController), false)
        }
        waitUntil("Each shows the other chat") { contexts.prefix(2).map { $0.bindings.rootNavigation().stack.last.flatMap(ChatController<WiredAccount>.binding)?.chatLocation.peerId } == [other, friend] }
        var asked: [EnginePeer.Id] = []
        AppActions.register(.chatOpen) { asked.append($1.location.peerId) }
        defer { AppActions.unregister(.chatOpen) }
        request(friend)
        XCTAssertEqual(asked, [friend])
        addSheet("shown.box")
        LoomScreens.open("shown.box", context: contexts[0])
        request(friend)
        XCTAssertEqual(asked, [friend], "An open sheet keeps the chat under it")
        LoomModals.closeAll(in: made[0])
        var cancelled = 0
        installDialogs { $0.setCancelHandler { cancelled += 1 } }
        let panels = Platform.current.filePanels
        for window in [made[0], made[2]] { panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { _ in } }
        request(friend)
        XCTAssertEqual(asked, [friend], "An open file dialog keeps the chat under it")
        _ = parents[0].engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: [wiringUser(self.other, "Bob")], update: { $1 }) }.start()
        XCTAssertEqual(contexts[0].openChatLocation, .peer(other))
        waitUntil("The title names the chat shown") { made[0].title.hasPrefix("Bob") }
        let present = LoomAsk.presentProvider, removals = PendingChatRemovals.get(parents[0])
        defer { (LoomAsk.presentProvider, _) = (present, removals.undo()) }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(.record(LoomRecord(["button": .string("ok")]))) }
        _ = parents[0].engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: [wiringUser(self.friend, "Ada")], update: { $1 }) }.start()
        _ = removeChatInteractively(context: parents[0], peerId: friend).start()
        waitUntil("The window showing it closes") { self.windows.context(peerId: self.other, accountId: self.parents[0].account.id) == nil }
        XCTAssertEqual(Set(windows.contexts.map { ObjectIdentifier($0.hostWindow) }), Set([made[0], made[2]].map { ObjectIdentifier($0) }))
        windows.close(peerIds: [friend], accountId: parents[1].account.id)
        #if os(Linux)
        XCTAssertEqual(cancelled, 1)
        XCTAssertFalse(panels.isOpen(over: made[2]))
        XCTAssertTrue(panels.isOpen(over: made[0]))
        #endif
        XCTAssertEqual(windows.contexts.map { ObjectIdentifier($0.hostWindow) }, [ObjectIdentifier(made[0])])
    }

    func testTheTitleNamesTheChatAndTheSearchKeyOpensItInTheMainWindow() throws {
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
        let people = [wiringUser(OfflineAccount.ownId, "Owner", "One"), wiringUser(friend, "Ada", "Lovelace")]
        _ = parents[0].engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: people, update: { $1 }) }.start()
        request(OfflineAccount.ownId)
        let account = " @ " + people[0].compactDisplayTitle
        waitUntil("The title names the friend") { made[0].title == "Ada Lovelace" + account }
        waitUntil("The title names the saved messages") { made[1].title == _NSLocalizedString("Peer.SavedMessages") + account }
        XCTAssertEqual(chatWindowTitle(chat: EnginePeer(people[1]), account: EnginePeer(people[0]), isSavedMessages: false, isLocked: true), appName + account)
        let hidden = HiddenChatsContext.context(for: parents[0].account), slot = HiddenSlot(try folder())
        defer { hidden.leavePrivate(); HiddenChatsEntry.shared.setSlot(slot.index, occupied: false) }
        hidden.enterPrivate(slot: slot)
        waitUntil("A private space keeps the name out of the title") { made[0].title == appName + account }
    }

    func testTheMainWindowNamesTheOpenChatUnlessItIsHidden() throws {
        try open(accounts: 1)
        let context = parents[0], lock = context.sharedContext.lock, hidden = HiddenChatsContext.context(for: context.account), slot = HiddenSlot(try folder())
        let people = [wiringUser(OfflineAccount.ownId, "Owner", "One"), wiringUser(friend, "Ada", "Lovelace")]
        _ = context.engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: people, update: { $1 }) }.start()
        var titles: [String] = []
        let title = mainWindowTitle(context).start(next: { titles.append($0) })
        defer { title.dispose(); HiddenChatsEntry.shared.setSlot(slot.index, occupied: false) }
        func follows(_ name: String, _ change: () -> Void) {
            change()
            waitUntil("The title is \(name)") { titles.last == name }
        }
        follows(appName) {}
        let person = try chatPage(context, .peer(friend)), saved = try chatPage(context, .peer(OfflineAccount.ownId))
        follows("Ada Lovelace") { navigation.push(person, false) }
        follows(appName) { lock.update { $0.isPasscodeLocked = true } }
        follows("Ada Lovelace") { lock.update { $0.isPasscodeLocked = false } }
        follows(appName) { hidden.enterPrivate(slot: slot) }
        follows("Ada Lovelace") { hidden.leavePrivate() }
        follows(appName) { hidden.enterPrivate(slot: slot) }
        _ = hidden.hide([friend]).start()
        waitUntil("Ada's chat is hidden") { hidden.current.hiddenPeerIds.contains(friend) }
        hidden.leavePrivate()
        follows(_NSLocalizedString("Peer.SavedMessages")) { navigation.push(saved, false) }
        XCTAssertEqual(titles.suffix(2), [appName, _NSLocalizedString("Peer.SavedMessages")], "A hidden name never shows on the way out")
        let shared = context.sharedContext, second = try OfflineAccount.open(at: folder().path, manager: shared.accountManager, ownId: other).account
        shared.openAccounts(with: OpenAccounts.Host(open: { .single(.authorized($0.id == second.id ? second : context.account)) }, openSignIn: { _ in .never() }, setup: { _ in }, cleanup: { .never() }, signsInToTest: true))
        shared.openAccounts.start()
        let named = mainWindowTitle(context).start(next: { titles.append($0) })
        defer { named.dispose() }
        follows(_NSLocalizedString("Peer.SavedMessages") + " @ " + people[0].compactDisplayTitle) {}
        follows(appName) { navigation.gotoEmpty(false) }
    }

    func testAWindowEndsOnTheMainThreadWhenItsAccountIsLetGoElsewhere() throws {
        try open(accounts: 1)
        request(friend)
        let ended = expectation(description: "The window ends on the main thread"), account = Unmanaged.passRetained(windows.contexts[0])
        made[0].ended = ended
        made.removeLast().close()
        DispatchQueue.global().async { account.release() }
        wait(for: [ended], timeout: 5)
    }

    func testAChosenChatDoesNotReplaceTheOneUnderASheetOrFileDialogInItsWindow() throws {
        try open(accounts: 1)
        AppActions.register(.chatOpen) { ChatController<WiredAccount>.open($1, in: $0 as! WiredAccount) }
        defer { AppActions.unregister(.chatOpen) }
        _ = parents[0].engine.messages.debugApplySampleUpdates { updatePeersCustom(transaction: $0, peers: [wiringUser(self.friend, "Ada"), wiringUser(self.other, "Bob")], update: { $1 }) }.start()
        request(friend)
        navigation.push(try chatPage(parents[0], .peer(other)), false)
        waitUntil("The main chat is shown") { parents[0].openChatLocation == .peer(other) }
        libraries.callAction("navigate.chat", [friend.loomValue], try call(from: parents[0]))
        XCTAssertEqual(sent.filter { $0.event == "restoreChatSelection" }.map(\.values), [[friend.loomValue]])
        XCTAssertEqual(parents[0].openChatLocation, .peer(other))
        var dialogs: [DesktopFilePanel<[URL]>] = []
        func choose(_ expected: [EnginePeer.Id]) {
            var busy: [EnginePeer.Id] = [], opened: [EnginePeer.Id] = []
            for peer in [friend, other] { parents[0].openChat(.peer(peer), onBusy: { busy.append(peer) }, opened: { _ in opened.append(peer) }) }
            XCTAssertEqual(busy, expected.contains(friend) ? [] : [friend])
            waitUntil("The main window opens the next choice") { opened.contains(self.other) }
            XCTAssertEqual(opened, expected)
        }
        installDialogs { dialogs.append($0) }
        for outcome in [PlatformPanelResult.chosen([URL]()), .cancelled, .failed] {
            Platform.current.filePanels.open(PlatformOpenPanelRequest(), host: .sheet(window: made[0])) { _ in }
            choose([other])
            dialogs.removeLast().complete(outcome)
            choose([friend, other])
        }
        let sheet = LoomScreenModal(try LoomScreenController(.source("Rect()"), environment: environment))
        XCTAssertTrue(LoomScreens.present(sheet, for: made[0], style: .overlay.animated(false)))
        defer { LoomModals.closeAll(in: made[0]) }
        choose([other])
    }

    func testHashtagReturnsToTheMatchingAccount() throws {
        try open(accounts: 2)
        request(friend, from: 1)
        let parent = parents[1], chat = try XCTUnwrap(windows.contexts.first)
        var searches: [String] = []
        parent.bindings = AccountContextBindings(globalSearch: { [friend] query, peer, _ in
            XCTAssertEqual(peer, friend)
            searches.append(query)
        })
        window.orderOut(nil)
        chat.bindings.globalSearch("#samples", friend, nil)
        XCTAssertTrue(window.isVisible)
        parent.sharedContext.lock.update { $0.isPasscodeLocked = true }
        chat.bindings.globalSearch("#locked", nil, nil)
        parent.sharedContext.lock.update { $0.isPasscodeLocked = false }
        parents.removeLast()
        chat.bindings.globalSearch("#superseded", friend, nil)
        chat.bindings.globalSearch("#switched", friend, nil)
        XCTAssertEqual(parent.sharedContext.switched, [parent.account.id, parent.account.id])
        parent.sharedContext.mainWindowOpened.putNext(parents[0])
        for _ in 0 ..< 2 { parent.sharedContext.mainWindowOpened.putNext(parent) }
        chat.bindings.globalSearch("#closing", friend, nil)
        made[0].close()
        parents.append(parent)
        parent.sharedContext.mainWindowOpened.putNext(parent)
        chat.bindings.globalSearch("#closed", nil, nil)
        XCTAssertEqual(searches, ["#samples", "#switched"])
    }

    func testWhatOutlivesAnAccountSwitchOpensInTheMainWindowOfItsAccount() throws {
        try open(accounts: 2); let own = parents[1], shared = own.sharedContext
        var shown: [ObjectIdentifier] = []
        let page = try LoomScreenController(.source("Rect()"), environment: environment)
        shared.mainContext = parents[0]
        page.leavingQuestion = { _ in { $0(false) } }
        navigation.push(page, false)
        shared.inMainWindow(of: own) { _ in XCTFail("cancelled switch") }
        shared.mainWindowOpened.putNext(own)
        page.leavingQuestion = nil
        own.whereShown { shown.append(ObjectIdentifier($0)) }
        XCTAssertEqual(shared.switched, [own.account.id])
        shared.mainWindowOpened.putNext(parents[0])
        XCTAssertEqual(shown, [])
        for _ in 0 ..< 2 { shared.mainWindowOpened.putNext(own) }
        XCTAssertEqual(shown, [ObjectIdentifier(own)])
    }

    func testAccountShortcutsSkipMissingLogins() throws {
        try open(accounts: 1)
        let main = parents[0], panes = MainPanes(main, frame: window.root.bounds, shell: AppShell(main), pages: navigation, cursor: { _ in nil })
        panes.installKeys(in: window)
        window.makeKeyAndOrderFront(nil)
        pressNumber(.Three, in: window, account: true)
        pressNumber(.One, in: window, account: true)
        withExtendedLifetime(panes) { settle() }
        XCTAssertEqual(main.sharedContext.switched, [main.account.id])
    }

    func testQuickSearchOpensTheSelectionInTheMainWindow() throws {
        try open(accounts: 1)
        request(friend)
        let main = parents[0], own = try XCTUnwrap(windows.contexts.first), page = own.bindings.rootNavigation().controller
        MainPanes<WiredAccount>.installQuickSearch(in: window, context: main, for: self)
        addSheet("quick.switcher")
        var selection: ChatOpening?
        AppActions.register(.chatOpen) { _, opening in selection = opening }
        defer { AppActions.unregister(.chatOpen); LoomModals.closeAll(in: window) }
        window.set(shortcut: "switch_account", with: self) { _ in .invoked }
        XCTAssertEqual(made[0].perform(shortcut: "switch_account"), .invoked)
        XCTAssertEqual(made[0].perform(shortcut: "quick_search"), .invoked)
        let switcher = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
        XCTAssertTrue(switcher.screen.account === main)
        let call = LoomCall(origin: try XCTUnwrap(switcher.screen.platformView), trust: .app) { _, _ in }
        libraries.callAction("navigate.pushChat", [.string(String(other.toInt64())), .string("")], call)
        XCTAssertEqual(selection?.location.peerId, other)
        XCTAssertEqual(selection?.additional, false)
        XCTAssertTrue(selection?.navigation === navigation)
        XCTAssertTrue(own.bindings.rootNavigation().controller === page)
    }

    func testPasscodeSetupOpensInTheChatWindow() throws {
        try open(accounts: 1)
        parents[0].sharedContext.lock.start(.init(windows: { [unowned self] in windows.contexts }, hideContent: { _ in }, erase: { false }))
        request(friend)
        watch("settings.passcode_settings")
        XCTAssertEqual(made[0].perform(shortcut: "lock_passcode"), .invoked)
        waitUntil("Passcode settings open") { OpenedScreen.opened.last?.id == "settings.passcode_settings" }
        XCTAssertTrue(OpenedScreen.opened.last?.account === windows.contexts.first)
    }

    func testLockShortcutLeavesTheHiddenSpaceFromItsChatWindow() throws {
        try open(accounts: 1)
        parents[0].sharedContext.lock.start(.init(windows: { [unowned self] in windows.contexts }, hideContent: { _ in }, erase: { false }))
        let hidden = HiddenChatsContext.context(for: parents[0].account), slot = HiddenSlot(try folder())
        hidden.enterPrivate(slot: slot)
        defer { hidden.leavePrivate(); HiddenChatsEntry.shared.setSlot(slot.index, occupied: false) }
        _ = hidden.hide([friend]).start()
        request(friend)
        XCTAssertEqual(hidden.current.privatePeerIds, [friend])
        var discarded = 0
        LoomToast.isLocked = true
        XCTAssertNotNil(LoomToast.present(ToastRequest(text: "Private", closed: { discarded += 1 }), for: made[0]))
        XCTAssertEqual(made[0].perform(shortcut: "lock_passcode"), .invoked)
        XCTAssertEqual(discarded, 1)
        LoomToast.isLocked = false
        hidden.enterPrivate(slot: slot)
        HiddenChatsCoordinator.shared.leaveAll()
        LoomToast.isLocked = true
        XCTAssertNotNil(LoomToast.present(ToastRequest(text: "Copied"), for: window))
        LoomToast.isLocked = false
        XCTAssertEqual(toasts, ["Copied"])
        XCTAssertFalse(hidden.isPrivate)
    }

    func testAWindowThatMovedOnGoesBackToItsChatWhenHiddenChatsClose() throws {
        try open(accounts: 1)
        let ids = [friend, ChatWindowsTests.person(15)], hidden = other, account = parents[0].account.id
        defer { windows.close(peerIds: Set(ids), accountId: account) }
        ids.forEach { request($0) }
        let contexts = ids.compactMap { windows.context(peerId: $0, accountId: account) }, chats = contexts.map { $0.bindings.rootNavigation().controller }
        contexts[0].bindings.rootNavigation().push(try XCTUnwrap(LoomScreens.controller("chat.screen", context: contexts[0], state: ["peerId": .int(Int(hidden.toInt64()))]) as? LoomScreenController), false)
        waitUntil("The first window shows the hidden chat") { contexts[0].bindings.rootNavigation().controller !== chats[0] }
        let id = "hidden.box"
        addSheet(id)
        contexts.forEach { LoomScreens.open(id, context: $0) }
        XCTAssertEqual(made.map { LoomModals.has(in: $0) }, [true, true])
        windows.close(peerIds: [hidden], accountId: account)
        XCTAssertEqual(contexts.map { $0.bindings.rootNavigation().stack.map { ObjectIdentifier($0) } }, chats.map { [ObjectIdentifier($0)] })
        XCTAssertTrue(contexts[0].bindings.rootNavigation().controller === chats[0])
        XCTAssertEqual(made.map { LoomModals.has(in: $0) }, [false, true])
        XCTAssertEqual(windows.contexts.count, 2)
    }

    func testLoggingOutOrAServerEndingTheSessionClosesTheWindowsOfThatAccount() throws {
        try open(accounts: 3)
        (0 ..< 3).reversed().forEach { request(friend, from: $0) }
        settle()
        XCTAssertEqual(made.map(\.isVisible), [true, true, true])
        _ = logoutFromAccount(id: parents[2].account.id, accountManager: parents[2].sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        waitUntil("The window closes") { windows.context(peerId: friend, accountId: parents[2].account.id) == nil }
        parents[1].account.network.loggedOut?()
        waitUntil("The other window closes") { windows.context(peerId: friend, accountId: parents[1].account.id) == nil }
        XCTAssertEqual(made.map(\.isVisible), [false, false, true])
        XCTAssertNotNil(windows.context(peerId: friend, accountId: parents[0].account.id))
    }
}
