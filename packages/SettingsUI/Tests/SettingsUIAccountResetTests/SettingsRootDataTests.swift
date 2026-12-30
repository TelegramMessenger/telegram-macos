import AccountTestSupport
import BuildConfig
import ChatModeTypes
import ColorPalette
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import NetworkPrimitives
import PlatformServices
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import XCTest
@testable import SettingsUI

final class SettingsRootDataTests: XCTestCase {
    private let server = SilentServer()
    private var context: OfflineContext?
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-" + UUID().uuidString).path
    private let password = TwoStepVeriticationAccessConfiguration.set(hint: "", hasRecoveryEmail: false, hasSecureValues: true, pendingResetTimestamp: nil)

    override func tearDown() {
        OfflineAccount.removeAccountDirectory(URL(fileURLWithPath: root))
        super.tearDown()
    }

    func testLeavingSettingsEndsTheWaitForAPrivacySearchResult() throws {
        let context = try openContext(), data = SettingsRootData(context: context)
        let root = SettingsRootLoom(context: context, data: data)
        let catalog = (settingsSearchableItems(context: context) |> take(1) |> deliverOnMainQueue).start(next: { data.catalog = $0 })
        defer { catalog.dispose() }
        wait { !data.catalog.isEmpty }
        let lastSeen = try XCTUnwrap(data.catalog.first { $0.id == .privacy(2) })
        _ = try XCTUnwrap(lastSeen.load)
        var replied = false
        let call = LoomCall(token: LoomCallToken { _ in replied = true }, send: { _, _ in })
        SettingsAgentSearch.openResult(context: context, data: data, id: lastSeen.id.index, index: nil, call: call)
        XCTAssertFalse(replied)
        root.viewWillDisappear()
        wait { replied }
    }

    func testPrivacySettingsDoNotWaitForTheServerAfterARefresh() throws {
        let data = SettingsRootData(context: try openContext())
        data.start()
        data.refresh()
        var answered = false
        let disposable = (data.privacySettings |> take(1) |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { disposable.dispose() }
        wait { answered }
    }

    func testARefreshKeepsWhatIsKnownUntilTheServerAnswers() throws {
        let data = SettingsRootData(context: try openContext())
        server.days = 10
        var open: [SettingsRootSource] = [], reopened: [SettingsRootSource] = []
        data.start()
        let first = data.source.start(next: { open.append($0) })
        defer { first.dispose() }
        wait { open.last?.privacy != nil && open.last?.hasPassport == true }
        let privacy = try XCTUnwrap(open.last?.privacy), known = open.count - 1

        server.days = nil
        data.refresh()
        let second = data.source.start(next: { reopened.append($0) })
        defer { second.dispose() }
        wait { !reopened.isEmpty }
        for source in open[known...] + reopened {
            guard case let .privacy(initial, twoStep) = SettingsRootAction.resolve("privacy", source: source) else { return XCTFail("The Privacy page has to open") }
            XCTAssertEqual(initial, privacy)
            XCTAssertEqual(twoStep, password)
            XCTAssertTrue(source.hasPassport)
        }

        server.days = 20
        wait { open.last?.privacy?.accountRemovalTimeout == 20 * 86400 }
    }

    func testAChangeWinsOverAnOlderAnswerAndANewAnswerWinsOverTheChange() throws {
        let context = try openContext(), data = SettingsRootData(context: context)
        server.days = 10
        var values: [Int32] = []
        data.start()
        let disposable = (data.privacySettings |> deliverOnMainQueue).start(next: { if let value = $0 { values.append(value.accountRemovalTimeout / 86400) } })
        defer { disposable.dispose() }
        wait { values == [10] }

        server.days = nil
        data.refresh()
        data.updatePrivacySettings { $0.accountRemovalTimeout = 15 * 86400 }
        wait { values.last == 15 }
        server.days = 20
        var answered = false
        let later = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { later.dispose() }
        wait { answered }
        XCTAssertEqual(values, [10, 15])

        server.days = 30
        data.refresh()
        wait { values.last == 30 }
        XCTAssertEqual(values, [10, 15, 30])
    }

    func testTheCardsOfTheThemesShowThePicturesOfTheApp() throws {
        var asked: [String] = []
        let app = LoomClosureImageSource(prefix: "theme:") { asked.append($0); return nil }
        let thumbnails = LoomThemeThumbnails(context: try openContext(), presentation: theme, fallback: app)
        for name in ["theme:Icon_ThemePreview_Dino", "theme:Icon_ThemeBubble", "theme:Day"] {
            _ = thumbnails.loadImage(name, size: CGSize(width: 24, height: 24), scale: 2, update: { _, _ in })
        }
        XCTAssertEqual(asked, ["theme:Icon_ThemePreview_Dino", "theme:Icon_ThemeBubble"])
    }

    func testTheExampleChatsHaveTheirColorsBeforeThePictureOfTheThemeIsLoaded() throws {
        let card = try XCTUnwrap(AppearanceAssets(LoomScreenArguments(account: openContext())))
        card.thumbnails.thumbSource = .widget
        var shown: [Value] = []
        let stop = card.subscribe(.single((.defaultTheme, .defaultSettings, .init(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer())), .defaultSettings))) { if case let .record(fields) = $0 { shown.append(fields["previewPalette"] ?? .null) } }
        wait { !shown.isEmpty }
        stop()
        XCTAssertEqual(shown.first, themeThumbnailPalette(theme.colors))
    }

