@_spi(Testing) import AccountTestSupport
@testable import AppWiring
import ChatCore
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ColorPalette
import Colors
@testable import EntertainmentUI
import FeatureNavigation
@testable import FeatureScreensUI
import Foundation
import GroupCallScreenUI
import HiddenChats
import InlineStickerLayer
@testable import InlineStickers
@testable import InputDataUI
import InstantPageRendering
import InstantPageUI
import LocalAnimations
import Localization
@testable import LockdownDialogs
import LoomCompiler
import LoomApp; import LoomCore
import LoomNavigation
import LoomTelegramAPI
import LoomUI
import LottiePlayer
import NetworkPrimitives
import PlatformServices
@testable import PollResultsUI
@testable import SceneEffects
import SettingsUI
import SwiftSignalKit
import TelegramApi
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import ThemeSettings
import XCTest

final class PageWiringTests: WiringTestCase {
    override func setUp() {
        super.setUp()
        AppHooks.install { nil }
        AppData.install(libraries, backend: AppData.backend { nil })
    }

    private func load(_ screen: (any LoomPresentable)?, _ size: CGSize = CGSize(width: 380, height: 520)) throws -> LoomScreenController {
        let page = try XCTUnwrap(screen as? LoomScreenController)
        page.libraries = page.libraries.map(libraries.merged) ?? libraries
        page.loadViewIfNeeded(CGRect(origin: .zero, size: size))
        return page
    }

    func testATextIsSplitAroundItsLinks() {
        let cases: [(String, [String], [Int])] = [
            ("Site: https://example.com/a, mail john@example.com!", ["Site: ", "https://example.com/a", ", mail ", "john@example.com", "!"], [1, 3]),
            ("tc://?domain=Alice or https://example.com", ["tc://?domain=Alice", " or ", "https://example.com"], [0, 2]),
            ("No links", ["No links"], []), ("", [], []),
        ]
        for (text, parts, links) in cases {
            let runs: [Value] = parts.indices.map { .record(["text": .string(parts[$0]), "link": links.contains($0) ? .string(parts[$0]) : .null]) }
            XCTAssertEqual(libraries.callPure("app.linkRuns", [.string(text)]), .list(runs), text)
        }
    }

    func testThePickerNumbersItsEmojiInTheirOrder() {
        let items = AppHooks.numberedEmoji([.custom(7), .text("❤️"), .text("❤"), .custom(9)])
        XCTAssertEqual(items.map(\.source), [.custom(7), .custom(9), .builtin("❤"), .builtin("❤\u{FE0F}")])
        XCTAssertEqual(items.map(\.index), [1, 4, 2, 2])
        let repeated = AppHooks.numberedEmoji([.custom(7), .custom(9), .custom(7)])
        XCTAssertEqual(repeated.map(\.source), [.custom(9), .custom(7)])
        XCTAssertEqual(repeated.map(\.index), [2, 3])
        XCTAssertTrue(AppHooks.numberedEmoji([]).isEmpty)
    }

    func testStatisticsAndPermissionsStayWithTheOpeningPageAndAccount() throws {
        let first = try account(), other = PortableWindow(size: CGSize(width: 900, height: 640))
        let second = WiredAccount(try OfflineAccount.open(at: folder().path), window: other, environment: environment, navigation: LoomNavigationHost(LoomScreenHost(frame: .zero), other))
        defer { second.cleanup() }
        let peer = Value.peerKey(EnginePeer.Id(72)), post = Value.string("message:\(peer.text):0:7")
        let state = ["peerId": peer, "revenuePeerId": peer, "postId": post]
        let call = LoomCall(trust: .app) { _, _ in }
        var pending = 0
        let hooks = LoomAppDataAccountHooks(visibility: Signal { _ in
            pending += 1
            return ActionDisposable { pending -= 1 }
        })
        let backend = LoomAppDataAccountBackend(engine: first.engine, hooks: hooks)
        for (name, read) in [("channel.statistics", LoomAppDataRead.channelStats), ("statistics.groups", .groupStats), ("statistics.message", .postStats),
                             ("peer.permissions", .moderation), ("channel.booststats", .channelBoosts), ("monetization.stars", .starMonetization), ("monetization.revenue", .monetizationRevenue),
                             ("monetization.revenue", .monetizationAdControls), ("monetization.withdraw", .starsRevenue)] {
            func page() throws -> any LoomScreenLibrary & LoomPageBackend {
                try XCTUnwrap(LoomScreens.configuration(name, account: first, state: state)?.hosts.first as? any LoomScreenLibrary & LoomPageBackend, name)
            }
            XCTAssertEqual(read.route, .native, name)
            let request = try XCTUnwrap(LoomReadRequest(read, [read == .postStats ? post : peer]))
            let original = try page(), reopened = try page()
            XCTAssertFalse(original === reopened, name)
            XCTAssertNil(original.observe(request, call, second.loomAppData) { _ in XCTFail(name) })
            let stop = try XCTUnwrap(original.observe(request, call, backend) { _ in }, name)
            reopened.close()
            if read != .postStats { XCTAssertEqual(pending, 1, name) }
            original.close()
            XCTAssertEqual(pending, 0, name)
            stop()
        }
    }

    func testAdsSwitchReplacesTheInFlightRequest() throws {
        let server = PendingPageServer("channels.restrictSponsoredMessages"), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let context = try channelAccount(id, server: server)
        let backend = context.loomAppData
        backend.setStatisticsAdsRestricted(true, for: id) {}
        waitUntil("The first ads request reached the server") { server.requestCount == 1 }
        backend.setStatisticsAdsRestricted(false, for: id) {}
        waitUntil("The second ads request replaced the first") { server.requestCount == 2 && server.cancellations.with { $0 } == 1 }
    }

    func testARefusedAdsSwitchIsReported() throws {
        let server = PendingPageServer("channels.restrictSponsoredMessages"), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let context = try channelAccount(id, server: server)
        var refused = false
        context.loomAppData.setStatisticsAdsRestricted(true, for: id) { refused = true }
        refuse(server, "CHAT_ADMIN_REQUIRED", after: "The ads request reached the server")
        waitUntil("The refusal is reported") { refused }
    }

