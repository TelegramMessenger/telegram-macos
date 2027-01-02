import AccountTestSupport
import AppAnalytics
import AppWiring
@testable import ChatExportUI
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramLinks
import XCTest

private final class OpenChatPage: LoomPageContent, ChatPane {
    let chatLocation: ChatLocation, mode: ChatMode
    var openChat: any ChatInteractionProtocol { fatalError() }

    init(_ location: ChatLocation, _ mode: ChatMode = .history) { (chatLocation, self.mode) = (location, mode) }

    func inheritAnalyticsContext(_ context: AnalyticsContext) {}
    func pageLoaded() {}
}

extension WiringTestCase {
    func chatPage(_ context: WiredAccount, _ location: ChatLocation?, _ mode: ChatMode = .history) throws -> LoomScreenController {
        let page = try LoomScreenController(.source("Rect()"), environment: environment)
        page.account = context
        page.pageSession = location.map { OpenChatPage($0, mode) }
        return page
    }
}

final class LibraryWiringTests: WiringTestCase {
    override func setUp() {
        super.setUp()
        watch("settings.passcode_settings", "storage.usage", "quick.switcher", "ton.add_funds", "app.time_range_picker", "boost.giveaway", "boost.reassign", "statistics.message", "premium.limit", "chat.screen", "premium.boarding")
        watch("app.date_picker", "share.modal", "app.peer_picker", asModal: true)
    }

    private func act(_ name: String, _ args: [Value] = []) throws { libraries.callAction(name, args, try call(from: account())) }
    private var opened: [String] { OpenedScreen.opened.map(\.id) }

    func testEveryActionOfTheAppIsDeclaredAndInstalled() {
        let names = [
            "account.personalChannels", "account.setPersonalChannel", "app.analyticsScreen", "app.chatListMenu", "app.copyImage", "app.fiat", "app.grams", "app.levelHaptic", "app.saveImage", "app.shareImage",
            "navigate.accountsLimit", "navigate.addAccount", "navigate.addTon", "navigate.back", "navigate.boost", "navigate.businessLink", "navigate.businessMessage", "navigate.export", "navigate.giftStore",
            "navigate.giveaway", "navigate.mediaLimit", "navigate.passcode", "navigate.postStats", "navigate.premium", "navigate.quickReply", "navigate.quickSwitcher", "navigate.savedChat", "navigate.storage",
            "navigate.switchAccount", "navigate.upgradedChat", "peers.get", "ui.checkSecret", "ui.confetti", "ui.confirmDestructive", "ui.focusVisible", "ui.pickCalendarDay", "ui.pickDate", "ui.pickDay",
            "ui.pickChats", "ui.pickFolder", "ui.pickPeers", "ui.pickTimeRange", "ui.popover", "ui.showAdMenu", "widgetHiddenSpace.hideChats", "widgetHiddenSpace.leave",
        ]
        let before = Set(LoomTelegramLibraries.registry().unimplemented)
        XCTAssertEqual(names.filter { !before.contains($0) }, [])
        let after = Set(libraries.unimplemented)
        XCTAssertEqual(names.filter(after.contains), [])
    }