    func testAutoNightAnswersItsPageAndTheCardOfTheEmptyChat() throws {
        let context = try openContext(), previous = Platform.current, call = LoomCall(trust: .app) { _, _ in }
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
        Platform.install(Platform.headless())
        defer { Platform.install(previous) }
        let page = try XCTUnwrap(AutoNightThemesPage(LoomScreenArguments(account: context)))
        let card = try XCTUnwrap(AppearanceAssets(LoomScreenArguments(account: context)))
        var shown: LoomRecord = [:]
        let read = try XCTUnwrap(LoomReadRequest(.nightSchedule, []))
        XCTAssertEqual(read.operation.route, .scoped)
        let stop = try XCTUnwrap(page.observe(read, call, backend) { if case let .record(fields) = $0.value { shown = fields } })
        defer { stop() }
        XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.setNightHours, [22, 9])), call, backend))
        wait { shown["schedule"] == ["kind": "hours", "from": 22, "to": 9] }
        XCTAssertTrue(card.perform(try XCTUnwrap(LoomActionRequest(.setNightMode, ["system"])), call, backend))
        wait { shown["system"] == true && shown["schedule"] == .null }
        XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.setNightMode, ["sunrise"])), call, backend))
        wait {
            guard case let .record(sun)? = shown["sun"], let rise = sun["sunrise"]?.asInt, let set = sun["sunset"]?.asInt else { return false }
            return (43_200 ... 44_100).contains(set - rise)
        }
        var located: Result<Value, LoomCallError>?
        XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.locateNight, [])), LoomCall(token: LoomCallToken { located = $0 }) { _, _ in }, backend))
        wait { if case .failure = located { true } else { false } }
    }

    func testDoneSendsOnlyTheTitleAndLinkChangedInTheThemeEditor() throws {
        let context = try openContext(), backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "application/x-tgtheme-macos", size: 1, attributes: [], alternativeRepresentations: [])
        let cloud = TelegramTheme(id: 1, accessHash: 2, slug: "nightsea", emoticon: nil, title: "Night Sea", file: file, settings: nil, isCreator: true, isDefault: false, installCount: nil)
        let editor = LoomScreenArguments(account: context, native: ["theme": cloud, "initial": theme])
        let page = try XCTUnwrap(AppearanceThemeDraft(editor))
        func done(_ title: String, _ slug: String) throws {
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.updateTheme, [.string(title), .string(slug)])), LoomCall(trust: .app) { _, _ in }, backend))
        }
        var updates: [Data] { server.sent.filter { $0.starts(with: [0xcc, 0x0c, 0xf4, 0x2b]) } }

        try done("Night Sea", "nightsea")
        try done("Night Sea", "nightsky")
        wait { !updates.isEmpty }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(updates.map { $0[4] }, [1], "one update, with the link alone")
        XCTAssertNil(updates.first?.range(of: Data("Night Sea".utf8)))
    }

    func testANotificationToneFarOverTheLimitIsNotReadWholeInTheWindow() throws {
        let context = try openContext(), panels = StandInPanels(), previous = Platform.current
        let tone = URL(fileURLWithPath: root + "/tone.mp3")
        XCTAssertTrue(FileManager.default.createFile(atPath: tone.path, contents: nil))
        let file = try FileHandle(forWritingTo: tone)
        try file.truncate(atOffset: 1 << 31)
        try file.close()
        panels.answer = tone
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(previous) }
        let page = try XCTUnwrap(NotificationPage(LoomScreenArguments(account: context)))
        var replied = false, ticked = false
        let call = LoomCall(token: LoomCallToken { _ in replied = true }, send: { _, _ in }), start = Date()
        DispatchQueue.main.async { ticked = true }
        page.write(try XCTUnwrap(LoomWriteRequest(.uploadNotificationTone, [])), call: call)
        wait { ticked }
        let held = Date().timeIntervalSince(start)
        print("window held for \(held) s")
        XCTAssertLessThan(held, 0.3)
        wait { replied }
    }

    func testAChosenPaletteFileIsAppliedToTheThemeBeingEdited() throws {
        let context = try openContext(), panels = StandInPanels(), previous = Platform.current
        let file = URL(fileURLWithPath: root + "/night.palette")
        try theme.colors.toString.write(to: file, atomically: true, encoding: .utf8)
        panels.answer = file
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(previous) }
        let cloud = TelegramTheme(id: 1, accessHash: 0, slug: "mine", emoticon: nil, title: "Mine", file: nil, settings: nil, isCreator: true, isDefault: false, installCount: nil)
        let draft = try XCTUnwrap(AppearanceThemeDraft(LoomScreenArguments(account: context, native: ["theme": cloud, "initial": theme])))
        var replies: [String] = []
        draft.choosePalette(LoomCall(token: LoomCallToken { replies.append("\($0)") }, send: { _, _ in }))
        wait { !replies.isEmpty }
        XCTAssertTrue(replies[0].hasPrefix("success"), replies[0])
    }

    func testPickedPrivacyExceptionsKeepTheListedOrderAndLeaveOutUnknownPeers() throws {
        let chats = try PrivateChats(), ids = [3, 9, 3, 2].map { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)) }
        defer { chats.close() }
        let merged = try chats.value(chats.engine.mergePrivacyExceptionPeers([], picked: ids))
        XCTAssertEqual(merged.map(\.peer.id), [ids[0], ids[3]])
        XCTAssertEqual(try chats.value(chats.engine.mergePrivacyExceptionPeers(merged, picked: [ids[3], ids[0]])), merged)
    }

    func testAPickedColorStaysWhenTheGiftCatalogueChanges() throws {
        let context = try openContext(), engine = context.engine, call = LoomCall(trust: .app) { _, _ in }
        let me = TelegramUser(id: context.peerId, accessHash: nil, firstName: "Me", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        SelectColorHooks.makeGiftCards = { _, _ in NoGiftCards() }
        defer { SelectColorHooks.makeGiftCards = nil }
        let session = try XCTUnwrap(SelectColorSession(LoomScreenArguments(account: context, native: ["peer": EnginePeer(me)])))
        _ = engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([me.withUpdatedNameColor(.preset(.violet))]) { $1 } }.start()
        var shown: LoomRecord = [:]
        let stop = session.observe(try XCTUnwrap(LoomReadRequest(.profileColors, [])), call: call) { if case let .record(fields) = $0 { shown = fields } }
        defer { stop() }
        wait { shown["peerNameColor"] == "2" }

        guard case var .record(pick) = shown["selection"] else { return XCTFail("no selection") }
        pick["nameColor"] = "3"
        pick["profileColor"] = "5"
        pick["profileIcon"] = "11"
        pick["status"] = "emoji:8"
        pick["statusFile"] = "8"
        session.perform(try XCTUnwrap(LoomActionRequest(.selectColors, [.record(pick)])), call: call)
        XCTAssertEqual(shown["selection"], .record(pick))
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        let gift = StarGift.Gift(id: 1, title: "Desk Calendar", file: file, price: 100, convertStars: 50, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
        _ = engine.messages.debugApplySampleUpdates { $0.setPreferencesEntry(key: PreferencesKeys.starGifts(), value: EnginePreferencesEntry(StarGiftsList(items: [.generic(gift)], hashValue: 1))) }.start()
        wait { shown["collections"] != [] }
        XCTAssertEqual(shown["selection"], .record(pick))
    }

    private func openContext() throws -> OfflineContext {
        UITestBootstrap.install()
        let offline = try OfflineAccount.open(at: root, server: server), context = OfflineContext(offline.account, offline.manager)
        self.context = context
        return context
    }
}

