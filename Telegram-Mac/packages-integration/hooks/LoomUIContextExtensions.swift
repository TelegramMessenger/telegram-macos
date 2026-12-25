import TelegramLinks
import Strings
import MapKit
import PlatformServices; import PlatformMac
import AppAnalytics
import AuthUI
import CallsUI
import EntertainmentUI
import DataUsageUI
import QrStudioUI
import FeatureScreensUI
import HiddenChats
import LocalAgent
import AIAssistantUI
import ModelPreviewUI
import InlineStickerLayer
import ChatListUI
import ChatModeTypes
import ChatUI
import InputDataUI
import InputView
import ImageDecodeXPC
import LockdownDialogs
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import TelegramCallsCore
import TelegramCoreBackend
import UniqueGiftBackground
import LoomUI
import Foundation
import OnDeviceSpeech
import PeerInfoUI
import Postbox
import SettingsUI
import StarsUI
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import ThemeSettings
import WalletUI
import WebAppUI
import TelegramUtils

extension AccountContext {
    func telegramReadLibraries(grants: Set<TelegramReadPermission> = []) -> LoomLibraries {
        TelegramReadLibrary.make(backend: LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: LoomAppDataAccountHooks.visibility(account)), grants: grants)
    }

    func loomTelegramReadBackend(visibility: Signal<HiddenChatsVisibility, NoError>) -> LoomTelegramEngineReadBackend {
        LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: visibility |> map(\.readVisibility))
    }
}

extension AccountContext: AgentSettingsProviding {
    var agentSettings: AgentSettingsContext { loomAppData.agentSettings }
}

@available(macOS 10.15, *)
extension WalletApproval: @retroactive LoomWalletApproval {}
extension GiftResaleAssets: @retroactive LoomResaleAssets {}
@available(macOS 10.15, *)
extension WalletCollectibleAssets: @retroactive LoomCollectibleSlot {}
@available(macOS 10.15, *)
extension WalletTransferAuthorization: @retroactive LoomTransferReview {}
@available(macOS 10.15, *)
extension WalletSendSession: @retroactive LoomTransferDraft {}
@available(macOS 10.15, *)
extension WalletHomeLoomSession: @retroactive LoomWalletDashboard {}
@available(macOS 10.15, *) extension WalletKeyAccess: @retroactive LoomWalletKeyAccess {}
@available(macOS 10.15, *) extension WalletPhraseInput: @retroactive LoomWalletRecovery {}
@available(macOS 10.15, *)
extension WalletDestination: @retroactive LoomWalletDestination {}
extension GiftPresentation: @retroactive LoomGiftDetails {}
extension StarsScreenContext: @retroactive LoomBillingHost {}
extension Star_TransactionPurpose.GiftDetails: @retroactive LoomReceivedGift {}
extension StarReceipt: @retroactive LoomStarReceipt {}
extension GiftAlbumAssets: @retroactive LoomGiftAlbumHost {}
extension GiftOrder: @retroactive LoomGiftOrder {}
extension PaymentSheet: @retroactive LoomPaymentHost {}

extension AccountContext: LoomUIContextProviding, LoomWalletAccount {
    var loomUI: LoomUIEnvironment { telegramLoomUI }
    var loomImages: LoomImageSource? { pageImages { $0.register("map:", loader: loomMapSnapshot) } }
}

private func loomMapSnapshot(_ name: String, size: CGSize, scale _: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
    let parts = name.dropFirst("map:".count).split(separator: ":")
    let point = parts.first?.split(separator: ",").compactMap { Double($0) } ?? []
    guard point.count == 2, size.width > 0, size.height > 0 else { return nil }
    let options = MKMapSnapshotter.Options()
    options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: point[0], longitude: point[1]), span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
    options.size = size
    if parts.last == "thumbnail" {
        options.showsPointsOfInterest = false
    } else {
        options.showsBuildings = false
        if #available(macOS 10.14, *) { options.appearance = theme.colors.appearance.nsAppearance }
    }
    let snapshotter = MKMapSnapshotter(options: options)
    snapshotter.start(with: .global()) { result, _ in
        let image = result?.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        DispatchQueue.main.async { deliver(image, false) }
    }
    return { snapshotter.cancel() }
}

enum LoomAppDataInstall {
    private static var appBackend: LoomAppDataAppBackend?

