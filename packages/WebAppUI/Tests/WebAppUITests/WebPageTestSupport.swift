import AppAnalytics
import BuildConfig
import ColorPalette
import FeatureNavigation
import InAppSettings
import InputDataUI
@testable import LockdownMode
import LoomAppKit
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import XCTest
@testable import WebAppUI

final class WebTestSharedContext: SharedAccountContextProtocol {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }; var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    var appEncryptionValue: AppEncryptionParameters { fatalError() }; var hasActiveCall: Bool { false }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func isLite(_ key: LiteModeKey) -> Bool { false }; func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}; func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }; func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) {}
}

final class WebTestContext: AccountContextProtocol, LoomUIContextProviding {
    let testWindow: Window, loomUI: LoomUIEnvironment
    init(window: Window, loomUI: LoomUIEnvironment) { (testWindow, self.loomUI) = (window, loomUI) }
    let sharedContext = WebTestSharedContext(); let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true); let globalPeerHandler = Promise<ChatLocation?>(nil); let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var account: Account { fatalError() }; var hostWindow: PlatformWindow { testWindow }; var engine: TelegramEngine { fatalError() }; var bindings: AccountContextBindings { fatalError() }
    var peerId: PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)) }; var myPeer: Peer? { nil }; var isPremium: Bool { false }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isCurrent: Bool { true }; var isFrozen: Bool { false }; var debug: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var tonBalance: Int64 { 0 }; var isInGlobalSearch = false; var appConfiguration: AppConfiguration = .defaultValue; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }; var meUrlDisplayPrefix: String { "t.me/" }; var meUrlHost: String { "t.me" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }
    var contentSettings: ContentSettings { .default }; var contentConfig: ContentSettingsConfiguration = .default; var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }; var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    var isKeyWindow: Signal<Bool, NoError> { .single(true) }; var starsGiveawayOptions: Signal<[StarsTopUpOption], NoError> { .single([]) }; var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }; var globalLocationId: ChatLocation?; var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }; var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var temporaryPassword: String? { nil }; var premiumIsBlocked: Bool { false }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }; var starsContext: StarsContext { fatalError() }; var tonContext: StarsContext { fatalError() }; var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var webSessions: WebSessionsContext { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}; func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func isLite(_ key: LiteModeKey) -> Bool { false }
}