private final class NoGiftCards: SelectColorGiftCards {
    let layers: LoomHostedLayerFactory = { _ in nil }
    let images: LoomImageSource = LoomClosureImageSource(prefix: "") { _ in nil }
    func reset() {}
    func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value { .null }
}

private final class SilentServer: OfflineServer {
    var days: UInt32? {
        didSet {
            guard let days else { return }
            waiting.forEach { answer($0, days) }
            waiting = []
        }
    }
    private var waiting: [NetworkEngineRequest] = []
    private(set) var sent: [Data] = []

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        DispatchQueue.main.async { [self] in
            sent.append(request.payload)
            if let days { answer(request, days) } else { waiting.append(request) }
        }
        return EmptyDisposable
    }

    private func answer(_ request: NetworkEngineRequest, _ days: UInt32) {
        let none: [UInt32] = [0x1cb5c415, 0], answers: [UInt32: [UInt32]] = [
            0x548a30f5: [0x957b50fb, 6, 0xd45ab096, 0, 0, 0, 0xd45ab096, 0x004a8537, 0], 0xdadbc950: [0x50a04e45] + none + none + none,
            0x08fc711d: [0xb8d0afdf, days], 0xeb2b4cf6: [0xfe41b34f, 0], 0x658b7188: [0x43b46b20, 0],
        ]
        guard let words = answers.first(where: { request.payload.starts(with: Self.bytes([$0.key])) })?.value, let result = request.parse(Self.bytes(words)) else { return }
        Queue.concurrentDefaultQueue().async {
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
    }

    private static func bytes(_ words: [UInt32]) -> Data { Data(words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }) }
}