    func testPrivacyChangesAreLaidOverWhatTheServerHas() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server), backend = context.loomAppData
        var sending: Value?, archive: LoomRecord?
        let stops = [backend.start(try XCTUnwrap(LoomReadRequest(.privacySending, []))) { sending = $0.value }, backend.start(try XCTUnwrap(LoomReadRequest(.archiveSettings, []))) { if case let .record(value) = $0.value { archive = value } }]
        defer { stops.forEach { $0() } }
        backend.perform(try XCTUnwrap(LoomActionRequest(.setArchiveField, ["keepArchivedUnmuted", false])), LoomCall(trust: .app) { _, _ in })
        backend.privacyChanges.edit("presence") { $0.hideReadTime = true }
        waitUntil("Both are shown, and the server is asked") { sending == ["keepArchivedUnmuted", "presence"] && archive?["keepArchivedUnmuted"] == false && server.requestCount > 30 }
        answerPrivacy(server, [], messages: 0b1100011, sends: ("One request has both and what another device changed", [globalSettings(0b1101001)]))
        answerPrivacy(server, [], messages: 0b1101001)
        waitUntil("The server has both") { sending == [] }
    }

    private func globalPrivacy(_ flags: Int32) -> Api.GlobalPrivacySettings { .globalPrivacySettings(.init(flags: flags, noncontactPeersPaidStars: 0, disallowedGifts: .disallowedGiftsSettings(.init(flags: 0)))) }

    private func globalSettings(_ flags: Int32) -> Data { Api.functions.account.setGlobalPrivacySettings(settings: globalPrivacy(flags)).1.makeData() }

    private func answerPrivacy(_ server: PendingPageServer, _ rules: [Api.PrivacyRule], messages flags: Int32 = 0, after step: String? = nil, sends: (step: String, requests: [Data])? = nil, file: StaticString = #filePath, line: UInt = #line) {
        if let step { waitUntil(step, file: file, line: line) { server.requestCount > 15 } }
        let users = [72, 73].map { id in Api.User.user(.init(flags: 3, flags2: 0, id: id, accessHash: 1, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: nil, status: nil, botInfoVersion: nil, restrictionReason: nil,
            botInlinePlaceholder: nil, langCode: nil, emojiStatus: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, botActiveUsers: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedCommunityId: nil)) }
        for request in server.pending.swap([]) {
            let name = request.shortMetadata.description
            let result: [Any] = name.contains("lobalPrivacy") ? [globalPrivacy(flags)]
                : name.contains("AccountTTL") ? [Api.AccountDaysTTL.accountDaysTTL(.init(days: 365))] : name.contains("TTL") ? [Api.DefaultHistoryTTL.defaultHistoryTTL(.init(period: 0))]
                : [Api.account.PrivacyRules.privacyRules(.init(rules: rules, chats: [], users: users))]
            request.completed(.success(NetworkEngineResponse(result: BoxedMessage(result[0]), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
        if let sends { waitUntil(sends.step, file: file, line: line) { NSCountedSet(array: server.pending.with { $0.map(\.payload) }) == NSCountedSet(array: sends.requests) } }
    }

    private func setPremium(_ on: Bool, _ context: WiredAccount) {
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([wiringUser(OfflineAccount.ownId, "Owner", "One", flags: on ? .isPremium : [])]) { _, new in new } }.start()
    }

    func testWithoutPremiumTheContactsSwitchLeavesMessagesAlone() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server)
        defer { LockdownPreviousPrivacy.clear(account: context.peerId) }
        let page = LockdownPage(LoomScreenArguments(account: context)), read = try XCTUnwrap(LoomReadRequest(.lockdownPrivacy, [true]))
        var shown = Value.null, replies = 0
        func record(_ open: Bool, needPremium: Bool) -> Value { ["voiceCallsEveryone": .bool(open), "groupInvitationsEveryone": .bool(open), "nonContactChatsEverybody": true, "nonContactChatsNeedPremium": .bool(needPremium)] }
        func set(_ on: Bool) throws {
            page?.write(try XCTUnwrap(LoomWriteRequest(.setContactsOnly, [.bool(on)])), call: LoomCall(trust: .app, token: LoomCallToken { if case .success = $0 { replies += 1 } }, send: { _, _ in }))
        }
        let stop = page?.observe(read, call: LoomCall(trust: .app) { _, _ in }) { shown = $0 }
        defer { stop?() }
        answerPrivacy(server, [.privacyValueAllowAll], after: "The page asks")
        waitUntil("Everything is open") { shown == record(true, needPremium: true) }
        try set(true)
        answerPrivacy(server, [.privacyValueAllowAll], after: "The current settings are asked for")
        waitUntil("Calls and invites are limited, messages aren't") { server.pending.with { $0.map { $0.shortMetadata.description } } == ["account.setPrivacy", "account.setPrivacy"] }
        answerPrivacy(server, [.privacyValueAllowContacts])
        answerPrivacy(server, [.privacyValueAllowContacts], after: "The settings are read again")
        waitUntil("It's finished") { replies == 1 && shown == record(false, needPremium: true) }
        setPremium(true, context)
        waitUntil("Now messages can be limited, too") { shown == record(false, needPremium: false) }
        try set(false)
        answerPrivacy(server, [.privacyValueDisallowAll], after: "The current settings are asked for again")
        waitUntil("Nothing is left to take back, and that's forgotten") { replies == 2 && LockdownPreviousPrivacy.load(account: context.peerId) == nil }
        XCTAssertEqual(server.requestCount, 0)
    }

    func testTheContactsSwitchOfLockdownModeAsksFirstAndFinishesInTurn() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server), nobody: [Api.PrivacyRule] = [.privacyValueDisallowAll]
        defer { LockdownPreviousPrivacy.clear(account: context.peerId) }
        var allowed = AppConfiguration.defaultValue
        allowed.data = .dictionary(["new_noncontact_peers_require_premium_without_ownpremium": .bool(true)])
        _ = context.engine.messages.debugApplySampleUpdates { [allowed] in $0.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: EnginePreferencesEntry(allowed)) }.start()
        var page = LockdownPage(LoomScreenArguments(account: context)), shown = Value.null, replies: [Bool] = []
        let open: Value = ["voiceCallsEveryone": true, "groupInvitationsEveryone": true, "nonContactChatsEverybody": true, "nonContactChatsNeedPremium": false], read = try XCTUnwrap(LoomReadRequest(.lockdownPrivacy, [true])), silent = LoomCall(trust: .app) { _, _ in }
        var stop = page?.observe(read, call: silent) { shown = $0 }
        defer { stop?() }
        answerPrivacy(server, [.privacyValueAllowAll], after: "The page asks")
        waitUntil("Everything is open") { shown == open }
        for on in [true, false] {
            let call = LoomCall(trust: .app, token: LoomCallToken { if case .success = $0 { replies.append(on) } }, send: { _, _ in })
            page?.write(try XCTUnwrap(LoomWriteRequest(.setContactsOnly, [.bool(on)])), call: call)
        }
        stop?()
        (page, shown) = (LockdownPage(LoomScreenArguments(account: context)), .null)
        stop = page?.observe(read, call: silent) { shown = $0 }
        for (on, limited) in [(true, Int32(0b10000)), (false, 0b100000)] {
            waitUntil("The current settings are asked for") { server.requestCount > 15 }
            settle()
            XCTAssertLessThan(server.requestCount, 20)
            answerPrivacy(server, nobody, messages: on ? 0 : 0b10000, sends: ("Only the messages are changed", [globalSettings(0b1000000 | limited)]))
            XCTAssertEqual(LockdownPreviousPrivacy.load(account: context.peerId)?.nonContactChats, .everybody)
            answerPrivacy(server, nobody, messages: limited)
            answerPrivacy(server, nobody, messages: limited, after: "The settings are read again")
        }
        waitUntil("Both are answered") { replies == [true, false] }
        XCTAssertNil(LockdownPreviousPrivacy.load(account: context.peerId))
        waitUntil("The page opened meanwhile asks last") { server.requestCount > 15 }
        XCTAssertEqual(shown, .null)
        answerPrivacy(server, [.privacyValueAllowAll])
        waitUntil("It shows what stands") { shown == open }
    }

    private func lastSeen(_ rules: [Api.InputPrivacyRule]) -> [Data] { [Api.functions.account.setPrivacy(key: .inputPrivacyKeyStatusTimestamp, rules: rules).1.makeData()] }

    func testShowingMyLastSeenKeepsThePeopleWhoNeverSeeIt() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server)
        var shown: [Value] = []
        let call = LoomCall(trust: .app, token: LoomCallToken { if case let .success(value) = $0 { shown.append(value) } }, send: { _, _ in })
        let libraries = try XCTUnwrap(LoomScreens.configuration("premium.privacy_upsell", account: context, state: [:])?.libraries)
        XCTAssertNil(libraries.invokeAsync("premiumPrivacy.update", [false, .peerKey(EnginePeer.Id(72))], call))
        answerPrivacy(server, [.privacyValueDisallowUsers(.init(users: [72, 73])), .privacyValueAllowContacts], after: "The server is asked for the rule")
        waitUntil("Only the person whose page it is leaves the list") { server.pending.with { $0.map(\.payload) } == lastSeen([.inputPrivacyValueDisallowUsers(.init(users: [.inputUser(.init(userId: 73, accessHash: 1))])), .inputPrivacyValueAllowAll]) }
        XCTAssertEqual(shown, [])
        waitUntil("The rule is read again before it is called shown") {
            answerPrivacy(server, [.privacyValueDisallowUsers(.init(users: [73])), .privacyValueAllowAll])
            return !shown.isEmpty
        }
        XCTAssertEqual(shown, [true])
    }

    func testAPrivacyChoiceIsSentWhileItsPageIsOpen() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server)
        let rule = PrivacyRuleInput(kind: .presence, current: .enableEveryone(disableFor: [:]))
        let page = try load(LoomScreens.controller("settings.privacy.selective", context: context, native: ["rule": rule]))
        waitUntil("The page shows the rule") { page.slotValue("setting") == "everybody" }
        for (choice, now, sent) in [("nobody", Api.PrivacyRule.privacyValueAllowAll, Api.InputPrivacyRule.inputPrivacyValueDisallowAll), ("everybody", .privacyValueDisallowAll, .inputPrivacyValueAllowAll)] {
            page.handle("open", [.string(choice)])
            answerPrivacy(server, [now], after: "The server is asked for the rule")
            waitUntil("\(choice) is sent") { server.pending.with { $0.map(\.payload) } == lastSeen([sent]) }
            answerPrivacy(server, [now])
        }
        setPremium(true, context)
        let messages = try load(LoomScreens.controller("settings.privacy.messages", context: context, native: ["noPaidMessages": rule.current, "globalSettings": GlobalPrivacySettings.default]))
        waitUntil("The page shows who can write") { messages.slotValue("premium") == true && messages.slotValue("selection") != .null }
        messages.handle("open", ["contacts"])
        answerPrivacy(server, [.privacyValueAllowAll], after: "The server is asked for the messages")
        waitUntil("My Contacts is sent") { server.pending.with { $0.map(\.payload) } == [globalSettings(0b1010000)] }
        answerPrivacy(server, [], messages: 0b1010000)
        let timer = try load(LoomScreens.controller("settings.autoremove", context: context))
        let enable = Api.functions.messages.setDefaultHistoryTTL(period: 86400).1.makeData(), off = Api.functions.messages.setDefaultHistoryTTL(period: 0).1.makeData()
        for refused in [false, true] {
            waitUntil("The timer starts off") { timer.slotValue("current") == ["seconds": 0, "saving": false] }
            timer.handle("customPicked", ["86400"])
            XCTAssertEqual(server.requestCount, 0, "The question whether to turn it on comes first")
            timer.handle("confirmSelect")
            waitUntil("Enable was sent") { server.pending.with { $0.map(\.payload) } == [enable] }
            timer.handle("open", ["0"])
            settle()
            XCTAssertEqual(server.pending.with { $0.map(\.payload) }, [enable], "Off waits for the in-flight write")
            if refused { server.refuse("TTL_PERIOD_INVALID") } else { try server.reply { Api.Bool.boolTrue.serialize($0, true) } }
            waitUntil("Off was sent after the earlier reply") { server.pending.with { $0.map(\.payload) } == [off] }
            XCTAssertEqual(timer.slotValue("selectedSeconds"), 0)
            try server.reply { Api.Bool.boolTrue.serialize($0, true) }
            answerPrivacy(server, [], after: "The saved timer is read back")
            waitUntil("Off remains selected") { timer.slotValue("current") == ["seconds": 0, "saving": false] && timer.slotValue("selectedSeconds") == .null }
        }
    }

    func testALaterPrivacyChangeInAnotherWindowTakesThePlaceOfOneThatIsNotSaved() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server)
        let other = WiredAccount(context.account, shared: context.sharedContext, window: window, environment: environment, isExternal: true)
        defer { other.cleanup() }
        let contacts: [Api.PrivacyRule] = [.privacyValueAllowContacts]
        for (account, change, rule) in [(other, SelectivePrivacySettings.enableEveryone(disableFor: [:]), Api.InputPrivacyRule.inputPrivacyValueAllowAll), (context, .disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false), .inputPrivacyValueDisallowAll)] {
            account.loomAppData.privacyChanges.change("presence", [(\.presence, .presence)]) { $0.presence = change }
            if account === context {
                settle()
                XCTAssertEqual(server.pending.with { $0.map(\.payload) }, lastSeen([.inputPrivacyValueAllowAll]))
            }
            answerPrivacy(server, contacts, after: "The server is asked for the rule", sends: ("Only the last change is sent", lastSeen([rule])))
        }
        context.loomAppData.privacyChanges.change("presence", [(\.presence, .presence)]) { $0.globalSettings.hideReadTime = true }
        answerPrivacy(server, contacts, after: "The server is asked once more", sends: ("The change before it is sent with it", lastSeen([.inputPrivacyValueDisallowAll]) + [globalSettings(0b1101000)]))
    }

    func testALaterPrivacyChangeIsSentAfterTheAnswerToTheEarlierOne() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server), contacts: [Api.PrivacyRule] = [.privacyValueAllowContacts]
        func change(_ rule: SelectivePrivacySettings, _ hidden: Bool) {
            context.loomAppData.privacyChanges.change("presence", [(\.presence, .presence)]) { ($0.presence, $0.globalSettings.hideReadTime) = (rule, hidden) }
        }
        change(.enableEveryone(disableFor: [:]), true)
        answerPrivacy(server, contacts, after: "The server is asked for the rule", sends: ("The first change is sent", lastSeen([.inputPrivacyValueAllowAll]) + [globalSettings(0b1101000)]))
        change(.enableContacts(enableFor: [:], disableFor: [:], enableForPremium: false, enableForBots: false), false)
        settle()
        XCTAssertEqual(server.pending.with { Set($0.map(\.payload)) }, Set(lastSeen([.inputPrivacyValueAllowAll]) + [globalSettings(0b1101000)]))
        answerPrivacy(server, contacts)
        answerPrivacy(server, contacts, after: "The server is asked again after its answer", sends: ("The later change is sent, also over an old answer", lastSeen([.inputPrivacyValueAllowContacts]) + [globalSettings(0b1100000)]))
    }

    func testTheSettingsWindowAndThePrivacyListAskOnceAfterAChange() throws {
        let server = PendingPageServer("rivacy", "TTL"), context = try channelAccount(EnginePeer.Id(2), server: server), open: [Api.PrivacyRule] = [.privacyValueAllowAll]
        let everybody = SelectivePrivacySettings.enableEveryone(disableFor: [:]), nobody = SelectivePrivacySettings.disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false)
        var settings = try (0 ... 1).map { _ in try XCTUnwrap(LoomScreens.controller("settings.root", context: context) as? LoomScreenController) }
        var shown: [[SelectivePrivacySettings]] = [[], []]
        func change(_ step: String) {
            context.loomAppData.privacyChanges.change("presence", [(\.presence, .presence)]) { $0.presence = nobody }
            answerPrivacy(server, open, after: "\(step): the server is asked for the rule", sends: ("\(step): the change is sent", lastSeen([.inputPrivacyValueDisallowAll])))
            answerPrivacy(server, open)
            waitUntil("\(step): the server is asked what it has now") { server.requestCount > 15 }
            settle()
            XCTAssertEqual(server.pending.with { $0.filter { $0.shortMetadata.description.contains("getPrivacy") }.count }, 14, "\(step): one request is enough")
        }
        for (index, page) in ["The list", "The window"].enumerated() {
            let store = try XCTUnwrap(settings[index].hostObject("settings.root") as AnyObject? as? any AccountPrivacyStore)
            _ = store.privacySettings.startStandalone(next: { if let settings = $0 { shown[index].append(settings.presence) } })
            store.refreshPrivacy()
            answerPrivacy(server, open, after: "\(page) asks for the settings")
            waitUntil("\(page) shows them") { shown[index] == [everybody] }
            change(page)
            XCTAssertEqual(shown[0 ... index].map(\.last), Array(repeating: nobody, count: index + 1), "The choice is shown until the server answers")
            answerPrivacy(server, [.privacyValueAllowContacts])
            waitUntil("What the server has is shown everywhere") { shown[0 ... index].allSatisfy { $0.last == .enableContacts(enableFor: [:], disableFor: [:], enableForPremium: false, enableForBots: false) } }
            store.refreshPrivacy()
            refuse(server, "PRIVACY_KEY_INVALID", after: "\(page) is opened again, and the server refuses", when: { $0 > 15 })
            settle()
        }
        change("Both")
        settings.removeLast()
        answerPrivacy(server, open)
        waitUntil("The list has its answer without the window, too") { shown[0].last == everybody }
    }

    private func channelAccount(_ id: EnginePeer.Id, server: OfflineServer, defaults: TelegramChatBannedRights? = nil) throws -> WiredAccount {
        let offline = try OfflineAccount.open(at: folder().path, server: server) { transaction in
            transaction.updatePeersInternal([wiringUser(OfflineAccount.ownId, "Owner", "One"), TelegramChannel(id: id, accessHash: .genericPublic(1), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [.isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: defaults, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)]) { $1 }
            if defaults != nil { transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData() } }
        }
        let opened = WiredAccount(offline, window: window, environment: environment, navigation: navigation)
        addTeardownBlock { opened.cleanup() }
        return opened
    }

    func testARefusedSettingOfAGroupIsNotShownAsSaved() throws {
        let server = PendingPageServer("toggleJoinRequest", "toggleJoinToSend", "toggleNoForwards", "editChatDefaultBannedRights", "setHistoryTTL"), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), context = try channelAccount(id, server: server), key = Value.peerKey(id)
        for (name, screen, write, args, reason) in [("approve new members", "channel.visibility", .setVisibility, [key, ["approve": true]], "generic"), ("who can send", "channel.visibility", .setVisibility, [key, ["joinToSend": "members"]], "generic"),
                                                    ("copying", "channel.visibility", .setVisibility, [key, ["forwarding": false]], "generic"),
                                                    ("the auto-delete timer", "settings.chatautodelete", .setAutoremove, [key, 86400], "failed"),
                                                    ("a permission", "peer.permissions", .setDefaultRights, [key, 2], "failed")] as [(String, String, LoomAppDataWrite, [Value], Value)] {
            let page = LoomScreens.configuration(screen, account: context, state: ["peerId": key])?.hosts.first as? any LoomPageBackend
            var failure: Value?
            let request = try XCTUnwrap(LoomWriteRequest(write, args)), call = LoomCall(trust: .app, token: .init { if case let .failure(error) = $0 { failure = error.value } }) { _, _ in }
            if page?.write(request, call, context.loomAppData) != true { context.loomAppData.write(request, call) }
            refuse(server, "CHAT_ADMIN_REQUIRED", after: "\(name) asks the server")
            waitUntil("\(name) is reported as not saved") { failure == reason }
        }
    }

    func testTheSettingsOfAHiddenChannelStayClosed() throws {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), key = Value.peerKey(id), context = try channelAccount(id, server: PendingPageServer(""), defaults: TelegramChatBannedRights(flags: [.banSendMedia], untilDate: .max))
        var shown: [Value] = [.null, .null, .null], errors: [Int: Value] = [:], stops: [() -> Void] = []
        let writes: [(String, LoomAppDataWrite, [Value])] = [("channel.visibility", .setVisibility, [key, ["approve": true]]), ("channel.discussion", .setDiscussionLink, [key, "", false]),
                                                             ("peer.permissions", .setSlowMode, [key, 10]), ("peer.permissions", .setMemberRights, [key, Value.peerKey(context.peerId), 0, 0]),
                                                             ("channel.reactions", .setReactions, [key, ["allowed": "all"]]), ("forum.topic", .createForumTopic, [key, "Plans", .null, .null])]
        let pages = try writes.map { try XCTUnwrap(LoomScreens.configuration($0.0, account: context, state: ["peerId": key, "peer": key, "threadId": "1"])?.hosts.first as? any LoomPageBackend, $0.0) }
        for (index, read) in [LoomAppDataRead.visibility, .discussionLink, .moderation].enumerated() {
            stops.append(try XCTUnwrap(pages[index].observe(try XCTUnwrap(LoomReadRequest(read, [key])), LoomCall(trust: .app) { _, _ in }, context.loomAppData) { shown[index] = $0.value }))
        }
        waitUntil("All three pages show the channel") {
            (try? LoomRecordFields(shown[2]))?["defaultFlags"] == .integer(TelegramChatBannedRightsFlags.banSendMedia.rawValue) &&
            (try? LoomRecordFields(shown[0]))?["kind"] == "broadcast" && (try? LoomRecordFields(shown[1]))?["mainCanPin"] == true
        }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { $0.adding([id]) }.start()
        waitUntil("A hidden channel shows nothing") { shown == [.null, .null, .null] }
        for (index, write) in writes.enumerated() {
            let token = LoomCallToken { if case let .failure(error) = $0 { errors[index] = error.value } }
            XCTAssertTrue(pages[index].write(try XCTUnwrap(LoomWriteRequest(write.1, write.2)), LoomCall(trust: .app, token: token) { _, _ in }, context.loomAppData), write.0)
        }
        waitUntil("A hidden channel can't be changed") { errors == [0: "hidden", 1: "hidden", 2: "failed", 3: "failed", 4: "hidden", 5: "hidden"] }
        stops.forEach { $0() }
    }

    private let sam = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77)), accessHash: .genericPublic(1), firstName: "Sam", lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    func testThePagesThatCreateAChatSayWhyTheServerRefused() throws {
        let server = PendingPageServer("create"), context = try channelAccount(EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), server: server)
        _ = context.engine.messages.debugApplySampleUpdates { [sam] in $0.updatePeersInternal([sam]) { $1 } }.start()
        for (name, write, args, refusal, reason) in [
            ("channel.create", LoomAppDataWrite.createChannel, ["News", "", ""], "CHANNELS_TOO_MUCH", "limit"), ("group.create", .createGroup, ["Plans", [], .null, "", false, true], "CHANNELS_TOO_MUCH", "limit"),
            ("group.create", .createGroup, ["Team", ["77"], .null, "", false, false], "USERS_TOO_FEW", "privacy"), ("compose.createbot", .createBot, ["77", "Help", "HelpBot", false], "USERNAME_OCCUPIED", "taken"),
            ("peerinfo.agentpicker", .configureAgent, ["p", "model", "m"], "", "invalidProvider"), ("peerinfo.agentprovider.key", .connectAgent, ["p", "key"], "", "failed"),
        ] as [(String, LoomAppDataWrite, [Value], String, Value)] {
            let page = try XCTUnwrap(LoomScreens.configuration(name, account: context, state: [:])?.hosts.first as? any LoomPageBackend, name)
            var failure: Value?
            let token = LoomCallToken { if case let .failure(error) = $0 { failure = error.value } }
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(write, args), name), LoomCall(trust: .app, token: token) { _, _ in }, context.loomAppData), name)
            if !refusal.isEmpty {
                refuse(server, refusal, after: "\(name) asks the server")
            }
            waitUntil("\(name) says \(reason.text)") { failure == reason }
        }
    }

    func testANewGroupNamesThePeopleTheServerLeftOut() throws {
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        watch("invite.privacyLimited", asModal: true)
        let server = PendingPageServer("create", "getParticipant", "inviteToChannel"), channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), context = try channelAccount(channel, server: server)
        let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5)), title: "Team", photo: [], participantCount: 1, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        var openedBeforeTheChat: [Int] = []
        AppActions.register(.chatOpen) { _, _ in openedBeforeTheChat.append(OpenedScreen.opened.count) }
        defer { AppActions.unregister(.chatOpen) }
        _ = context.engine.messages.debugApplySampleUpdates { [sam] in $0.updatePeersInternal([sam, group]) { $1 } }.start()
        func made(_ peer: Api.Peer) -> Api.Updates { .updateShort(.init(update: .updateNewMessage(.init(message: .messageEmpty(.init(flags: 1, id: 1, peerId: peer)), pts: 0, ptsCount: 0)), date: 0)) }
        func create(_ requires: CreateGroupRequires) throws {
            let last = navigation.controller
            createGroupDirectly(with: context, selectedPeers: [sam.id], requires: requires)
            waitUntil("The page opens") { navigation.controller !== last }
            let page = try XCTUnwrap(navigation.controller as? LoomScreenController)
            page.libraries = page.libraries.map(libraries.merged) ?? libraries
            page.set("name", "Team")
            waitUntil("The page can create the group") { page.handle("done") && server.requestCount == 1 }
        }
        for missing in [[], [Api.MissingInvitee.missingInvitee(.init(flags: 1, userId: 77))]] {
            try create([])
            try server.reply { Api.messages.InvitedUsers.invitedUsers(.init(updates: made(.peerChat(.init(chatId: 5))), missingInvitees: missing)).serialize($0, true) }
            waitUntil("The group opens") { openedBeforeTheChat.count == missing.count + 1 }
        }
        try create(.forum)
        try server.reply { made(.peerChannel(.init(channelId: 2))).serialize($0, true) }
        for refusal in ["USER_NOT_PARTICIPANT", "USER_PRIVACY_RESTRICTED"] {
            refuse(server, refusal, after: "The supergroup adds its member")
        }
        waitUntil("The supergroup names the person") { OpenedScreen.opened.count == 2 }
        XCTAssertEqual(openedBeforeTheChat, [0, 0, 1])
        XCTAssertEqual(OpenedScreen.opened.map { [$0.state["peerId"], $0.state["ids"]] }, [group.id, channel].map { [.int(Int($0.toInt64())), [77]] })
        XCTAssertEqual(OpenedScreen.opened.map { $0.native("forbidden") }, [[TelegramForbiddenInvitePeer(peer: EnginePeer(sam), canInviteWithPremium: true, premiumRequiredToContact: false)], []])
    }

    func testARefusedPublicLinkOpensThePageWhereItIsChosen() throws {
        watch("channel.visibility")
        var said = 0
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in
            said += 1
            reply(.record(LoomRecord(["button": .string("ok"), "ok": .bool(true)])))
        }
        let server = PendingPageServer("create", "updateUsername"), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), context = try channelAccount(id, server: server)
        let made = Api.Updates.updateShort(.init(update: .updateNewMessage(.init(message: .messageEmpty(.init(flags: 1, id: 1, peerId: .peerChannel(.init(channelId: 2)))), pts: 0, ptsCount: 0)), date: 0))
        for (name, write, args, isChannel) in [("channel.create", LoomAppDataWrite.createChannel, ["News", "", "lake"], true), ("group.create", .createGroup, ["Plans", [], .null, "lake", false, true], false)] as [(String, LoomAppDataWrite, [Value], Bool)] {
            let page = try XCTUnwrap(LoomScreens.configuration(name, account: context, state: [:])?.hosts.first as? any LoomPageBackend, name)
            OpenedScreen.opened = []
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(write, args)), LoomCall(trust: .app) { _, _ in }, context.loomAppData), name)
            waitUntil("\(name) asks the server") { server.requestCount == 1 }
            try server.reply { made.serialize($0, true) }
            refuse(server, "USERNAME_OCCUPIED", after: "\(name) asks for the link")
            waitUntil("\(name) shows where the link is chosen") { OpenedScreen.opened.count == 1 }
            XCTAssertEqual(said, isChannel ? 1 : 2, name)
            XCTAssertEqual(OpenedScreen.opened.first?.state["isChannel"], .bool(isChannel), name)
        }
    }

    func testOnlyPeopleWhoCouldNotBeAddedAreOfferedTheLink() throws {
        let context = try account(), group = EnginePeer.Id(5), limited = TelegramForbiddenInvitePeer(peer: EnginePeer(sam), canInviteWithPremium: true, premiumRequiredToContact: false)
        watch("invite.privacyLimited", asModal: true)
        let bot: (EnginePeer.Id, AddChannelMemberError) = (EnginePeer.Id(1), .bot(EnginePeer.Id(11))), ignored: (EnginePeer.Id, AddChannelMemberError) = (EnginePeer.Id(2), .botDoesntSupportGroups)
        var said: [String] = []
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in said.append("\(spec)") }
        XCTAssertNil(context.openPrivacyLimited(group, []))
        XCTAssertEqual(context.openPrivacyLimited(group, [ignored, bot, (EnginePeer.Id(3), .bot(EnginePeer.Id(12)))]), EnginePeer.Id(11))
        XCTAssertEqual(OpenedScreen.opened.count, 0)
        XCTAssertNil(context.openPrivacyLimited(group, [bot, (EnginePeer.Id(4), .restricted(nil)), ignored, (EnginePeer.Id(5), .limitExceeded), (EnginePeer.Id(6), .restricted(limited)), (EnginePeer.Id(7), .notMutualContact), (EnginePeer.Id(8), .tooMuchJoined), (EnginePeer.Id(9), .generic), (EnginePeer.Id(10), .kicked)]))
        XCTAssertEqual(OpenedScreen.opened.map { $0.state["ids"] }, [[4, 6]])
        XCTAssertEqual(OpenedScreen.opened.first?.native("forbidden"), [limited])
        waitUntil("The first other reason is said") { said.count == 1 }
        let reasons: [(AddChannelMemberError, String)] = [(.limitExceeded, "Group.UsersTooMuchError"), (.notMutualContact, "GroupInfo.AddUserLeftError"), (.tooMuchJoined, "Invite.ChannelsTooMuch"), (.kicked, "Channel.AddUserKickedError"), (.generic, "UnknownError"), (.botDoesntSupportGroups, "Channel.BotDoesntSupportGroups"), (.tooMuchBots, "Channel.TooMuchBots")]
        for (error, key) in reasons {
            said = []
            XCTAssertNil(context.openPrivacyLimited(group, [(EnginePeer.Id(5), error)]))
            waitUntil("\(key) is said") { said.count == 1 && said[0].contains(translate(key: key, []).debugDescription) }
        }
        XCTAssertEqual(OpenedScreen.opened.count, 1)
    }

    func testChannelReactionsShowsTheRequiredBoostLevel() throws {
        let server = PendingPageServer("premium.getBoostsStatus")
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let context = try channelAccount(id, server: server), peer = Value.peerKey(id)
        XCTAssertNil(LoomScreens.controller("channel.reactions", context: context))
        let profile = try load(LoomScreens.controller("peerinfo.reactions", context: context, state: ["peer": peer]))
        defer { profile.didRemovedFromStack() }
        settle()
        XCTAssertEqual(server.requestCount, 0)
        func openPage() throws -> LoomScreenController {
            try load(LoomScreens.modal("channel.reactions", context: context, state: ["peerId": peer])?.screen)
        }
        let page = try openPage()
        waitUntil("The Reactions page requests the channel boost level") { server.requestCount == 1 }
        let closing = try openPage()
        waitUntil("A second page has its own request") { server.requestCount == 2 }
        closing.didRemovedFromStack()
        waitUntil("Closing one page cancels only its request") { server.cancellations.with { $0 } == 1 }
        try server.reply {
            Api.premium.BoostsStatus.boostsStatus(.init(flags: 0, level: 1, currentLevelBoosts: 0, boosts: 1, giftBoosts: nil, nextLevelBoosts: nil, premiumAudience: nil, boostUrl: "", prepaidGiveaways: nil, myBoostSlots: nil)).serialize($0, true)
        }
        waitUntil("The reaction field receives the channel's boost level") {
            guard case let .record(fields)? = page.loomView?.element(id: "emojies")?.style.rich else { return false }
            return fields["level"] == .int(1)
        }
        page.set("entities", [["type": "customEmoji", "fileId": "101"], ["type": "customEmoji", "fileId": "102"]])
        waitUntil("Two custom reactions require boost level two") {
            page.loomView?.elements(where: { $0.style.text == "ChannelReactions.LevelRequired" || $0.style.text == "2 Boost Level Required" }).isEmpty == false
        }
    }

    func testDoneOnAFolderLinkKeepsWhatAnotherDeviceChanged() throws {
        let server = PendingPageServer("ExportedInvite"), context = try account(server: server)
        let groups = (1 ... 4).map { TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value($0)), title: "Group", photo: [], participantCount: 1, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) }
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal(groups) { $1 } }.start()
        var included = ChatListFilterIncludePeers(), replies: [Value?] = []
        included.setPeers(groups.map(\.id))
        let filter = ChatListFilter.filter(id: 2, title: ChatFolderTitle(text: "Team", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: true, hasSharedLinks: true, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [], color: nil))
        let link = ExportedChatFolderLink(title: "Friends", link: "https://t.me/addlist/team", peerIds: groups.prefix(2).map(\.id), isRevoked: false), updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = { _, _ in }
        let page = try XCTUnwrap(FolderLinkBinding(LoomScreenArguments(account: context, native: ["filter": filter, "link": link, "updated": updated])))
        func done(_ invites: [Api.ExportedChatlistInvite]) throws {
            page.write(try XCTUnwrap(LoomWriteRequest(.editLink, ["Friends", .list([0, 2].map { .peerKey(groups[$0].id) })])), call: try call(from: context, token: LoomCallToken { replies.append(try? $0.get()) }))
            waitUntil("The current link is asked for") { server.requestCount == 1 }
            try server.reply { Api.chatlists.ExportedInvites.exportedInvites(.init(invites: invites, chats: [], users: [])).serialize($0, true) }
        }
        try done([.exportedChatlistInvite(.init(flags: 0, title: "Work", url: link.link, peers: [1, 2, 4].map { .peerChat(.init(chatId: $0)) }))])
        let expected = Api.functions.chatlists.editExportedInvite(flags: 4, chatlist: .inputChatlistDialogFilter(.init(filterId: 2)), slug: "team", title: nil, peers: [1, 4, 3].map { .inputPeerChat(.init(chatId: $0)) }).1.makeData()
        waitUntil("Only the own changes are laid over it") { server.pending.with { $0.map(\.payload) } == [expected] }
        server.refuse("INVITE_SLUG_EXPIRED")
        try done([])
        waitUntil("A refusal and a link that is gone are told") { replies == [nil, nil] && server.requestCount == 0 }
    }

    func testEmptyPageSurvivesSwitchingToHiddenChats() throws {
        for hidden in [false, true] {
            let page = try LoomScreenController(.screen(id: "widget.emptychat", bundled: "Rect()"), environment: environment, state: ["hiddenSpace": .bool(hidden)])
            XCTAssertTrue(HiddenChatsCoordinator.isEmptyPage(page))
        }
        XCTAssertFalse(HiddenChatsCoordinator.isEmptyPage(try LoomScreenController(.screen(id: "chat", bundled: "Rect()"), environment: environment)))
        XCTAssertFalse(HiddenChatsCoordinator.isEmptyPage(LoomScreenHost()))
    }

    func testTheChatOpensItsPagesByName() throws {
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        var sent: [EngineRawMedia] = []
        chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent += media }
        XCTAssertNotNil(LoomScreens.modal("poll.new", context: context, native: ["interaction": chat, "source": ChatPollSource.new]))
        let quiz = try XCTUnwrap(LoomScreens.modal("poll.new", context: context, native: ["interaction": chat, "source": ChatPollSource.setup(isQuiz: true), "isChannel": true]))
        XCTAssertEqual(quiz.screen.slotValue("preset"), ["isChannel": true, "isQuiz": true])
        quiz.screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 340, height: 720))
        let call = LoomCall(origin: try XCTUnwrap(quiz.screen.loomView), trust: .app) { _, _ in }
        var attachments: Value?
        let stop = context.loomAppData.startScoped(try XCTUnwrap(LoomReadRequest(.pollAttachments, [])), for: call) { attachments = $0.value }
        XCTAssertEqual(attachments, [:])
        stop()
        let draft: Value = ["question": "Best color?", "mode": "quiz", "options": [["id": "opt_1", "text": "Red", "selected": true], ["id": "opt_2", "text": "Blue"]]]
        context.loomAppData.perform(try XCTUnwrap(LoomActionRequest(.sendPoll, [draft])), call)
        let poll = try XCTUnwrap(sent.popLast() as? TelegramMediaPoll)
        XCTAssertEqual([poll.text] + poll.options.map(\.text), ["Best color?", "Red", "Blue"])
        let checklist = try XCTUnwrap(LoomScreens.modal("poll.newtodo", context: context, native: ["interaction": chat, "source": ChatTodoSource.create]))
        checklist.screen.onPublish?(["send": true, "title": "Trip", "tasks": [["text": "Pack"]], "othersCanAdd": true])
        let todo = try XCTUnwrap(sent.first as? TelegramMediaTodo)
        XCTAssertEqual([todo.text] + todo.items.map(\.text), ["Trip", "Pack"])
        XCTAssertEqual(todo.flags, .othersCanAppend)
        XCTAssertNotNil(LoomScreens.modal("chat.export", context: context, native: ["peer": EnginePeer(wiringUser(context.peerId, "Anna"))]))
        let invoice = TelegramMediaInvoice(title: "Shoes", description: "", photo: nil, receiptMessageId: nil, currency: "USD", totalAmount: 1, startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: 0)
        let receipt = try XCTUnwrap(LoomScreens.modal("payments.receipt", context: context, native: ["peerId": context.peerId, "invoice": invoice]))
        XCTAssertEqual(receipt.screen.slotValue("invoiceTitle"), "Shoes")
    }

    private func openPoll(in peer: EnginePeer.Id, _ source: ChatPollSource = .new, hidden: Bool = false, chat: ChatInteraction? = nil) throws -> LoomScreenController {
        let context = try account(), chat = chat ?? ChatInteraction(chatLocation: .peer(peer), context: context)
        chat.hiddenChatsFloor = hidden ? 1 : nil
        let native: [String: Any] = ["interaction": chat, "source": source]
        let page = try XCTUnwrap(LoomScreens.modal("poll.new", context: context, native: native)).screen
        AppData.install(libraries, backend: AppData.backend { nil })
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in
            (environment.context, nil)
        }))
        page.libraries = page.libraries.map(libraries.merged) ?? libraries
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 340, height: 720))
        return page
    }

    private func fill(_ page: LoomScreenController?, _ entities: Value = []) {
        for (field, text) in [("question", "Where?"), ("opt_1", "Rome"), ("opt_2", "Oslo")] {
            page?.handle("fieldInput", [.string(field), .string(text), entities])
        }
    }

    private func endTheApp(agreed: Bool = false) {
        AppQuit.isAgreed = agreed
        NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)
        AppQuit.isAgreed = false
    }

    private func keptPolls(in peer: EnginePeer.Id) throws -> (ids: [EngineMediaResource.Id], count: () -> Int) {
        let context = try account(), ids = (0 ..< 8).map { EngineMediaResource.Id("poll-draft_\(context.peerId.toInt64())_\(peer.toInt64())_0_new_\($0)") }
        return (ids, { ids.filter { context.engine.resources.completedResourceStoragePath(id: $0) != nil }.count })
    }

    func testASentPollStaysKeptUntilItsMessageIsInTheChat() throws {
        let context = try account(), peer = context.peerId, kept = try keptPolls(in: context.peerId)
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([wiringUser(peer, "Anna")]) { $1 } }.start()
        for (endsFirst, date) in [(false, nil), (true, nil), (false, Date(timeIntervalSinceNow: 86400))] {
            let chat = ChatInteraction(chatLocation: .peer(peer), context: context)
            var sent: [EngineRawMedia] = []
            chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent = media }
            var page: LoomScreenController? = try openPoll(in: peer, chat: chat)
            weak let closed = page
            fill(page)
            page?.loomView?.updateNow()
            var empty: LoomScreenController? = try openPoll(in: peer)
            if endsFirst {
                endTheApp()
            }
            page?.handle("primary")
            page?.handle("rewriteFinished", [.null])
            page = nil
            waitUntil("The page is closed") { closed == nil }
            endTheApp()
            XCTAssertEqual(empty?.slotValue("question"), "")
            empty = nil
            XCTAssertEqual(try openPoll(in: peer).slotValue("question"), "", "a poll that is being sent does not open again")
            XCTAssertEqual(kept.count(), 1, "the message is not in the chat yet")
            let messages = context.engine.messages, server = messages.unsentMessageIds(peerId: peer).start(next: { ids in
                if endsFirst { _ = messages.debugApplySampleUpdates { $0.deleteMessages(Array(ids), forEachMedia: nil) }.start() }
            })
            defer { server.dispose() }
            for media in [sent, [TelegramMediaMap(latitude: 41.9, longitude: 12.5, heading: nil, accuracyRadius: nil, venue: nil)]] {
                _ = Sender.enqueue(media: media, caption: ChatTextInputState(), context: context, peerId: peer, replyId: nil, threadId: nil, atDate: date).start()
            }
            waitUntil("The message takes the place of the draft") { kept.count() == 0 }
        }
    }

    func testAnUnfinishedPollWaitsInItsChatWhenTheAppEndsWithoutAQuestion() throws {
        let account = try account().peerId, group = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let bold: Value = [["type": "bold", "offset": 0, "length": 4]]
        func write(hidden: Bool = false, agreed: Bool = false) throws {
            let page = try openPoll(in: group, hidden: hidden)
            fill(page, bold)
            page.handle("toggleQuiz")
            page.handle("selectQuiz", ["opt_2"])
            page.loomView?.updateNow()
            endTheApp(agreed: agreed)
        }
        try write(hidden: true)
        XCTAssertEqual(try openPoll(in: group).slotValue("question"), "", "a chat opened without its history keeps nothing")
        try write()
        try write(agreed: true)
        XCTAssertEqual(try openPoll(in: group).slotValue("question"), "", "the person agreed to lose it")
        try write()
        XCTAssertEqual(try openPoll(in: account).slotValue("question"), "")
        XCTAssertEqual(try openPoll(in: group, .setup(isQuiz: false)).slotValue("question"), "")
        for questions: [Value] in [["Where?", ""], ["Where?", "When?"]] {
            let windows = try questions.map { _ in try openPoll(in: group) }
            XCTAssertEqual(windows.map { $0.slotValue("question") }, questions, "each window has its own poll")
            windows[1].handle("fieldInput", ["question", "When?", []])
            windows.forEach { $0.loomView?.updateNow() }
            endTheApp()
        }
        var page: LoomScreenController? = try openPoll(in: group)
        let expected: LoomRecord = [
            "question": "Where?", "questionEntities": bold, "mode": "quiz", "rightAnswer": "opt_2",
            "options": [["id": "opt_1", "text": "Rome", "entities": bold, "selected": false], ["id": "opt_2", "text": "Oslo", "entities": bold, "selected": true]],
            "button": ["title": "Modal.Send", "enabled": true, "loading": false],
        ]
        for (name, value) in expected {
            XCTAssertEqual(page?.slotValue(name), value, name)
        }
        let kept = try keptPolls(in: group)
        XCTAssertEqual(kept.count(), 2, "a crash now does not lose it")
        page = nil
        waitUntil("A poll that was sent or discarded is forgotten") { kept.count() == 1 }
    }

    func testTheAttachmentsOfAnUnfinishedPollComeBack() throws {
        let context = try account(), peer = context.peerId
        let map = TelegramMediaMap(latitude: 41.9, longitude: 12.5, heading: nil, accuracyRadius: nil, venue: nil)
        let sticker = makeMediaFile(id: 1, resource: LocalFileMediaResource(fileId: 1), attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)])
        let photo = TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 3), representations: [], immediateThumbnailData: nil,
            reference: nil, partialReference: nil, flags: []
        )
        let media: [String: EngineRawMedia] = ["description": photo, "opt_1": sticker, "opt_2": map, "solution": makeMediaFile(id: 2, resource: LocalFileMediaResource(fileId: 2))]
        let gone = KeptPoll.PickedFile(path: try folder().path + "/gone.png", isFile: false)
        let fields: LoomRecord = ["question": "Where?", "beforeQuiz": ["mode": "multiple", "adding": true], "limitByCountry": true, "countries": ["IT", "NO"], "limitDuration": true, "deadlineDate": 4_000_000_000]
        let poll = KeptPoll(fields: fields, media: media, files: ["description": gone])
        context.engine.resources.storeResourceData(id: try keptPolls(in: peer).ids[0], data: try XCTUnwrap(poll.encoded), synchronous: true)
        for launch in 1 ... 2 {
            let page = try openPoll(in: peer)
            func of(_ slot: String, _ name: String) -> Value? {
                guard case let .record(slots)? = page.slotValue("attachments"), case let .record(entry)? = slots[slot] else { return nil }
                return entry[name]
            }
            let slots = ["description", "opt_1", "opt_2", "solution"]
            XCTAssertEqual(slots.map { of($0, "isFile") }, [false, true, false, true], "launch \(launch)")
            XCTAssertEqual(slots.map { of($0, "isLocation") }, [false, false, true, false])
            XCTAssertEqual(slots.map { of($0, "uploading") }, [false, false, false, false])
            for (name, value) in fields {
                XCTAssertEqual(page.slotValue(name), value, name)
            }
            page.loomView?.updateNow()
            endTheApp()
        }
    }

    private struct SavedSongs: Codable { let files: [TelegramMediaFile], count: Int32 }

    func testAPollAChecklistSongsAndAStakeAskForTheirPriceWhileTheirWindowStays() throws {
        let context = try account(), group = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5)), chat = ChatInteraction(chatLocation: .peer(group), context: context), key = EngineDataBuffer(length: 8)
        let songs = (1 ... 2).map { TelegramMediaFile(fileId: EngineMedia.Id(namespace: 1, id: $0), partialReference: nil, resource: LocalFileMediaResource(fileId: $0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 1, attributes: [], alternativeRepresentations: []) }
        key.setInt64(0, value: context.peerId.toInt64())
        let saved = EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileSavedMusic, key: key), entry = try XCTUnwrap(EngineCodableEntry(SavedSongs(files: songs, count: 2)))
        _ = context.engine.messages.debugApplySampleUpdates { $0.putItemCacheEntry(id: saved, entry: entry) }.start()
        var sent: [Int] = [], answer: ((Value) -> Void)?, found: Value?
        chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent.append(media.count) }
        chat.update { $0.withUpdatedSendPaidMessageStars(StarsAmount(value: 10, nanos: 0)) }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in answer = reply }
        func check(_ name: String, _ native: [String: Any] = [:], count: Int = 1, _ send: (LoomScreenController, LoomCall) throws -> Void) throws {
            let screen = try XCTUnwrap(LoomScreens.modal(name, context: context, native: native.merging(["interaction": chat, "chatInteraction": chat]) { $1 })).screen
            screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 340, height: 720))
            var closed = false
            screen.onResult = { _ in closed = true }
            for (button, expected, membership) in [("refused", [count], .Removed), ("cancel", [], .Member), ("ok", [count], .Member)] as [(String, [Int], TelegramGroupMembership)] {
                chat.update { $0.updatingHeader { $0.peer = TelegramGroup(id: group, title: "Group", photo: [], participantCount: 3, role: .member, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) } }
                (sent, answer) = ([], nil)
                try send(screen, LoomCall(origin: XCTUnwrap(screen.platformView), trust: .app) { _, _ in })
                XCTAssertEqual(answer == nil, membership == .Removed, name)
                XCTAssertEqual(sent, membership == .Removed ? expected : [], name)
                answer?(LoomAsk.answer(button: button, checked: false))
                XCTAssertEqual(sent, expected, name)
                XCTAssertEqual(closed, button == "ok" && name != "chat.dice.stake", name)
            }
        }
        try check("poll.new", ["source": ChatPollSource.new]) { context.loomAppData.perform(try XCTUnwrap(LoomActionRequest(.sendPoll, [["question": "Where?", "options": [["id": "opt_1", "text": "Here"], ["id": "opt_2", "text": "There"]]]])), $1) }
        try check("poll.newtodo", ["source": ChatTodoSource.create]) { screen, _ in screen.onPublish?(["send": true, "title": "Trip", "tasks": [["text": "Pack"]]]) }
        try check("chat.dice.stake") { screen, _ in screen.onEvent?("send", [.int(1)]) }
        try check("peermedia.sendaudio", count: 2) { screen, call in
            let stop = context.loomAppData.startScoped(try XCTUnwrap(LoomReadRequest(.audioTracks, ["audio"])), for: call) { found = $0.value }
            defer { stop() }
            func ids() -> [Value] {
                guard case let .record(tracks)? = found else { return [] }
                return tracks["saved"]?.asList?.compactMap { if case let .record(track) = $0 { track["id"] } else { nil } } ?? []
            }
            waitUntil("The saved songs are listed") { ids().count == 2 }
            screen.onPublish?(["tracks": .list(ids())])
        }
    }

    func testASavedGifCanBeSentAfterItsPanelWasClosedForLong() throws {
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let picker = StickersPanelChat(), interactions = EntertainmentInteractions(.gifs, peerId: context.peerId)
        let gif = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 1, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 7), previewRepresentations: [], videoThumbnails: [],
                                    immediateThumbnailData: nil, mimeType: "video/mp4", size: 1, attributes: [.Animated], alternativeRepresentations: [])
        let saved = EngineOrderedItemListEntry(id: RecentMediaItemId(gif.fileId).rawValue, contents: try XCTUnwrap(EngineCodableEntry(RecentMediaItem(gif))))
        var sent: [EngineMedia.Id] = []
        interactions.sendGIF = { file, _, _ in sent.append(file.fileId) }
        picker.update(interactions: interactions, chatInteraction: chat)
        let page = try load(LoomScreens.controller("entertainment.gifs", context: context, native: ["chat": picker, "releaseDelay": 0.01]), CGSize(width: 350, height: 350))
        waitUntil("Trending GIFs are shown as long as none is saved") { page.slotValue("tab") == "trending" }
        _ = context.engine.messages.debugApplySampleUpdates { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: [saved]) }.start()
        for count in 1 ... 2 {
            page.handle("willAppear")
            waitUntil("The saved GIF is shown") { ![Value.null, ["items": []]].contains(page.slotValue("saved") ?? .null) }
            page.handle("send", ["1_7", false, false])
            XCTAssertEqual(sent, Array(repeating: gif.fileId, count: count))
            page.handle("willDisappear")
            waitUntil("The page lets its GIFs go") { page.slotValue("live") == false }
        }
    }

    func testAGroupIsGivenOnlyAPackOfTheKindItsPageIsFor() throws {
        let kinds = [(Namespaces.ItemCollection.CloudStickerPacks, "stickers"), (Namespaces.ItemCollection.CloudMaskPacks, "masks"), (Namespaces.ItemCollection.CloudEmojiPacks, "emoji")]
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), server = PendingPageServer("channels.setStickers"), context = try channelAccount(id, server: server)
        _ = context.engine.messages.debugApplySampleUpdates { [file = makeMediaFile(id: 7, resource: LocalFileMediaResource(fileId: 7))] transaction in
            for (namespace, name) in kinds {
                let pack = EngineItemCollectionId(namespace: namespace, id: Int64(namespace) + 10)
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: [(pack, StickerPackCollectionInfo(id: pack, flags: [], accessHash: 1, title: name, shortName: name, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 1))])
                transaction.replaceItemCollectionItems(collectionId: pack, items: [StickerPackItem(index: EngineItemCollectionItemIndex(index: 0, id: 7), file: file, indexKeys: [])])
            }
        }.start()
        let hooks = context.hooks
        var previews: [StickerPackReference] = [], found: [String: Value] = [:], errors: [String: Value] = [:]
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: hooks)
        for (namespace, name) in kinds {
            let rawId = Int64(namespace) + 10, pack = Value.string(String(rawId)), token = LoomCallToken { if case let .failure(error) = $0 { errors[name] = error.value } }
            let stop = backend.start(try XCTUnwrap(LoomReadRequest(.resolveStickerPack, [.string(name)]))) { found[name] = try? LoomRecordFields(LoomRecordFields($0.value)["pack"])["kind"] }
            defer { stop() }
            waitUntil("The pack is found by its name") { found[name] == .string(name) }
            if let entry = backend.emojiPackInfo(rawId) { previews.append(.id(id: entry.info.id.id, accessHash: entry.info.accessHash)) }
            backend.write(try XCTUnwrap(LoomWriteRequest(.setGroupStickerPack, [Value.peerKey(id), pack])), LoomCall(trust: .app, token: token) { _, _ in })
        }
        waitUntil("Only the sticker pack is sent") { errors == ["masks": "invalid", "emoji": "invalid"] && server.requestCount == 1 }
        XCTAssertEqual(previews, [.id(id: Int64(Namespaces.ItemCollection.CloudEmojiPacks) + 10, accessHash: 1)])
    }

    private func webPage(_ url: String, _ blocks: [InstantPageBlock]) -> TelegramMediaWebpage {
        let article = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: url, views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: url, displayUrl: url, hash: 1, type: "article", websiteName: "Lake Station", title: "Lake", text: nil, embedUrl: nil, embedType: nil, embedSize: nil,
            duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: article)
        return TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Loaded(content))
    }

    func testTheInstantViewAnswersForTheArticleThatItShows() throws {
        let context = try account(), call = LoomCall(trust: .app) { _, _ in }, url = "https://example.com/lake"
        let session = try XCTUnwrap(InstantViewBrowserSession(context: context, webPage: webPage(url, [.title(.plain("Lake")), .paragraph(.plain("Open"))]), url: url, anchor: nil))
        let page = try XCTUnwrap(session.currentArticle), font = try XCTUnwrap(LoomScreens.configuration("instantPage.instantView", account: context)?.hosts.first as? any LoomPageBackend)
        var shown: [LoomAppDataRead: Value] = [:]
        let stops = try [(page as any LoomPageBackend, LoomAppDataRead.articleDocument, []), (page, .articleTables, [[]]), (page, .articleMedia, []), (page, .articleAudio, []), (font, .articleSerif, [])].map { host, read, args in
            try XCTUnwrap(host.observe(XCTUnwrap(LoomReadRequest(read, args), read.rawValue), call, context.loomAppData) { shown[read] = $0.value }, read.rawValue)
        }
        defer { stops.forEach { $0() } }
        func document() -> LoomRecordFields? { try? LoomRecordFields(shown[.articleDocument]) }
        waitUntil("The article is shown in the usual font") { document()?["pageUrl"] == .string(url) && shown[.articleSerif] == false }
        let usual = document()?["fonts"]
        XCTAssertTrue(font.perform(try XCTUnwrap(LoomActionRequest(.setArticleSerif, [true])), call, context.loomAppData))
        waitUntil("The article follows the font of the account") { shown[.articleSerif] == true && document()?["fonts"] != usual }
    }

    func testTheArticleOpensWhereItWasLeft() throws {
        let context = try account(), url = "https://example.com/shore", lines = (1 ... 80).map { InstantPageBlock.paragraph(.plain("Line \($0)")) }
        let article = webPage(url, [.details(title: .plain("More"), blocks: Array(lines[..<9]), expanded: false)] + lines)
        var asked: [[Value]] = [], articles: [InstantPageArticle] = []
        defer { articles = [] }
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        libraries.implementAction("scroll.to") { args, _ in asked.append(args) }
        func open() throws -> (page: LoomScreenController, view: any LoomPageView) {
            articles.append(InstantPageArticle(context: context, url: url, webPage: article))
            let page = try load(LoomScreens.controller("instantPage.article", context: context, native: ["title": "", "article": try XCTUnwrap(articles.last)]), CGSize(width: 400, height: 300))
            let view = try XCTUnwrap(page.platformView)
            waitUntil("The article is shown") { view.updateNow(); return view.rowPosition(in: "articleScroll") != nil }
            return (page, view)
        }
        let first = try open()
        first.page.handle("toggleDetails", [0, false])
        first.view.holdRows(in: "articleScroll", at: .init(key: "block_30", offset: -5))
        XCTAssertEqual(first.view.rowPosition(in: "articleScroll"), .init(key: "block_30", offset: -5))
        first.page.viewWillDisappear(false)
        XCTAssertEqual(asked, [])
        let again = try open()
        waitUntil("The article opens where it was left") { asked == [["block_30", "top", false, 5.0]] && again.page.slotValue("expanded") == ["0": true] }
    }

    func testThePremiumPagesAnswerForTheOfferAndTheLimitTheyWereOpenedWith() throws {
        let context = try account(), call = LoomCall(trust: .app) { _, _ in }, me = context.peerId, friend = EnginePeer.Id(77)
        let year = PremiumPromoConfiguration.PremiumProductOption(isCurrent: false, months: 12, currency: "USD", amount: 3588, botUrl: "", transactionId: nil, availableForUpgrade: false, storeProductId: nil)
        var promo = PremiumPromoConfiguration.defaultValue
        promo.premiumProductOptions = [year]
        _ = context.engine.messages.debugApplySampleUpdates { [promo] transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.premiumPromo, value: EnginePreferencesEntry(promo))
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(me), .peer(friend)])
        }.start()
        func answer(_ name: String, _ read: LoomAppDataRead, _ args: [Value] = [], source: PremiumLogEventsSource = .settings) throws -> LoomRecordFields {
            let page = try XCTUnwrap(LoomScreens.configuration(name, account: context, state: [:], native: ["source": source])?.hosts.first as? any LoomPageBackend, name)
            var value: Value?
            let stop = try XCTUnwrap(page.observe(XCTUnwrap(LoomReadRequest(read, args)), call, context.loomAppData) { value = $0.value }, name)
            defer { stop() }
            waitUntil("\(name) answers") { value != nil }
            return try LoomRecordFields(value)
        }
        for (source, kind, sent) in [(.settings, "settings", nil), (.deeplink("ad"), "other", nil), (.gift(from: me, to: friend, months: 30, slug: nil, unclaimed: false), "gift", true),
                                     (.gift(from: friend, to: me, months: 30, slug: "code", unclaimed: true), "gift", false)] as [(PremiumLogEventsSource, Value, Value?)] {
            let shown = try answer("premium.boarding", .premiumBoarding, source: source)
            XCTAssertEqual([shown["source"], shown["periods"]], [kind, [["months": 12, "amount": 3588, "currency": "USD"]]])
            XCTAssertEqual((try? LoomRecordFields(shown["gift"]))?["sent"], sent)
        }
        for (kind, count) in [("pinned", 2), ("favedStickers", 0), ("none", .null)] as [(Value, Value)] {
            XCTAssertEqual(try answer("premium.limit", .limitUsage, [kind]).record, ["kind": kind, "count": count])
        }
        XCTAssertEqual(LoomScreens.configuration("premium.boarding", account: context, state: ["sourceName": "businessStandalone", "focus": "toggle_ads"])?.state["focus"], "toggle_ads")
        XCTAssertEqual(AppActions.perform(.featureFileSizeLimitExceed, context, Int64(context.limit(.uploadBytes))), true)
        XCTAssertEqual(AppActions.perform(.featureFileSizeLimitExceed, context, Int64(context.limit(.uploadBytes)) + 1), false)
    }

    func testTheTextsOfTheEngineFollowTheLanguageOfTheApp() {
        func speak(_ code: String, _ texts: [String: String]) {
            applyUILocalization(.init(primaryComponent: .init(languageCode: code, localizedName: code, localization: .init(version: 1, entries: texts.map { .string(key: $0, value: $1) }), customPluralizationCode: nil), secondaryComponent: nil))
        }
        defer { speak("en", [:]) }
        AppHooks.installTexts()
        speak("ru", ["Modal.Cancel": "Отмена", "VoiceOver.Common.BackTo": "Назад: %1$@"])
        XCTAssertEqual(localizedString("Modal.Cancel"), "Отмена")
        XCTAssertEqual(String(format: localizedString("VoiceOver.Common.BackTo"), "Чаты"), "Назад: Чаты")
        speak("en", [:])
        XCTAssertEqual(localizedString("Modal.Cancel"), "Cancel")
    }

    func testGroupCallsAndFeaturesAreConnectedForEveryApp() {
        XCTAssertTrue(AppActions.isRegistered(.featureShowSavedToDownloads))
        XCTAssertTrue(GroupCallRoom.self is any LoomPageBackend.Type && GroupCallSettingsInput.self is any LoomPageBackend.Type)
        XCTAssertNil(GroupCallScreenUIHooks.findRichInput(LoomHostView(frame: .zero), "missing"))
        XCTAssertFalse(FeatureNavigationHooks.hasFeatureModal(.previewSender, nil))
    }

    func testANewThemeUncoversTheWindowFromTheOldColorsInEveryApp() {
        window.makeKeyAndOrderFront(nil)
        let themes = [dayClassicPalette, nightAccentPalette].map { generateTheme(palette: $0, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()) }
        telegramUpdateTheme(themes[0], window: window, animated: false)
        let views = window.root.subviews.count
        LoomAppearance.change {
            telegramUpdateTheme(themes[1], window: window, animated: true)
            XCTAssertEqual(window.root.subviews.count, views)
        }
        XCTAssertEqual(window.root.subviews.count, views + 1)
        XCTAssertEqual(window.root.background, nightAccentPalette.background.cgColor)
    }

    func testMiniAppsAndArticlesOpenInEveryApp() throws {
        AppActions.unregister(.featureOpenMainMiniApp)
        AppActions.unregister(.featureHasOpenMiniApps)
        InstantPageInlineHooks.makeSurface = { _ in nil }
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.featureOpenInstantView) && AppActions.isRegistered(.featureOpenAttachMenuBot) && AppActions.isRegistered(.featureBringMiniAppsToFront))
        let context = try account()
        XCTAssertNotNil(InstantPageInlineHooks.makeSurface(context))
        var open: [Bool] = []
        let watch = try XCTUnwrap(AppActions.perform(.featureHasOpenMiniApps, context)).start(next: { open.append($0) })
        waitUntil("no open mini app") { open == [false] }
        watch.dispose()
    }

    func testARowOfAMenuShowsItsIcon() {
        XCTAssertTrue(LoomAppMenuHooks.hasIcon("menu_copy"))
        XCTAssertFalse(LoomAppMenuHooks.hasIcon("menu_unknown"))
        XCTAssertNotNil(LoomAppMenuHooks.media)
        XCTAssertTrue(LoomMediaControl.menuIcons.resolve("menu_copy")?.descriptor.tintable == true)
        XCTAssertNil(LoomMediaControl.menuIcons.resolve("menu_unknown"))
    }

    func testAnimatedPicturesOfAPageAreDrawnAgainWhenTheScaleChanges() throws {
        bundle([.bot_close_menu: Data([1])]) { _ in RecordingLottieBridge() }
        let (control, update) = try icon("lottie:data:bot_close_menu:last")
        for scale in [1, 2] {
            System.updateScaleFactor(CGFloat(scale))
            update("lottie:data:bot_close_menu:last")
            waitUntil("a picture at \(scale)") { control.view.layer?.sublayers?.last?.sublayers?.last?.contents.map { ($0 as! LoomPixelImage).width } == 40 * scale }
        }
    }

    func testAnIconOfAPageLoadsTheAnimationThatItTurnsInto() throws {
        let played = Atomic(value: Data())
        bundle([.bot_close_menu: Data([1]), .bot_menu_close: Data([2])]) { played.swap($0) == $0 ? nil : RecordingLottieBridge() }
        let (_, update) = try icon("lottie:data:bot_close_menu:last:tint")
        for (name, data) in [("bot_close_menu", Data([1])), ("bot_menu_close", Data([2]))] {
            update("lottie:data:\(name):last:tint")
            waitUntil(name) { played.with { $0 } == data }
        }
    }

    func testAPageFindsAnAnimationOfTheAppByItsName() throws {
        let source = StubFrameSource(), previous = (FrameSource.shared, LoomFrames.source)
        FrameSource.install(source)
        LoomFrames.source = nil
        defer { FrameSource.install(previous.0); LoomFrames.source = previous.1 }
        bundle([.menu_lock: Data([1])])
        AppHooks.prepareMenuIcons()
        XCTAssertNotNil(LoomFrames.source)
        let names = try XCTUnwrap(source.resolvers["app"])
        XCTAssertNotNil(names("menu_lock"))
        XCTAssertNil(names("no_such_animation"))
        let answered = expectation(description: "frames"), gray = ContentFilter.monochrome.marking("app.menu_lock")
        answered.expectedFulfillmentCount = 4
        for (name, shown) in [("app.menu_lock", [0, 0, 255, 255]), (gray, [76, 76, 76, 255])] as [(String, [UInt8])] {
            LoomFrames.source?.open(name) { XCTAssertEqual($0?.frames, 2); answered.fulfill() }
            LoomFrames.source?.frames(name, first: 0, count: 1, step: 1, width: 1, height: 1) { XCTAssertEqual($0?.data, shown); answered.fulfill() }
        }
        source.sink?.opened("app.menu_lock", info: FrameSourceInfo(width: 1, height: 1, frames: 2, rate: 60, tintable: false))
        wait(for: [answered], timeout: 1)
    }

    private func bundle(_ animations: [LocalAnimatedSticker: Data], renderer make: @escaping (Data) -> LottieRendererBridge? = { _ in nil }) {
        addTeardownBlock { [renderer = makeLottieRenderer, scale = System.backingScale] in
            makeLottieRenderer = renderer
            System.updateScaleFactor(scale)
            LocalBundleResources.install(StubBundleResources([:]))
        }
        LocalBundleResources.install(StubBundleResources(Dictionary(uniqueKeysWithValues: animations.map { ($0.rawValue, $1) })))
        makeLottieRenderer = { data, _, _ in make(data) }
    }

    private func icon(_ source: String) throws -> (LoomMediaControl, (String) -> Void) {
        var shown: Element?
        let view = LoomView(document: try LoomCompiler.compile("state source = \"\(source)\"\nMedia(source).frame(width: 40, height: 40)"), context: LoomUIContext(theme: .light, localize: { $0 }),
                            frame: CGRect(x: 0, y: 0, width: 40, height: 40), layers: { shown = $0; return nil }, trust: .app)
        view.updateNow()
        let element = try XCTUnwrap(shown), control = try XCTUnwrap(LoomMediaControl.make(element, context: try account()) as? LoomMediaControl)
        window.root.addSubview(control.view)
        return (control, { source in
            view.runtime.set("source", .string(source))
            view.updateNow()
            control.update(element, theme: .light, animated: false)
        })
    }

    func testThePollComposerAsksTheAgentOfTheChat() throws {
        let previous = ChatAgentHooks.transformInAccount
        defer { ChatAgentHooks.transformInAccount = previous }
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        ChatAgentHooks.transformInAccount = { account, peer, event, text in
            guard case .poll = event else { return nil }
            return .single("\(account ?? 0) \(peer == peerId) \(text)")
        }
        var rewritten: String?
        _ = try XCTUnwrap(PollResultsHooks.agentRewrite?(1, peerId, "poll")).start(next: { rewritten = $0 })
        XCTAssertEqual(rewritten, "1 true poll")
        PollResultsHooks.agentGlow?(LoomView(frame: .zero), .zero, 10)()
    }

    func testLockdownDialogsHooksAndAnimationSlotAreInstalled() {
        let bridge = RecordingLottieBridge()
        var receivedData: Data?
        bundle([.menu_lock: Data([0x1f, 0x8b, 0x08, 0x01])]) {
            receivedData = $0
            return bridge
        }

        let slot = LoomNativeSlots.slot("lottie.once", ("lock", Data(), CGSize(width: 24, height: 24), true))
        XCTAssertNotNil(slot)

        let frames = LockdownDialogsHooks.renderLockFrames(2)
        XCTAssertEqual(receivedData, LocalAnimatedSticker.menu_lock.data)
        XCTAssertEqual(frames.count, 11)
        XCTAssertEqual(bridge.renderedFrames, Array(0...10).map(Int32.init))
        XCTAssertEqual(bridge.coloredKeyPaths, ["**"])
        XCTAssertEqual(bridge.colors, [.white])
        XCTAssertTrue(frames.allSatisfy { $0?.width == 48 && $0?.height == 48 })

        makeLottieRenderer = { _, _, _ in nil }
        XCTAssertTrue(LockdownDialogsHooks.renderLockFrames(2).isEmpty)

        var finished = false
        let host = LoomHostView(frame: .zero)
        let cancel = LockdownDialogsHooks.startRadialDust(host, host, host, .zero, host, {}, { finished = true })
        XCTAssertTrue(finished)
        cancel()
    }

    private func showReactionMenu(_ top: PortableWindow? = nil) -> LoomMenuHost {
        let menu = LoomMenuHost.menu([ContextMenuItem("Reply")], topWindow: top)
        let event = DesktopInputEvent(typeMask: PlatformEventKind.rightMouseDown.mask, kind: .rightMouseDown, hostWindow: window, location: CGPoint(x: window.root.bounds.midX, y: window.root.bounds.midY))
        LoomAppMenu(menu: menu).show(event: event, view: window.root)
        XCTAssertTrue(menu.isShown)
        return menu
    }

    func testPickerEscapeBeforeReadinessAndFocusAfterDismissal() throws {
        for route in ["pending", "row", "fade", "hidden", "detached", "restore", "switch"] {
            window.makeKeyAndOrderFront(nil)
            let top = PortableWindow(size: CGSize(width: 240, height: 60)), pending = route != "restore" && route != "switch"
            let strip = LoomHostView(frame: top.root.bounds)
            top.root.addSubview(strip)
            let menu = route == "hidden" || route == "detached" ? nil : showReactionMenu(top)
            var point = CGPoint.zero
            if route == "row" || route == "fade" {
                LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
                let panel = try XCTUnwrap(window.root.subviews.last?.subviews.last?.subviews.first as? LoomMenuPanel)
                let view = try XCTUnwrap(panel.content as? LoomView), row = try XCTUnwrap(view.pageRect(id: "menu.0"))
                point = view.convert(CGPoint(x: row.midX, y: row.midY), to: nil)
            }
            let page = try load(LoomScreenController(.source("meta ready = \"loaded\"\nmeta readyWithoutTimeout = true\nstate loaded = false\nRect()"), environment: environment))
            if pending { page.onEvent = { name, _ in XCTAssertNotEqual(name, "panelReady", route) } }
            if route == "fade" { menu?.options.onClose = page.readyOnce }
            XCTAssertTrue(LoomScreens.panel(page, from: strip, parent: window, named: "", document: ReactionsWindowController.motionSource))
            let shield = try XCTUnwrap(window.root.subviews.last)
            let popup = try XCTUnwrap(page.view.window as? PortableWindow)
            XCTAssertTrue(popup.isVisible)
            if !pending { page.readyOnce() }
            window.isKeyWindow = pending
            let target = pending ? window : popup
            XCTAssertTrue(target.isKeyWindow)
            if route == "detached" { strip.removeFromSuperview() }
            else if route == "hidden" { top.orderOut(nil) } else {
                target.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: target, keyPress: 53, location: point))
            }
            XCTAssertFalse(menu?.isShown == true)
            if route == "fade" { XCTAssertTrue(page.didSetReady && strip.window === window) }
            XCTAssertEqual(page.popFromStack == nil, menu != nil, route)
            if route == "row" { XCTAssertNil(shield.superview) }
            let next = route == "row" ? showReactionMenu() : nil
            page.readyOnce()
            XCTAssertEqual(next?.isShown == true, route == "row")
            if next != nil { LoomMenuPresenter.closeAll() }
            XCTAssertNil(page.popFromStack, route)
            XCTAssertEqual(popup.isVisible, !pending, route)
            if route == "switch" { popup.isKeyWindow = false }
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            XCTAssertFalse(popup.isVisible)
            XCTAssertEqual(window.isKeyWindow, route != "switch")
        }
    }

    func testPickerCollectsTheStripBeforeMenuCloseAndFocus() throws {
        let context = try account(), top = PortableWindow(size: CGSize(width: 240, height: 60))
        let reaction = ContextReaction.custom(value: .custom(42), fileId: 42, nil, isSelected: false)
        var expanded: StickerFrameSource?, events: [String] = []
        let reveal: (StickerFrameSource) -> Void = { expanded = $0 }
        let child = try XCTUnwrap(LoomScreens.childDocument("chat.reactions.bar", account: context,
            state: ["reveal": .bool(true), "size": .list([.int(240), .int(60)])], native: ["reactions": [reaction], "revealSource": reveal]))
        guard case var .record(item)? = child.initialState["items"]?.asList?.first else { return XCTFail("Missing reaction") }
        item["frameKey"] = .string("test")
        child.initialState["items"] = .list([.record(item)])
        let bar = LoomView(document: child.document, context: try XCTUnwrap(child.context), initialState: child.initialState, frame: top.root.bounds, trust: child.trust)
        child.configure?(bar)
        top.root.addSubview(bar)
        window.makeKeyAndOrderFront(nil)
        weak var menu: LoomMenuHost? = showReactionMenu(top)
        menu?.options.onClose = { events.append("close") }
        LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
        XCTAssertTrue(bar.handle("artworkLoaded", [.string("c42")]))
        bar.updateNow()
        let more = try XCTUnwrap(bar.pageRect(id: "showMore"))
        XCTAssertTrue(bar.click(at: CGPoint(x: more.midX, y: more.midY)))
        let source = try XCTUnwrap(expanded)
        let picker = ReactionsWindowController(context, peerId: context.peerId, selectedItems: [], react: { _, _ in })
        let page = try XCTUnwrap(LoomScreenController.live.allObjects.first { $0.screenId == "entertainment.emojies" })
        var revealing: Bool { page.view.shownMask != nil }
        picker.show(.init(view: source.view, rowY: source.rowY, collect: {
            let frames = source.collect()
            XCTAssertEqual(bar.value(of: "carryKeys"), [.string("c42")])
            events.append(revealing ? "early reveal" : "collect")
            return frames
        }, revealDidStart: source.revealDidStart))
        let popup = try XCTUnwrap(page.view.window as? PortableWindow)
        XCTAssertTrue(popup.isVisible)
        let focus = popup.keyWindowUpdater.start(next: { if $0 { events.append(revealing ? "focus" : "missing reveal") } })
        withExtendedLifetime(child) { page.readyOnce() }
        focus.dispose()
        XCTAssertEqual(events, ["collect", "close", "focus"])
        let point = page.view.convert(CGPoint(x: page.view.bounds.maxX - 30, y: page.view.bounds.midY), to: nil)
        XCTAssertFalse(try XCTUnwrap(popup.host(at: point)).isWithin(page.view))
        LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
        XCTAssertTrue(try XCTUnwrap(popup.host(at: point)).isWithin(page.view))
        waitUntil("The menu is released while the picker is open") { menu == nil && popup.isVisible && page.popFromStack != nil }
        XCTAssertEqual(bar.value(of: "retired"), .bool(true))
        page.leave()
        LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
    }

    func testDetachedReactionStripLeavesAnUnrelatedMenuOpen() throws {
        let context = try account(), menu = showReactionMenu()
        defer { LoomMenuPresenter.closeAll() }
        var closes = 0, starts = 0
        let picker = ReactionsWindowController(context, peerId: context.peerId, selectedItems: [], react: { _, _ in }, onClose: { closes += 1 })
        picker.show(.init(view: LoomHostView(frame: window.root.bounds), rowY: nil, collect: { [] }, revealDidStart: { starts += 1 }))
        XCTAssertEqual([closes, starts], [1, 1])
        XCTAssertTrue(menu.isShown)
    }

    func testReactionWithoutAPanelPlaysOverTheIconAndLetsClicksThrough() throws {
        let context = try account()
        window.setFrameOrigin(CGPoint(x: 350, y: 180))
        let icon = CGRect(x: 120, y: 80, width: 20, height: 24)
        let center = CGPoint(x: icon.midX, y: icon.midY)
        let hit = try XCTUnwrap(window.host(at: center))
        let count = window.root.subviews.count

        FeatureSceneEffectsHooks.playReaction(777, size: CGSize(width: 160, height: 120), over: icon, in: window, context: context)

        XCTAssertEqual(window.root.subviews.count, count + 1)
        let effect = try XCTUnwrap(window.root.subviews.last as? LoomView)
        XCTAssertEqual(effect.frame, CGRect(x: 50, y: 32, width: 160, height: 120))
        XCTAssertTrue(window.host(at: center) === hit)
        effect.onEmit?("finished", [])
        XCTAssertNil(effect.superview)
        XCTAssertEqual(window.root.subviews.count, count)
    }

    func testSceneEffectsLoadCustomReactionDirectly() throws {
        let fallbackBytes = Data([0x1f, 0x8b, 0x08, 0x02])
        bundle([.custom_reaction: fallbackBytes])

        XCTAssertEqual(LocalAnimatedSticker.custom_reaction.data, fallbackBytes)

        let packs: [(StickerPackReference?, Bool)] = [
            (.id(id: 773947703670341676, accessHash: 0), true), (.id(id: 2964141614563343, accessHash: 0), true),
            (.iconStatusEmoji, true), (.id(id: 42, accessHash: 0), false), (nil, false),
        ]
        for (index, (pack, expected)) in packs.enumerated() {
            XCTAssertEqual(isDefaultStatusesPackId(makeCustomEmojiFile(id: Int64(index + 1), alt: "⭐", pack: pack).emojiReference), expected)
        }

        let emojiFile = makeCustomEmojiFile(id: 777, alt: "👍", pack: nil)
        let offline = try OfflineAccount.open(at: folder().path)
        let reactionContext = ReactionTestContext(offline, window: window, files: [777: emojiFile])
        addTeardownBlock { reactionContext.cleanup() }

        let content = CustomReactionEffect.inlineStickerContent(context: reactionContext, fileId: 777, file: emojiFile)
        let layer = content.make?(CGSize(width: 32, height: 32)) as? InlineStickerItemLayer
        XCTAssertNotNil(layer)
        XCTAssertEqual(layer?.isPlayable, true)

        func loadReaction(_ id: Int64) -> (TelegramMediaFile?, LottieAnimation?)? {
            var loaded: (TelegramMediaFile?, LottieAnimation?)?
            let done = expectation(description: "Load custom reaction \(id)")
            let disposable = (CustomReactionEffect.loadFileAndAnimation(context: reactionContext, fileId: id, size: CGSize(width: 32, height: 32)) |> take(1) |> deliverOnMainQueue).start(next: { value in
                loaded = value
                done.fulfill()
            })
            wait(for: [done], timeout: 5)
            disposable.dispose()
            return loaded
        }

        let missing = loadReaction(999)
        XCTAssertNil(missing?.0)
        XCTAssertNil(missing?.1)

        reactionContext.reactions.installAvailable(AvailableReactions(hash: 1, reactions: []))
        let withoutAround = loadReaction(777)
        XCTAssertEqual(withoutAround?.0?.fileId.id, 777)
        XCTAssertNil(withoutAround?.1)

        let aroundResource = LocalFileMediaResource(fileId: 778)
        let aroundBytes = Data([0x1f, 0x8b, 0x08, 0x03])
        reactionContext.engine.resources.storeResourceData(id: EngineMediaResource.Id(aroundResource.id.stringRepresentation), data: aroundBytes, synchronous: true)
        let aroundFile = makeMediaFile(id: 778, resource: aroundResource)
        let reaction = AvailableReactions.Reaction(
            isEnabled: true, isPremium: false, value: .builtin("👍"), title: "👍",
            staticIcon: aroundFile, appearAnimation: aroundFile, selectAnimation: aroundFile,
            activateAnimation: aroundFile, effectAnimation: aroundFile,
            aroundAnimation: aroundFile, centerAnimation: nil
        )
        reactionContext.reactions.installAvailable(AvailableReactions(hash: 2, reactions: [reaction]))

        let withAround = loadReaction(777)
        XCTAssertEqual(withAround?.0?.fileId.id, 777)
        XCTAssertEqual(withAround?.1?.compressed, aroundBytes)
        XCTAssertEqual(withAround?.1?.size, CGSize(width: 32, height: 32))
        XCTAssertEqual(withAround?.1?.playPolicy, .onceEnd)
        XCTAssertEqual(withAround?.1?.key.key, .bundle("_status_effect_778"))
    }

    func testTheSearchForAnArtistOpensInTheAccountThatPlaysElseInTheAccountOfThePage() throws {
        let playing = try account(), own = WiredAccount(try OfflineAccount.open(at: folder().path), window: window, environment: environment, navigation: navigation)
        addTeardownBlock { own.cleanup() }
        let shells = [RecordingMainShell(navigation: navigation), RecordingMainShell(navigation: navigation)]
        for (context, shell) in zip([playing, own], shells) {
            let host = try LoomScreenController(.source("Rect()"), environment: environment)
            _ = host.hostObject("main.shell") { Weak<AnyObject>(shell) }
            screens.append(host)
            context.bindings = AccountContextBindings(rootNavigation: { [navigation] in navigation }, mainController: { host })
        }
        let singer = EnginePeer(TelegramUser(id: playing.peerId, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
        let song = makeCustomEmojiFile(id: 9, alt: "", pack: nil)
        let player = APProfileSavedController(context: playing, peer: singer, profileMusicContext: ProfileSavedMusicContext(account: playing.account, peerId: singer.id), selectedFile: song)
        let page = try XCTUnwrap(AudioPlaylistPage(LoomScreenArguments(account: own, native: ["player": player, "profile": (singer, song)]))), call = try call(from: own)
        func search(_ artist: String) throws { page.perform(try XCTUnwrap(LoomActionRequest(.audioPlaylistSearchArtist, [.string(artist)])), call: call) }

        try search("Daft Punk")
        playing.bindings = AccountContextBindings(rootNavigation: { [navigation] in navigation }, mainController: { LoomScreenHost() })
        try search("Boards of Canada")
        own.bindings = playing.bindings
        try search("Ignored")
        XCTAssertEqual(shells.map { $0.searches.map(\.text) }, [["Daft Punk"], ["Boards of Canada"]])
        XCTAssertTrue(shells.allSatisfy { $0.searches.allSatisfy(\.animated) })
    }

    private func makeCustomEmojiFile(id: Int64, alt: String, pack: StickerPackReference?) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: alt, packReference: pack)], alternativeRepresentations: [])
    }

    private func makeMediaFile(id: Int64, resource: TelegramMediaResource, attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 1, attributes: attributes, alternativeRepresentations: [])
    }
}

