@testable import AppWiring
@testable import ChatExportUI
@testable import ChatListUI
import ChatModeTypes
import ColorPalette
@testable import DataUsageUI
@testable import FeatureScreensUI
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegramAPI
import LoomUI
@testable import OnDeviceSpeech
@testable import PeerInfoUI
import PollResultsUI
@testable import SettingsUI
@testable import StarsUI
import SwiftSignalKit
import TelegramApi
@_spi(Testing) @testable import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import TelegramEngineBackend

final class DataWiringTests: WiringTestCase {
    private let friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func person(_ flags: UserInfoFlags = [], bot: Bool = false) -> TelegramUser {
        TelegramUser(id: friend, accessHash: .personal(1), firstName: "Anna", lastName: "Lee", username: "anna", phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: bot ? 1200 : nil, verificationIconFileId: nil)
    }

    private func store(_ flags: UserInfoFlags, in context: WiredAccount) throws -> LoomRecord {
        let user = person(flags)
        var stored: EngineRawPeerView?
        _ = (context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([user], update: { _, updated in updated }) }
            |> map { switch $0 {} } |> then(context.engine.loomProfileView(peerId: user.id)) |> take(1) |> deliverOnMainQueue).start(next: { stored = $0 })
        waitUntil("The user is stored") { stored != nil }
        let record = LoomPeerRecords.record(try XCTUnwrap(stored), context)
        return try XCTUnwrap(record.flatMap { if case let .record(fields) = $0 { fields } else { nil } })
    }

    func testARecordOfAPersonHasEveryValueUnderItsName() throws {
        let context = try account(), record = try store(.isVerified, in: context)
        XCTAssertEqual(record["id"], .string(String(friend.toInt64())))
        XCTAssertEqual(record["title"], .string("Anna Lee"))
        XCTAssertEqual(record["username"], .string("anna"))
        guard case let .record(marks)? = record["nameMarks"] else { return XCTFail("Expected raw name marks") }
        XCTAssertEqual(marks["isVerified"], .bool(true))
        XCTAssertEqual(["user", "verified"].map { record[$0] }, [.bool(true), .bool(true)])
        XCTAssertEqual(["bot", "channel", "community", "fake", "group", "monoforum", "premium", "scam"].map { record[$0] }, Array(repeating: .bool(false), count: 8))
        XCTAssertEqual(record["paidStars"], .int(0))
        XCTAssertEqual(record["statusColor"], .string("secondary"))
        let scam = try store(.isScam, in: context)
        guard case let .record(scamMarks)? = scam["nameMarks"] else { return XCTFail("Expected raw name marks") }
        XCTAssertEqual(scamMarks["isScam"], .bool(true))
        XCTAssertEqual(["scam", "verified"].map { scam[$0] }, [.bool(true), .bool(false)])
    }

    func testTheDataOfTheAccountKnowsWhichChatsAreHidden() throws {
        let context = try account()
        var latest: LoomTelegramReadVisibility?
        let disposable = (context.hooks.visibility |> deliverOnMainQueue).start(next: { latest = $0 })
        defer { disposable.dispose() }
        waitUntil("Nothing is hidden at first") { latest?.isVisible(friend) == true }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { [friend] in $0.adding([friend]) }.start()
        waitUntil("The chat is hidden") { latest?.isVisible(friend) == false }
        XCTAssertEqual(latest?.hiddenPeerIds, [friend])
        XCTAssertEqual(latest?.allowsActivity(from: friend), false)
        XCTAssertEqual(latest?.isPrivate, false)
        XCTAssertEqual(latest?.isVisible(context.peerId), true)

        let space = HiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: [friend]).readVisibility
        XCTAssertTrue(space.isPrivate)
        XCTAssertTrue(space.isVisible(friend))
    }

    func testTheProfilePagesKeepAHiddenChatClosed() throws {
        let context = try account(), backend = LoomAppDataAccountBackend(engine: context.engine, hooks: context.hooks), key = Value.string(String(friend.toInt64())), page = PeerInfoRequests()
        var shown: [LoomAppDataRead: Value] = [:]
        let call = LoomCall(trust: .app, token: LoomCallToken { _ in }) { _, _ in }
        let reads: [(LoomAppDataRead, [Value])] = [(.historyVisibility, [key]), (.groupsInCommon, [key]), (.expandedPhoto, [key]), (.avatarVideo, [key]), (.onlineCounts, [key, "recent"]), (.recommendedBots, [key]), (.recommendedChannels, [key])]
        for (read, values) in reads { _ = page.observe(try XCTUnwrap(LoomReadRequest(read, values)), call, backend) { shown[read] = $0.value } }
        waitUntil("The open pages show the chat") { [.historyVisibility, .groupsInCommon].allSatisfy { (read: LoomAppDataRead) in shown[read].map { $0 != .null } == true } }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { [friend] in $0.adding([friend]) }.start()
        waitUntil("Hiding the chat clears the open pages") { shown.count == reads.count && shown.values.allSatisfy { $0 == .null } }
    }

    func testTheQuickSwitcherLeavesOutAChatOnceItIsHidden() throws {
        let context = try account(), page = try XCTUnwrap(DialogAvatars(LoomScreenArguments(account: context)))
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: context.hooks), call = LoomCall(trust: .app) { _, _ in }
        _ = try store([], in: context)
        context.addRecentlyUsedPeer(peerId: friend)
        var recent: [Value]?
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.discovery, ["", false])), call, backend) { if case let .record(answer) = $0.value { recent = answer["recent"]?.asList } }
        defer { stop?() }
        waitUntil("The recent chat is offered") { if case let .record(row) = recent?.first { row["title"] == "Anna Lee" } else { false } }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { [friend] in $0.adding([friend]) }.start()
        waitUntil("The hidden chat is gone") { recent == [] }
    }

    func testTheAffiliatePagesKeepAHiddenChatClosed() throws {
        let context = try account(), page = try XCTUnwrap(AffiliatePage(LoomScreenArguments(account: context))), friend = friend
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: context.hooks), call = LoomCall(trust: .app) { _, _ in }
        let source = try XCTUnwrap(LoomReadRequest(.starRefProgram, [.string(String(friend.toInt64()))])), programs = try XCTUnwrap(LoomReadRequest(.affiliatePrograms, [.string(String(friend.toInt64())), false]))
        let lists = { AffiliatePage.stores.values.compactMap(\.store).count }
        var answers: [Value] = [], late: [Value] = []
        let stops = [page.observe(source, call, backend) { answers.append($0.value) }, page.observe(programs, call, backend) { _ in }]
        defer { stops.forEach { $0?() } }
        waitUntil("The visible chat is answered and keeps its lists") { answers.last != nil && answers.last != .null && lists() == 1 }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { $0.adding([friend]) }.start()
        waitUntil("The chat hidden under an open page empties it") { answers.last == .null && lists() == 0 }
        _ = page.observe(programs, call, backend) { late.append($0.value) }
        waitUntil("A page opened for a hidden chat is empty") { late == [.null] }
        XCTAssertEqual(lists(), 0, "A hidden chat asks the server for nothing")
    }

    func testTheTranscriptionPageShowsEveryModelStateAndSendsEveryCommand() throws {
        let page = try XCTUnwrap(DataStoragePage(LoomScreenArguments(account: try account()))), call = LoomCall(trust: .app) { _, _ in }
        let states: [(SpeechModelState, String, Double)] = [(.notDownloaded, "notDownloaded", 0), (.downloading(0.25), "downloading", 0.25), (.paused(0.5), "paused", 0.5), (.downloaded, "downloaded", 1), (.updateAvailable, "updateAvailable", 0)]
        let languages = states.map { SpeechLanguageStatus(language: $0.1, modelLanguages: [], bytes: 1024, state: $0.0, modelDownloading: true, downloadGivenUp: false, variants: ["uz-Latn", "uz-Cyrl"]) }
        let speech = SpeechRecorder(SpeechSettingsSnapshot(available: true, autoDetect: false, enabledLanguages: ["en", "uz"], variants: ["uz": "uz-Latn"], liveText: true, localTranscriptionPremium: nil, localTranscriptionFree: false, languages: languages, hasDownloads: true))
        page.speech = speech
        var shown: Value?
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.speech, [])), call: call) { shown = $0 }
        defer { stop() }
        waitUntil("The models are described") { shown != nil }
        XCTAssertEqual(shown, ["ready": true, "available": true, "autoDetect": false, "enabledLanguages": ["en", "uz"], "picked": ["uz": "uz-Latn"], "liveText": true, "localTranscriptionPremium": .null, "localTranscriptionFree": false, "hasDownloads": true,
            "languages": .list(states.map { ["language": .string($0.1), "bytes": 1024, "state": .string($0.1), "progress": .double($0.2), "modelDownloading": true, "downloadGivenUp": false, "variants": ["uz-Latn", "uz-Cyrl"]] })])
        let commands: [(LoomAppDataAction, [Value])] = [(.refreshSpeech, []), (.setSpeechSelection, [false, ["en"]]), (.setSpeechVariant, ["uz", "uz-Cyrl"]), (.setSpeechLiveText, [false]),
                                                       (.setSpeechLocalTranscription, [true, false]), (.downloadSpeechModel, ["uz"]), (.pauseSpeechModel, ["en"]), (.deleteSpeechModels, [])]
        for (action, values) in commands { page.perform(try XCTUnwrap(LoomActionRequest(action, values)), call: call) }
        XCTAssertEqual(speech.sent, ["refresh", "select false en", "variant uz uz-Cyrl", "liveText false", "local true false", "download uz", "pause en", "delete"])
        for action in [LoomAppDataAction.downloadSpeechModel, .pauseSpeechModel] { XCTAssertNil(LoomActionRequest(action, ["../model"])) }
        XCTAssertEqual(DataStoragePage.networkUsage(since: 1_700_000_000, wifi: [("messages", .init(incoming: 10, outgoing: 20)), ("photos", .init(incoming: 3_000_000_000, outgoing: 0))]), [
            "ready": true, "since": 1_700_000_000, "items": [["id": "messages", "incoming": 10, "outgoing": 20], ["id": "photos", "incoming": 3_000_000_000, "outgoing": 0]],
        ])
    }

    func testAToneIsOneSoundFile() throws {
        let context = try account(), tone = try folder().appendingPathComponent("tone.m4a")
        var chosen: [String?] = []
        NotificationPage.chooseToneFile(for: context.window) { chosen.append($0) }
        waitUntil("A cancelled panel answers with nothing") { chosen == [nil] }
        panels.answer = tone
        NotificationPage.chooseToneFile(for: context.window) { chosen.append($0) }
        waitUntil("The chosen file is handed over") { chosen == [nil, tone.path] }
        XCTAssertEqual(panels.opened.map(\.allowedFileExtensions), [["mp3", "m4a"], ["mp3", "m4a"]])
        XCTAssertEqual(panels.opened.map(\.allowsMultipleSelection), [false, false])
        XCTAssertEqual(panels.opened.map(\.canChooseDirectories), [false, false])
    }

    func testTheNotificationPageAddsAnExceptionAndResetsAll() throws {
        let context = try account(), id = String(friend.toInt64())
        _ = try store([], in: context)
        let page = try XCTUnwrap(NotificationPage(LoomScreenArguments(account: context))), call = LoomCall(trust: .app) { _, _ in }
        var shown = LoomRecord([:]), chat = LoomRecord([:]), rules = LoomRecord([:])
        let stops = [page.observe(try XCTUnwrap(LoomReadRequest(.notificationCategory, ["privateChats"])), call: call) { if case let .record(values) = $0 { shown = values } },
                     page.observe(try XCTUnwrap(LoomReadRequest(.notificationException, [.string(id), "privateChats"])), call: call) { if case let .record(values) = $0 { chat = values } },
                     context.loomAppData.startScoped(try XCTUnwrap(LoomReadRequest(.chat, [.string(id)])), for: call) { if case let .record(values) = $0.value { rules = values } }]
        func listedPeers() -> [[Value?]]? { shown["exceptions"]?.asList?.map { if case let .record(row) = $0 { [row["id"], row["user"]] } else { [] } } }
        waitUntil("No chat has a rule of its own") { listedPeers() == [] }
        page.perform(try XCTUnwrap(LoomActionRequest(.toggleNotificationCategory, ["privateChats"])), call: call)
        waitUntil("A chat with no rule of its own follows the account") { listedPeers() == [] && chat["mute"] == "default" && rules["mutedUntil"] == .int(Int(Int32.max)) }
        page.perform(try XCTUnwrap(LoomActionRequest(.toggleNotificationCategory, ["privateChats"])), call: call)
        waitUntil("Private chats are on again") { shown["enabled"] == true && rules["mutedUntil"] == 0 }
        page.perform(try XCTUnwrap(LoomActionRequest(.saveException, [.string(id), "privateChats", "off", "", ""])), call: call)
        page.perform(try XCTUnwrap(LoomActionRequest(.toggleNotificationCategory, ["privateChats"])), call: call)
        waitUntil("The chosen chat is listed, and private chats are off") { listedPeers() == [[.string(id), ["firstName": "Anna", "lastName": "Lee", "phone": .null, "anonymous": false]]] && chat["mute"] == "muted" && shown["enabled"] == false }
        page.perform(try XCTUnwrap(LoomActionRequest(.resetNotifications, [])), call: call)
        waitUntil("Nothing is left after the reset") { listedPeers() == [] && chat["mute"] == "default" && shown["enabled"] == true }
        stops.forEach { $0() }
    }

    func testTheProxyPagesAddChangeAndRemoveAServer() throws {
        let context = try account(), arguments = LoomScreenArguments(account: context), page = try XCTUnwrap(ProxyConnections(arguments)), offer = try XCTUnwrap(ProxyOffer(arguments))
        var settings: [Value?] = [], rows: [LoomRecord] = [], saved = 0
        let call = LoomCall(trust: .app) { name, _ in saved += name == "saved" ? 1 : 0 }
        func fields(_ value: Value) -> LoomRecord { if case let .record(fields) = value { fields } else { [:] } }
        let stops = [page.observe(try XCTUnwrap(LoomReadRequest(.proxySettings, [])), call: call) { value in settings = ["enabled", "calls"].map { fields(value)[$0] } },
                     page.observe(try XCTUnwrap(LoomReadRequest(.proxyServers, [])), call: call) { rows = fields($0)["saved"]?.asList?.map(fields) ?? [] }]
        defer { stops.forEach { $0() } }
        func perform(_ host: any LoomAppDataHost, _ action: LoomAppDataAction, _ values: [Value]) throws { host.perform(try XCTUnwrap(LoomActionRequest(action, values)), call: call) }
        func shows(_ ports: [Value], active: Value?) -> Bool { rows.map { $0["port"] } == ports && rows.first { $0["active"] == true }?["port"] == active }
        try perform(offer, .addProxy, [["kind": "socks5", "host": "127.0.0.1", "port": 1]])
        waitUntil("The server of a link is added and used") { shows([1], active: 1) && settings == [true, false] }
        for (old, port) in [(nil, "2"), (ProxyServerSettings(host: "127.0.0.1", port: 1, connection: .socks5(username: nil, password: nil)), "3")] as [(ProxyServerSettings?, String)] {
            let editor = try XCTUnwrap(ProxyEditorDraft(LoomScreenArguments(account: context, native: old.map { ["settings": $0] } ?? [:])))
            try perform(editor, .saveProxy, ["socks5", "127.0.0.1", .string(port), .null, false])
        }
        waitUntil("A new server is used, a changed one keeps its place") { shows([3, 2], active: 2) && saved == 2 }
        try perform(page, .connectProxy, [try XCTUnwrap(rows[0]["id"])])
        waitUntil("The chosen server is used") { shows([3, 2], active: 3) }
        try perform(page, .removeProxy, [try XCTUnwrap(rows[0]["id"])])
        try perform(page, .proxyForCalls, [true])
        waitUntil("Without the server in use the proxy is off") { shows([2], active: nil) && settings == [false, true] }
    }

    func testTheLanguagePageShowsAndChangesWhatIsStored() throws {
        let context = try account(), mirrored = DeviceSettings.rightToLeftInterfaceEnabled
        defer { DeviceSettings.rightToLeftInterfaceEnabled = mirrored }
        let pack = LocalizationInfo(languageCode: "custom", baseLanguageCode: nil, customPluralizationCode: nil, title: "Custom", localizedTitle: "My pack", isOfficial: false, totalStringCount: 1, translatedStringCount: 1, platformUrl: "")
        _ = context.engine.messages.debugApplySampleUpdates { $0.setPreferencesEntry(key: PreferencesKeys.localizationListState, value: EnginePreferencesEntry(LocalizationListState(availableOfficialLocalizations: [], availableSavedLocalizations: [pack]))) }.start()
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

    func testTheStorageOfOneChatIsAPageOfItsOwn() throws {
        let context = try account(), all = try XCTUnwrap(StorageUsagePage(LoomScreenArguments(account: context)))
        let chat: StorageUsagePage? = (LoomScreens.controller("storage.usage", context: context, native: ["peerId": friend, "parent": all]) as? LoomScreenController)?.host()
        XCTAssertFalse(try XCTUnwrap(chat) === all)
    }

    func testDataAndStorageAnswersFromTheSettingsOfTheAccount() throws {
        let context = try account(), backend = context.loomAppData, call = LoomCall(trust: .app) { _, _ in }
        let page = try XCTUnwrap(DataStoragePage(LoomScreenArguments(account: context)))
        var shown: [LoomAppDataRead: LoomRecord] = [:]
        func watch(_ read: LoomAppDataRead, _ values: [Value] = []) throws -> () -> Void {
            try XCTUnwrap(page.observe(try XCTUnwrap(LoomReadRequest(read, values)), call, backend) { if case let .record(record) = $0.value { shown[read] = record } })
        }
        func perform(_ action: LoomAppDataAction, _ values: [Value]) throws { XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(action, values)), call, backend)) }
        let stops = [try watch(.dataStorage), try watch(.downloadSettings, ["video"]), try watch(.storageExceptions)]
        defer { stops.forEach { $0() } }
        waitUntil("The defaults are shown") { shown[.dataStorage]?["resetEnabled"] == false && shown[.downloadSettings]?["groupChats"] == true }
        try perform(.toggleDownload, ["video", "groupChats"])
        try perform(.setDownloadSize, ["video", 5_242_880])
        waitUntil("Both pages follow the change") {
            shown[.dataStorage]?["video"] == ["privateChats": true, "groups": false, "channels": true, "fileSize": 5_242_880] && shown[.dataStorage]?["resetEnabled"] == true
                && shown[.downloadSettings]?["groupChats"] == false && shown[.downloadSettings]?["fileSize"] == 5_242_880
        }
        try perform(.resetAutoDownload, [])
        waitUntil("The defaults are back") { shown[.dataStorage]?["resetEnabled"] == false && shown[.downloadSettings]?["groupChats"] == true }

        _ = try store([], in: context)
        let id = Value.string(String(friend.toInt64()))
        func timeouts() -> [Value?]? { shown[.storageExceptions]?["items"]?.asList?.map { if case let .record(row) = $0 { row["timeout"] } else { nil } } }
        try perform(.addStorageExceptions, [.list([id])])
        waitUntil("The chat is kept forever") { timeouts() == [2_147_483_647] }
        try perform(.setStorageExceptionTimeout, [id, 604_800])
        waitUntil("The chat is kept for a week") { timeouts() == [604_800] }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { [friend] in $0.adding([friend]) }.start()
        waitUntil("A hidden chat isn't listed") { timeouts() == [] }
        _ = HiddenChatsStorage.update(engine: context.engine, userId: context.peerId) { [friend] in $0.removing([friend]) }.start()
        waitUntil("It keeps its period") { timeouts() == [604_800] }
        try perform(.removeStorageExceptions, [.list([id])])
        waitUntil("No chat is left") { timeouts() == [] }
    }

    func testYourOwnChatIsSavedMessagesInFoldersStorageAndExports() throws {
        let context = try account(), me = context.peerId, postbox = context.account.postbox, call = LoomCall(trust: .app) { _, _ in }, name = LoomPeerAvatars.savedLookNameProvider
        LoomPeerAvatars.savedLookNameProvider = { $0 == $1 ? "saved" : "peer" }
        defer { LoomPeerAvatars.savedLookNameProvider = name }
        let note = EngineTestStoreMessage(id: EngineMessage.Id(peerId: me, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_000_000,
                                flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: me, text: "note", attributes: [], media: [])
        var isStored = false, looks: [String: [Value?]] = [:], included = ChatListFilterIncludePeers()
        _ = (context.engine.messages.debugApplySampleUpdates { transaction in
            let seed = postbox.seedConfiguration.initializeChatListWithHole
            for (group, hole) in [(EnginePeerGroupId.root, seed.topLevel), (Namespaces.PeerGroup.archive, seed.groups)] {
                if let hole { transaction.replaceChatListHole(groupId: group, index: hole.index, hole: nil) }
            }
            transaction.updatePeersInternal([wiringUser(me, "Media", "Lab")]) { $1 }
            transaction.updatePeerChatListInclusion(me, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            _ = transaction.addMessages([note], location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: me, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        } |> deliverOnMainQueue).start(completed: { isStored = true })
        waitUntil("The chat is stored") { isStored }
        postbox.mediaBox.storageBox.add(reference: .init(peerId: me.toInt64(), messageNamespace: 0, messageId: 1), to: Data([1]), contentType: 1)
        postbox.mediaBox.storageBox.update(id: Data([1]), size: 100)
        included.setPeers([me])
        let filter = ChatListFilter.filter(id: 2, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [me], color: nil))
        let folder = try XCTUnwrap(FolderSettingsPage(LoomScreenArguments(account: context, native: ["environment": context, "filter": filter]))), storage = try XCTUnwrap(DataStoragePage(LoomScreenArguments(account: context)))
        let usage = try XCTUnwrap(StorageUsagePage(LoomScreenArguments(account: context, native: ["peerId": me])))
        func fields(_ value: Value?) -> LoomRecord { if case let .record(fields)? = value { fields } else { [:] } }
        func show(_ place: String, _ value: Value?) { looks[place] = [fields(value)["title"], fields(value)["avatar"]] }
        XCTAssertTrue(storage.perform(try XCTUnwrap(LoomActionRequest(.addStorageExceptions, [.list([.string(String(me.toInt64()))])])), call, context.loomAppData))
        let stops = [folder.observe(try XCTUnwrap(LoomReadRequest(.folderEditorState, [])), call: call) { value in ["includePeers", "excludePeers"].forEach { show($0, fields(value)[$0]?.asList?.first) } },
                     try XCTUnwrap(storage.observe(try XCTUnwrap(LoomReadRequest(.storageExceptions, [])), call, context.loomAppData) { show("exception", fields($0.value)["items"]?.asList?.first) }),
                     usage.observe(try XCTUnwrap(LoomReadRequest(.storageUsageScreen, [])), call: call) { show("usage", $0) }]
        defer { stops.forEach { $0() } }
        waitUntil("Every page shows the chat with its own name and picture") { looks.count == 4 && looks.values.allSatisfy { $0 == ["Saved Messages", "saved"] } }

        let exports = try self.folder().path
        func saved(_ file: String) -> String { (try? FileManager.default.subpathsOfDirectory(atPath: exports))?.first { $0.hasSuffix(file) }.flatMap { try? String(contentsOfFile: exports + "/" + $0, encoding: .utf8) } ?? "" }
        try XCTUnwrap(ChatExportScreen(LoomScreenArguments(account: context, native: ["peer": EnginePeer(wiringUser(me, "Media", "Lab"))]))).finish(["media": 0, "size": 0, "path": .string(exports)])
        defer { (runningExport.session as? ExportSession)?.cancel() }
        waitUntil("The chat has its own name, its messages have yours") { ["<title>Saved Messages", "Media Lab"].allSatisfy(saved("messages.html").contains) }
        let all = exportAllChatsToHtml(context: context, settings: FullExportSettings(sections: .personalChats, mediaTypes: [], sizeLimit: 0, path: exports, format: .json, encrypted: false, chatList: context.engine.loadAllChats())).start()
        defer { all.dispose() }
        waitUntil("So it is among all chats") { [#""name": "Saved Messages""#, "Media Lab"].allSatisfy(saved("result.json").contains) }
    }

    func testTheSwitchesOfThisDeviceShowWhatTheServerHas() throws {
        let server = PendingPageServer("uthorization"), context = try account(server: server), call = try call(from: context)
        let page = try XCTUnwrap(SessionsPage(LoomScreenArguments(account: context))), notifications = try XCTUnwrap(NotificationPage(LoomScreenArguments(account: context)))
        func listDevices() throws {
            waitUntil("The devices are asked for") { server.requestCount == 1 }
            let here = Api.Authorization.authorization(.init(flags: 1, hash: 0, deviceModel: "PC", platform: "Linux", systemVersion: "", apiId: 1, appName: "", appVersion: "", dateCreated: 0, dateActive: 0, ip: "", country: "", region: ""))
            try server.reply { Api.account.Authorizations.authorizations(.init(authorizationTtlDays: 1, authorizations: [here])).serialize($0, true) }
        }
        var takes: [Value?] = [], answers: [Value?] = []
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.session, ["0"])), call: call) { if case let .record(values) = $0 { takes = [values["secret"], values["calls"]] } }
        defer { stop() }
        try listDevices()
        waitUntil("This device takes secret chats and calls") { takes == [true, true] }
        for key in ["secretChats", "calls"] { notifications.perform(try XCTUnwrap(LoomActionRequest(.toggleNotification, [.string(key)])), call: call) }
        waitUntil("Both are off at once, and the server is told") { takes == [false, false] && server.requestCount == 2 }
        let second = server.pending.with { $0[1] }
        server.refuse("HASH_INVALID")
        waitUntil("The first refusal is said, the second answer is awaited") { notices == 1 && server.requestCount == 0 }
        _ = server.pending.modify { _ in [second] }
        server.refuse("HASH_INVALID")
        try listDevices()
        waitUntil("Both are on, as the server has them") { takes == [true, true] && notices == 2 }
        page.write(try XCTUnwrap(LoomWriteRequest(.setAcceptance, ["0", "secret", false])), call: call)
        waitUntil("The page shows the change at once") { takes == [false, true] }
        page.write(try XCTUnwrap(LoomWriteRequest(.terminateSession, ["8"])), call: try self.call(from: context, token: LoomCallToken { answers.append(try? $0.get()) }))
        waitUntil("A session that is not listed is refused") { answers == [nil] }
    }

    func testTheGiftsOfAProfileSetTheHeightOfTheirWindow() throws {
        let context = try account(), state: [String: Value] = ["peerId": .int(Int(context.peerId.toInt64())), "directoryId": -5]
        let page = try XCTUnwrap(LoomScreens.controller("peerinfo.media", context: context, state: state) as? LoomScreenController)
        let gifts = try XCTUnwrap(page.sectionControllerProvider?("-5")), box = LoomNavigationHost(page, context.window)
        XCTAssertTrue(page.sizingSection === gifts && page.barIsReal)
        box.hidesBarChrome = true
        page.navigationController = box
        withExtendedLifetime(box) { XCTAssertFalse(page.barIsReal) }
    }

    func testCopiedTextReachesThePasteboard() throws {
        let context = try account()
        copyPollText("An option", entities: [])
        XCTAssertEqual(pasteboard.string(forType: .string), "An option")
        AppData.copy("A link", toast: "", call: try call(from: context))
        XCTAssertEqual(pasteboard.string(forType: .string), "A link")
        XCTAssertEqual(toasts, [])
        AppData.copy("Another link", toast: "Copied", call: try call(from: context))
        XCTAssertEqual(pasteboard.string(forType: .string), "Another link")
        XCTAssertEqual(toasts, ["Copied"])
    }

    func testClearingAHistoryAsksTheLockdown() throws {
        restoreLockdown(.destructiveActions)
        let context = try account(), _ = try store([], in: context), write = try XCTUnwrap(LoomWriteRequest(.clearHistory, [.peerKey(friend), false]))
        let page = try XCTUnwrap(LoomScreens.configuration("settings.chatautodelete", account: context, state: [:])?.hosts.first as? any LoomPageBackend)
        var results: [Result<Value, LoomCallError>] = []
        let ask: () throws -> Void = { XCTAssertTrue(page.write(write, try self.call(from: context, token: LoomCallToken { results.append($0) }), context.loomAppData)) }
        LockdownMode.isEnabled = false; try ask()
        waitUntil("The history may be cleared") { results.count == 1 && (try? results.first?.get()) == .null }
        LockdownMode.isEnabled = true; LockdownMode.setRule(.never, for: .destructiveActions); try ask()
        waitUntil("The history stays") { results.count == 2 }
        guard case let .failure(error)? = results.last, error.value == "denied" else { return XCTFail("Expected a lockdown denial") }
    }

    func testTheTimerForExistingChatsAsksWhichOnes() throws {
        watch("share.modal")
        let server = PendingPageServer("messages.setHistoryTTL"), context = try account(server: server), _ = try store([], in: context)
        let page = try XCTUnwrap(LoomScreens.configuration("settings.autoremove", account: context, state: [:])?.hosts.first as? any LoomPageBackend)
        var replies: [Value?] = []
        XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.applyTimer, [86400])), try call(from: context, token: LoomCallToken { replies.append(try? $0.get()) }), context.loomAppData))
        waitUntil("The window for choosing chats opens") { !OpenedScreen.opened.isEmpty }
        let share: ShareObject = try XCTUnwrap(OpenedScreen.opened.first?.native("share"))
        XCTAssertEqual((share as? ShareAutoDeletionPicker)?.autoDeletionTimeout, 86400)
        XCTAssertTrue(OpenedScreen.opened.first?.account === context)
        XCTAssertTrue(share.possibilityPerformTo(person()))
        XCTAssertFalse(share.possibilityPerformTo(person(bot: true)))
        XCTAssertFalse(share.possibilityPerformTo(wiringUser(context.peerId, "Me")), "Saved Messages")
        XCTAssertFalse(share.possibilityPerformTo(wiringUser(repliesPeerId, "Replies")))
        XCTAssertEqual(replies, [])
        _ = share.perform(to: [friend], threadId: nil).start()
        waitUntil("The chosen chat is asked for") { server.pending.with { $0.map(\.payload) } == [Api.functions.messages.setHistoryTTL(peer: .inputPeerUser(.init(userId: 42, accessHash: 1)), period: 86400).1.makeData()] }
        XCTAssertEqual(replies, [])
        server.refuse("CHAT_ADMIN_REQUIRED")
        waitUntil("A timer that was refused is not applied") { replies == [false] && notices == 1 && share.successText.isEmpty }
    }

    func testASimilarBotHasItsNameAndItsUsers() throws {
        guard case let .record(bot) = PeerRecommendation.record(EnginePeer(person(bot: true)), subscribers: nil) else { return XCTFail("There is no record") }
        XCTAssertEqual(bot["id"], .string("42"))
        XCTAssertEqual(bot["title"], .string("Anna Lee"))
        XCTAssertEqual(bot["users"], .int(1200))
        guard case let .record(channel) = PeerRecommendation.record(EnginePeer(person()), subscribers: 7) else { return XCTFail("There is no record") }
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

    func testTheStartPageHasTheWallpaperOfTheSkin() {
        LoomSkinHost.wallpaper = (nil, LoomSkinWallpaper(colors: ["#0E1621"], rotation: 0, pattern: false, intensity: 50)); defer { LoomSkinHost.wallpaper = nil }
        let split = LoomSplit(frame: .zero); show(nightAccentPalette, bubbled: true)
        WindowAppearance(split: split, pages: navigation).applyTheme()
        XCTAssertEqual(split.wallpaper, .color(LoomTheme.rgb(0x0E1621)))
    }

    func testPlainGlassTakesTheBackgroundOfTheTheme() {
        show(darkPalette)
        let made = AppTheme.loomTheme(theme)
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, nil), made.colors["background"])
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, "dark"), darkPalette.background.cgColor)
        XCTAssertEqual(LoomGlassSetup.baseTint?(made, "light"), whitePalette.background.cgColor)
    }
}

private final class SpeechRecorder: SpeechControls {
    private let snapshot: SpeechSettingsSnapshot
    private(set) var sent: [String] = []
    init(_ snapshot: SpeechSettingsSnapshot) { self.snapshot = snapshot }
    func settings() -> Signal<SpeechSettingsSnapshot, NoError> { .single(snapshot) }
    func refresh() { sent.append("refresh") }
    func setSelection(autoDetect: Bool, languages: [String]) { sent.append("select \(autoDetect) \(languages.joined(separator: ","))") }
    func setVariant(language: String, code: String) { sent.append("variant \(language) \(code)") }
    func setTranscribesWhileRecording(_ value: Bool) { sent.append("liveText \(value)") }
    func setLocalTranscription(onDevice: Bool, isPremium: Bool) { sent.append("local \(onDevice) \(isPremium)") }
    func download(language: String) { sent.append("download \(language)") }
    func pause(language: String) { sent.append("pause \(language)") }
    func deleteModels() { sent.append("delete") }
}