class WebPageTestCase: XCTestCase {
    private static let themeInstalled: Void = {
        Platform.current.application.setActivationPolicy(.accessory)
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 24, height: 24)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
    }()

    private(set) var window: Window!
    private(set) var context: WebTestContext!
    private(set) var webViews: HeadlessWebViews!
    private(set) var windows: HeadlessWindows!
    private(set) var opened: [String] = []
    private(set) var leavesApp: [Bool] = []
    private(set) var questions: [(text: String, answer: (Bool) -> Void)] = []
    private(set) var toasts: [String] = []
    private(set) var connect: ((@escaping (Value) -> Void) -> () -> Void)!
    private(set) var sent: [String] = []
    let bot = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(.random(in: 1_000_000_000 ... 2_000_000_000))), accessHash: nil, firstName: "Shop", lastName: nil, username: "shop_bot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    private var previous: PlatformServicing!
    private let suite = "WebPageTests-\(UUID().uuidString)"
    var linkKinds: [String: BrowserLinkKind] = [:]
    var view: HeadlessWebView { webViews.views.last! }

    override func setUp() {
        super.setUp()
        _ = Self.themeInstalled
        previous = Platform.current
        webViews = HeadlessWebViews()
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows, webViews: webViews))
        LockdownMode.defaults = UserDefaults(suiteName: suite)!
        window = Window(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        libraries.implementAction("ui.publish") { values, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.onPublish?(values.first ?? .null) }
        context = WebTestContext(window: window, loomUI: LoomUIEnvironment { [libraries] in
            var environment = LoomUIContext(theme: .light, localize: { $0 })
            environment.libraries = libraries
            return environment
        })
        libraries.implementAction("ui.done") { values, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.finish(values.first ?? .null) }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [unowned self] in window }))
        AppActions.register(.browserClassifyLink) { [unowned self] _, url in linkKinds[url] ?? .other }
        AppActions.register(.browserOpenLink) { [unowned self] _, input in opened.append(input.0); leavesApp.append(input.2) }
        LoomAsk.presentProvider = { [unowned self] _, spec, _, _, _, _, _, reply in
            let text = if case let .record(fields) = spec { fields["text"]?.text ?? "" } else { "" }
            questions.append((text, { reply(LoomAsk.answer(button: $0 ? "ok" : "cancel", checked: false)) }))
        }
        LoomToast.presentProvider = { [unowned self] request, _ in toasts.append(request.text); return nil }
    }

    override func tearDown() {
        let id = "\(bot.id.id._internalGetInt64Value())"
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.contains(id) }.forEach(UserDefaults.standard.removeObject)
        LoomAsk.presentProvider = nil
        LoomToast.presentProvider = nil
        AppActions.unregister(.browserClassifyLink)
        AppActions.unregister(.browserOpenLink)
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = .standard
        Platform.install(previous)
        LoomModals.closeAll(in: window)
        (opened, leavesApp, questions, toasts, linkKinds, connect, sent) = ([], [], [], [], [:], nil, [])
        super.tearDown()
    }

    func makeHooks() -> BrowserHooks {
        var hooks = BrowserHooks(makeSharePreviewMessage: { _, _, _, _ in fatalError() })
        hooks.webPage = { [unowned self] _, state, _ in
            connect = state
            return (key: "page", close: {}, biometry: { _ in .single(nil) }, setBiometry: { _, _ in }, attached: { _ in .single(false) }, button: { _, _ in .never() },
                    read: { _, key in .single("stored " + key) }, write: { _, _, _ in .complete() }, clear: { _ in .complete() }, canSend: { _ in .single(false) }, allow: { _ in .complete() },
                    blocked: { _ in .single(false) }, share: { _, _ in .single(true) }, invoke: { _, method, _ in method == "refused" ? .fail(.generic) : .single("{\"method\":\"\(method)\"}") }, send: { [unowned self] _, _, data in sent.append(data) }, enableSensitive: {})
        }
        return hooks
    }

    func link(_ unique: BrowserTabData.Unique = .url("page")) -> BrowserLinkManager {
        BrowserLinkManager(context: context, window: window, unique: unique, session: nil, analyticsOrigin: nil)
    }

    func message(_ name: String, _ data: String? = nil, from url: String?, isMainFrame: Bool = true) -> PlatformWebEvent {
        let origin = url.flatMap(URL.init(string:)).flatMap { PlatformWebOrigin(scheme: $0.scheme ?? "", host: $0.host ?? "", port: $0.port) }
        var fields = ["eventName": name]
        fields["eventData"] = data
        return .message(PlatformWebMessage(body: fields, isMainFrame: isMainFrame, origin: origin))
    }

    func request(_ url: String, isLink: Bool = false, isFromMainFrame: Bool = true, target: PlatformWebNavigationRequest.Target = .mainFrame) -> PlatformWebNavigationRequest {
        PlatformWebNavigationRequest(url: URL(string: url), isLink: isLink, isFromMainFrame: isFromMainFrame, target: target)
    }

    func answerModal(_ event: String, _ values: [Value] = []) throws {
        let modal = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
        _ = modal.screen.handle(event, values)
    }

    func decide(_ request: PlatformWebNavigationRequest) -> Bool? { view.ask(false) { .decide(request, $0) }.value }

    func lockdown(_ rules: [LockdownMode.Category: LockdownMode.Rule]) {
        LockdownMode.isEnabled = !rules.isEmpty
        for category in [LockdownMode.Category.links, .miniApps, .advancedWebFeatures, .riskyFiles] { LockdownMode.setRule(rules[category] ?? .allow, for: category) }
    }
}