final class PendingPageServer: OfflineServer {
    let methods: [String]
    let pending = Atomic<[NetworkEngineRequest]>(value: [])
    init(_ methods: String...) { self.methods = methods }
    let cancellations = Atomic(value: 0)
    var requestCount: Int { pending.with(\.count) }
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        guard methods.contains(where: request.shortMetadata.description.contains) else { return EmptyDisposable }
        _ = pending.modify { $0 + [request] }
        return ActionDisposable { [cancellations] in _ = cancellations.modify { $0 + 1 } }
    }
    func refuse(_ reason: String, code: Int32 = 400) {
        pending.swap([]).first?.completed(.failure(.init(error: MTRpcError(errorCode: code, errorDescription: reason), info: .init(timestamp: 0, networkType: 0, duration: 0))))
    }
    func reply(_ write: (TelegramApi.Buffer) -> Void) throws {
        let data = TelegramApi.Buffer(), request = try XCTUnwrap(pending.swap([]).first)
        write(data)
        request.completed(.success(.init(result: try XCTUnwrap(request.parse(data.makeData())), info: .init(timestamp: 0, networkType: 0, duration: 0))))
    }
}

private final class ReactionTestContext: AccountContextCore<WiredShared>, AccountContextProtocol, InlineStickersContextProviding, ReactionsContextProviding {
    let debug = false
    let inlinePacksContext: InlineStickersContext
    let reactions: Reactions
    lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: engine)

    init(_ offline: OfflineAccount, window: PlatformWindow, files: [Int64: TelegramMediaFile]) {
        let engine = TelegramEngine(account: offline.account)
        inlinePacksContext = InlineStickersContext(unusedLimit: 8) { id in .single(files[id].map { [id: $0] } ?? [:]) }
        reactions = Reactions(engine)
        super.init(engine: engine, sharedContext: WiredShared(accountManager: offline.manager), window: window)
    }
}

