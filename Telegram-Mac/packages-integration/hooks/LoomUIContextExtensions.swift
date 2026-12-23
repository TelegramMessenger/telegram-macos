import Cocoa
import TelegramLinks
import FoundationUtils
import Strings
import MapKit
import PlatformServices
import ApiCredentials
import AppAnalytics
import AuthUI
import BusinessUI
import CallsUI
import ColorPalette
import EntertainmentUI
import DataUsageUI
import QrStudioUI
import PreviewSenderUI
import FeatureNavigation
import FeatureScreensUI
import HiddenChats
import LocalAgent
import AIAssistantUI
import ModelPreviewUI
import NewsUI
import InlineStickerLayer
import ChatListUI
import ChatModeTypes
import ChatUI
import InputDataUI
import InputView
import InviteLinksUI
import LocalAnimations
import ImageDecodeXPC
import LockdownDialogs
import LockdownMode
import LoomCore
import LoomAppKit; import Colors
import LoomTelegram
import LoomTelegramAPI
import TelegramCallsCore
import TelegramCoreBackend
import UniqueGiftBackground
import ImageCanvasUI
import LoomUI
import ObjcUtils
import OnDeviceSpeech
import PeerInfoUI
import PollResultsUI
import Postbox
import SceneEffects
import SettingsUI
import StarsUI
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import ThemeSettings
import WalletUI
import WebAppUI
import TelegramUtils

extension AccountContext {
    func telegramReadLibraries(grants: Set<TelegramReadPermission> = []) -> LoomLibraries {
        let visibility = HiddenChatsContext.context(for: account).visibility
        let backend = loomTelegramReadBackend(visibility: visibility)
        return TelegramReadLibrary.make(backend: backend, grants: grants)
    }

    func loomTelegramReadBackend(visibility: Signal<HiddenChatsVisibility, NoError>) -> LoomTelegramEngineReadBackend {
        LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: visibility |> map {
            LoomTelegramReadVisibility(hiddenPeerIds: $0.hiddenPeerIds, isPrivate: $0.isPrivate, isVisible: $0.isVisible)
        })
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
    var loomMedia: LoomNativeControlFactory? {
        return { [weak self] element, _ in
            guard let self else { return nil }
            return LoomMediaControl.make(element, context: self) ?? PremiumScene(element, environment: self.loomUI, account: self)
        }
    }

    var loomImages: LoomImageSource? {
        let pipeline = LoomMessageImages.pipeline(account: account, emoji: { [weak self] fileId in
            self?.inlinePacksContext.load(fileId: fileId) ?? .single(nil)
        })
        pipeline.inlineMediaFactory = { [weak self] id, size, tint in
            guard let self else { return nil }
            return LoomInlineImage.make(id, tint: tint) ?? LoomInlineLottie.make(id, size: size, tint: tint, context: self) ?? LoomInlineLottie.screenSticker(id, size: size, context: self)
        }
        pipeline.register("map:", loader: loomMapSnapshot)
        pipeline.register("qr:", loader: loomQrCode)
        return UniqueGiftLoomImages(context: self, fallback: LoomPeerAvatars.make(account: account, fallback: pipeline))
    }
}

private func loomQrCode(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
    let rest = name.dropFirst("qr:".count)
    guard let colon = rest.firstIndex(of: ":"), size.width > 0, size.height > 0 else { return nil }
    let text = String(rest[rest.index(after: colon)...])
    let cap = rest[..<colon] == "logo" ? theme.icons[.login_qr_cap] : theme.icons[.login_qr_empty_cap]
    deliver(QRCode.image(text, ink: dayClassicPalette.text, paper: dayClassicPalette.background, emblem: cap, side: size.width, scale: scale), true)
    return {}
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

private final class LoomInlineImage: LoomInlineMedia {
    let layer = CALayer()

    static func make(_ id: String, tint: CGColor) -> LoomInlineImage? {
        guard id.hasPrefix("image:"), let image = TelegramVectorIcons.named(String(id.dropFirst("image:".count))), image.size.width > 0 else { return nil }
        let content = image.precomposed(tint)
        let media = LoomInlineImage()
        media.layer.contents = content
        media.layer.contentsGravity = .center
        media.layer.contentsScale = CGFloat(content.width) / image.size.width
        return media
    }

    func setPlayable(_ playable: Bool) {}
}

private final class LoomInlineLottie: LoomInlineMedia {
    let layer: CALayer
    private var sticker: InlineStickerItemLayer?
    private var screenSticker: (fileId: Int64, size: CGSize)?
    private weak var context: AccountContext?
    private var playable = false

    private init(_ sticker: InlineStickerItemLayer, context: AccountContext) {
        self.layer = sticker
        self.sticker = sticker
        self.context = context
    }

    private init(fileId: Int64, size: CGSize, context: AccountContext) {
        self.layer = CALayer()
        self.screenSticker = (fileId, size)
        self.context = context
    }

    static func make(_ id: String, size: CGSize, tint: CGColor, context: AccountContext) -> LoomInlineLottie? {
        guard id.hasPrefix("lottie:"), size.width > 10 else { return nil }
        let parts = id.dropFirst("lottie:".count).split(separator: ":")
        guard let name = parts.first, let animation = LocalAnimatedSticker(rawValue: String(name)) else { return nil }
        let color = PlatformColor(tint)
        let file = animation.file
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: parts.dropFirst().contains("plain") ? nil : color), size: size, playPolicy: parts.dropFirst().contains("still") ? .framesCount(1) : parts.dropFirst().contains("once") ? .onceEnd : .loop, textColor: color)
        sticker.isPlayable = false
        return LoomInlineLottie(sticker, context: context)
    }

    static func screenSticker(_ id: String, size: CGSize, context: AccountContext) -> LoomInlineLottie? {
        guard let fileId = LoomStickerFiles.fileId(id), size.width > 0, size.height > 0 else { return nil }
        return LoomInlineLottie(fileId: fileId, size: size, context: context)
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable && context?.isLite(.emoji) == false
    }

    func hosted(in view: NSView?) {
        if sticker == nil, let pending = screenSticker, let view, let context, let file = LoomStickerFiles.owner(of: view)?.file(id: pending.fileId) {
            let created = InlineStickerItemLayer(account: context.account, file: file, size: pending.size)
            created.frame = CGRect(origin: .zero, size: pending.size)
            layer.addSublayer(created)
            sticker = created
            setPlayable(playable)
        }
        sticker?.superview = view
    }
}

