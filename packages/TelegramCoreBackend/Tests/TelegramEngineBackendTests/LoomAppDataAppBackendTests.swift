import Foundation
import InAppSettings
import LoomUI; import FoundationUtils; import Colors
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomAppDataAppBackendTests: XCTestCase {
    func testApplyingTheTimerToExistingChatsSetsTheTimerOnThePickedChats() {
        var presented: [Int32] = []
        var pick: (([PeerId]) -> Signal<Never, NoError>)?
        var set: [([PeerId], Int32)] = []
        let done = expectation(description: "applied")
        LoomAppDataAccountBackend.applyToExisting(timeout: 172800, present: { presented.append($0); pick = $1 }, setTimeouts: { set.append(($0, $1)) }, applied: { done.fulfill() })
        XCTAssertEqual(presented, [172800]); XCTAssertTrue(set.isEmpty)
        let chats = [PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9))]
        var completed = false
        _ = pick?(chats).start(completed: { completed = true })
        XCTAssertTrue(completed)
        XCTAssertEqual(set.map(\.0), [chats]); XCTAssertEqual(set.map(\.1), [172800])
        wait(for: [done], timeout: 1)
    }

    private let records = LoomAppDataRecords(accountPeerId: PeerId(1), avatarName: { "peer:\($0.toInt64())" })
    private func user(_ id: Int64, status: PeerEmojiStatus? = nil, icon: Int64? = nil) -> EnginePeer {
        .user(TelegramUser(id: PeerId(id), accessHash: nil, firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: status, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: icon))
    }

    func testPeerRecordCarriesTheStatusMarkFlags() {
        for enabled in [true, false] {
            let status = enabled ? PeerEmojiStatus(content: .emoji(fileId: 5), expirationDate: nil) : nil
            let peer = records.peer(user(7, status: status, icon: enabled ? 9 : nil), presence: nil)
            XCTAssertEqual(field(peer, "emojiStatus"), .bool(enabled)); XCTAssertEqual(field(peer, "verificationIcon"), .bool(enabled))
        }
    }

    func testChannelDirectMessagesFollowTheBroadcastFlagAndNotTheLink() {
        for enabled in [true, false] {
            let channel = TelegramChannel(
                id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)), accessHash: nil, title: "Channel", username: nil,
                photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: enabled ? [.hasMonoforum] : [])),
                flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                linkedMonoforumId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(43))
            )
            let record = records.peer(.channel(channel), presence: nil)
            XCTAssertEqual(field(record, "directMessages"), .bool(enabled))
            XCTAssertEqual(field(record, "kind"), "channel")
        }
    }

    func testModerationHidesMembersAndModeratorsAndStopsAtThePageLimit() {
        let member = user(7), author = user(8)
        let ban = ChannelParticipantBannedInfo(rights: .init(flags: [.banReadMessages], untilDate: 20), restrictedBy: author.id, timestamp: 10, isMember: false)
        let participant = ChannelParticipant.member(id: member.id, invitedAt: 1, adminInfo: nil, banInfo: ban, rank: nil, subscriptionUntilDate: nil)
        let page = ([RenderedChannelParticipant(participant: participant, peer: member, peers: [author.id: author])], false, true)
        XCTAssertEqual(field(records.banned(page, limit: 1, visible: { $0 != member.id }), "members"), [])
        let capped = records.banned(page, limit: LoomAppData.maxPeerList, visible: { $0 != author.id })
        XCTAssertEqual(field(capped, "more"), false); let row = field(capped, "members")?.asList?.first
        XCTAssertEqual(field(row, "bannedBy"), .null); XCTAssertEqual(field(field(row, "ban"), "by"), .null); XCTAssertEqual(field(row, "blocked"), true)
        let shown = records.banned(page, limit: 1, visible: { _ in true })
        XCTAssertEqual(field(shown, "more"), true); XCTAssertEqual(field(field(shown, "members")?.asList?.first, "bannedBy"), records.peer(author, presence: nil))
    }

    func testNetworkUsageRecordKeepsTheCategoryOrder() {
        let record = LoomAppDataRecords.networkUsage(since: 1_700_000_000, wifi: [
            ("messages", NetworkUsageStatsDirectionsEntry(incoming: 10, outgoing: 20)), ("photos", NetworkUsageStatsDirectionsEntry(incoming: 3_000_000_000, outgoing: 0)),
        ])
        XCTAssertEqual(record, ["ready": true, "since": 1_700_000_000, "items": [
            ["id": "messages", "incoming": 10, "outgoing": 20], ["id": "photos", "incoming": 3_000_000_000, "outgoing": 0],
        ]])
    }

    func testInstalledPackRowsCarryThePackFields() {
        let id = ItemCollectionId(namespace: 2, id: 19)
        let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 42, title: "Ava", shortName: "ava", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 5)
        var files: [TelegramMediaFile] = []
        let pack = LoomAppDataRecords.stickerPack(info, topItem: nil, stored: 5, installed: nil, name: { _ in "" }, files: &files)
        let installed: [String: Value] = ["stored": .int(5), "official": .bool(false), "count": .int(5), "id": .string("19"), "shortName": .string("ava"), "thumbnail": .string(""), "title": .string("Ava")]
        XCTAssertEqual(pack, .record(installed))
    }

    func testTheFormatsOfTheComputerAndTheLanguageOfTheAppAreSeparate() {
        let german = LoomAppLocale(language: "fa-raw", baseLanguage: "fa", formats: Locale(identifier: "de-DE"), dates: .null)
        XCTAssertEqual(german, LoomAppLocale(language: "fa-raw", baseLanguage: "fa", rtl: true, region: "DE", uses24h: true, decimalSeparator: ",", groupingSeparator: "."))
        let american = LoomAppLocale(language: "en", baseLanguage: "en", formats: Locale(identifier: "en-US"), dates: .null)
        XCTAssertEqual(american, LoomAppLocale(language: "en", baseLanguage: "", rtl: false, region: "US", uses24h: false))
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var liteModeChanges = 0
    private let theme = ValuePromise(LoomAppTheme(dark: false, name: "Day", accent: "#2481cc", bubbles: true, fontSize: 13), ignoreRepeated: true)
    private let locale = ValuePromise(LoomAppLocale(language: "en", baseLanguage: "", rtl: false, region: "US", uses24h: false, decimalSeparator: ",", groupingSeparator: " "), ignoreRepeated: true)
    private var copies: [String] = []
    private let update = ValuePromise(LoomAppUpdate(status: "checking"), ignoreRepeated: true)
    private var updateActions: [LoomAppDataAction] = []
    private let features = ValuePromise<[String: Bool]>(["assistantTab": false, "plugins": true, "loomDeveloper": true], ignoreRepeated: true)
    private var sendKeys: [String] = []
    private let shortcuts = Shortcuts()
    private let speech = ValuePromise<LoomAppSpeech>(LoomAppSpeech(available: true, autoDetect: false, enabledLanguages: ["en", "uz"], variants: ["uz": "uz-Latn"], liveText: true,
                                                                   localTranscriptionPremium: nil, localTranscriptionFree: false,
                                                                   languages: [LoomAppSpeechLanguage(language: "uz", bytes: 1024, state: .downloading(0.25), modelDownloading: true, downloadGivenUp: false, variants: ["uz-Latn", "uz-Cyrl"])],
                                                                   hasDownloads: true), ignoreRepeated: true)
    private var speechCommands: [LoomAppSpeechCommand] = []
    private var lockdownCommands: [[String]] = []

    static let documentedKeys = [
        "app.calls_tab", "app.contacts_tab", "app.copy_formatting", "app.empty_tips", "app.folder_tabs", "app.force_touch", "app.in_app_sounds", "app.interface_scale", "app.menu_bar_icon", "app.preview_chats",
        "app.show_ids", "app.sidebar", "app.translate_bar", "emoji.large", "emoji.replace", "emoji.suggest", "emoji.suggest_custom", "input.auto_correct", "input.channel_hashtag_used", "input.grammar_check",
        "input.send_with", "input.spell_check", "media.group_attachments", "media.high_quality_stories", "media.send_large_photos", "power.keys", "power.liquid_glass", "power.low_battery", "power.saving",
    ]

    func testChatPageCursorKeepsFolderAndPinOrder() {
        let peer = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(-22))
        let id = MessageId(peerId: peer, namespace: Namespaces.Message.Local, id: 13)
        for pin: UInt16? in [nil, 0, 42] {
            let index = ChatListIndex(pinningIndex: pin, messageIndex: MessageIndex(id: id, timestamp: 101))
            let cursor = LoomChatPosition.token(index, folder: 1)
            XCTAssertEqual(LoomChatPosition.index(cursor, folder: 1), index)
            XCTAssertNil(LoomChatPosition.index(cursor, folder: 0))
        }
        for invalid in ["", "0:70000:1:0:1:1", "0:-1:-1:0:1:0", "0:-1:1:0::1", "0:1:1:0:1:-1"] {
            XCTAssertNil(LoomChatPosition.index(invalid, folder: 0))
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func backend(systemProxy: SystemProxyFollower? = nil) -> LoomAppDataAppBackend {
        initializeAccountManagement()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts", isTemporary: false, isReadOnly: false,
                                                                  useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let opened = expectation(description: "Account manager opened")
        let request = combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()).start(completed: { opened.fulfill() })
        wait(for: [opened], timeout: 10)
        request.dispose()
        return LoomAppDataAppBackend(accountManager: manager, hooks: LoomAppDataAppHooks(
            theme: theme.get(), locale: locale.get(),
            info: { LoomAppInfo(name: "Telegram", version: "13.6", build: "283798", channel: "Beta", liquidGlass: true) },
            copy: { [unowned self] text, toast, _ in copies.append(text + "|" + toast) },
            liteModeChanged: { [unowned self] in liteModeChanges += 1 },
            update: update.get(), updateAction: { [unowned self] in updateActions.append($0) }, features: features.get(),
            sendKeyChanged: { [unowned self] in sendKeys.append($0) }, shortcuts: shortcuts, systemProxy: systemProxy,
            speech: speech.get(), speechCommand: { [unowned self] in speechCommands.append($0) },
            lockdown: (.single((true, [("links", ["allow", "never"], "never", "allow")])), { [unowned self] in lockdownCommands.append(["enable"]) },
                       { [unowned self] in lockdownCommands.append(["disable", $1, $2, $3]) }, { [unowned self] in lockdownCommands.append(["rule", $0, $1]) })
        ), hostObject: { _, _ in nil })
    }

    private func observe(_ setting: LoomAppSetting, until predicate: (Value) -> Bool) -> (values: () -> [Value], stop: () -> Void) {
        var values: [Value] = []
        let stop = setting.observe { values.append($0) }
        waitUntil { values.contains(where: predicate) }
        return ({ values }, stop)
    }

    private func waitUntil(_ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !ready(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(ready())
    }

    private func read(_ backend: LoomAppDataAppBackend, _ source: LoomAppDataRead, change: (() -> Void)? = nil) -> [Value] {
        var values: [Value] = []
        let received = expectation(description: source.rawValue)
        received.expectedFulfillmentCount = change == nil ? 1 : 2
        let stop = backend.start(LoomReadRequest(source, [])!) { values.append($0.value); received.fulfill() }
        change?()
        wait(for: [received], timeout: 5)
        stop()
        return values
    }

    func testFeaturesFollowTheApp() {
        let values = read(backend(), .features) { self.features.set(["assistantTab": true, "plugins": true, "loomDeveloper": true]) }
        #if os(macOS)
        let forceTouch: Value = true
        #else
        let forceTouch: Value = false
        #endif
        XCTAssertEqual(values, [["assistantTab": false, "plugins": true, "loomDeveloper": true, "forceTouch": forceTouch],
                                ["assistantTab": true, "plugins": true, "loomDeveloper": true, "forceTouch": forceTouch]])
    }

    func testLockdownReadsAndCommandsReachTheApp() throws {
        let backend = backend()
        let rules: Value = [["id": "links", "supported": ["allow", "never"], "rule": "never", "defaultRule": "allow"]]
        XCTAssertEqual(read(backend, .lockdown), [["enabled": true, "rules": rules]])
        for (action, arguments) in [(.enableLockdown, []), (.disableLockdown, [["title": "Title", "text": "Text", "ok": "Off"]]), (.setLockdownRule, ["links", "ask"])] as [(LoomAppDataAction, [Value])] {
            backend.perform(try XCTUnwrap(LoomActionRequest(action, arguments)), LoomCall(trust: .app) { _, _ in })
        }
        XCTAssertEqual(lockdownCommands, [["enable"], ["disable", "Title", "Text", "Off"], ["rule", "links", "ask"]])
    }

    private final class QuietSystem: PlatformSystemProxy, PlatformNetwork, @unchecked Sendable {
        private(set) var questions = 0

        func currentSettings() -> SystemProxySettings { SystemProxySettings() }
        func resolve(for url: URL) -> SystemProxyResolution { questions += 1; return .direct }
        func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? { questions += 1; return nil }
        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            questions += 1
            return PlatformBlockObservation {}
        }
    }

    func testTheSwitchOfTheSystemProxyIsReadAndSavedWithoutAskingTheSystem() throws {
        XCTAssertEqual(read(backend(), .systemProxy), [.null])
        let name = "SystemProxy." + UUID().uuidString, system = QuietSystem()
        let settings = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        let backend = backend(systemProxy: SystemProxyFollower(service: system, network: system, url: try XCTUnwrap(URL(string: "https://149.154.167.50:443/")), settings: settings))
        var values: [Value] = []
        let stop = backend.start(LoomReadRequest(.systemProxy, [])!) { values.append($0.value) }
        waitUntil { values == [true] }
        for (on, heard) in [(false, [true, false]), (true, [true, false, true])] as [(Bool, [Value])] {
            backend.perform(try XCTUnwrap(LoomActionRequest(.useSystemProxy, [.bool(on)])), LoomCall(trust: .app) { _, _ in })
            waitUntil { values == heard }
            XCTAssertEqual(SystemProxyFollower.isEnabled(in: settings), on)
        }
        stop()
        XCTAssertEqual(system.questions, 0)
    }

    func testShortcutsFollowSavesAndRegisteredCommands() throws {
        let backend = backend()
        var values: [Value] = []
        let stop = backend.start(LoomReadRequest(.shortcuts, [])!) { values.append($0.value) }
        waitUntil { !values.isEmpty }
        XCTAssertEqual(values.last, ["overrides": [], "custom": [], "commands": []])
        backend.perform(try XCTUnwrap(LoomActionRequest(.setShortcuts, [[["id": "search", "key": "opt+cmd+J"], ["id": "bold", "key": ""]], [["command": "plugin.demo", "key": "ctrl+cmd+D"]]])), LoomCall { _, _ in })
        waitUntil { values.count >= 2 }
        XCTAssertEqual(values.last, ["overrides": [["id": "bold", "key": ""], ["id": "search", "key": "opt+cmd+J"]], "custom": [["command": "plugin.demo", "key": "ctrl+cmd+D"]], "commands": []])
        let command = shortcuts.register(command: ShortcutCommand(id: "plugin.demo", section: "Plugins", title: "Demo", scope: "app"))
        waitUntil { values.count >= 3 }
        guard case let .record(last)? = values.last else { return XCTFail("record") }
        XCTAssertEqual(last["commands"], [["id": "plugin.demo", "title": "Demo", "section": "Plugins", "scope": "app"]])
        command.dispose()
        stop()
    }

    func testSpeechRecordAndCommands() throws {
        let backend = backend()
        let values = read(backend, .speech)
        XCTAssertEqual(values.first, [
            "ready": true, "available": true, "autoDetect": false, "enabledLanguages": ["en", "uz"], "picked": ["uz": "uz-Latn"], "liveText": true,
            "localTranscriptionPremium": .null, "localTranscriptionFree": false, "hasDownloads": true,
            "languages": [["language": "uz", "bytes": 1024, "state": "downloading", "progress": 0.25, "modelDownloading": true, "downloadGivenUp": false, "variants": ["uz-Latn", "uz-Cyrl"]]],
        ])
        let call = LoomCall { _, _ in }
        backend.perform(try XCTUnwrap(LoomActionRequest(.refreshSpeech, [])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.setSpeechSelection, [false, ["en"]])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.setSpeechVariant, ["uz", "uz-Cyrl"])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.setSpeechLiveText, [false])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.setSpeechLocalTranscription, [true, true])), call)
        for action in [LoomAppDataAction.downloadSpeechModel, .pauseSpeechModel] { backend.perform(try XCTUnwrap(LoomActionRequest(action, ["uz"])), call) }
        backend.perform(try XCTUnwrap(LoomActionRequest(.deleteSpeechModels, [])), call)
        XCTAssertEqual(speechCommands, [.refresh, .select(autoDetect: false, languages: ["en"]), .variant(language: "uz", code: "uz-Cyrl"), .liveText(false),
                                        .localTranscription(onDevice: true, isPremium: true), .download("uz"), .pause("uz"), .deleteModels])
    }

    func testToneIdsKeepTheirReservedValueRules() {
        XCTAssertEqual(LoomNotificationTones.sound(".none"), PeerMessageSound.none)
        XCTAssertNil(LoomNotificationTones.sound(".none", exactReservedIds: true))
        XCTAssertEqual(LoomNotificationTones.sound("default."), .default)
        XCTAssertNil(LoomNotificationTones.sound("default.", exactReservedIds: true))
        XCTAssertEqual(LoomNotificationTones.sound("cloud.-9223372036854775808"), .cloud(fileId: .min))
        XCTAssertNil(LoomNotificationTones.sound("modern.2147483648"))
        for sound: PeerMessageSound in [.none, .default, .bundledClassic(id: 2), .bundledModern(id: 5), .cloud(fileId: 42)] {
            XCTAssertEqual(LoomNotificationTones.sound(LoomNotificationTones.id(sound), exactReservedIds: true), sound)
        }
        XCTAssertEqual(LoomNotificationTones.legacy(defaultCloudPeerNotificationSound, saved: []), ["category": "modern", "index": 100, "saved": false])
    }

    func testSendKeyReportsOnlyAChange() throws {
        let saved = FastSettings.sendingType
        defer { FastSettings.changeSendingType(saved) }
        FastSettings.changeSendingType(.enter)
        let sendWith = try XCTUnwrap(backend().setting("input.send_with"))
        sendWith.write(.string("enter"))
        sendWith.write(.string("cmd_enter"))
        sendWith.write(.string("cmd_enter"))
        XCTAssertEqual(sendKeys, ["cmd_enter"])
        XCTAssertEqual(FastSettings.sendingType, .cmdEnter)
    }

    func testScaleStepsFromAutoAndClampsAtManualLimits() {
        for (selected, expected) in [(0, [110, 0, 150]), (100, [100, 100, 110]), (175, [150, 100, 200]), (200, [175, 100, 200])] {
            XCTAssertEqual((-1...1).map { FastSettings.steppedScale(selected, displayed: 125, step: $0) }, expected)
        }
    }
    func testTheAllowListIsExactlyTheDocumentedKeys() {
        let backend = backend()
        XCTAssertEqual(backend.settings.keys.sorted(), Self.documentedKeys)
        XCTAssertEqual(backend.setting("app.interface_scale")?.kind, .choice(["0"] + stride(from: 50, through: 200, by: 5).map(String.init)))
        XCTAssertNil(backend.setting("passcode"))
        XCTAssertNil(backend.setting("kRTFEnable"))
        XCTAssertEqual(backend.setting("power.low_battery")?.kind, .int(10...100, step: 10))
        XCTAssertEqual(backend.setting("power.keys")?.kind, .subset(LiteMode.allKeys.map(\.rawValue)))
        XCTAssertEqual(backend.setting("input.send_with")?.kind, .choice(["enter", "cmd_enter"]))
    }

    func testSharedSettingsDeliverWriteAndStopObserving() throws {
        let backend = backend()
        let battery = try XCTUnwrap(backend.setting("power.low_battery"))
        let observed = observe(battery) { $0.asInt != nil }
        let initial = try XCTUnwrap(observed.values().first?.asInt)
        let target = initial == 30 ? 40 : 30
        battery.write(.int(target))
        waitUntil { observed.values().last == .int(target) }
        waitUntil { liteModeChanges != 0 }
        XCTAssertEqual(liteModeChanges, 1)

        let keys = try XCTUnwrap(backend.setting("power.keys"))
        let keysObserved = observe(keys) { if case .list = $0 { return true } else { return false } }
        keys.write(.list([.string("gif"), .string("video")]))
        waitUntil { keysObserved.values().last == .list([.string("video"), .string("gif")]) }
        keysObserved.stop()

        observed.stop()
        let count = observed.values().count
        battery.write(.int(initial == 30 ? 50 : 60))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(observed.values().count, count)

        let preview = try XCTUnwrap(backend.setting("app.preview_chats"))
        let previewObserved = observe(preview) { if case .bool = $0 { return true } else { return false } }
        guard case let .bool(previewInitial)? = previewObserved.values().first else { return XCTFail("no preview value") }
        preview.write(.bool(!previewInitial))
        waitUntil { previewObserved.values().last == .bool(!previewInitial) }
        previewObserved.stop()
    }

    func testDefaultsBackedSettingsFollowTheirOwnWrites() throws {
        let previous = FastSettings.canViewPeerId
        defer { FastSettings.canViewPeerId = previous }
        let ids = try XCTUnwrap(backend().setting("app.show_ids"))
        let observed = observe(ids) { _ in true }
        XCTAssertEqual(observed.values(), [.bool(previous)])
        ids.write(.bool(!previous))
        XCTAssertEqual(FastSettings.canViewPeerId, !previous)
        waitUntil { observed.values().count >= 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(observed.values(), [.bool(previous), .bool(!previous)])
        observed.stop()
        ids.write(.bool(previous))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(observed.values().count, 2)
    }

    func testDefaultsBackedSettingsFollowOutsideChanges() throws {
        let previous = FastSettings.canViewPeerId
        defer { FastSettings.canViewPeerId = previous }
        let ids = try XCTUnwrap(backend().setting("app.show_ids"))
        let observed = observe(ids) { _ in true }
        XCTAssertEqual(observed.values(), [.bool(previous)])
        FastSettings.canViewPeerId = !previous
        waitUntil { observed.values().last == .bool(!previous) }
        ids.write(.bool(previous))
        XCTAssertEqual(FastSettings.canViewPeerId, previous)
        waitUntil { observed.values().last == .bool(previous) }
        observed.stop()
        let count = observed.values().count
        FastSettings.canViewPeerId = !previous
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(observed.values().count, count)
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(record)? = value else { return nil }
        return record[key]
    }

    func testAppFactsComeFromTheHooks() throws {
        let backend = backend()
        let info = read(backend, .info)
        XCTAssertEqual(field(info.first, "version"), .string("13.6"))
        XCTAssertEqual(field(info.first, "liquidGlass"), .bool(true))
        #if arch(arm64)
        XCTAssertEqual(field(info.first, "arch"), .string("arm64"))
        #else
        XCTAssertEqual(field(info.first, "arch"), .string("x86_64"))
        #endif
        let themes = read(backend, .theme) { self.theme.set(LoomAppTheme(dark: true, plainBackground: true, monochrome: true, name: "Night", accent: "#3e88f7", bubbles: false, fontSize: 15, fontFamily: "rounded", liquidGlassEnabled: true, saturation: 0.4, tint: 0xefd8a0)) }
        for key in ["plainBackground", "dark", "monochrome", "liquidGlassEnabled"] {
            XCTAssertEqual(themes.map { field($0, key) }, [.bool(false), .bool(true)], key)
        }
        XCTAssertEqual(themes.map { field($0, "fontFamily") }, [.string("system"), .string("rounded")])
        XCTAssertEqual(field(themes.last, "accent"), .string("#3e88f7"))
        XCTAssertEqual(field(themes.first, "filter"), .record(["saturation": .double(1), "tint": .null]))
        XCTAssertEqual(field(themes.last, "filter"), .record(["saturation": .double(0.4), "tint": .int(0xefd8a0)]))
        let locales = read(backend, .locale)
        XCTAssertEqual(field(locales.first, "language"), .string("en"))
        XCTAssertEqual(field(locales.first, "uses24h"), .bool(false))
        XCTAssertEqual(field(locales.first, "decimalSeparator"), .string(","))
        XCTAssertEqual(field(locales.first, "groupingSeparator"), .string(" "))
        XCTAssertEqual(read(backend, .me), [.null])
        let call = LoomCall { _, _ in }
        XCTAssertNil(LoomReadRequest(.playbackState, []))
        backend.perform(try XCTUnwrap(LoomActionRequest(.copy, ["13.6.283798 Beta", "Copied"])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.copy, ["plain"])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.share, ["https://t.me/telegram"])), call)
        XCTAssertEqual(copies, ["13.6.283798 Beta|Copied", "plain|"])
    }

    func testShareSlowModeUsesTheServerClock() {
        XCTAssertEqual(LoomShareSession.shareTimestamp(1_000, 120), 1_120)
        XCTAssertEqual(LoomShareSession.shareTimestamp(1_000, -30), 970)
    }

    func testShareSlowModeSkipsBoostersWhoRemovedRestrictions() {
        let group = TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
            accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0,
            participationStatus: .member, info: .group(.init(flags: [.slowModeEnabled])), flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        func blocker(required: Int32?, applied: Int32?) -> String? {
            let cached = CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied)
            return LoomShareSession.slowModeFailure([(group, cached)], unsentIds: [group.id], hasComment: true, timestamp: 0)?.blocker
        }
        XCTAssertNil(blocker(required: 2, applied: 2))
        XCTAssertEqual(blocker(required: 2, applied: 1), "pendingMessages")
        XCTAssertEqual(blocker(required: nil, applied: 2), "pendingMessages")
    }

    func testTheUpdaterReadsAndActsThroughTheHooks() throws {
        let backend = backend()
        let updates = read(backend, .update) { self.update.set(LoomAppUpdate(status: "downloading", downloadedBytes: 10, totalBytes: 40, version: "Version 13.7", text: "Fixed")) }
        XCTAssertEqual(updates.map { field($0, "status") }, [.string("checking"), .string("downloading")])
        XCTAssertEqual(field(updates.last, "totalBytes"), .int(40))
        XCTAssertEqual(field(updates.last, "version"), .string("Version 13.7"))
        for action in [LoomAppDataAction.checkUpdate, .downloadUpdate, .installUpdate] { backend.perform(try XCTUnwrap(LoomActionRequest(action, [])), LoomCall(send: { _, _ in })) }
        XCTAssertEqual(updateActions, [.checkUpdate, .downloadUpdate, .installUpdate])
        XCTAssertEqual(LoomAppDataAction.installUpdate.scope, .app)
        XCTAssertEqual(LoomAppDataRead.update.scope, .app)
    }

    func testHistoryAcceptsOnlyItsOwnDocumentCalls() throws {
        var events: [String] = []
        let backend = LoomMediaHistoryBackend(saved: true, observe: { update in
            update(["rows": [8]])
            return { events.append("stop") }
        }, dispatch: { request, _ in events.append(request.operation.rawValue) })
        let call = LoomCall(trust: .app) { _, _ in }
        backend.start(LoomReadRequest(.mediaPolls, [])!) { XCTAssertEqual($0.value, .null) }()
        let stop = backend.start(LoomReadRequest(.mediaSavedMessages, [])!) { XCTAssertEqual($0.value, ["rows": [8]]) }
        backend.perform(try XCTUnwrap(LoomActionRequest(.pollsVote, [8, [], true])), call)
        backend.perform(try XCTUnwrap(LoomActionRequest(.savedPage, ["older"])), call)
        stop()
        XCTAssertEqual(events, ["peerMediaSavedMessages.page", "stop"])
    }
}