    static func install(_ libraries: LoomLibraries) {
        LoomAppData.installTokenizer(libraries, settingsSearchWordTokens)
        AppData.install(libraries, transferAddress: normalizedWalletAddress, appendShortcut: LoomAppDataAIAssistant.appendShortcut, sidebarSymbol: AIAssistantLoomScreens.sidebarSymbol) { call, scope in
            switch scope {
            case .app:
                return app()
            case .account:
                return account(call)?.loomAppData
            case .mediaHistory:
                guard let view = call.origin as? LoomView else { return nil }
                let history: LoomMediaHistoryBackend? = LoomScreenController.owner(of: view)?.hostObject("mediaHistory")
                return history
            case .auth:
                return SignIn.data(for: call)
            }
        }
    }

    static func account(_ call: LoomCall) -> AccountContext? { AppCall.account(call) as? AccountContext }

    private static var appChannel: String {
        #if STABLE
        return "Stable"
        #elseif APP_STORE
        return "AppStore"
        #elseif ALPHA
        return "Alpha"
        #else
        return "Beta"
        #endif
    }

    private static func app() -> LoomAppDataAppBackend? {
        if let appBackend { return appBackend }
        guard let shared = appDelegate?.sharedApplicationContextValue?.sharedContext else { return nil }
        let backend = LoomAppDataAppBackend(accountManager: shared.accountManager, hooks: LoomAppDataAppHooks(
            theme: AppData.theme, locale: AppData.locale,
            info: { LoomAppInfo(name: appName, channel: appChannel, liquidGlass: System.liquidGlassAvailable) },
            copy: { AppData.copy($0, toast: $1, call: $2) }, liteModeChanged: AppData.liteModeChanged,
            update: loomAppUpdates(), updateAction: loomAppUpdateAction, features: AIAssistantService.shared.assistantTabVisibility |> map { assistantTab in
                #if STABLE || APP_STORE
                let plugins = false
                #else
                let plugins = true
                #endif
                return ["assistantTab": assistantTab, "plugins": plugins, "loomDeveloper": DeveloperLoomTools.showsInGeneralSettings]
            },
            sendKeyChanged: { Analytics.shared.send(AnalyticsEvents.settingsChange(.chatSendWith($0 == "cmd_enter" ? .cmdEnter : .enter))) },
            proxy: .init(ProxyLoomScreens.observe, ProxyLoomScreens.preview, ProxyLoomScreens.resolve, ProxyLoomScreens.edit, ProxyLoomScreens.check, ProxyLoomScreens.clear, ProxyLoomScreens.link, ProxyLoomScreens.draft, proxySettings(from:)),
            skins: (TelegramSkins.shared.observeCatalog, TelegramSkins.shared.choose, { TelegramSkins.shared.manage($1, id: $2, name: $3, context: account($0), window: AppCall.window($0)) }),
            speech: AppData.speech, speechCommand: AppData.speechCommand, passlocked: shared.isPasscodeLocked, lockdown: LockdownDialogsLoomScreens.settings { AppCall.window($0) },
            confirmSlider: LockdownDialogsLoomScreens.sliderHooks, passcodeMeasure: PasscodeLoomScreens.measure, modelViewer: ModelPreviewLoomScreens.perform
        ))
        appBackend = backend; return backend
    }
}