extension LoomTheme {
    static func telegram(_ colors: ColorPalette, nextIcon: CGImage?, images extra: @escaping (String) -> CGImage? = { _ in nil }) -> LoomTheme {
        var cg = telegramColors(colors).mapValues(\.cgColor)
        LoomSkinThemeKeys.complete(&cg, dark: colors.isDark)
        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (18, "semibold"), "title": (15, "medium"), "title2": (14, "medium"), "headline": (13, "medium"),
            "body": (13, "regular"), "row": (14, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"),
            "caption": (11.5, "regular"), "footnote": (11, "regular"),
        ]
        return LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { name in
            name == "next" ? nextIcon : extra(name)
        })
    }

    static func telegramColors(_ colors: ColorPalette) -> [String: PlatformColor] {
        func system(_ color: PlatformSystemColor) -> PlatformColor { Platform.current.application.systemColor(color, appearance: colors.appearance) }
        return [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "muted": colors.listGrayText, "darkGrayText": colors.darkGrayText, "accent": colors.accent,
            "linkBubble_incoming": colors.linkBubble_incoming, "linkBubble_outgoing": colors.linkBubble_outgoing, "selectMessageBubble": colors.selectMessageBubble,
            "accentText": colors.underSelectedColor, "premiumAccent": premiumGradient[1], "background": colors.listBackground, "groupedBackground": colors.listBackground, "card": colors.background,
            "elevatedBackground": colors.elevatedBackground,
            "chatBadge": colors.badge, "chatBadgeMuted": colors.badgeMuted, "badgeOnAccent": colors.accent.sRGB.lightness > 0.8 ? .black : .white,
            "chatListBannerPress": colors.grayForeground.withAlphaComponent(0.1), "pickerSearch": colors.vibrant.blended(withFraction: 0.1, of: PlatformColor(0x000000)),
            "surface": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground, "progressTrack": colors.grayUI,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
            "grayIcon": colors.grayIcon, "accentIcon": colors.accentIcon, "indicator": colors.indicatorColor, "accentSelect": colors.accentSelect,
            "listSelection": colors.listSelectionBackground, "listSelectionText": colors.listSelectionText, "listSelectionGray": colors.listSelectionGrayText,
            "chatBadgeSelected": colors.hasSubtleListSelection ? colors.badge : colors.underSelectedColor, "chatBadgeSelectedText": colors.hasSubtleListSelection ? colors.background : colors.accentSelect, "chatBadgeMutedIcon": colors.parent.isMonochrome ? colors.text : colors.background,
            "chatHolderSelected": colors.hasSubtleListSelection ? colors.grayText.withAlphaComponent(0.15) : colors.underSelectedColor, "chatHolderSelectedText": colors.hasSubtleListSelection ? colors.grayText : colors.accentSelect,
            "chatTagSelected": colors.hasSubtleListSelection ? colors.grayForeground : colors.underSelectedColor, "chatTagSelectedText": colors.hasSubtleListSelection ? colors.text : colors.accentSelect,
            "chatPillSelected": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "chatPillSelectedText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accentSelect,
            "listSelectionBadge": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "listSelectionBadgeText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accent,
            "peerAvatarBlueTop": colors.peerAvatarBlueTop, "peerAvatarBlueBottom": colors.peerAvatarBlueBottom,
            "peerAvatarRedTop": colors.peerAvatarRedTop, "peerAvatarRedBottom": colors.peerAvatarRedBottom, "peerAvatarOrangeTop": colors.peerAvatarOrangeTop, "peerAvatarOrangeBottom": colors.peerAvatarOrangeBottom,
            "peerAvatarVioletTop": colors.peerAvatarVioletTop, "peerAvatarVioletBottom": colors.peerAvatarVioletBottom, "peerAvatarGreenTop": colors.peerAvatarGreenTop, "peerAvatarGreenBottom": colors.peerAvatarGreenBottom,
            "peerAvatarCyanTop": colors.peerAvatarCyanTop, "peerAvatarCyanBottom": colors.peerAvatarCyanBottom, "peerAvatarPinkTop": colors.peerAvatarPinkTop, "peerAvatarPinkBottom": colors.peerAvatarPinkBottom,
            "peerNameRed": colors.groupPeerNameRed, "peerNameOrange": colors.groupPeerNameOrange, "peerNameViolet": colors.groupPeerNameViolet, "peerNameGreen": colors.groupPeerNameGreen,
            "peerNameCyan": colors.groupPeerNameCyan, "peerNameLightBlue": colors.groupPeerNameLightBlue, "peerNameBlue": colors.groupPeerNameBlue,
            "premiumViolet": premiumGradient[1], "darkenedGreen": colors.greenUI.darker(), "surfaceDarker": colors.grayBackground.darker(), "cardLighter": colors.background.lighter(),
            "accentHighlight": colors.accent.highlighted, "avatarOrange": colors.peerAvatarOrangeBottom, "avatarViolet": colors.peerAvatarVioletBottom,
            "premiumGradientStart": premiumGradient[0], "premiumGradientEnd": premiumGradient[2],
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": PlatformColor(0xff9500), "purple": PlatformColor(0xaf52de), "pink": PlatformColor(0xff2d55),
            "indigo": PlatformColor(0x5856d6), "teal": PlatformColor(0x30b0c7), "yellow": PlatformColor(0xffcc00),
            "chartLightBlue": PlatformColor(0x5ac8fa), "chartBlue": PlatformColor(0x3478f6), "chartGreen": PlatformColor(0x34c759),
            "systemBlue": system(.blue), "systemTeal": system(.teal), "systemOrange": system(.orange),
            "systemYellow": system(.yellow),
        ]
    }

}

enum LoomAppDataInstall {
    private static var appBackend: LoomAppDataAppBackend?

