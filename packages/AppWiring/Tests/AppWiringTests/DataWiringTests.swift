@testable import AppWiring
import ChatModeTypes
import ColorPalette
import FeatureScreensUI
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegramAPI
import LoomUI
import PeerMediaUI
import PlatformServices
import Postbox
@testable import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import XCTest
@testable import TelegramEngineBackend

final class DataWiringTests: WiringTestCase {
    private let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func person(_ flags: UserInfoFlags = [], bot: Bool = false) -> TelegramUser {
        TelegramUser(id: friend, accessHash: nil, firstName: "Anna", lastName: "Lee", username: "anna", phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: bot ? 1200 : nil, verificationIconFileId: nil)
    }

    private func store(_ flags: UserInfoFlags, in context: WiredAccount) throws -> LoomRecord {
        let user = person(flags)
        var stored: PeerView?
        _ = (context.account.postbox.transaction { $0.updatePeersInternal([user], update: { _, updated in updated }) }
            |> mapToSignal { context.account.postbox.peerView(id: user.id) } |> take(1) |> deliverOnMainQueue).start(next: { stored = $0 })
        waitUntil("The user is stored") { stored != nil }
        let record = LoomPeerRecords.record(try XCTUnwrap(stored), context)
        return try XCTUnwrap(record.flatMap { if case let .record(fields) = $0 { fields } else { nil } })
    }

    func testARecordOfAPersonHasEveryValueUnderItsName() throws {
        let context = try account(), record = try store(.isVerified, in: context)
        XCTAssertEqual(record["id"], .string(String(friend.toInt64())))
        XCTAssertEqual(record["title"], .string("Anna Lee"))
        XCTAssertEqual(record["username"], .string("anna"))
        XCTAssertEqual(record["badge"], .string("icon.peerVerified"))
        XCTAssertEqual(["user", "verified"].map { record[$0] }, [.bool(true), .bool(true)])
        XCTAssertEqual(["bot", "channel", "community", "fake", "group", "monoforum", "premium", "scam"].map { record[$0] }, Array(repeating: .bool(false), count: 8))
        XCTAssertEqual(record["paidStars"], .int(0))
        XCTAssertEqual(record["statusColor"], .string("secondary"))
        let scam = try store(.isScam, in: context)
        XCTAssertEqual(scam["badge"], .string("icon.peerScam"))
        XCTAssertEqual(["scam", "verified"].map { scam[$0] }, [.bool(true), .bool(false)])
    }