private final class StubFrameSource: FrameSourceProviding {
    var resolvers: [String: (String) -> FrameSourceResolved?] = [:]
    weak var sink: FrameSourceSink?

    func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) { resolvers[prefix] = resolver }
    func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? { nil }
    func open(_ key: String) {}
    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) { sink?.frames(request, pixels: FrameSourcePixels(rowBytes: 4, bytes: Data([0, 0, 255, 255]))) }
    func close(_ key: String) {}
    func attach(_ sink: FrameSourceSink?) { self.sink = sink }
}

private final class StubBundleResources: LocalBundleRemoteSource {
    private let values: [String: Data]
    init(_ values: [String: Data]) { self.values = values }
    func verifiedData(name: String, ext: String) -> Data? { ext == "tgs" ? values[name] : nil }
    func availableData(name: String, ext: String) -> Signal<Data, NoError>? { verifiedData(name: name, ext: ext).map(Signal.single) }
}

private final class RecordingLottieBridge: LottieRendererBridge {
    var hasTerminalFailure: Bool { false }
    var terminalFailureCheck: () -> Bool { { false } }
    private(set) var renderedFrames: [Int32] = []
    private(set) var coloredKeyPaths: [String] = []
    private(set) var colors: [PlatformColor] = []

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        renderFrameWaiting(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: 0)
    }

    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderedFrames.append(index)
        if !pixels.isEmpty { pixels[0] = UInt8(truncatingIfNeeded: index + 1) }
        return width > 0 && height > 0 && bytesPerRow >= width * 4
    }

    func startFrame() -> Int32 { 0 }
    func endFrame() -> Int32 { 11 }
    func fps() -> Int32 { 60 }

    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {
        coloredKeyPaths.append(keyPath)
        colors.append(color)
    }
}

private final class RecordingMainShell: MainShell {
    let navigation: LoomNavigationHost
    let settings = LoomScreenHost()
    var searchField: PlatformHost? { nil }
    private(set) var searches: [(animated: Bool, text: String?)] = []

    init(navigation: LoomNavigationHost) { self.navigation = navigation }
    func closeForum() {}
    func focusSearch(animated: Bool, text: String?) { searches.append((animated, text)) }
    func makeDownloadSearch() {}
    func showCalls() {}
    func showChatList() {}
    func showPreferences() {}
    func showComposeMenu() {}
    func selectChatFilter(_ id: Int32?) {}
    func newsChannelNavigationGuard() -> (() -> Bool)? { nil }
}