    static func install(_ libraries: LoomLibraries) {
        LoomAppData.installTokenizer(libraries, settingsSearchWordTokens)
        LoomAppData.install(libraries, transferAddress: normalizedWalletAddress, qrMatrix: { QRCode.matrix($0, level: "Q", scale: System.backingScale) }, formatPhone: formatAccountPhone, linkRuns: { text in
            let executor = LinkHooks.shared.globalLinkExecutor()
            return textLinkRuns(in: text).map { run in
                let link = run.linked ? executor.resolveLink(LinkHooks.shared.externalLink(run.text, false)) : nil
                return ["text": .string(run.text), "link": link.map(Value.string) ?? .null]
            }
        }, fullDate: { stringForFullDate(timestamp: $0) }, listDate: { DateUtils.string(forMessageListDate: $0) }, formatDay: DateSelectorUtil.formatDay, shortTime: DateSelectorUtil.shortFormatTime, formatDistance: { stringForDistance(distance: $0) }, linkAddress: { EditImageCanvasLink(address: $0, title: "")?.url ?? "" }, detectExternalURL: { candidate in detectedTextLinks(in: candidate).first { $0.range == NSRange(location: 0, length: candidate.utf16.count) }?.text }, translationCatalog: { (Translate.normalizeLanguageCode(appAppearance.language.baseLanguageCode), Translate.codes.compactMap { entry in entry.code.first.map { c in (c, entry.language) } }, Set(Translate.supportedTranslationLanguages)) }, appendShortcut: LoomAppDataAIAssistant.appendShortcut, sidebarSymbol: AIAssistantLoomScreens.sidebarSymbol, newsPure: NewsLoomScreens.pure, backend: { call, scope in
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
                return (call.origin as? LoomView).flatMap { LoomScreenController.account(of: $0) as? LoomAppDataAuthBackend ?? LoomScreenController.owner(of: $0)?.host() }
            }
        })
    }

    private static func formatAccountPhone(_ number: String) -> String {
        guard let context = appDelegate?.currentContext else { return formatPhoneNumber(number) }
        return formatPhoneNumber(context: context, number: number)
    }

    static func account(_ call: LoomCall) -> AccountContext? {
        (call.origin as? NSView).flatMap { LoomScreenController.account(of: $0) as? AccountContext }
    }

    static func window(_ call: LoomCall) -> Window? {
        ((call.origin as? NSView)?.window as? Window) ?? account(call)?.window ?? (NSApp.keyWindow as? Window)
    }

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

    private static func hex(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
        let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
        return "#" + channels.map { String(format: "%02x", max(0, min(255, $0))) }.joined()
    }

    private static func lockdownState() -> Signal<LoomAppLockdown, NoError> {
        let current: () -> LoomAppLockdown = {
            (enabled: LockdownMode.isEnabled, categories: LockdownMode.Category.allCases.map { category in
                (id: category.rawValue, supported: category.supportedRules.map(\.rawValue), rule: LockdownMode.rule(for: category).rawValue, defaultRule: category.defaultRule.rawValue)
            })
        }
        return Signal { subscriber in
            subscriber.putNext(current())
            let observer = LockdownMode.observe { _ in subscriber.putNext(current()) }
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> runOn(.mainQueue())
    }

    private static func app() -> LoomAppDataAppBackend? {
        if let appBackend { return appBackend }
        guard let accountManager = appDelegate?.sharedApplicationContextValue?.sharedContext.accountManager else { return nil }
        let backend = LoomAppDataAppBackend(accountManager: accountManager, hooks: LoomAppDataAppHooks(
            theme: appearanceSignal |> map { appearance in
                let presentation = appearance.presentation
                return LoomAppTheme(dark: presentation.colors.isDark, plainBackground: presentation.controllerBackgroundMode == .plain, monochrome: presentation.colors.parent.isMonochrome, name: presentation.colors.name, accent: hex(presentation.colors.accent), bubbles: presentation.bubbled, fontSize: Double(presentation.fontSize), fontFamily: presentation.fonts.id, liquidGlassEnabled: System.liquidGlass,
                                    saturation: presentation.contentFilter.saturation, tint: presentation.contentFilter.tint.map { Int($0) })
            } |> distinctUntilChanged,
            locale: appearanceSignal |> map { appearance in
                let language = appearance.language
                let base = language.baseLanguageCode == language.languageCode ? "" : language.baseLanguageCode
                let hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
                return LoomAppLocale(language: language.languageCode, baseLanguage: base, rtl: Locale.characterDirection(forLanguage: language.languageCode) == .rightToLeft,
                                     region: Locale.current.regionCode ?? "", uses24h: !hours.contains("a"),
                                     decimalSeparator: Locale.current.decimalSeparator ?? ".", groupingSeparator: Locale.current.groupingSeparator ?? ",", dates: LoomDateSettings.value)
            } |> distinctUntilChanged,
            info: {
                let info = Bundle.main.infoDictionary
                return LoomAppInfo(name: appName,
                    version: (info?["CFBundleShortVersionString"]).map { String(describing: $0) } ?? "1",
                    build: (info?["CFBundleVersion"]).map { String(describing: $0) } ?? "0",
                    channel: appChannel, liquidGlass: System.liquidGlassAvailable)
            },
            copy: { text, toast, call in
                Platform.current.pasteboard.copy(text)
                if !toast.isEmpty, let window = window(call) { LoomAppUI.toast(toast, for: window) }
            },
            liteModeChanged: { delay(0.1, closure: { telegramUpdateTheme(theme.new(), animated: false) }) },
            update: loomAppUpdates(), updateAction: loomAppUpdateAction, features: AIAssistantService.shared.assistantTabVisibility |> map { assistantTab in
                #if STABLE || APP_STORE
                let plugins = false
                #else
                let plugins = true
                #endif
                return ["assistantTab": assistantTab, "plugins": plugins, "loomDeveloper": DeveloperLoomTools.showsInGeneralSettings]
            },
            sendKeyChanged: { Analytics.shared.send(AnalyticsEvents.settingsChange(.chatSendWith($0 == "cmd_enter" ? .cmdEnter : .enter))) },
            proxy: (ProxyLoomScreens.observe, ProxyLoomScreens.preview, ProxyLoomScreens.resolve, ProxyLoomScreens.edit,
                    ProxyLoomScreens.check, ProxyLoomScreens.clear, ProxyLoomScreens.link, ProxyLoomScreens.draft, proxySettings(from:)),
            skins: (TelegramSkins.shared.observeCatalog, TelegramSkins.shared.choose, { TelegramSkins.shared.manage($1, id: $2, name: $3, context: account($0), window: window($0)) }),
            speech: SpeechModels.shared.settings() |> map { snapshot in
                LoomAppSpeech(available: snapshot.available, autoDetect: snapshot.autoDetect, enabledLanguages: snapshot.enabledLanguages, variants: snapshot.variants,
                              liveText: snapshot.liveText, localTranscriptionPremium: snapshot.localTranscriptionPremium, localTranscriptionFree: snapshot.localTranscriptionFree,
                              languages: snapshot.languages.map { LoomAppSpeechLanguage(language: $0.language, bytes: $0.bytes, state: LoomAppSpeechLanguage.State($0.state),
                                                                                          modelDownloading: $0.modelDownloading, downloadGivenUp: $0.downloadGivenUp, variants: $0.variants) },
                              hasDownloads: snapshot.hasDownloads)
            },
            speechCommand: { command in
                let models = SpeechModels.shared
                switch command {
                case .refresh: models.refresh()
                case let .select(autoDetect, languages): models.setSelection(autoDetect: autoDetect, languages: languages)
                case let .variant(language, code): models.setVariant(language: language, code: code)
                case let .liveText(enabled): models.setTranscribesWhileRecording(enabled)
                case let .localTranscription(onDevice, isPremium): models.setLocalTranscription(onDevice: onDevice, isPremium: isPremium)
                case let .download(language): models.download(language: language)
                case let .pause(language): models.pause(language: language)
                case .deleteModels: models.deleteModels()
                }
            },
            devices: {
                guard let shared = appDelegate?.sharedApplicationContextValue?.sharedContext else { return .never() }
                return shared.devicesContext.signal |> map { devices in
                    func capture(_ device: PlatformCaptureInput) -> LoomCallDevices.Device {
                        .init(device.uniqueID, device.localizedName, connected: device.isConnected, suspended: device.isSuspended)
                    }
                    return LoomCallDevices(cameras: devices.camera.map(capture), inputs: devices.audioInput.map(capture),
                                           outputs: devices.audioOutput.map { .init($0.uniqueID, $0.localizedName) },
                                           defaultCamera: Platform.current.captureDevices.defaultCamera?.uniqueID,
                                           defaultInput: Platform.current.captureDevices.defaultMicrophone?.uniqueID)
                }
            },
            inputLevel: { id in
                Signal { subscriber in
                    guard let shared = appDelegate?.sharedApplicationContextValue?.sharedContext else { return EmptyDisposable }
                    let listener = MicroListenerContext(devices: shared.devicesContext, deviceUID: id)
                    listener.resume(onSpeaking: subscriber.putNext, always: true)
                    return ActionDisposable { listener.pause() }
                }
            },
            requestCallAccess: { _ = combineLatest(requestCameraPermission(), requestMicrophonePermission()).startStandalone() },
            passlocked: appDelegate?.passlock ?? .single(false), lockdown: lockdownState(),
            lockdownCommand: { command, call in
                switch command {
                case .enable:
                    LockdownMode.isEnabled = true
                    if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }
                case let .disable(title, text, ok):
                    guard let window = window(call) else { return }
                    confirmLockdownAction(for: window, title: title, information: text, action: ok, useLoomCaption: true) { confirmed in
                        if confirmed { LockdownMode.isEnabled = false }
                    }
                case let .setRule(id, ruleName):
                    guard let category = LockdownMode.Category(rawValue: id), let rule = LockdownMode.Rule(rawValue: ruleName) else { return }
                    LockdownMode.setRule(rule, for: category)
                    if category == .rareImageFormats && LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }
                }
            }, confirmSlider: LockdownDialogsLoomScreens.sliderHooks, passcodeMeasure: PasscodeLoomScreens.measure, modelViewer: ModelPreviewLoomScreens.perform
        ))
        appBackend = backend; return backend
    }
}

