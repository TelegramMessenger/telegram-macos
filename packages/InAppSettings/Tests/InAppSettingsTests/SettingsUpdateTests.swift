import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import InAppSettings

final class SettingsUpdateTests: XCTestCase {
    private typealias AccountKeys = ApplicationSpecificPreferencesKeys
    private typealias AppKeys = ApplicationSharedPreferencesKeys

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-update-" + UUID().uuidString)

    override func setUpWithError() throws {
        initializeAccountManagement()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) } }

    private func answers<T>(of signal: Signal<T, NoError>, line: UInt = #line) -> [T] {
        let finished = expectation(description: "finished")
        var answers: [T] = []
        let subscription = (signal |> deliverOnMainQueue).start(next: { answers.append($0) }, completed: { finished.fulfill() })
        defer { subscription.dispose() }
        wait(for: [finished], timeout: 10)
        return answers
    }

    private func account() throws -> Postbox {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let opening = openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true,
                                  isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try XCTUnwrap(answers(of: opening |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) } else { return .complete() } }).first)
        _ = answers(of: combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize()) |> take(1))
        return postbox
    }

    private func app() -> AccountManager<TelegramAccountManagerTypes> {
        AccountManager(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                       accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
    }

    private func check<Setting: Codable, T>(_ stored: @escaping (ValueBoxKey) -> PreferencesEntry?, _ key: ValueBoxKey, _ initial: Setting, _ first: @escaping (Setting) -> Setting, _ second: @escaping (Setting) -> Setting,
                                            line: UInt = #line, _ update: (@escaping (Setting) -> Setting) -> Signal<T, NoError>) -> () -> Void {
        XCTAssertNil(stored(key), line: line)
        for (change, expected) in [({ $0 }, initial), (first, first(initial)), (second, second(first(initial)))] as [((Setting) -> Setting, Setting)] {
            _ = answers(of: update(change))
            XCTAssertEqual(stored(key), PreferencesEntry(expected), line: line)
        }
        XCTAssertNotEqual(stored(key), PreferencesEntry(second(initial)), line: line)
        return { XCTAssertEqual(stored(key), PreferencesEntry(second(first(initial))), line: line) }
    }

    func testASettingOfAnAccountStartsWithItsDefaultAndKeepsEveryOther() throws {
        let postbox = try account()
        let stored: (ValueBoxKey) -> PreferencesEntry? = { [self] key in answers(of: postbox.transaction { $0.getPreferencesEntry(key: key) }).first ?? nil }
        let page = [MediaId(namespace: 0, id: 1): IVReadState(blockId: 2, blockOffset: 3)]
        var kept: [() -> Void] = []
        kept.append(check(stored, AccountKeys.automaticMediaDownloadSettings, .defaultSettings, { $0.withUpdatedAutomaticDownload(false) }, { $0.withUpdatedDownloadFolder("/Files") }) { updateMediaDownloadSettingsInteractively(postbox: postbox, $0) })
        kept.append(check(stored, AccountKeys.autoplayMedia, .defaultSettings, { $0.withUpdatedAutoplayGifs(false) }, { $0.withUpdatedAutoplayVideos(false) }) { updateAutoplayMediaSettingsInteractively(postbox: postbox, $0) })
        kept.append(check(stored, AccountKeys.chatListSettings, .defaultValue, { $0.withUpdatedSidebar(true) }, { $0.withUpdatedSidebarInteracted(true) }) { updateChatListFolderSettings(postbox, $0) })
        kept.append(check(stored, AccountKeys.instantViewAppearance, .defaultSettings, { InstantViewAppearance(fontSerif: $0.fontSerif, state: page) }, { $0.withUpdatedFontSerif(!$0.fontSerif) }) { updateInstantViewAppearanceSettingsInteractively(postbox: postbox, $0) })
        kept.append(check(stored, AccountKeys.someSettings, .defaultSettings, { var settings = $0; settings.appVersion = "12"; return settings }, { var settings = $0; settings.focusIntentStatusEnabled = true; return settings }) { updateSomeSettingsInteractively(postbox: postbox, $0) })
        kept.append(check(stored, AccountKeys.stickerSettings, .defaultSettings, { $0.withUpdatedDynamicPackOrder(false) }, { $0.withUpdatedEmojiStickerSuggestionMode(.none) }) { updateStickerSettingsInteractively(postbox: postbox, $0) })
        kept.forEach { $0() }
    }

    func testARecentEmojiKeepsTheOtherPartsOfTheEntry() throws {
        let postbox = try account()
        let files = [MediaId(namespace: 0, id: 1), MediaId(namespace: 0, id: 2)]
        let first = RecentUsedEmoji.defaultSettings.removingEmoji("👍").removingEmoji("😂").emojies
        let skin = EmojiSkinModifier(emoji: "👋", modifier: "🏽")
        for update in [saveAnimatedUsedEmoji(files, postbox: postbox), modifySkinEmoji(skin.emoji, modifier: skin.modifier, recentEmoji: nil, postbox: postbox), saveUsedEmoji(["👍"], postbox: postbox),
                       removeUsedEmoji("😂", postbox: postbox), removeAnimatedUsedEmoji(files[0], postbox: postbox)] { _ = answers(of: update) }
        let stored = answers(of: postbox.transaction { $0.getPreferencesEntry(key: AccountKeys.recentEmoji)?.get(RecentUsedEmoji.self) }).first ?? nil
        XCTAssertEqual(stored?.animated, [files[1]])
        XCTAssertEqual(stored?.skinModifiers, [skin])
        XCTAssertEqual(stored?.emojies.prefix(9), PreferencesEntry(RecentUsedEmoji(emojies: ["👍"] + first, animated: [], skinModifiers: []))?.get(RecentUsedEmoji.self)?.emojies.prefix(9))
    }

    func testASettingOfTheAppStartsWithItsDefaultAndKeepsEveryOther() {
        let accounts = app()
        let stored: (ValueBoxKey) -> PreferencesEntry? = { [self] key in answers(of: accounts.transaction { $0.getSharedData(key) }).first ?? nil }
        var kept: [() -> Void] = []
        kept.append(check(stored, AppKeys.additionalSettings, .defaultSettings, { $0.withUpdatedTouchId(true) }, { $0.withUpdatedPreviewChats(true) }) { updateAdditionalSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.baseAppSettings, .defaultSettings, { $0.withUpdatedShowCallsTab(false) }, { $0.withUpdatedBigEmoji(false) }) { updateBaseAppSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.dockSettings, .defaultSettings, { $0.withUpdatedIcon("blue") }, { $0.withUpdatedIcon(($0.iconSelected ?? "") + "2") }) { updateDockSettings(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.inAppNotificationSettings, .defaultSettings, { $0.withUpdatedMuteUntil(5) }, { $0.withUpdatedDisplayPreviews(false) }) { updateInAppNotificationSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.passcodeSettings, .defaultValue, { $0.withUpdatedTimeout(60) }, { $0.withUpdatedTimeout($0.timeout.map { $0 * 2 }) }) { updatePasscodeSettings(accounts, $0) })
        kept.append(check(stored, AppKeys.voiceCallSettings, .defaultSettings, { $0.withUpdatedNoiseSuppression(false) }, { $0.withUpdatedAudioInputDeviceId("microphone") }) { updateVoiceCallSettingsSettingsInteractively(accountManager: accounts, $0) })
        kept.forEach { $0() }
    }
}