    func testAPersonalChannelIsSavedOnlyWhenTheServerShowsIt() throws {
        let server = PendingPageServer("ersonalChannel", "getFullUser", "getConnectedBots"), context = try account(server: server), news = Value.peerKey(EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)))
        for (picked, isShown, isSaved) in [(news, true, true), (news, false, false), ("", false, true), ("", true, false)] {
            var answer: Bool?
            XCTAssertNil(libraries.invokeAsync("account.setPersonalChannel", [picked], try call(from: context, token: .init { if case .success = $0 { answer = true } else { answer = false } })))
            waitUntil("The channel is sent") { server.requestCount == 1 }
            if isSaved { try server.reply { $0.appendInt32(-1720552011) } } else { server.refuse("CHANNEL_INVALID") }
            waitUntil("The profile is read again") { server.requestCount == 2 }
            XCTAssertNil(answer)
            let channel: [UInt32] = isShown ? [2, 0, 1] : [], vector: [UInt32] = [0x1cb5c415, 0]
            let profile = [0x3b6d152e, 0x12c774ad, 0, isShown ? 1 << 6 : 0, 1, 0, 0x2441c84b, 0, 0x99622c0c, 0, 0] + channel + vector + vector
            for request in server.pending.swap([]) {
                _ = server.pending.swap([request])
                if request.shortMetadata.description.contains("Bots") { server.refuse("") } else { try server.reply { data in profile.forEach { data.appendInt32(Int32(bitPattern: $0)) } } }
            }
            waitUntil("The page hears what the server shows") { answer == isSaved }
        }
    }

    func testTheFrequentContactsSwitchWaitsForTheServerAndNotForTheList() throws {
        let server = PendingPageServer("toggleTopPeers", "getTopPeers"), context = try account(server: server), backend = context.loomAppData
        context.bindings = AccountContextBindings(rootNavigation: { [navigation] in navigation }, mainController: { LoomScreenHost() })
        let page = try XCTUnwrap(LoomScreens.configuration("settings.privacy", account: context, state: [:])?.hosts.first as? any LoomPageBackend)
        var sending: Value?
        let stop = backend.start(try XCTUnwrap(LoomReadRequest(.privacySending, []))) { sending = $0.value }
        defer { stop() }
        for isOn in [false, true] {
            XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.setSuggestions, [.bool(isOn)])), try call(from: context), backend))
            waitUntil("The switch is sent and waits") { server.requestCount == 1 && sending == ["topPeers"] }
            try server.reply { $0.appendInt32(-1720552011) }
            waitUntil("The switch has its answer") { sending == [] }
        }
        refuse(server, "FLOOD_WAIT", after: "The list is read again")
        XCTAssertEqual(sending, [])
    }

    func testPagesOpenTheirScreens() throws {
        for name in ["navigate.passcode", "navigate.storage", "navigate.quickSwitcher"] { try act(name) }
        XCTAssertEqual(opened, ["settings.passcode_settings", "storage.usage", "quick.switcher"])
        XCTAssertTrue(try OpenedScreen.opened.allSatisfy { $0.account === (try account()) })
    }

    func testWithoutAnAccountNothingOpens() throws {
        watch("share.modal")
        let calls: [(String, [Value])] = [
            ("navigate.passcode", []), ("navigate.storage", []), ("navigate.quickSwitcher", []), ("navigate.addTon", [.int(5)]), ("navigate.giveaway", [.string("7"), .null, .bool(false)]),
            ("navigate.boost", [.string("7"), .string("reassign")]), ("navigate.postStats", [.string("message:7:9")]), ("navigate.mediaLimit", [.string("savedGifs")]), ("navigate.accountsLimit", [.int(3)]),
            ("navigate.savedChat", [.string("7")]), ("navigate.businessMessage", [.string("away"), .null]), ("navigate.quickReply", [.string("hello"), .null]), ("navigate.switchAccount", [.string("7")]),
            ("ui.pickPeers", [.string("picked"), .record([:])]), ("ui.pickFolder", [.string("picked")]), ("ui.pickDate", [.string("picked"), .null, .string("Title"), .string("Done")]),
            ("ui.pickTimeRange", [.string("picked"), .int(0), .int(60), .string("Hours"), .list([.string("Save"), .string("From"), .string("To")])]),
        ]
        for (name, args) in calls { libraries.callAction(name, args, try call(from: nil)) }
        settle()
        XCTAssertEqual(opened, [])
        XCTAssertEqual(sent.map(\.event), [])
        XCTAssertEqual(panels.opened.count, 0)
    }

    func testOnlyAPositiveAmountOfTonIsAdded() throws {
        for amount in [Value.int(0), .int(-5), .null, .string("many")] { try act("navigate.addTon", [amount]) }
        try act("navigate.addTon")
        XCTAssertEqual(opened, [])
        try act("navigate.addTon", [.int(250)])
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["tonAmount"] }, [.int(250)])
    }

    func testTheChatPickerKeepsItsLimitAndNeverOffersTheOwnAccount() throws {
        OpenedScreen.answer = .null
        var replies: [Value?] = []
        func pick(_ options: [String: Value]) throws -> ShareObject {
            let count = opened.count, token = LoomCallToken { replies.append(try? $0.get()) }
            let base: [String: Value] = ["kinds": ["users"], "status": "contact", "excludeSelf": true]
            XCTAssertNil(libraries.invokeAsync("ui.pickChats", [.record(base.merging(options) { $1 })], try call(from: account(), token: token)))
            XCTAssertTrue(token.waivesTimeout)
            waitUntil("The picker opens") { opened.count > count }
            return try XCTUnwrap(OpenedScreen.opened.last?.native("share"))
        }
        XCTAssertEqual(try [Value.int(0), .int(-3), .int(7), .int(9000), .null].map { try pick(["limit": $0]).limit }, [1, 1, 7, 500, 100])
        for (limit, expected) in [(.null, Int32.max), (.int(0), 1), (.int(2), 2)] as [(Value, Int32)] {
            try act("ui.pickPeers", [.string("picked"), .record(["kind": "users", "limit": limit])])
            XCTAssertEqual(OpenedScreen.opened.last?.native("limit"), expected)
        }

        let share = try pick(["categories": .list([.string("contacts"), .string("unknown")]), "selected": .list([.string("42"), .string("contacts"), .string("nobody"), .int(43)])])
        let category = try XCTUnwrap(share.additionTopItems?.items.first?.peer.id)
        XCTAssertEqual(share.additionTopItems?.items.count, 1)
        XCTAssertEqual(share.defaultSelectedIds, [EnginePeer.Id(42), category])
        XCTAssertEqual(share.excludePeerIds, [try account().peerId])
        XCTAssertTrue(replies.isEmpty)
        _ = share.perform(to: [EnginePeer.Id(42), category], threadId: nil).start()
        XCTAssertEqual(replies, [.list([.string("42"), .string("contacts")])])
        XCTAssertEqual(try pick(["selected": .list((1 ... 600).map { .string(String($0)) })]).defaultSelectedIds.count, 500)
    }

    func testStoragePickerExcludesExistingExceptionsAndRepliesNilOnClose() throws {
        OpenedScreen.answer = .null
        for category in ["privateChats", "stories", "groups", "channels"] {
            var answer: Value?
            let count = opened.count, token = LoomCallToken { answer = try? $0.get() }
            let people = category == "privateChats" || category == "stories"
            let options: Value = ["kinds": people ? ["users", "bots"] : [.string(category)], "exclude": ["77"], "excludeSelf": .bool(!people), "single": true]
            XCTAssertNil(libraries.invokeAsync("ui.pickChats", [options], try call(from: account(), token: token)))
            waitUntil("The storage picker opens") { opened.count > count }
            let picker = try XCTUnwrap(OpenedScreen.opened.last), share: ShareObject = try XCTUnwrap(picker.native("share"))
            XCTAssertNil(answer)
            XCTAssertEqual(share.excludePeerIds, category == "groups" || category == "channels" ? [try account().peerId, EnginePeer.Id(77)] : [EnginePeer.Id(77)])
            XCTAssertFalse(share.multipleSelection || share.hasInteraction || share.selectTopics)
            let close: (Bool) -> Void = try XCTUnwrap(picker.native("completion"))
            close(false)
            XCTAssertEqual(answer, .null)
        }
    }

    func testAMalformedChatPickerDoesNotOpen() throws {
        for args in [[], [.string("picked")], [.int(1), .record([:])], [.string("picked"), .string("users")], [.string("picked"), .record([:]), .null]] as [[Value]] { try act("ui.pickPeers", args) }
        let inputs: [[Value]] = [[], [.string("users")], [.record([:])], [.record([:]), .null]]
        var replies = Array(repeating: [Value?](), count: inputs.count)
        for (index, args) in inputs.enumerated() {
            let token = LoomCallToken { replies[index].append(try? $0.get()) }
            let error = libraries.invokeAsync("ui.pickChats", args, try call(from: account(), token: token))
            XCTAssertEqual(error, args.count == 1 ? nil : "ui.pickChats takes 1 arguments, not \(args.count)")
        }
        settle()
        XCTAssertEqual(replies, [[], [.null], [.null], []])
        XCTAssertEqual(opened, [])
    }

    func testADestructiveActionIsConfirmedOnlyWhenTheLockdownAllowsIt() throws {
        restoreLockdown(.destructiveActions)
        let context = try account(), args: [Value] = [.string("Delete"), .string("All messages"), .string("Delete")]
        var answers: [Value?] = [], tokens: [LoomCallToken] = []
        func confirm(_ call: (LoomCallToken) throws -> LoomCall) rethrows {
            let token = LoomCallToken { answers.append(try? $0.get()) }
            tokens.append(token)
            XCTAssertNil(libraries.invokeAsync("ui.confirmDestructive", args, try call(token)))
        }
        LockdownMode.isEnabled = false
        try confirm { try call(from: context, token: $0) }
        waitUntil("An allowed action is confirmed") { answers == [.bool(true)] }
        XCTAssertTrue(tokens[0].waivesTimeout)
        XCTAssertEqual(notices, 0)

        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .destructiveActions)
        try confirm { try call(from: context, token: $0) }
        waitUntil("A forbidden action is refused") { answers == [.bool(true), .bool(false)] }
        XCTAssertEqual(notices, 1)

        LockdownMode.isEnabled = false
        confirm { LoomCall(trust: .app, token: $0) { _, _ in } }
        waitUntil("An action without a window is refused") { answers == [.bool(true), .bool(false), .bool(false)] }
    }

    func testNavigationPublishesOnlyCommittedChats() throws {
        let context = try account(), first = ChatLocation.peer(EnginePeer.Id(42)), second = ChatLocation.peer(EnginePeer.Id(43))
        let topic = ChatLocation.thread(.init(peerId: first.peerId, threadId: 7, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false,
                                             maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: [], initialAnchor: .automatic, isNotAvailable: false))
        let saved = ChatLocation.makeSaved(context.peerId, peerId: second.peerId)
        let otherWindow = PortableWindow(size: window.root.bounds.size), other = LoomNavigationHost(LoomScreenHost(), otherWindow)
        let detached = WiredAccount(context.account, shared: context.sharedContext, window: otherWindow, environment: environment, isExternal: true)
        detached.bindings = AccountContextBindings(rootNavigation: { other })
        defer { detached.cleanup() }
        window.root.addSubview(navigation.view)
        navigation.viewDidAppear(false)
        other.loadViewIfNeeded(otherWindow.root.bounds)
        func open(_ location: ChatLocation?, _ mode: ChatMode = .history, replacing: Bool = false, in host: LoomNavigationHost) throws {
            let page = try chatPage(host === other ? detached : context, location, mode)
            host.push(page, false, clearStack: replacing)
            waitUntil("A page has opened") { host.controller === page }
        }
        func swipe(_ phase: PlatformScrollPhase) {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, hostWindow: window, scrollingDeltaX: navigation.view.bounds.width / 2, hasPreciseScrollingDeltas: true,
                                              location: CGPoint(x: navigation.view.bounds.midX, y: navigation.view.bounds.midY), scrollPhase: phase))
        }
        let main = navigation
        let steps: [(String, ChatLocation?, () throws -> Void)] = [
            ("open", first, { try open(first, in: main) }),
            ("replace", second, { try open(second, replacing: true, in: main) }),
            ("swipe", second, { swipe(.began); swipe(.active); swipe(.active); XCTAssertTrue(main.isLocked) }),
            ("cancel", second, { swipe(.cancelled); XCTAssertFalse(main.isLocked) }),
            ("refuse", second, {
                let page = try XCTUnwrap(main.controller as? LoomScreenController)
                page.leavingQuestion = { _ in { $0(false) } }
                main.back(animated: false)
                XCTAssertTrue(main.controller === page)
                page.leavingQuestion = nil
            }),
            ("second window", second, { try open(first, in: other); XCTAssertEqual(detached.openChatLocation, first) }),
            ("topic", topic, { try open(topic, .thread(mode: .topic(origin: try XCTUnwrap(topic.threadMsgId))), in: main) }),
            ("scheduled", topic, { try open(first, .scheduled, in: main) }),
            ("pinned", topic, { try open(first, .pinned, in: main) }),
            ("preview", topic, { try open(second, .preview, in: main) }),
            ("profile", topic, { try open(nil, in: main) }),
            ("settings", topic, { try open(nil, in: main) }),
            ("saved", saved, { try open(saved, .thread(mode: .savedMessages(origin: try XCTUnwrap(saved.threadMsgId))), in: main) }),
            ("back", topic, { main.back(animated: false) }),
            ("empty", nil, { main.gotoEmpty(false) }),
            ("reopen", first, { try open(first, in: main) }),
            ("drag past threshold", first, { swipe(.began); swipe(.active); swipe(.active); XCTAssertTrue(main.isLocked) }),
            ("commit", nil, { swipe(.ended); self.waitUntil("Back finishes") { main.controller === main.empty } })
        ]
        var published: [ChatLocation?] = [], expected: [ChatLocation?] = [nil]
        let watch = context.openChatLocations.start(next: { published.append($0) })
        defer { watch.dispose() }
        XCTAssertEqual(published, expected)
        for (name, location, step) in steps {
            try step()
            if location != expected.last! { expected.append(location) }
            XCTAssertEqual(context.openChatLocation, location, name)
            XCTAssertEqual(published, expected, name)
        }
    }

    func testARefusedChatRestoresTheShownContactOrGroupWithoutRepublishingIt() throws {
        let context = try account()
        AppActions.register(.chatOpen) { _, opening in
            XCTAssertTrue(opening.navigation?.asksBeforeReplacing { XCTFail("The chat was replaced") } == true)
        }
        defer { AppActions.unregister(.chatOpen) }
        for shown in [EnginePeer.Id(42), EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(7))] {
            let page = try chatPage(context, .peer(shown)), before = sent.count
            page.leavingQuestion = { _ in { $0(false) } }
            navigation.push(page, false, clearStack: true)
            waitUntil("The shown chat is current") { self.navigation.controller === page }
            var published: [EnginePeer.Id?] = []
            let watch = context.openChatLocations.start(next: { published.append($0?.peerId) })
            defer { watch.dispose() }
            try act("navigate.chat", ["43"])
            XCTAssertEqual(published, [shown])
            let restored = sent.dropFirst(before).filter { $0.event == "restoreChatSelection" }.map { _ in context.openChatLocation?.peerId }
            XCTAssertEqual(published + restored, [shown, shown])
            page.leavingQuestion = nil
        }
    }

    func testTheLockdownLetsAPersonBackToAnOpenChatOnly() throws {
        restoreLockdown(.nonContactChats)
        var chats: [EnginePeer.Id] = []
        AppActions.register(.chatOpen) { chats.append($1.location.peerId) }
        defer { AppActions.unregister(.chatOpen) }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .nonContactChats)
        let context = try account(), open = EnginePeer.Id(42), other = EnginePeer.Id(43)
        func go(to id: EnginePeer.Id) throws { try act("navigate.chat", [.string(String(id.toInt64()))]) }
        let second = WiredAccount(try OfflineAccount.open(at: folder().path), window: window, environment: environment, navigation: navigation)
        navigation.push(try chatPage(second, .peer(other)), false)
        XCTAssertNil(context.openChatLocation)
        XCTAssertEqual(second.openChatLocation, .peer(other))
        var foreign: [ChatLocation?] = []
        let observation = context.openChatLocations.start(next: { foreign.append($0) })
        defer { observation.dispose() }
        XCTAssertEqual(foreign, [nil])
        navigation.push(try chatPage(context, .peer(open)), false)
        navigation.push(try chatPage(context, nil), false)
        XCTAssertNil(second.openChatLocation)
        try go(to: other)
        waitUntil("A page from another account does not count") { notices == 1 }
        XCTAssertEqual(sent.filter { $0.event == "restoreChatSelection" }.map(\.values), [[other.loomValue]])
        XCTAssertEqual(chats, [])
        try go(to: open)
        XCTAssertEqual(chats, [open])
        withExtendedLifetime(second) { navigation.to(index: 0) }
        try go(to: open)
        waitUntil("A chat that was closed is refused again") { notices == 2 }
        XCTAssertEqual(chats, [open])
    }

    func testTheDatePickerStartsAtTheGivenDateAndSendsWhatIsPicked() throws {
        let args: [Value] = [.string("picked"), .int(1_900_000_000), .string("Title"), .string("Done")]
        try act("ui.pickDate", Array(args.prefix(3)))
        XCTAssertEqual(opened, [])

        try act("ui.pickDate", args)
        let first = try XCTUnwrap(OpenedScreen.opened.last)
        XCTAssertEqual(first.state["start"]?.asDouble, 1_900_000_000)
        let selected: (Date, Int32?) -> Void = try XCTUnwrap(first.native("selected"))
        selected(Date(timeIntervalSince1970: 1_900_000_600.7), nil)
        XCTAssertEqual(sent.map(\.event), ["picked"])
        XCTAssertEqual(sent.first?.values, [.int(1_900_000_600)])
        guard case .date("Title", "Done")? = first.native("mode", as: DateSelectorRequest.self) else { return XCTFail("A date without another action") }

        try act("ui.pickDate", args + [.int(3600), .string("Never")])
        guard case let .dateAction("Title", "Done", "Never", callback)? = OpenedScreen.opened.last?.native("mode", as: DateSelectorRequest.self) else { return XCTFail("A date with another action") }
        callback()
        XCTAssertEqual(sent.last?.values, [.null])

        try act("ui.pickDate", [.string("picked"), .int(1), .string("Title"), .string("Done"), .int(86400)])
        XCTAssertGreaterThan(try XCTUnwrap(OpenedScreen.opened.last?.state["start"]?.asDouble), Date(timeIntervalSinceNow: 86000).timeIntervalSince1970)
    }

    func testTheTimeRangePickerGetsItsLabelsAndAnswersWithTwoTimes() throws {
        let labels = Value.list([.string("Save"), .string("From"), .string("To")])
        let refused: [[Value]] = [
            [.string("picked"), .int(60), .int(120), .string("Hours")], [.string("picked"), .null, .int(120), .string("Hours"), labels],
            [.string("picked"), .int(60), .string("later"), .string("Hours"), labels], [.string("picked"), .int(60), .int(120), .string("Hours"), .list([.string("Save")])],
        ]
        for args in refused { try act("ui.pickTimeRange", args) }
        XCTAssertEqual(opened, [])

        for answer in [Value.list([.int(1), .int(2)]), .list([.int(1)]), .null] {
            OpenedScreen.answer = answer
            try act("ui.pickTimeRange", [.string("picked"), .int(60), .int(120), .string("Hours"), labels])
        }
        let state = try XCTUnwrap(OpenedScreen.opened.first).state
        XCTAssertEqual(state["from"], .int(60))
        XCTAssertEqual(state["to"], .int(120))
        XCTAssertEqual(state["fromLabel"], .string("From"))
        XCTAssertEqual(state["toLabel"], .string("To"))
        XCTAssertEqual(state["heading"], .record(["text": .string("Hours")]))
        XCTAssertEqual(state["saveButton"], .record(["title": .string("Save")]))
        XCTAssertEqual(sent.map(\.values), [[.int(1), .int(2)]])
    }

    func testAPickedFolderIsSentAndACancelledPanelIsNot() throws {
        try act("ui.pickFolder", [.string("folder")])
        waitUntil("The panel opens") { panels.opened.count == 1 }
        settle()
        XCTAssertEqual(sent.count, 0)
        XCTAssertEqual(panels.opened.first?.canChooseDirectories, true)
        XCTAssertEqual(panels.opened.first?.canChooseFiles, false)

        let folder = try folder()
        panels.answer = folder
        try act("ui.pickFolder", [.string("folder")])
        waitUntil("The folder is sent") { sent.count == 1 }
        XCTAssertEqual(sent.first?.event, "folder")
        XCTAssertEqual(sent.first?.values, [.record(["path": .string(folder.path)])])
    }

    func testTheAccountSwitchesOnlyToAnAccountId() throws {
        for args in [[], [.string("next")], [.null], [.string("77")]] as [[Value]] { try act("navigate.switchAccount", args) }
        XCTAssertEqual(try account().sharedContext.switched, [AccountRecordId(rawValue: 77)])
    }

    func testConfettiPlaysOverTheWindowOfTheAccount() throws {
        let surface = try XCTUnwrap((window.contentHost as? LoomHostView)?.layer)
        let before = surface.sublayers?.count ?? 0
        for args in [[], [.bool(false)], [.bool(true)]] as [[Value]] { try act("ui.confetti", args) }
        let bursts = (surface.sublayers ?? []).dropFirst(before)
        XCTAssertEqual(bursts.count, 3)
        let largest = bursts.map { $0.sublayers?.map(\.bounds.width).max() ?? 0 }
        XCTAssertGreaterThan(largest[2], max(largest[0], largest[1]))
    }

    func testAmountsAreFormattedAndAnImpossiblePrecisionIsRefused() {
        XCTAssertEqual(libraries.callPure("app.fiat", [.double(12.5), .string("$"), .int(2)]).asString?.contains("$"), true)
        for args in [[.double(1), .string("$")], [.double(.infinity), .string("$"), .int(2)], [.null, .string("$"), .int(2)], [.double(1), .string("$"), .int(-1)], [.double(1), .string("$"), .int(10)]] as [[Value]] {
            XCTAssertEqual(libraries.callPure("app.fiat", args), .null, "\(args)")
        }
        XCTAssertEqual(libraries.callPure("app.grams", [.int(1_500_000_000)]).asString?.hasPrefix("1"), true)
        XCTAssertEqual(libraries.callPure("app.grams", [.string("much")]), .null)
        XCTAssertEqual(libraries.callPure("format.currency", [.int(1999), .string("USD")]).asString?.contains("19"), true)
        XCTAssertEqual(libraries.callPure("format.currency", [.int(1999)]), .null)
        XCTAssertEqual(libraries.callPure("format.currency", [.int(1234), .string("USD"), .bool(false)]), .string("$12.34"))
        XCTAssertEqual(libraries.callPure("format.currency", [.int(1200), .string("USD"), .bool(true)]), .string("$12"))
    }

    func testALinkToPremiumSaysThatItCantBeBought() throws {
        let context = try account()
        XCTAssertTrue(context.premiumIsBlocked)
        func follow(_ section: InAppSettingsSection) { execute(inapp: .route(.settings(link: "", section: section), context), window: window) }
        follow(.premium)
        follow(.business(focus: "toggle_ads"))
        XCTAssertEqual(opened, [])
        XCTAssertEqual(toasts.count, 2)
        _ = context.engine.messages.debugApplySampleUpdates { $0.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: EnginePreferencesEntry(AppConfiguration(data: .dictionary(["premium_purchase_blocked": false]), hash: 0))) }.start()
        waitUntil("Purchases are allowed") { !context.premiumIsBlocked }
        follow(.business(focus: "toggle_ads"))
        XCTAssertEqual(opened, ["premium.boarding"])
        XCTAssertEqual(OpenedScreen.opened.last?.state, ["sourceName": "businessStandalone", "focus": "toggle_ads"])
    }

    func testPostStatisticsOpenForAPostAndForAStory() throws {
        for id in ["", "message:7", "message:seven:9"] { try act("navigate.postStats", [.string(id)]) }
        XCTAssertEqual(opened, [])
        try act("navigate.postStats", [.string("message:1007:9")])
        try act("navigate.postStats", [.string("story:7:3")])
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["peerId"] }, [.string("1007"), .string("7")])
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["postId"] }, [.string("message:1007:9"), .string("story:7:3")])
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["isStory"] }, [.bool(false), .bool(true)])
    }

    func testAGiveawayAndABoostAreForTheirChat() throws {
        let server = PendingPageServer("getMyBoosts")
        _ = try account(server: server)
        for name in ["navigate.giveaway", "navigate.boost"] { try act(name, [.string("chat"), .string("reassign"), .bool(true)]) }
        settle()
        XCTAssertEqual(opened, [])
        try act("navigate.giveaway", [.string("42"), .null, .bool(true)])
        waitUntil("The giveaway opens") { opened == ["boost.giveaway"] }
        XCTAssertEqual(OpenedScreen.opened.last?.native("peerId"), EnginePeer.Id(42))
        XCTAssertEqual(OpenedScreen.opened.last?.native("isGroup"), true)
        try act("navigate.boost", [.string("42"), .string("reassign")])
        XCTAssertEqual(OpenedScreen.opened.last?.id, "boost.reassign")
        XCTAssertEqual(OpenedScreen.opened.last?.state["peer"], .string("42"))
        try act("navigate.giveaway", [.string("42"), .string("1")])
        waitUntil("A prize that can't be read is told") { notices == 1 }
        try act("navigate.boost", [.string("42")])
        refuse(server, "REFUSED", after: "The boosts are asked for")
        waitUntil("A level that can't be read is told") { notices == 2 }
    }

    func testAReachedLimitNamesWhatIsFull() throws {
        try act("navigate.mediaLimit", [.string("savedGifs")])
        try act("navigate.mediaLimit", [.string("stickers")])
        try act("navigate.accountsLimit", [.int(4)])
        let limits = OpenedScreen.opened.compactMap { try? LoomRecordFields($0.state["limit"]) }
        XCTAssertEqual(limits.count, 3)
        XCTAssertEqual(zip(limits, ["gifs", "stickers", "accounts"]).map { $0["kind"]?.asString?.contains($1) }, [true, true, true])
        XCTAssertEqual(limits.last?["suppliedCount"], .int(4))
    }

    func testASavedChatOpensAsAThreadOfTheOwnAccount() throws {
        try act("navigate.savedChat", [.string("friend")])
        XCTAssertEqual(opened, [])
        try act("navigate.savedChat", [.string("42")])
        guard case let .thread(thread)? = OpenedScreen.opened.last?.native("location", as: ChatLocation.self) else { return XCTFail("A thread is opened") }
        XCTAssertEqual(thread.peerId, try account().peerId)
        XCTAssertEqual(thread.threadId, 42)
        guard case .thread(mode: .savedMessages)? = OpenedScreen.opened.last?.native("mode", as: ChatMode.self) else { return XCTFail("Saved messages are opened") }
    }

    func testAutomaticMessagesOpenTheirOwnEditor() throws {
        let longest = String(repeating: "x", count: 40)
        try act("navigate.businessMessage", [.string("other"), .null])
        for shortcut in [Value.string(""), .string(longest + "x"), .null] { try act("navigate.quickReply", [shortcut, .null]) }
        XCTAssertEqual(opened, [])
        try act("navigate.businessMessage", [.string("away"), .null])
        try act("navigate.businessMessage", [.string("greetings"), .null])
        try act("navigate.quickReply", [.string(longest), .null])
        let kinds = OpenedScreen.opened.compactMap { $0.native("mode", as: ChatMode.self)?.customChatContents?.kind }
        XCTAssertEqual(kinds, [.awayMessageInput, .greetingMessageInput, .quickReplyMessageInput(shortcut: longest)])
    }

    func testBackLeavesTheScreenThatAsked() throws {
        let call = try call(from: nil)
        _ = try self.call(from: nil)
        var left: [Int] = []
        for (index, screen) in screens.enumerated() { screen.popFromStack = { left.append(index) } }
        libraries.callAction("navigate.back", [], call)
        XCTAssertEqual(left, [0])
        libraries.callAction("navigate.back", [], LoomCall(trust: .app) { _, _ in })
        XCTAssertEqual(left, [0])
    }

    func testTheBarOfARunningExportLeavesTheChatInPlace() throws {
        let context = try account()
        startChatExport(context: context, peerId: EnginePeer.Id(42), peerTitle: "Design", settings: ChatExportSettings(mediaTypes: [], sizeLimit: 0, path: try folder().path, encrypted: false))
        defer { (runningExport.session as? ExportSession)?.cancel() }
        let bar = try XCTUnwrap(navigation.headerOwners[.additional] as? LoomEmbeddedScreen).platformView
        XCTAssertGreaterThan(bar.frame.height, 20)
        XCTAssertLessThan(bar.frame.height, 100)
    }
}