final class OfflineContext: AccountContextProtocol, SharedAccountContextProtocol {
    let account: Account, accountManager: OfflineAccount.Manager, cancelGlobalSearch = ValuePromise<Bool>(false)
    lazy var engine = TelegramEngine(account: account)
    lazy var starsContext = engine.payments.peerStarsContext()
    lazy var tonContext = engine.payments.peerTonContext()
    lazy var activeSessionsContext = engine.privacy.activeSessions()
    lazy var webSessions = engine.privacy.webSessions()
    var contentConfig = ContentSettingsConfiguration.default, isInGlobalSearch = false, callStatusBarMenuItems: (() -> [ContextMenuItem])?
    init(_ account: Account, _ manager: OfflineAccount.Manager) { (self.account, accountManager) = (account, manager) }

    var sharedContext: OfflineContext { self }; var peerId: EnginePeer.Id { account.peerId }; var myPeer: EngineRawPeer? { nil }; let hostWindow: PlatformWindow = settingsTestWindow(); var bindings: AccountContextBindings { fatalError() }
    var isPremium: Bool { false }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isFrozen: Bool { false }; var debug: Bool { false }; var premiumIsBlocked: Bool { false }; var hasActiveCall: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var appConfiguration: AppConfiguration { .defaultValue }; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "" }; var meUrlDisplayPrefix: String { "" }; var meUrlHost: String { "" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }; var isKeyWindow: Signal<Bool, NoError> { .single(true) }
    var contentSettings: ContentSettings { .default }; var recentlyUserPeerIds: Signal<[EnginePeer.Id], NoError> { .single([]) }; var cloudThemeList: Signal<[TelegramTheme], NoError> { .single([]) }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }; var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }
    var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }; var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }; var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index) {}
    func addRecentlyUsedPeer(peerId: EnginePeer.Id) {}; func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}; func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
}

extension XCTestCase {
    func wait(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Nothing came in 10 seconds", file: file, line: line) }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }
}