    func testTheDataOfTheAccountKnowsWhichChatsAreHidden() throws {
        let context = try account()
        var latest: LoomTelegramReadVisibility?
        let disposable = (context.hooks.visibility |> deliverOnMainQueue).start(next: { latest = $0 })
        defer { disposable.dispose() }
        waitUntil("Nothing is hidden at first") { latest?.isVisible(friend) == true }
        _ = HiddenChatsStorage.update(postbox: context.account.postbox, userId: context.peerId) { [friend] in $0.adding([friend]) }.start()
        waitUntil("The chat is hidden") { latest?.isVisible(friend) == false }
        XCTAssertEqual(latest?.hiddenPeerIds, [friend])
        XCTAssertEqual(latest?.allowsActivity(from: friend), false)
        XCTAssertEqual(latest?.isPrivate, false)
        XCTAssertEqual(latest?.isVisible(context.peerId), true)

        let space = HiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: [friend]).readVisibility
        XCTAssertTrue(space.isPrivate)
        XCTAssertTrue(space.isVisible(friend))
    }

    func testBusinessCategoriesAreNamed() throws {
        let hooks = try account().hooks
        let ids = ["existingChats", "newChats", "contacts", "nonContacts"].compactMap { hooks.businessCategory($0)?.peer.id }
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertNil(hooks.businessCategory("friends"))
    }

    func testAToneIsOneSoundFile() throws {
        let context = try account(), tone = try folder().appendingPathComponent("tone.m4a")
        var chosen: [String?] = []
        NotificationPage.chooseToneFile(for: context.window) { chosen.append($0) }
        waitUntil("A cancelled panel answers with nothing") { chosen == [nil] }
        panels.answer = tone
        NotificationPage.chooseToneFile(for: context.window) { chosen.append($0) }
        waitUntil("The chosen file is handed over") { chosen == [nil, tone.path] }
        XCTAssertEqual(panels.opened.map(\.allowedFileExtensions), [["m4a"], ["m4a"]])
        XCTAssertEqual(panels.opened.map(\.allowsMultipleSelection), [false, false])
        XCTAssertEqual(panels.opened.map(\.canChooseDirectories), [false, false])
    }

    func testTheNotificationPageAddsAnExceptionAndResetsAll() throws {
        let context = try account(), id = String(friend.toInt64())
        _ = try store([], in: context)
        let page = try XCTUnwrap(NotificationPage(LoomScreenArguments(account: context))), call = LoomCall(trust: .app) { _, _ in }
        var shown: Value?
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.notificationCategory, ["privateChats"])), call: call) { if case let .record(values) = $0 { shown = values["exceptions"] } }
        func titles() -> [Value?]? { shown?.asList?.map { if case let .record(row) = $0 { row["title"] } else { nil } } }
        waitUntil("No chat has a rule of its own") { titles() == [] }
        page.perform(try XCTUnwrap(LoomActionRequest(.saveException, [.string(id), "privateChats", "off", "", ""])), call: call)
        waitUntil("The chosen chat is listed") { titles() == ["Anna Lee"] }
        page.perform(try XCTUnwrap(LoomActionRequest(.resetNotifications, [])), call: call)
        waitUntil("Nothing is left after the reset") { titles() == [] }
        stop()
    }

    func testTheLanguagePageShowsAndChangesWhatIsStored() throws {
        let context = try account(), mirrored = FastSettings.rightToLeftInterfaceEnabled
        defer { FastSettings.rightToLeftInterfaceEnabled = mirrored }
        let pack = LocalizationInfo(languageCode: "custom", baseLanguageCode: nil, customPluralizationCode: nil, title: "Custom", localizedTitle: "My pack", isOfficial: false, totalStringCount: 1, translatedStringCount: 1, platformUrl: "")
        _ = context.account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.localizationListState, value: PreferencesEntry(LocalizationListState(availableOfficialLocalizations: [], availableSavedLocalizations: [pack]))) }.start()
        let page = try XCTUnwrap(LanguagePage(LoomScreenArguments(account: context))), call = LoomCall(trust: .app) { _, _ in }
        var shown: [Value?] = []
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.languages, [])), call: call) {
            if case let .record(values) = $0 { shown = ["saved", "translateChats", "ignoredCodes", "rightToLeftInterface"].map { values[$0] } }
        }
        waitUntil("The saved pack is listed") { shown == [[["code": "custom", "title": "Custom", "localized": "My pack"]], true, [], .bool(mirrored)] }
        for (action, codes) in [(.removeLanguage, ["custom"]), (.toggleTranslation, []), (.toggleIgnoredLanguage, ["de"]), (.toggleIgnoredLanguage, ["fr"]), (.toggleIgnoredLanguage, ["de"]), (.toggleRTL, [])] as [(LoomAppDataAction, [Value])] {
            page.perform(try XCTUnwrap(LoomActionRequest(action, codes)), call: call)
        }
        waitUntil("Every change is shown") { shown == [[], false, ["fr"], .bool(!mirrored)] }
        stop()
    }

    func testCopiedTextReachesThePasteboard() throws {
        let context = try account()
        context.hooks.copyPollText("An option", [])
        XCTAssertEqual(pasteboard.string(forType: .string), "An option")
        AppData.copy("A link", toast: "", call: try call(from: context))
        XCTAssertEqual(pasteboard.string(forType: .string), "A link")
        XCTAssertEqual(toasts, [])
        AppData.copy("Another link", toast: "Copied", call: try call(from: context))
        XCTAssertEqual(pasteboard.string(forType: .string), "Another link")
        XCTAssertEqual(toasts, ["Copied"])
    }

    func testClearingAHistoryAsksTheLockdown() throws {
        let enabled = LockdownMode.isEnabled, rule = LockdownMode.rule(for: .destructiveActions)
        defer {
            LockdownMode.setRule(rule, for: .destructiveActions)
            LockdownMode.isEnabled = enabled
        }
        let context = try account(), call = try call(from: context)
        var answers: [Bool] = []
        LockdownMode.isEnabled = false
        context.hooks.confirmClearHistory(friend, call) { answers.append($0) }
        waitUntil("The history may be cleared") { answers == [true] }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .destructiveActions)
        context.hooks.confirmClearHistory(friend, call) { answers.append($0) }
        waitUntil("The history stays") { answers == [true, false] }
    }

    func testTheTimerForExistingChatsAsksWhichOnes() throws {
        watch("share.modal")
        let context = try account()
        var hooks = context.hooks, picked: [[PeerId]] = []
        hooks.connectSettingsPages(context)
        hooks.pickAutoremoveChats(86400) { picked.append($0); return .complete() }
        waitUntil("The window for choosing chats opens") { !OpenedScreen.opened.isEmpty }
        let share: ShareObject = try XCTUnwrap(OpenedScreen.opened.first?.native("share"))
        XCTAssertEqual((share as? ShareAutoDeletionPicker)?.autoDeletionTimeout, 86400)
        XCTAssertTrue(OpenedScreen.opened.first?.account === context)
        XCTAssertTrue(share.possibilityPerformTo(person()))
        XCTAssertFalse(share.possibilityPerformTo(person(bot: true)))
        XCTAssertEqual(picked, [])
        _ = share.perform(to: [friend], threadId: nil).start()
        XCTAssertEqual(picked, [[friend]])
    }

    func testASimilarBotHasItsNameAndItsUsers() throws {
        let context = try account()
        guard case let .record(bot) = context.hooks.recommendation(EnginePeer(person(bot: true)), nil) else { return XCTFail("There is no record") }
        XCTAssertEqual(bot["id"], .string("42"))
        XCTAssertEqual(bot["title"], .string("Anna Lee"))
        XCTAssertEqual(bot["users"], .int(1200))
        guard case let .record(channel) = context.hooks.recommendation(EnginePeer(person()), 7) else { return XCTFail("There is no record") }
        XCTAssertEqual(channel["subscribers"], .int(7))
    }

    func testDocumentsFollowTheAppearanceOfTheApp() {
        var themes: [LoomAppTheme] = []
        let disposable = (AppData.theme |> deliverOnMainQueue).start(next: { themes.append($0) })
        defer { disposable.dispose() }
        waitUntil("The first theme") { themes.count == 1 }
        show(dayClassicPalette)
        show(darkPalette, bubbled: true, fontSize: 16)
        waitUntil("The second theme") { themes.count == 2 }
        XCTAssertEqual(themes.map(\.dark), [false, true])
        XCTAssertEqual(themes.map(\.bubbles), [false, true])
        XCTAssertEqual(themes.map(\.fontSize), [13, 16])
        XCTAssertEqual(themes.map(\.name), [dayClassicPalette.name, darkPalette.name])
    }

    func testTheThemeOfDocumentsHasTheFontsAndTheChatColorsOfTheApp() {
        show(darkPalette, fontSize: 16)
        let made = AppTheme.loomTheme(theme)
        XCTAssertEqual(made.colors["emptyChatService"], theme.chatServiceItemColor.cgColor)
        XCTAssertEqual(made.colors["emptyChatServiceText"], theme.chatServiceItemTextColor.cgColor)
        XCTAssertEqual(made.colors["emptyChatBackground"], theme.chatBackground.cgColor)
        XCTAssertEqual(made.nativeFonts["appText"], theme.fonts.normal(.text))
        XCTAssertEqual(made.nativeFonts["appText.medium"], theme.fonts.medium(.text))
        XCTAssertNotEqual(made.nativeFonts["appText"], made.nativeFonts["appText.medium"])
        XCTAssertNotNil(made.wallpaperProvider)
    }

    func testPlainGlassTakesTheBackgroundOfTheTheme() {
        show(darkPalette)
        let made = AppTheme.loomTheme(theme)
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, nil), made.colors["background"])
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, "dark"), darkPalette.background.cgColor)
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, "light"), whitePalette.background.cgColor)
    }
}