extension AccountContext {
    func makeLoomAppData() -> LoomAppDataAccountBackend {
        let account = self.account
        var hooks = LoomAppDataAccountHooks(wallet: self, visibility: LoomAppDataAccountHooks.visibility(account))
        hooks.connect(self)
        hooks.recommendation = PeerRecommendation.record
        hooks.joinConference = { [weak self] info, reference in
            if let self { CallsUI.joinConference(context: self, info: info, reference: reference) }
        }
        hooks.pickAutoremoveChats = { [weak self] timeout, apply in if let self { LoomScreens.present("share.modal", context: self, native: ["share": SettingsAutoremoveCallbackObject(self, currentValue: timeout, callback: apply)], window: self.window) } }
        hooks.walletProtection = PasscodeCredentialHooks.shared.walletProtection() |> map { $0.map { (enabled: $0.enabled, biometricsEnabled: $0.biometricsEnabled) } }
        hooks.toneTooLarge = { [weak self] size, _ in if let self { SettingsNotices.show("info", ["toneSize", .int(size)], context: self) } }
        hooks.notificationAuthorization = (AppActions.perform(.notificationAuthorizationStatus, self) ?? .single(.authorized)) |> map { String(describing: $0) }
        hooks.aiUI = ({ [weak self] c, e in if let self { AIAssistantLoomScreens.openAgentCreator(context: self, call: c, event: e) } }, { [weak self] c, e, n, m in if let self { AIAssistantLoomScreens.createGroup(context: self, call: c, event: e, name: n, members: m) } }, { [weak self] c, d in if let self { AIAssistantLoomScreens.pickChat(context: self, call: c, completion: d) } }, { [weak self] c, a, d in if let self { AIAssistantLoomScreens.pickEmoji(context: self, call: c, anchorId: a, completion: d) } }, { [weak self] l in if let self { DictatorReleaseLink.open?(self, l) } }, { [weak self] in if let self { AIAssistantLoomScreens.clearHistory(context: self) } }, { AIAssistantService.openHarness(connect: $0) }, AIAssistantLoomScreens.shortcutsBinding, AIAssistantLoomScreens.profileBinding, { [weak self] in self?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }, AIAssistantLoomScreens.saveAgentEditor, AIAssistantLoomScreens.sidebarBinding)
        hooks.passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        hooks.privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        hooks.privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        hooks.profile = .init(ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
        hooks.themeCatalog = AppearanceAssets.observe
        hooks.themeCommand = AppearanceAssets.perform
        hooks.previewTheme = AppearanceThemeDraft.observe
        hooks.applyTheme = AppearanceThemeDraft.apply
        hooks.nightThemes = { [weak self] data in self.map { LoomThemeThumbnails.catalog(data, context: $0) } ?? .complete() }
        hooks.nightTheme = LoomThemeThumbnails.preferredTheme
        hooks.solarTimes = nightSolarTimes
        hooks.nightModeChanged = nightModeChanged
        hooks.locateNight = locateNightSchedule
        hooks.settingsCatalog = { [weak self] recent in self.map { SettingsAgentSearch.catalog(context: $0, recent: recent) } ?? .complete() }
        hooks.openSetting = { [weak self] id, index, call in
            guard let self else { return call.reply() }
            SettingsAgentSearch.openResult(context: self, id: id, index: index, call: call)
        }
        hooks.clearRecentSettings = { [weak self] in self?.engine.clearRecentSettingsSearchItems() }
        hooks.themeDraft = { [manager = sharedContext.accountManager] call, title in
            if let title { return AppearanceThemeDraft.upload(call, title: title) }
            let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            let preview = SettingsHooks.shared.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
            return (nil, palette.toString, preview, { cloud in updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) } })
        }
        func binding<T: AnyObject, U>(_ name: String, _ read: @escaping (T) -> U) -> (LoomCall) -> U? { { ($0.host() ?? $0.ownerScreen?.hostObject(name) as T?).map(read) } }
        func media<T: AnyObject, U: AnyObject>(_ key: String, _ create: @escaping (T) -> U) -> (LoomCall) -> U? {
            { guard let screen = $0.ownerScreen, let source: T = screen.host() ?? screen.hostObject(key) else { return nil }
              return screen.hostObject(key + ".catalog") { create(source) } }
        }
        hooks.deposit = binding("giftDeposit", \WalletGiftDeposit.binding)
        hooks.createWallet = binding("walletKeyCreation", \WalletKeyCreation.authorize)
        hooks.walletIcons = binding("walletIcons", \WalletAppIcons.binding)
        hooks.walletCard = binding("walletCard", \WalletCardMedia.binding)
        hooks.signing = binding("walletSigning", \WalletSigning.binding)
        hooks.walletBalance = { [weak self] in
            guard #available(macOS 10.15, *), let wallet = self?.walletContext else { return .single(nil) }
            return refreshedWalletBalance(wallet)
        }
        hooks.choosePalette = AppearanceThemeDraft.choosePalette; hooks.messagePrivacy = MessageFeeExceptions.commit
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }
}

func makeStorySearchMapHost(coordinate: PlatformCoordinate, appearance: PlatformAppearance) -> LoomHostProvider? {
    guard let map = Platform.current.makePreviewMap(showsPitchControl: false, showsBuildings: false), let host = map.host as? LoomHost else { return nil }
    return StorySearchMap(map, host: host, coordinate: coordinate, appearance: appearance)
}

private final class StorySearchMap: LoomHostedControl {
    private let map: PlatformPreviewMap

    init(_ map: PlatformPreviewMap, host: LoomHost, coordinate: PlatformCoordinate, appearance: PlatformAppearance) {
        self.map = map
        super.init(host)
        map.host.frame = CGRect(x: 0, y: 0, width: 350, height: 200)
        map.setAppearance(isDark: appearance == .dark)
        map.focus(coordinate, span: 0.005, animated: false)
        map.setPin(PlatformMapPin(.icon(PlatformImage(TelegramThemeHooks.shared.darkAppearance().icons[.locationMapPin]))), at: coordinate)
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.setAccessibilityLabel(element.style.accessibilityLabel)
    }
}
