import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import UITestSupport
import XCTest
#if os(macOS)
import LoomAppKit
#else
import LoomSignalBridge
#endif
@testable import LockdownDialogs
@testable import LockdownMode

final class LockdownSettingsTests: XCTestCase {
    private let suite = "LockdownSettingsTests-\(UUID().uuidString)", previous = LockdownMode.defaults
    #if os(macOS)
    private lazy var window: HandlerWindow = {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()
    #else
    private lazy var window: HandlerWindow = PortableWindow(size: CGSize(width: 800, height: 600))
    #endif
    private var restricted: [LockdownMode.Rule] = []
    private lazy var page: LockdownPage = {
        let page = LockdownPage(LoomScreenArguments())!
        page.restrict = { [weak self] in self?.restricted.append(LockdownMode.effectiveRule(for: .rareImageFormats)) }
        return page
    }()
    private func call(withWindow: Bool = true) -> LoomCall { LoomCall(origin: withWindow ? window.contentHost : nil, trust: .app) { _, _ in } }
    private func enable() { page.perform(LoomActionRequest(.enableLockdown, [])!, call: call()) }
    private func disable(withWindow: Bool = true) { page.perform(LoomActionRequest(.disableLockdown, [.record(["title": "Title", "text": "Text", "ok": "Off"])])!, call: call(withWindow: withWindow)) }
    private func setRule(_ category: String, _ rule: String) { if let request = LoomActionRequest(.setLockdownRule, [.string(category), .string(rule)]) { page.perform(request, call: call()) } }

    override func setUpWithError() throws {
        _ = TestTheme.systemGlassOnce
        InputDataUIHooks.install(mainWindow: { [unowned self] in window }, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .telegram(theme.colors, nextIcon: nil), localize: { $0 }) } })
        LockdownMode.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        LockdownMode.setRule(.allow, for: .rareImageFormats)
    }

    override func tearDown() {
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = previous
    }

    private func question() throws -> LoomScreenController { try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal).screen }

    func testTheStateListsEveryRuleAndFollowsTheCommands() throws {
        func record(_ value: Value) -> LoomRecord? { if case let .record(r) = value { return r }; return nil }
        var states: [LoomRecord] = []
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.lockdown, [])), call: call()) { if let r = record($0) { states.append(r) } }
        defer { stop() }
        XCTAssertEqual(states.map { $0["enabled"] }, [.bool(false)])
        let ids = states.last?["rules"]?.asList?.compactMap { record($0)?["id"]?.asString }
        XCTAssertEqual(ids, LockdownMode.Category.allCases.map(\.rawValue))
        let links = try XCTUnwrap(states.last?["rules"]?.asList?.compactMap(record).first { $0["id"]?.asString == "links" })
        XCTAssertEqual(links["supported"]?.asList?.compactMap(\.asString), ["allow", "ask", "never"])
        XCTAssertEqual([links["rule"]?.asString, links["defaultRule"]?.asString], ["ask", "ask"])
        enable()
        setRule("links", "never")
        XCTAssertEqual(states.map { $0["enabled"] }, [.bool(false), .bool(true), .bool(true)])
        XCTAssertEqual(states.map { $0["rules"]?.asList?.compactMap(record).first { $0["id"]?.asString == "links" }?["rule"]?.asString }, ["ask", "ask", "never"])
        LockdownMode.isEnabled = false
        XCTAssertEqual(states.map { $0["enabled"] }, [.bool(false), .bool(true), .bool(true), .bool(false)])
        stop()
        setRule("links", "allow")
        XCTAssertEqual(states.count, 4)
    }

    func testUnknownAndUnsupportedRulesChangeNothing() {
        enable()
        let rules = LockdownMode.Category.allCases.map(LockdownMode.rule)
        for (category, rule) in [("unknown", "allow"), ("links", "unknown"), ("webPayments", "ask"), ("", "")] { setRule(category, rule) }
        XCTAssertEqual(LockdownMode.Category.allCases.map(LockdownMode.rule), rules)
    }

    func testTheModeStaysOnUntilTheQuestionIsConfirmed() throws {
        enable()
        for answer in [Value.bool(false), .null] {
            disable()
            let screen = try question()
            XCTAssertEqual(["title", "information", "action"].map { screen.slotValue($0) }, ["Title", "Text", "Off"])
            XCTAssertTrue(LockdownMode.isEnabled)
            screen.finish(answer)
            XCTAssertTrue(LockdownMode.isEnabled)
        }
        disable()
        try question().finish(.bool(true))
        XCTAssertFalse(LockdownMode.isEnabled)
    }

    private let deletion: Value = .record(["count": .int(2), "peerTitle": "Club", "peerIsUser": .bool(false), "reach": "offersEveryone", "giveawayUntil": .null, "suggestedPostCurrency": .null])

    private func answering(_ button: String, checked: Bool = false, _ ask: () -> Void) {
        let provider = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = provider }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(LoomAsk.answer(button: button, checked: checked)) }
        ask()
    }

    func testOnlyAConfirmedQuestionDeletesMessages() {
        let answers: [(button: String, checked: Bool, deleted: [InteractiveMessagesDeletionType])] = [("ok", true, [.forEveryone]), ("ok", false, [.forLocalPeer]), ("cancel", true, [])]
        for answer in answers {
            var deleted: [InteractiveMessagesDeletionType] = []
            answering(answer.button, checked: answer.checked) {
                confirmMessageDeletion(deletion, scope: .baseline, for: window, type: { $0 ? .forEveryone : .forLocalPeer }) { deleted.append($0) }
            }
            XCTAssertEqual(deleted, answer.deleted)
        }
    }

    func testTheSecondQuestionSaysWhatHappensToTheMessages() throws {
        enable()
        var asked: LoomRecord?
        answering("ok") { LoomAppUI.askToDelete(deletion, for: window) { asked = $1 } }
        let notice = try XCTUnwrap(asked)
        let forEveryone = try XCTUnwrap(notice["forEveryone"]?.asString), forMe = try XCTUnwrap(notice["forMe"]?.asString), title = try XCTUnwrap(notice["title"]?.asString)
        XCTAssertNotEqual(forEveryone, forMe)
        let answers: [(InteractiveMessagesDeletionType, String)] = [(.forEveryone, forEveryone), (.forLocalPeer, forMe)]
        for (type, text) in answers {
            for confirmed in [false, true] {
                var deleted: [InteractiveMessagesDeletionType] = []
                answering("ok") { confirmMessageDeletion(deletion, scope: .baseline, for: window, type: { _ in type }) { deleted.append($0) } }
                let screen = try question()
                XCTAssertEqual(["title", "information"].map { screen.slotValue($0) }, [.string(title), .string(text)])
                XCTAssertEqual(deleted, [])
                screen.finish(.bool(confirmed))
                XCTAssertEqual(deleted, confirmed ? [type] : [])
            }
        }
    }

    func testTheSliderOfTheQuestionShowsItsTrackAndThumb() throws {
        enable()
        disable()
        let view = try XCTUnwrap(question().platformView), track = try XCTUnwrap(view.visualStyle(ofElement: "track")), thumb = try XCTUnwrap(view.visualStyle(ofElement: "thumb"))
        XCTAssertEqual(try [track, thumb].map { try XCTUnwrap(view.theme.colorOrNil($0.background)) }, [theme.colors.grayBackground.cgColor, theme.colors.accent.cgColor])
        _ = view.dispatch("sliderShown", [.double(1)])
        view.updateNow()
        XCTAssertEqual(try view.theme.colorOrNil(XCTUnwrap(view.visualStyle(ofElement: "thumb")).background), theme.colors.redUI.cgColor)
    }

    func testWithoutAWindowTheModeStaysOn() {
        enable()
        disable(withWindow: false)
        XCTAssertTrue(LockdownMode.isEnabled)
    }

    func testThePictureServiceFollowsTheRuleFromTheStart() {
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .rareImageFormats)
        XCTAssertTrue(LockdownMode.restrictImageFormats())
    }

    func testThePictureServiceFollowsTheRuleWhenTheModeIsTurnedOn() {
        LockdownMode.setRule(.never, for: .rareImageFormats)
        enable()
        XCTAssertEqual(restricted, [.never])
    }

    func testThePictureServiceFollowsAChangedRule() {
        enable()
        setRule("rareImageFormats", "never")
        XCTAssertEqual(restricted, [.allow, .never])
    }

    func testPreviousPrivacyIsKeptPerAccount() {
        let first = EnginePeer.Id(7001), second = EnginePeer.Id(7002)
        defer { [first, second].forEach { LockdownPreviousPrivacy.clear(account: $0) } }
        LockdownPreviousPrivacy(callsEveryone: true, invitesEveryone: true, nonContactChats: .everybody).save(account: first)
        XCTAssertNil(LockdownPreviousPrivacy.load(account: second))
        LockdownPreviousPrivacy(callsEveryone: false, invitesEveryone: false, nonContactChats: .requirePremium).save(account: second)
        XCTAssertEqual(LockdownPreviousPrivacy.load(account: first)?.callsEveryone, true)
        LockdownPreviousPrivacy.clear(account: second)
        XCTAssertEqual(LockdownPreviousPrivacy.load(account: first)?.nonContactChats, .everybody)
    }

    func testTheContactsSwitchTakesBackOnlyWhatItLimited() {
        typealias Rule = SelectivePrivacySettings
        let everyone = Rule.enableEveryone(disableFor: [:])
        func privacy(_ calls: Rule, _ invites: Rule, _ messages: GlobalPrivacySettings.NonContactChatsPrivacy) -> AccountPrivacySettings {
            var global = GlobalPrivacySettings.default
            global.nonContactChatsPrivacy = messages
            return AccountPrivacySettings(presence: everyone, groupInvitations: invites, voiceCalls: calls, voiceCallsP2P: everyone, profilePhoto: everyone, forwards: everyone, phoneNumber: everyone, phoneDiscoveryEnabled: true, voiceMessages: everyone, bio: everyone,
                                          birthday: everyone, giftsAutoSave: everyone, noPaidMessages: everyone, savedMusic: everyone, globalSettings: global, accountRemovalTimeout: 0, messageAutoremoveTimeout: nil)
        }
        let bob = TelegramUser(id: EnginePeer.Id(7003), accessHash: nil, firstName: "Bob", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                               backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let listed = [bob.id: SelectivePrivacyPeer(peer: bob, participantCount: nil)], nobody = Rule.disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false)
        func contacts(_ always: [EnginePeer.Id: SelectivePrivacyPeer] = [:], never: [EnginePeer.Id: SelectivePrivacyPeer] = [:]) -> Rule { .enableContacts(enableFor: always, disableFor: never, enableForPremium: false, enableForBots: false) }
        let withoutBob = Rule.enableEveryone(disableFor: listed), price = GlobalPrivacySettings.NonContactChatsPrivacy.paidMessages(StarsAmount(value: 200, nanos: 0))
        let open = privacy(withoutBob, everyone, .everybody), limited = privacy(contacts(never: listed), contacts(), .requirePremium)
        var confirmed = open, failure: String?
        _ = LockdownPage.confirmed(.complete()).start(next: { confirmed = $0 }, error: { failure = $0 })
        XCTAssertEqual(failure, "failed")
        XCTAssertEqual(confirmed, open)
        _ = LockdownPage.confirmed(.single(limited)).start(next: { confirmed = $0 })
        XCTAssertEqual(confirmed, limited)
        let first = LockdownPreviousPrivacy(open, earlier: nil, limitsMessages: true), reopened = privacy(withoutBob, contacts(), .requirePremium)
        XCTAssertEqual(first.applied(true, to: open), limited)
        XCTAssertEqual(LockdownPreviousPrivacy(reopened, earlier: first, limitsMessages: true).applied(true, to: reopened), limited)
        for (now, restored) in [(limited, open), (privacy(nobody, contacts(listed), price), privacy(nobody, contacts(listed), price)), (privacy(nobody, contacts(), .everybody), privacy(nobody, everyone, .everybody))] {
            XCTAssertEqual(LockdownPreviousPrivacy(reopened, earlier: first, limitsMessages: true).applied(false, to: now), restored)
        }
        for messages in [.requirePremium, price] as [GlobalPrivacySettings.NonContactChatsPrivacy] {
            let before = privacy(everyone, contacts(), messages), previous = LockdownPreviousPrivacy(before, earlier: nil, limitsMessages: true), after = privacy(contacts(), contacts(), messages)
            XCTAssertEqual(previous.applied(true, to: before), after)
            XCTAssertEqual(previous.applied(false, to: after), before)
        }
        let withoutPremium = LockdownPreviousPrivacy(open, earlier: first, limitsMessages: false)
        XCTAssertEqual(withoutPremium.applied(true, to: open), privacy(contacts(never: listed), contacts(), .everybody))
        for messages in [.everybody, .requirePremium] as [GlobalPrivacySettings.NonContactChatsPrivacy] {
            XCTAssertEqual(withoutPremium.applied(false, to: privacy(contacts(never: listed), contacts(), messages)), privacy(withoutBob, everyone, messages))
        }
        XCTAssertEqual(LockdownPreviousPrivacy(limited, earlier: first, limitsMessages: false).applied(false, to: limited), open)
    }
}