private let renamedDeviceModel = ValuePromise<String?>(nil, ignoreRepeated: true)

extension AccountContext {
    func makeLoomAppData() -> LoomAppDataAccountBackend {
        let account = self.account
        let discovery: LoomAppDataAccountHooks.Discovery = (
            recent: { [weak self] in self?.visibleRecentlyPeerUsed ?? [] },
            avatars: { [weak self] accounts, call in
                guard let self, let avatars = LoomPeerRecords.avatars(call, self) else { return }
                for (other, peer, _) in accounts { avatars.updateAccount(other, peer: peer) }
            },
            icon: { ForumUI.makeIconFile(title: $0, iconColor: $1, isGeneral: $2) }
        )
        var hooks = LoomAppDataAccountHooks(
            context: self,
            present: { [weak self] peers, call in self.flatMap { LoomPeerRecords.avatars(call, $0) }?.update(peers) },
            visibility: HiddenChatsContext.context(for: account).visibility |> map {
                LoomTelegramReadVisibility(hiddenPeerIds: $0.hiddenPeerIds, isPrivate: $0.isPrivate, isVisible: $0.isVisible)
            },
            openPeer: { [weak self] peerId, call in
                guard let self else { return }
                PeerInfoSession.push(navigation: call.ownerScreen?.navigationController ?? self.bindings.rootNavigation(), context: self, peerId: peerId, analyticsContext: call.ownerScreen?.analyticsContext)
            },
            openMessage: { [weak self] messageId, _ in
                guard let self else { return }
                navigateToChat(navigation: self.bindings.rootNavigation(), context: self, chatLocation: .peer(messageId.peerId), focusTarget: .init(messageId: messageId))
            },
            openURL: { [weak self] url, call in
                guard let self else { return }
                execute(inapp: inApp(for: url.nsstring, context: self, openInfo: { [weak self] peerId, toChat, messageId, initialAction in
                    guard let self else { return }
                    if toChat || messageId != nil || initialAction != nil {
                        navigateToChat(navigation: self.bindings.rootNavigation(), context: self, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction)
                    } else { PeerInfoSession.push(navigation: self.bindings.rootNavigation(), context: self, peerId: peerId) }
                }), window: (call.origin as? NSView)?.window as? Window)
            },
            share: { [weak self] url, call in
                guard let self, let modal = LoomScreens.modal("share.modal", context: self, state: ["link": .string(url)]) else { return }
                LoomScreens.present(modal, for: ((call.origin as? NSView)?.window as? Window) ?? self.window)
            },
            block: { [weak self] peerId, block, _ in self?.loomAppDataBlock(peerId, block: block) }
        )
        hooks.callEntry = CallsUI.CallHistory.entry
        hooks.redial = { [weak self] peer, message, conference in
            guard let self else { return .fail("failed") }
            return CallsUI.CallHistory.redial(context: self, peerId: peer, messageId: message, conference: conference)
        }
        hooks.newConference = { [weak self] create in
            if let self { showNewCallModal(context: self, create: create) }
        }
        hooks.recommendation = PeerRecommendation.record
        hooks.copyPollText = { text, entities in
            if !copyPollTextWithEmoji(text, entities: entities) { Platform.current.pasteboard.copy(text) }
        }
        hooks.callIdentities = GroupCallIdentity.records
        hooks.joinConference = { [weak self] info, reference in
            if let self { CallsUI.joinConference(context: self, info: info, reference: reference) }
        }
        hooks.makePollChart = {
            let charts = StatisticsLoomCharts()
            return { graph in
                guard let graph else { return charts.set("votes", .skeleton(seriesCount: 2)) }
                return charts.update("votes", graph: graph, type: .lines)
            }
        }
        hooks.callLogsDirectory = callLogsPath(account: account)
        hooks.openMiniApp = { [weak self] peer in guard let self else { return false }; BrowserStateContext.get(self).open(tab: .mainapp(bot: peer, source: .generic)); return true }
        hooks.languageCatalog = {
            appearanceSignal |> map { a in
                let lang = a.language, code = lang.primaryLanguage.languageCode
                return LoomLanguageCatalog(current: code, base: lang.baseLanguageCode, rtl: FastSettings.isRightToLeftLanguage([code, lang.baseLanguageCode, lang.pluralizationCode]), translations: Translate.codes.map { ($0.language, $0.code, $0.localizationKey) })
            }
        }
        hooks.sessionEnvironment = { combineLatest(appearanceSignal, renamedDeviceModel.get()) |> map { a, n in LoomSessionEnvironment(renamed: n, custom: ApiEnvironment.customDeviceModel, limit: ApiEnvironment.deviceModelMaxLength, monochrome: a.presentation.colors.parent.isMonochrome, language: a.language.languageCode) } }
        hooks.renameDevice = { [weak self] name, call in
            ApiEnvironment.customDeviceModel = name
            if let saved = ApiEnvironment.customDeviceModel ?? ApiEnvironment.systemDeviceModel { call.ownerScreen?.afterDisappear = { [weak self] in renamedDeviceModel.set(saved); self?.activeSessionsContext.loadMore() } }
        }
        hooks.pickAutoremoveChats = { [weak self] timeout, apply in if let self { LoomScreens.present("share.modal", context: self, native: ["share": SettingsAutoremoveCallbackObject(self, currentValue: timeout, callback: apply)], window: self.window) } }
        hooks.displayEntities = LoomInputRichText.displayRecords
        hooks.textEntities = { text, entities in LoomInputRichText.messageEntities(text, entities) }
        hooks.entityRecords = { entities, media in LoomInputRichText.records(entities, associatedMedia: media) }
        hooks.confirmClearHistory = { [weak self] peerId, _, done in
            guard let self else { return done(false) }
            let window = self.window, clear = L.peerInfo.confirmClear
            _ = (self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { confirmLockdownDestructiveAction(for: window, title: clear, information: $0?._asPeer().compactDisplayTitle ?? "", action: clear, completion: done) })
        }
        hooks.countryFlag = emojiFlagForISOCountryCode
        hooks.previewEmojiPack = { [weak self] ref, remove, confirm in
            if let self, let modal = stickerSetScreen(context: self, [.emoji(ref)], state: ["mode": remove ? "groupRemove" : "groupSet"], onResult: { if $0.isTruthy { confirm() } }) { LoomScreens.present(modal, for: self.window) }
        }
        hooks.createSupergroup = { [weak self] title, call, created in
            guard let self, let screen = call.ownerScreen else { return }
            let nav = self.bindings.rootNavigation(), holder = screen.hostObject("peers.createSupergroup") { MetaDisposable() }
            holder.set((createSupergroup(with: self, defaultText: title) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen, weak nav] id in if let id, let screen, nav?.previousController === screen { created(id) } }))
        }
        hooks.restrictGiftResaleToStars = { StarsHooks.shared.restrictGiftResaleToStars }
        hooks.walletProtection = PasscodeCredentialHooks.shared.walletProtection() |> map { $0.map { (enabled: $0.enabled, biometricsEnabled: $0.biometricsEnabled) } }; hooks.passcodeForm = PasscodeLoomScreens.form
        hooks.chooseToneFiles = { [weak self] _, done in
            guard let self else { return done([]) }
            FeatureFilePanelsHooks.filePanel(with: ["m4a"], allowMultiple: false, canChooseDirectories: false, for: self.window) { done($0 ?? []) }
        }
        hooks.toneTooLarge = { [weak self] size, _ in if let self { SettingsNotices.show("info", ["toneSize", .int(size)], context: self) } }
        hooks.playSound = { [weak self] resource in if let postbox = self?.account.postbox { SoundEffectPlay.play(postbox: postbox, resource: resource) } }
        hooks.soundToggled = { Analytics.shared.send(AnalyticsEvents.settingsChange(.notificationsSound($0 ? .enabled : .disabled))) }
        hooks.notificationAuthorization = (AppActions.perform(.notificationAuthorizationStatus, self) ?? .single(.authorized)) |> map { String(describing: $0) }
        hooks.messagePreview = { [account] in chatListPreviewText(account: account, for: $0).loomModel() }
        hooks.linkEntities = { text, entities in
            let length = text.length
            return LoomInputRichText.displayRecords(ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: [:])).messageTextEntities())
        }
        hooks.businessCategory = { BusinessChatPicker.category($0) }
        hooks.members = { [weak self] id, list, limit in
            guard let manager = self?.peerChannelMemberCategoriesContextsManager else { return .complete() }
            return Signal { subscriber in
                var control: PeerChannelMemberCategoryControl?
                var requested: Int?
                let updated: (ChannelMemberListState) -> Void = { state in
                    guard case let .ready(more) = state.loadingState else { return subscriber.putNext((state.list, true, false)) }
                    let fetch = more && state.list.count < limit && requested != state.list.count
                    subscriber.putNext((state.list, fetch, more))
                    guard fetch else { return }
                    requested = state.list.count
                    Queue.mainQueue().async { manager.loadMore(peerId: id, control: control) }
                }
                let (subscription, handle) = switch list {
                case .admins: manager.admins(peerId: id, updated: updated)
                case let .banned(query): query.isEmpty ? manager.banned(peerId: id, updated: updated) : manager.restrictedAndBanned(peerId: id, searchQuery: query, updated: updated)
                case .restricted: manager.restricted(peerId: id, updated: updated)
                }
                control = handle
                return ActionDisposable { control = nil; subscription.dispose() }
            }
        }
        hooks.channelAdminHost = { [weak self] in self.map(ChannelAdminLoomScreens.host) }; hooks.foldersHost = { [weak self] in self.map(SidebarLoomScreens.host) }; hooks.wallpapersHost = { [weak self] in self.map(FeatureLoomScreens.wallpapersHost) }; hooks.giveawayHost = { [weak self] in self.map(BoostLoomScreens.giveawayHost) }; hooks.audioPlaylistHost = { [weak self] in self.map(FeatureLoomScreens.audioPlaylistHost) }
        hooks.channelMembers = { [weak self] id, call in
            guard let self, let screen = call.ownerScreen else { return .complete() }
            let mgr = self.peerChannelMemberCategoriesContextsManager, box = screen.hostObject("peers.channelMembers.map") { Atomic<[PeerId: RenderedChannelParticipant]>(value: [:]) }, ctrl = screen.hostObject("peers.channelMembers.ctrl") { Atomic<PeerChannelMemberCategoryControl?>(value: nil) }
            return Signal { sub in
                let c = Promise<[RenderedChannelParticipant]?>(nil), r = Promise<[RenderedChannelParticipant]?>(nil)
                let (d1, _) = mgr.contacts(peerId: id, updated: { c.set(.single($0.list)) }), (d2, h) = mgr.recent(peerId: id, updated: { r.set(.single($0.list)) })
                _ = ctrl.swap(h)
                let d3 = combineLatest(c.get(), r.get()).start(next: { c, r in if let c, let r { _ = box.modify { var m = $0; for p in c + r { m[p.peer.id] = p }; return m } }; sub.putNext((c, r)) })
                return ActionDisposable { _ = ctrl.swap(nil); d1.dispose(); d2.dispose(); d3.dispose() }
            }
        }
        hooks.analytics = { [weak self] call in
            guard let self else { return { nil } }
            let origin = Analytics.shared.captureContext(engine: self.engine, peerId: self.peerId, inherited: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext())
            return { origin.beginPresentation() }
        }
        hooks.newsSettings = NewsLoomScreens.settingsBinding; hooks.newsFeed = NewsLoomScreens.feedBinding; hooks.aiUI = ({ [weak self] c, e in if let self { AIAssistantLoomScreens.openAgentCreator(context: self, call: c, event: e) } }, { [weak self] c, e, n, m in if let self { AIAssistantLoomScreens.createGroup(context: self, call: c, event: e, name: n, members: m) } }, { [weak self] c, d in if let self { AIAssistantLoomScreens.pickChat(context: self, call: c, completion: d) } }, { [weak self] c, a, d in if let self { AIAssistantLoomScreens.pickEmoji(context: self, call: c, anchorId: a, completion: d) } }, { [weak self] l in if let self { DictatorReleaseLink.open?(self, l) } }, { [weak self] in if let self { AIAssistantLoomScreens.clearHistory(context: self) } }, { AIAssistantService.openHarness(connect: $0) }, AIAssistantLoomScreens.shortcutsBinding, AIAssistantLoomScreens.profileBinding, { [weak self] in self?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }, AIAssistantLoomScreens.saveAgentEditor, AIAssistantLoomScreens.sidebarBinding)
        hooks.passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        hooks.privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        hooks.privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        hooks.profile = (ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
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
        hooks.hiddenPhrase = { [account] call, phrase, repeated, change, reply in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase" else { return reply("unavailable") }
            updateHiddenSpacePhrase(account: account, phrase: phrase, repeated: repeated, change: change, reply: reply)
        }
        hooks.deleteHiddenSpace = { [account] call in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase", HiddenChatsContext.context(for: account).isPrivate else { return }
            HiddenChatsEntry.shared.deleteCurrentSpace?(account)
        }
        hooks.themeDraft = { [manager = sharedContext.accountManager] call, title in
            if let title { return AppearanceThemeDraft.upload(call, title: title) }
            let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            let preview = SettingsHooks.shared.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
            return (nil, palette.toString, preview, { cloud in updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) } })
        }
        hooks.savedDialogs = {
            let dialogs = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: account.peerId), location: .Initial(0, nil), filter: nil, account: account)
            return combineLatest(dialogs, HiddenChatsContext.context(for: account).visibility) |> deliverOnPrepareQueue
            |> map { update, visibility in (visibility.apply(to: update.list), visibility.isPrivate, ChatListRowItem.dialogClock) }
        }
        hooks.dialogFields = { [weak self] item in
            guard let self else { return [:] }
            return ChatListRowItem.dialogFields(peer: item.renderedPeer.peer?._asPeer(), peerId: item.renderedPeer.peerId, messages: item.messages.map { $0._asMessage() },
                                                renderedPeer: item.renderedPeer, pinned: item.chatListIndex.pinningIndex != nil, muted: item.isMuted, context: self)
        }
        func binding<T: AnyObject, U>(_ name: String, _ read: @escaping (T) -> U) -> (LoomCall) -> U? { { ($0.host() ?? $0.ownerScreen?.hostObject(name) as T?).map(read) } }
        func media<T: AnyObject, U: AnyObject>(_ key: String, _ create: @escaping (T) -> U) -> (LoomCall) -> U? {
            { guard let screen = $0.ownerScreen, let source: T = screen.host() ?? screen.hostObject(key) else { return nil }
              return screen.hostObject(key + ".catalog") { create(source) } }
        }
        let keywords: LoomEmojiWindow.Keywords = { [weak sharedContext, engine] query, complete in
            sharedContext.map { $0.inputSource.searchEmoji(postbox: account.postbox, engine: engine, sharedContext: $0, query: query, completeMatch: complete, checkPrediction: false) } ?? .single([])
        }
        hooks.attachments = AttachmentComposer.draft
        hooks.artwork = media("shareArtwork") { [diceCache] (surface: QrCard.Session) in LoomShareArtwork(surface.artwork, diceCache.animatedEmojies) }
        hooks.stickerBrowser = media("stickerGrid") { (picker: StickerGridMedia) in LoomStickerBrowser(picker.grid, picker.media, keywords) }
        hooks.stickerSets = media("stickerMedia") { (picker: StickerSetMedia) in LoomStickerSets(picker.binding) }
        hooks.emojiWindow = media("emojiWindow") { (picker: EmojiesLoomSession) in LoomEmojiWindow(picker.binding, keywords) }
        hooks.emojiCatalog = media("emojiMedia") { (picker: EmojiMedia) in LoomEmojiCatalog(picker.inputs, picker.actions, keywords) }
        hooks.gifMedia = binding("pickerMedia", \PickerMediaSession.binding)
        hooks.downloads = binding("downloads") { (source: DownloadResources) in (source.entries, source.query, source.bind, { $0.file }, source.attributes, source.status, source.perform) }
        hooks.communityDialogs = binding("communityDialogs") { (d: CommunityDialogs) in (d.id, d.feed, d.previous, d.cache, d.message, d.peer, { d.admin }, d.remember, { ChatListRowItem.dialogClock }) }
        hooks.starInvoice = binding("starInvoice") { (order: StarInvoice) in (order.source, order.fields, order.subscription, order.load, order.merchant, order.bind, order.pay) }
        hooks.premiumOrder = binding("premiumGift") { (order: PremiumGiftOrder) in (order.recipients, order.offers, order.begin, order.finish, order.checkout, order.purchase) }
        hooks.chatThemes = binding("themes.chat") { (assets: ChatThemeAssets) in assets.binding(LoomAppDataAccountBackend.chatThemeId) }
        hooks.moderation = binding("messages.moderation", \GroupMessageSelection.binding)
        hooks.composeRich = binding("messages.composeRich") { (draft: RichMessageDraft) in draft.generate }
        hooks.paidReaction = binding("paidReaction", \PaidReactionTarget.binding)
        hooks.deposit = binding("giftDeposit", \WalletGiftDeposit.binding)
        hooks.crafting = binding("giftCraft", \GiftCraftMedia.binding)
        hooks.giftCatalog = binding("giftCatalog", \GiftCatalogAssets.binding)
        hooks.giftSale = binding("giftSale", \GiftSaleRequest.listing)
        hooks.bid = binding("giftBid") { [weak self] (request: GiftBidRequest) in
            (request.auction, request.gift, request.invoice, request.purchase, request.failure, { [weak self] in self?.starsContext.load(force: true) }, appearanceSignal |> map { [weak self] _ in self?.myPeer })
        }
        hooks.createWallet = binding("walletKeyCreation", \WalletKeyCreation.authorize)
        hooks.walletIcons = binding("walletIcons", \WalletAppIcons.binding)
        hooks.walletCard = binding("walletCard", \WalletCardMedia.binding)
        hooks.signing = binding("walletSigning", \WalletSigning.binding)
        hooks.walletBalance = { [weak self] in
            guard #available(macOS 10.15, *), let wallet = self?.walletContext else { return .single(nil) }
            return refreshedWalletBalance(wallet)
        }
        hooks.shipping = binding("shipping", \CheckoutShippingRequest.binding)
        hooks.tokenize = { card, call in
            guard let provider: CheckoutCardProvider = call.ownerScreen?.hostObject("cardProvider") else { return call.fail("failed") }
            let analytics = call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()
            call.complete(analytics.preservingPresentation(provider.tokenize(card)), value: { $0 }, error: CheckoutCardProvider.failure)
        }
        hooks.discovery = discovery
        hooks.sharedFolder = binding("sharedFolder") { (scope: SharedFolderBinding) in
            var slug: String?, updates: ChatFolderUpdates?, filter: ChatListFilter?
            switch scope.content {
            case let .join(value, _): slug = value
            case let .joinChats(value, _, current): updates = value; filter = current
            case let .remove(current, _, _), let .sharedLinks(current, _): filter = current
            }
            return (scope.peers, slug, updates, filter, scope.managesLinks, scope.changes.get(), scope.link, scope.change, scope.limits, { ChatListUI.peerCanBeSharedInFolder($0) })
        }
        hooks.folderLink = binding("folderLink") { (link: FolderLinkBinding) in
            (link.id, link.link, link.included, link.exposed, { ChatListUI.peerCanBeSharedInFolder($0) }, { (link.saved, link.deleted) = ($0, $0 == nil) })
        }
        hooks.giftCard = { [weak self] call in self.flatMap { GiftCardsLoom.profileCard(images: call.ownerScreen?.images, context: $0) } }
        hooks.savedChatChanged = { [weak self] action, peerId in
            guard let self else { return }
            if action == .unhideSaved {
                let hidden = HiddenChatsContext.context(for: self.account)
                guard hidden.current.privatePeerIds?.contains(peerId) == true else { return }
                _ = hidden.unhide([peerId]).startStandalone()
            } else if action == .deleteSaved { AppActions.perform(.chatCloseDeletedSavedChat, self, peerId.toInt64()) }
        }
        hooks.selectAuction = { auction, call in (call.ownerScreen?.hostObject("giftUpgrade") as GiftUpgradePreview?)?.select(auction) }
        hooks.prepareUpgrade = { id, attributes, call in (call.ownerScreen?.hostObject("giftUpgrade") as GiftUpgradePreview?).map { $0.id == id && $0.prepare(attributes) } ?? false }
        hooks.canSend = { $0.canSendMessage($1, threadData: $2) }
        hooks.refreshSelection = { [weak self] in self?.updateGlobalPeer() }
        hooks.chartData = { let d = try StatisticsLoomCharts.data($0); return LoomAppDataChartData(x: d.x, series: d.series) }
        hooks.messageText = { pullText(from: $0).string as String }
        hooks.presentImages = { [account] images, call in
            guard let screen = call.ownerScreen else { return }
            let media = LoomMediaImages.attached(to: screen, current: screen.images, install: { screen.images = $0 })
            media.update(images.webFiles.mapValues { photo in LoomMediaImages.Item(media: photo, dimensions: photo.dimensions?.size) { starsWebPhoto(account: account, photo: photo, scale: $0) } })
            media.update(images.items.mapValues { reference in
                var cacheMedia = reference.media
                if cacheMedia.imageId == MediaId(namespace: 0, id: 0), let resource = cacheMedia.representations.first?.resource {
                    let cacheId = MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(bitPattern: resource.id.stringRepresentation.persistentHashValue))
                    cacheMedia = TelegramMediaImage(imageId: cacheId, representations: cacheMedia.representations, immediateThumbnailData: cacheMedia.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                }
                return LoomMediaImages.Item(media: cacheMedia, dimensions: nil, signal: { chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: $0, small: true) })
            })
            if !images.photos.isEmpty { media.update(images.photos.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.representations.last?.dimensions.size) { chatMessagePhoto(account: account, imageReference: ref, scale: $0) } }) }
            if !images.files.isEmpty { media.update(images.files.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.dimensions?.size) { chatMessageVideo(account: account, fileReference: ref, scale: $0) } }) }
            if !images.secretItems.isEmpty { media.update(images.secretItems.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.representations.last?.dimensions.size) { chatSecretPhoto(account: account, imageReference: ref, scale: $0) } }) }
            if !images.secretFiles.isEmpty { media.update(images.secretFiles.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.dimensions?.size ?? ref.media.previewRepresentations.last?.dimensions.size) { chatSecretMessageVideo(account: account, fileReference: ref, scale: $0) } }) }
        }
        hooks.peerPhotos = { [weak self] id in self.map { peerPhotos(context: $0, peerId: id) } ?? .single([]) }; hooks.presentAvatarVideo = { [account] video, call in guard let screen = call.ownerScreen else { return }; LoomMediaPlayerLayer.attach(source: video.source, resourceId: video.resource.id.stringRepresentation, makePlayer: { let ref: MediaResourceReference = PeerReference(video.peer).map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource); let p = MediaPlayer(postbox: account.postbox, userLocation: .peer(video.peer.id), userContentType: .avatar, reference: ref, streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true); p.actionAtEnd = .loop(nil); if let ts = video.startTimestamp { p.seek(timestamp: ts) }; return p }, to: screen, current: screen.layers) { screen.layers = $0 } }
        hooks.openStarTransaction = { [weak self] peerId, peer, tx, id, fromElement, call in guard let self, let modal = LoomScreens.modal("stars.transaction", context: self, state: ["fromPeerId": .string(String(peerId.toInt64()))], native: ["peer": peer as Any, "transaction": tx]) else { return }; let view = call.origin as? LoomView; LoomScreens.present(modal, for: (view?.window as? Window) ?? self.window, source: fromElement ? (view.map { .element(id, in: $0) } ?? .automatic) : .automatic) }
        hooks.storageUsageHost = { [weak self] in self.map(DataUsageLoomScreens.storageUsageHost) }
        hooks.communityPreview = { [weak self] m, count, peer in guard let self else { return .null }; return chatListPreviewText(account: self.account, for: m, messagesCount: count, renderedPeer: EngineRenderedPeer(peer: peer), isPremium: self.isPremium).trimmed().loomModel(icons: true) }
        hooks.pickPeerPhoto = { [weak self] peerId, call, progress, done, failed in
            guard let self else { return EmptyDisposable }; let d = MetaDisposable(), picked = call.ownerScreen.map { s -> LoomPickedImages in if let p = s.images as? LoomPickedImages { return p }; let p = LoomPickedImages(fallback: s.images); s.images = p; return p }
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: self.window) { [weak self] paths in
                guard let self, let path = paths?.first else { return }; let prep = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { $0.map { (putToTemp(image: $0, compress: true) |> map(Optional.some) |> then(.single(nil))) |> take(1) } ?? .single(nil) }
                d.set((prep |> deliverOnMainQueue).start(next: { [weak self] temp in
                    guard let self, let temp else { if let temp { removeFile(at: temp) }; return failed() }
                    let url = URL(fileURLWithPath: temp)
                    isolatedEditorImage(contentsOf: url) { [weak self] image in
                        guard let self, let image else { removeFile(at: temp); return failed() }
                        LoomScreens.open("avatar.editimage", context: self, state: ["avatar": true], native: ["url": url, "image": image], style: .alert, onClose: { removeFile(at: temp) }) { [weak self] result in
                            guard let self, let url = result.fileURL else { return }
                            var key: String?; let clean = { if let k = key { picked?.remove(k); key = nil } }
                            let up = (isolatedImageSignal(url) |> deliverOnMainQueue |> map { img -> TelegramMediaResource in key = img.map { picked?.add($0) } ?? nil; progress(0, key); return LocalFileReferenceMediaResource(localFilePath: url.path, randomId: arc4random64()) } |> castError(UploadPeerPhotoError.self) |> mapToSignal { self.engine.peers.updatePeerPhoto(peerId: peerId, photo: self.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource($0)), mapResourceToAvatarSizes: { mapResourceToAvatarSizes(engine: self.engine, resource: $0, representations: $1) }) })
                            d.set((up |> deliverOnMainQueue).start(next: { if case let .progress(p) = $0 { progress(Double(p), key) } else { clean(); done() } }, error: { _ in clean(); failed() }, completed: { clean(); done() }))
                        }
                    }
                }))
            }; return d
        }
        hooks.choosePalette = AppearanceThemeDraft.choosePalette; hooks.messagePrivacy = MessageFeeExceptions.commit
        hooks.loginWidget = binding("loginWidget") { [weak self] (target: LoginWidgetBinding) in
            let data = target.data
            return (data.subject, data.bot._asPeer(), data.userIdHint, { [weak self] in self?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }, { accounts, event, selected, call in
                guard let view = call.origin as? LoomView else { return }
                let items = accounts.map { account, peer, _ -> ContextMenuItem in
                    let id = String(account.id.int64), item = makeAccountMenuItem(AccountWithInfo(account: account, peer: peer))
                    (item.handler, item.state) = ({ call.send(event, [.string(id)]) }, id == selected ? .on : .off)
                    return item
                }
                view.showMenu(items, event: Platform.current.input.nativeEvent.flatMap { $0.window === view.window && $0.type == .leftMouseUp ? $0 : nil })
            })
        }
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }

    private func loomAppDataBlock(_ peerId: PeerId, block: Bool) {
        let context = self
        _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
            guard let peer else { return }
            var target = peer.id
            if case let .secretChat(chat) = peer { target = chat.regularPeerId }
            guard block else {
                _ = context.blockedPeersContext.remove(peerId: target).start()
                return
            }
            LoomAppUI.ask(L.peerInfo.blockText(peer._asPeer().displayTitle), title: L.peerInfo.blockHeader, ok: L.peerInfo.blockOK, for: context.window) { answer in
                guard answer.ok else { return }
                _ = pendingToast(context.blockedPeersContext.add(peerId: target) |> deliverOnMainQueue, for: context.window).start(error: { _ in
                    LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                })
            }
        })
    }
}

private extension LoomAppSpeechLanguage.State {
    init(_ state: SpeechModelState) {
        switch state {
        case .notDownloaded: self = .notDownloaded
        case let .downloading(progress): self = .downloading(progress)
        case let .paused(progress): self = .paused(progress)
        case .downloaded: self = .downloaded
        case .updateAvailable: self = .updateAvailable
        }
    }
}

func makeStorySearchMapHost(coordinate: PlatformCoordinate, appearance: NSAppearance?) -> LoomHostProvider {
    StorySearchMap(coordinate: coordinate, appearance: appearance)
}

private final class StorySearchMap: NSObject, LoomHostProvider, MKMapViewDelegate {
    private let map = MKMapView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
    private let pin: MacMapPin

    var nativeHost: LoomHost { map }

    init(coordinate: PlatformCoordinate, appearance: NSAppearance?) {
        pin = MacMapPin(PlatformMapPin(.icon(PlatformImage(TelegramThemeHooks.shared.darkAppearance().icons[.locationMapPin]))), at: coordinate)
        super.init()
        map.appearance = appearance
        map.showsBuildings = false
        map.showsUserLocation = true
        map.showsZoomControls = true
        map.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.reuseIdentifier)
        map.setRegion(MKCoordinateRegion(center: pin.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)), animated: false)
        map.delegate = self
        map.addAnnotation(pin)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.setAccessibilityLabel(element.style.accessibilityLabel)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation === pin else { return nil }
        return mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.reuseIdentifier, for: annotation)
    }
}
