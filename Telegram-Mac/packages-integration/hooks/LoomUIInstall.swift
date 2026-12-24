import Postbox
import TelegramUtils
import TelegramMedia
import SwiftSignalKit
import LoomAppKit; import PlatformLoom; import Colors; import FoundationUtils; import ImageDecodeXPC
import TelegramTheme
import ColorPalette
import LoomCompilerXPC
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import Loom2D
import Loom3D
import LoomAudio
import ModelPreviewCore
import SceneEffects
import TelegramCoreBackend
import InputDataUI
import TelegramCore
import LocalAnimations
import InlineStickerLayer
import InputTextView
import InputView
import AIAssistantUI
import ChatListUI
import HiddenChats
import PasscodeCore
import WalletUI
import DataUsageUI
import NewsUI
import PremiumUI

private var loomScreenOverrides: URL? {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty {
        return URL(fileURLWithPath: directory, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Screens")
    #else
    var flavour = Bundle.main.infoDictionary?["TGLoomFlavour"] as? String ?? "app"
    if flavour.isEmpty || !flavour.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { flavour = "app" }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Customizations", isDirectory: true).appendingPathComponent(flavour, isDirectory: true)
    #endif
}

private var loomRequiresSignedOverrides: Bool {
    #if DEBUG
    return ProcessInfo.processInfo.environment["TG_LOOM_SIGNED_OVERRIDES"] == "1"
    #else
    return true
    #endif
}

private var loomOverrideTrust: LoomTrust {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty { return .app }
    #endif
    return .user
}

private let loomOverrideSigner = LoomOverrideSigner {
    guard #available(macOS 10.15, *), let group = try? PasscodeEnvironment.shared.sharedAccessGroup() else { return nil }
    let key = readDatabaseDeviceKey(service: PasscodeKeychainScope.service("org.telegram.loom.override-key.v1"), account: "overrides", accessGroup: group, create: true, keychain: .system())
    return key.status == .available ? key.key : nil
}

extension RadialDustProgram: LoomSnapshotProgram {}
typealias RadialDustView = LoomSnapshotTransition<RadialDustProgram>

private let interfaceDirectionDisposable = MetaDisposable()

func installInterfaceDirection() {
    #if DEBUG
    let forced = ProcessInfo.processInfo.environment["TG_RTL_INTERFACE"].map { $0 == "1" }
    #else
    let forced: Bool? = nil
    #endif
    let signal = combineLatest(queue: .mainQueue(), languageSignal, FastSettings.rightToLeftInterfaceEnabledSignal)
    interfaceDirectionDisposable.set(signal.start(next: { language, enabled in
        let codes = [language.primaryLanguage.languageCode, language.baseLanguageCode, language.pluralizationCode]
        applyInterfaceDirection(forced ?? (enabled && FastSettings.isRightToLeftLanguage(codes)))
    }))
}

func applyInterfaceDirection(_ rightToLeft: Bool) {
    guard LoomView.interfaceRightToLeft != rightToLeft else { return }
    LoomView.setInterfaceRightToLeft(rightToLeft)
    Window.trafficLightsOnRight = rightToLeft
    NSApp?.windows.forEach { markNeedsLayout($0.contentView) }
}

private func markNeedsLayout(_ view: NSView?) {
    guard let view else { return }
    view.needsLayout = true
    view.subviews.forEach(markNeedsLayout)
}

func installLoomHostFonts() {
    func install(_ fonts: LoomFontFamily) {
        LoomTextMetrics.setHostFonts { size, weight in fonts.font(size, weight: weight) }
    }
    install(presentation.fonts)
    _ = presentationThemeSignal.start(next: { install($0.fonts) })
}

func installLoomEngines() {
    installLoomHostFonts()
    menuIconFrames.registerNames(Platform.current.application.registerNativeImage)
    LoomImageNames.named = TelegramVectorIcons.bundledNamed
    LoomSkinHost.bundledIcons = bundledIconsContext
    InlineStickerLayerHooks.install(InlineStickerLayerHooks(loomTheme: { telegramLoomUI.refreshTheme().theme }))
    TelegramPeerAvatars.resolver = { account, peerIds in
        combineLatest(TelegramEngine(account: account).data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })), HiddenChatsContext.context(for: account).visibility)
        |> map { peers, visibility in peerIds.compactMap { id in id == account.peerId || visibility.allowsActivity(from: id) ? peers[id]??._asPeer() : nil } }
    }
    TelegramPeerAvatars.install()
    LoomPeerAvatars.inlineAvatarProvider = { TelegramInlinePeerAvatar(account: $0, peer: $1, side: $2) }
    LoomScreenController.defaultLayers = .init(claims: { $0.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) }, make: { element, screen in
        guard let context = screen.account as? AccountContext else { return nil }
        return LoomEmojiStatusLayer.make(element, avatars: screen.images as? LoomPeerLookup, context: context)
    })
    LoomShaders.allowsDocumentPrograms = false
    installLoomAppMenu()
    installLoomSandboxNatives()
    LoomModalView.installWindowEscapeHandler = { window, handleEscape in
        guard let window = window as? Window else { return nil }
        let owner = NSObject()
        window.set(escape: { _ in handleEscape(); return .invoked }, with: owner, priority: .modal)
        return { [weak window] in window?.removeAllHandlers(for: owner) }
    }
    LoomModalView.isExternalOverlayRoot = LoomDocumentModal.isOverlayRoot
    LoomGlassWaves.enabled = { System.liquidGlass }
    LoomModalView.floatsAboveModals = { $0 is LoomFloatingAboveModals || $0.identifier?.rawValue == "floatingAboveModals" }
    LoomModalView.resolveWindowTarget = { window in
        guard let window = window as? Window else { return nil }
        let redirected = LoomModalView.windowRedirect?(window) as? Window ?? window
        let nativeOverlay = ModalOverlayPresentation.resolve(for: redirected)
        let target = nativeOverlay?.window ?? redirected
        let overlay = nativeOverlay.map {
            LoomModalOverlayPresentation.adopt(window: $0.window, main: $0.mainWindow, source: $0.hostWindow, retaining: $0, observeClosing: $0.observeClosing)
        }
        return .init(window: target, parent: LoomModalView.parentViewRedirect?(target), inset: target.modalInset, overlay: overlay)
    }
    Loom2D.install()
    Loom3D.install()
    LoomAudio.install()
    Loom3D.modelLoader = { name, completion in
        guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { completion(nil); return }
        let ext = (name as NSString).pathExtension.lowercased()
        let base = (name as NSString).deletingPathExtension
        func importFile(_ path: String) {
            ModelPreviewRemote.shared.importModel(path: path, fileExtension: ext) {
                if case let .success(data) = $0 { completion(data) } else { completion(nil) }
            }
        }
        if ModelPreviewFormat.importExtensions.contains(ext), let url = Bundle.main.url(forResource: base, withExtension: ext) {
            importFile(url.path)
            return
        }
        #if DEBUG
        if name == "hero.usdz" { completion(DemoCharacter3D.payload().encoded()); return }
        if name == DemoGLTF3D.name {
            let demo = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("loom-demo-" + DemoGLTF3D.name)
            if (try? DemoGLTF3D.glb().write(to: demo, options: .atomic)) != nil { importFile(demo.path); return }
        }
        #endif
        completion(nil)
    }
}

let loomMenuMedia: LoomNativeControlFactory = { element, _ in LoomMediaControl.menu(element.style.image) }

func installLoomAppMenu() {
    LoomAppMenuHooks.media = loomMenuMedia
    LoomAppMenuHooks.hasIcon = { LocalAnimatedSticker(rawValue: $0) != nil }
    LoomAppMenuHooks.images = { view in
        guard let context = (LoomScreenController.account(of: view) as? AccountContext) ?? appDelegate?.currentContext else { return nil }
        let images = LoomImagePipeline()
        images.inlineMediaFactory = { [weak context] id, size, tint in
            context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0, animated: true) }
        }
        return images
    }
}

let telegramLoomUI: LoomUIEnvironment = LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust, themeKey: { ObjectIdentifier(theme) }, retheme: { telegramLoomRetheme(&$0, theme) }) {
    telegramLoomContext(theme)
}

func telegramLoomEnvironment(_ presentation: TelegramPresentationTheme) -> LoomUIEnvironment {
    presentation === theme ? telegramLoomUI : LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust) { telegramLoomContext(presentation, tracksTheme: false) }
}

private let loomSymbolImages = NSCache<NSString, CGImage>()

func loomSymbolImage(_ name: String, colors: ColorPalette) -> CGImage? {
    guard name.hasPrefix("symbol:") else { return nil }
    let parts = name.split(separator: ":").map(String.init)
    guard parts.count == 4 || (parts.count == 5 && parts[4] == "row"), name.utf8.count <= 128, let size = Double(parts[2]), (1...128).contains(size) else { return nil }
    let color: PlatformColor
    switch parts[3] {
    case "accent": color = colors.accent
    case "gray": color = colors.grayText
    case "red": color = colors.redUI
    default: color = colors.text
    }
    let skin = TelegramVectorIcons.activeSkin.flatMap { $0.contains(parts[1]) ? $0 : nil }
    let key = "\(name)|\(String(describing: color))|\(skin?.identity ?? 0)" as NSString
    if let cached = loomSymbolImages.object(forKey: key) { return cached }
    if let drawing = skin?.image(named: parts[1]), drawing.size.width > 0, drawing.size.height > 0 {
        let image = drawing.precomposed(color, flipVertical: parts.count == 5, zoom: CGFloat(size) / max(drawing.size.width, drawing.size.height))
        loomSymbolImages.setObject(image, forKey: key)
        return image
    }
    guard #available(macOS 11.0, *), let base = LoomImage(symbol: parts[1], size: size, weight: .regular) else { return nil }
    let image = base.precomposed(color, flipVertical: parts.count == 5)
    loomSymbolImages.setObject(image, forKey: key)
    return image
}

func telegramLoomRetheme(_ context: inout LoomUIContext, _ presentation: TelegramPresentationTheme) {
    let loomTheme = telegramLoomTheme(presentation)
    context.theme = loomTheme
    context.previewNativeControl = { element, size, scale in
        element.kind == .textField && !LoomRichInputControl.isRich(element) ? LoomInputControl.preview(element, size: size, scale: scale, theme: loomTheme) : nil
    }
}

private func loomUprightImage(_ image: CGImage) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
    ctx.translateBy(x: 0, y: CGFloat(image.height))
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return ctx.makeImage()
}

private typealias LoomImageTint = TelegramLoomImages.Tint

private let loomAppImageSpecs: [String: TelegramLoomImages.Spec] = {
    var table: [String: TelegramLoomImages.Spec] = [:]
    let accented: [(LoomImageTint, [(String, String)])] = [(.derived(walletDefaultAccent(for:)), [
        ("icon.Wallet_InfoFast", "Wallet_InfoFast"), ("icon.Wallet_InfoCheap", "Wallet_InfoCheap"), ("icon.Wallet_InfoVerified", "Wallet_InfoVerified"), ("icon.Wallet_InfoSend", "Wallet_InfoSend"),
        ("icon.Wallet_InfoTrade", "Wallet_InfoTrade"), ("icon.Wallet_InfoStore", "Wallet_InfoStore"), ("icon.Wallet_InfoUseful", "Wallet_InfoUseful"), ("icon.Wallet_InfoHidden", "Wallet_InfoHidden"),
        ("icon.Wallet_InfoWarning", "Wallet_InfoWarning"), ("icon.Wallet_InfoShield", "Wallet_InfoShield"),
    ])]
    for (tint, entries) in accented { for (name, asset) in entries { table[name] = .namedAsset(asset, tint) } }
    table["icon.Wallet_TransactionGram.accent"] = .namedAsset("Wallet_TransactionGram", .derived(walletDefaultAccent(for:)))
    let files: [(String, String, LoomImageTint)] = [
        ("icon.walletStakingWithdrawal", "WalletStakingWithdrawal", .derived(walletDefaultAccent(for:))),
        ("icon.walletKeyUpdate", "WalletTransactionKeyLarge", .fixed(.white)),
        ("icon.walletAddressInfo", "WalletAddressInfo", .derived(walletDefaultAccent(for:))),
        ("icon.walletStakingEarnings", "WalletStakingEarnings", .fixed(.white)),
        ("icon.walletTransactionKey", "WalletTransactionKey", .fixed(.white)),
    ]
    for (name, file, tint) in files {
        let url = walletResourceURL(file, withExtension: "pdf")
        table[name] = .made { colors in url.flatMap { try? Data(contentsOf: $0) }.flatMap { LoomImage(data: $0) }?.precomposed(tint.resolve(colors)) }
    }
    let symbols: [(String, String, CGFloat, LoomFontWeight, KeyPath<ColorPalette, PlatformColor>)] = [
        ("shortcutLibraryPinned", "checkmark.circle.fill", 15, .regular, \.accent), ("shortcutLibraryMore", "ellipsis", 14, .semibold, \.grayIcon),
        ("automationSchedule", "clock.fill", 15, .bold, \.underSelectedColor), ("automationWatch", "bell.fill", 15, .bold, \.underSelectedColor),
        ("automationPaused", "pause.fill", 15, .bold, \.underSelectedColor), ("taskFinished", "checkmark", 15, .bold, \.underSelectedColor),
        ("taskFailed", "xmark", 15, .bold, \.underSelectedColor), ("taskStopped", "stop.fill", 15, .bold, \.underSelectedColor),
        ("richEditorClose", "xmark", 16, .medium, \.text),
    ]
    for (name, sym, size, weight, path) in symbols { 
        table["icon." + name] = .made { colors in
            guard #available(macOS 11.0, *) else { return nil }
            return LoomImage(symbol: sym, size: size, weight: weight)?.precomposed(colors[keyPath: path])
        }
    }
    for sym in ["bubble.left.and.text.bubble.right", "checkmark.shield", "macwindow", "waveform"] {
        let name = "symbol:\(sym):18:accent"
        table[name] = .made { loomSymbolImage(name, colors: $0) ?? AIAssistantArtwork.badge(size: 18) }
    }
    return table
}()

private let loomImageHost = TelegramLoomImages.Host(
    upright: loomUprightImage, flipped: loomRowsFlipped, tinted: { LoomImageTransform.tinted($0, color: $1.cgColor, space: deviceColorSpace) }, specs: loomAppImageSpecs,
    fallbacks: { [ChatListRowItem.namedImages(icons: $1, upright: loomUprightImage), NetworkUsageLoomImages.named($0, flipRows: loomRowsFlipped), StorageUsageLoomImages.named(flipRows: loomRowsFlipped)] },
    custom: { name, presentation in
        name.hasPrefix("resource:") ? LoomImage(named: String(name.dropFirst("resource:".count)))?.nsImage._cgImage : renderLoomCustomImage(name, presentation: presentation)
    }, symbol: loomSymbolImage)

private func loomStakingButtonSymbol(_ symbol: String, fallback: NSImage.Name) -> LoomImage? {
    if #available(macOS 11.0, *), let image = LoomImage(symbol: symbol, size: 17, weight: .regular) {
        return image
    }
    return TelegramVectorIcons.named(fallback)
}

private func renderLoomCustomImage(_ name: String, presentation: TelegramPresentationTheme) -> CGImage? {
    let colors = presentation.colors, icons = presentation.icons
    switch name {
    case "icon.chatSelectionUnselected": return presentation.chat_toggle_unselected
    case "icon.editAccountCamera": return LoomImageTransform.tinted(icons[.chatAttachCamera], color: .white, space: deviceColorSpace)
    case "icon.widgetCarouselPrevious": return TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.text, flipHorizontal: true)
    case "icon.quickSwitcherAddAccountActive": return loomUprightImage(TelegramThemeHooks.shared.image(.iconAccountAddAccount).precomposed(colors.underSelectedColor, flipVertical: true))
    case "icon.affiliateLinkBadge": return TelegramThemeHooks.shared.image(.iconAffiliateLinkSmallBadge).cgImage(scale: System.backingScale)
    case "icon.dictator", "icon.dictator:installed": return DictatorArtwork.icon(size: 20)
    case "ai.logo": return AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84)
    case "icon.inviteLinkAccentGlyph": return TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor.sRGB.lightness < 0.5 ? .black : .white)
    case "icon.passcodeTouchId": return LoomImage(icons[.passcodeTouchId], size: CGSize(width: 16, height: 16)).precomposed()
    case "icon.starReactionCount": return TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white, zoom: 0.875)
    case "icon.videoPlayerScrubber": return generateShapeImage(NSMakeSize(8, 8), fill: .circle(.white))
    case "icon.affiliateBadge":
        let image = TelegramThemeHooks.shared.image(.iconAffiliateBadge).precomposed()
        return generateShapeImage(NSMakeSize(35, 35), fill: .roundedRect(colors.background, radius: 17.5), icon: image, placement: .focused(image.systemSize))
    case "icon.createPhoneCall": return loomUprightImage(TelegramThemeHooks.shared.image(.iconCreatePhoneCall).precomposed(colors.accent, flipVertical: true))
    case "icon.peerPremium": return generatePremium(false, color: colors.accent, small: true)
    case "icon.peerPremiumActive": return generatePremium(false, color: colors.listSelectionText, small: true)
    case "icon.newBadge": return generateTextIcon_NewBadge(bgColor: colors.accent, textColor: colors.underSelectedColor)
    case "icon.roundVideoMute": return TelegramThemeHooks.shared.image(.iconVideoMessageMutedIcon).cgImage
    case "icon.communityHidden": return TelegramThemeHooks.shared.image(.iconCommunityHidden).cgImage
    case "icon.walletStakingMinus": return loomStakingButtonSymbol("minus.circle.fill", fallback: NSImage.removeTemplateName)?.precomposed(.white)
    case "icon.walletStakingPlus": return loomStakingButtonSymbol("plus.circle.fill", fallback: NSImage.addTemplateName)?.precomposed(colors.underSelectedColor)
    default: return nil
    }
}

private var bundledIconsTheme: (presentation: TelegramPresentationTheme, skin: Int, theme: LoomTheme)?

private func bundledIconsContext(_ context: LoomUIContext) -> LoomUIContext {
    guard let skin = TelegramVectorIcons.skin else { return context }
    let current = theme
    let bundled: LoomTheme
    if let cached = bundledIconsTheme, cached.presentation === current, cached.skin == skin.identity {
        bundled = cached.theme
    } else {
        bundled = telegramBundledIconsLoomTheme(current)
        bundledIconsTheme = (current, skin.identity, bundled)
    }
    var context = context
    context.theme.images = bundled.images
    context.theme.prefetchImages = bundled.prefetchImages
    context.theme.icons = nil
    return context
}

func telegramBundledIconsLoomTheme(_ presentation: TelegramPresentationTheme) -> LoomTheme {
    TelegramVectorIcons.bundled {
        telegramLoomTheme(presentation.withIcons(generateBundledIcons(from: presentation.colors, bubbled: presentation.bubbled)), bundledIcons: true)
    }
}

func telegramLoomTheme(_ presentation: TelegramPresentationTheme, bundledIcons: Bool = false) -> LoomTheme {
    let colors = presentation.colors
    let imageScale = System.backingScale
    let resolve = TelegramLoomImages.resolver(presentation, host: loomImageHost)
    let images = LoomThemeImages { name in bundledIcons ? TelegramVectorIcons.bundled { resolve(name) } : resolve(name) }
    var loomTheme = LoomTheme.telegram(colors, nextIcon: TelegramLoomImages.next(colors), images: images.image)
    loomTheme.icons = bundledIcons ? nil : TelegramVectorIcons.skin
    let nativeFonts: [(String, LoomFont)] = [
        ("chatListSearchTitle", presentation.fonts.medium(.title)), ("chatListSearchDate", presentation.fonts.normal(.short)),
        ("chatListMiniApp", presentation.fonts.medium(.text)), ("chatListMonoForum", presentation.fonts.normal(.small)),
        ("chatListSearchText", presentation.fonts.normal(.text)), ("chatListSearchApprovalTitle", presentation.fonts.medium(.header)),
        ("chatListSearchApprovalQuery", presentation.fonts.normal(.header)), ("tokenTitle", presentation.fonts.normal(.title)),
        ("chatListTopicPreview", presentation.fonts.normal(.text)), ("chatListTopicMain", presentation.fonts.normal(.text)),
        ("walletRecipientName", presentation.fonts.medium(.title)), ("walletRecipientUsername", presentation.fonts.normal(.text)),
        ("walletAddress", LoomFont.named("Menlo-Regular", size: 11.5) ?? .systemFont(ofSize: 11.5)),
        ("chatInputStateAction", presentation.fonts.normal(.title)), ("chatInputStateAction.medium", presentation.fonts.medium(.title)),
        ("chatInputSetupTitle", presentation.fonts.medium(.text)), ("chatInputSetupText", presentation.fonts.normal(.small)),
        ("appText", presentation.fonts.normal(.text)), ("appText.medium", presentation.fonts.medium(.text)),
    ]
    for (name, font) in nativeFonts { loomTheme.nativeFonts[name] = font }
    if presentation.fonts != .system { loomTheme.fontFamily = presentation.fonts }
    loomTheme.setNativeRichTruncationInk(presentation.colors.grayText.cgColor, for: "chatListTopicMain")
    loomTheme.imageScale = imageScale
    let filter = presentation.contentFilter
    if !filter.isIdentity { loomTheme.hostTextContentFilter = .init(id: filter, applyBGRA: filter.applyBGRA) }
    loomTheme.colors["emptyChatBackground"] = presentation.chatBackground.cgColor
    loomTheme.colors["emptyChatService"] = presentation.chatServiceItemColor.cgColor
    loomTheme.colors["emptyChatServiceText"] = presentation.chatServiceItemTextColor.cgColor
    LoomSkinThemeKeys.cascade(&loomTheme.colors)
    loomTheme.prefetchImages = images.prefetch
    loomTheme.wallpaperProvider = { (LoomWallpaperMode(presentation.backgroundMode), 0) }
    return loomTheme
}

func loomNativeLink(_ value: Any) -> Any {
    if let markdown = value as? LoomMarkdownLink { return inAppLink.callback(markdown.target, { _ in }) }
    guard let target = value as? String else { return value }
    if LoomText.isValidEmail(target) || URL(string: target)?.scheme?.isEmpty == false { return inAppLink.external(link: target, false) }
    return inAppLink.callback(target, { _ in })
}

func telegramLoomContext(_ selected: TelegramPresentationTheme, tracksTheme: Bool = true) -> LoomUIContext {
    var context = LoomUIContext(theme: telegramLoomTheme(selected), localize: loomLocalized)
    #if DEBUG
    context.liveAppearance = LoomLiveRegistry.shared?.liveAppearance
    context.localize = { LoomDebugEditor.checkoutLocalization($0) ?? loomLocalized($0) }
    #endif
    context.theme.colors["themePreviewService"] = selected.chatServiceItemColor.cgColor
    context.theme.colors["themePreviewServiceSelected"] = selected.chatServiceItemColor.darker().cgColor
    context.libraries = telegramLoomLibraries
    context.textMenu = { view, menu in view.showTextMenu(menu, nativeLink: loomNativeLink) }
    context.copyText = { LoomView.copyTextToPasteboard($0) }
    context.copyAttributedText = { text in
        let (copy, rtf) = ChatAttributedTextValue.legacy(text) { LinkHooks.shared.copiedLinkURL(loomNativeLink($0)) }
        return copyToClipboard(copy.state, rtf: rtf)
    }
    context.nativeControls = [.textField]
    context.makeGlass = { Platform.current.glass.loomSurface($0, palette: tracksTheme ? { presentation.colors } : { selected.colors }) }
    context.makeGlassGroup = { Platform.current.glass.loomGroup(spacing: $0) }
    LoomSegmentsLens.enabled = { System.liquidGlass && !Platform.current.accessibility.reduceTransparency }
    LoomControlLens.enabled = LoomSegmentsLens.enabled
    context.format = { key, args in
        #if DEBUG
        if LoomLiveRegistry.shared != nil,
           let edited = formatLoomCheckoutString(key, args.map { $0.localizedArgument }, localized: LoomDebugEditor.checkoutLocalization) { return edited }
        #endif
        if loomDownloadedString(key) != nil { return nil }
        let text = translate(key: key, args.map { $0.localizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
    context.makeNativeControl = { element, changed in
        switch element.kind {
        case .textField: return LoomRichInputControl.isRich(element) ? LoomRichInputControl(element, changed: changed) : LoomInputControl(element, changed: changed)
        default: return nil
        }
    }
    context.measureNativeControl = { element, width in
        element.kind == .textField ? (LoomRichInputControl.isRich(element) ? LoomRichInputControl.measure(element, maxWidth: width) : LoomInputControl.measure(element, maxWidth: width)) : nil
    }
    telegramLoomRetheme(&context, selected)
    return context
}
private var navigationChromeSubscription: LoomOverrideWatcher.Subscription?
func installModalChrome() {
    LoomModalMorph.reduceMotion = { Platform.current.accessibility.reduceMotion }; LoomModalMorph.primaryScreenHeight = { Platform.current.screens.primary?.frame.height }; LoomImagePipeline.deliverOnMain = ImageDecodeMainDelivery.shared.deliver; LoomImagePipeline.redrawScope = { ImageDecodeRedraw.perform($0) }
    LoomModalMorph.roundedCornerRadius = { ($0 as? PlatformRoundedSurface)?.cornerRadius }; LoomModalMorph.beep = { Platform.current.sounds.beep() }
    LoomView.accessibilityTreeEnabled = { Platform.accessibilityTreeEnabled }; LoomView.readingOrder = { Platform.current.accessibility.readingOrder($0, header: $1) }
    Window.installLoomBridge(); (Window.appearanceTransition, Window.cancelAppearanceTransition) = (ThemeDissolve.start(in:snapshot:intoDark:bubbled:), ThemeDissolve.cancel(in:))
    LoomModals.makeContext = { let context = telegramLoomContext(theme); return LoomSkinHost.style?("modal.chrome", context, .bundled) ?? context }; LoomModals.skinned = { LoomSkinHost.chromeDocument($0, screen: $1, resolver: telegramLoomUI.resolver) }
    NavigationBarStyle.makeContext = { let context = telegramLoomContext(theme); return LoomSkinHost.style?("navigation.bar", context, .bundled) ?? context }
    NavigationBarStyle.skinned = { bundled, controller in
        if navigationChromeSubscription == nil, let directory = telegramLoomUI.resolver.directory { navigationChromeSubscription = LoomOverrideWatcher.shared(directory).observe(id: "navigation.bar", prepare: {}) { _ in NavigationBarStyle.refresh() } }
        let screen = controller as? LoomScreenController; guard screen?.meta["sensitive"]?.isTruthy != true else { return bundled }
        return LoomSkinHost.navigationDocument(bundled, screen: screen?.screenId, resolver: telegramLoomUI.resolver)
    }
}
func installLoomSandboxNatives() { LoomSandboxNatives.installed = LoomSandboxNatives(makeGlass: { Platform.current.glass.loomSurface($0, palette: { presentation.colors }) }, makeGlassGroup: { Platform.current.glass.loomGroup(spacing: $0) }) }

func loomRowsFlipped(_ image: CGImage) -> CGImage? {
    guard let data = image.dataProvider?.data as Data?, let space = image.colorSpace else { return nil }
    let row = image.bytesPerRow
    let height = image.height
    guard row > 0, height > 0, height <= data.count / row else { return nil }
    var flipped = Data(capacity: data.count)
    for y in 0..<height {
        let from = data.startIndex + (height - 1 - y) * row
        flipped.append(data[from ..< from + row])
    }
    flipped.append(Data(count: data.count - height * row))
    guard let provider = CGDataProvider(data: flipped as CFData) else { return nil }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: row, space: space, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
}

final class LoomMediaControl: LoomMediaPlaybackControl, LoomNativePlaybackControl {
    func setPlayable(_ playable: Bool) { content.playable = playable }
    private let content: LoomMediaContent
    var view: NSView { content.slot.view }
    private var hasOpacityKeyframes = false

    let followsAncestorMotion: Bool
    var followsAncestorOpacity: Bool { followsAncestorMotion || hasOpacityKeyframes }
    var onPlaybackEvent: ((Value) -> Void)? {
        didSet { (content as? LoomInlineLottieMedia)?.onPlaybackEvent = onPlaybackEvent }
    }

    fileprivate init(_ content: LoomMediaContent, followsAncestorMotion: Bool = false) {
        self.content = content
        self.followsAncestorMotion = followsAncestorMotion
    }

    static func menuFactory(_ context: AccountContext?) -> LoomNativeControlFactory {
        { element, _ in menu(element.style.image) ?? context.flatMap { make(element, context: $0) } }
    }

    static func menu(_ source: String) -> LoomMediaControl? {
        let parts = source.split(separator: ":")
        guard parts.count > 2, parts[0] == "lottie", parts[2] == "menu", let sticker = LocalAnimatedSticker(rawValue: String(parts[1])) else { return nil }
        return LoomMediaControl(LoomMenuLottieMedia(sticker), followsAncestorMotion: parts.dropFirst(3).contains("receipt"))
    }

    static func make(_ element: Element, context: AccountContext) -> LoomNativeControl? {
        let control = make(element.style.image, context: context)
        (control as? LoomMediaControl)?.hasOpacityKeyframes = hasOpacityKeyframes(element)
        return control
    }

    private static func hasOpacityKeyframes(_ element: Element) -> Bool { (element.style.keyframes?.values["opacity"]?.count ?? 0) > 1 }

    private static let bundledAnimations: [String: () -> URL?] = [
        "walletNoResults": { walletResourceURL("ChatListNoResults", withExtension: "tgs") },
    ]

    private static func make(_ source: String, context: AccountContext) -> LoomNativeControl? {
        guard let colon = source.firstIndex(of: ":") else { return nil }
        let kind = source[..<colon]
        let value = String(source[source.index(after: colon)...])
        switch kind {
        case "premiumVideo": return PremiumDemoPhone.giftMedia(source, context: context)
        case "lottie":
            let parts = value.split(separator: ":")
            let media = LoomMediaSource(source).flatMap { $0.isData ? $0 : nil }
            if let media, media.payload == nil, let bytes = bundledAnimations[media.name]?().flatMap({ try? Data(contentsOf: $0) }) ?? LocalAnimatedSticker(rawValue: media.name)?.data {
                LoomMediaData.register(bytes, id: media.name)
            }
            let sticker = parts.first.flatMap { LocalAnimatedSticker(rawValue: String($0)) }
            guard media != nil || sticker != nil else { return nil }
            let flags = parts.dropFirst()
            let mode: LoomInlineLottieMedia.Mode
            if let media {
                mode = .data(media)
            } else if flags.contains("once") {
                mode = .once
            } else if flags.contains("still") {
                mode = .still(tinted: flags.contains("tint"))
            } else {
                var recolor: (color: PlatformColor, keyPaths: [String])?
                if let index = parts.firstIndex(of: "recolor"), index + 1 < parts.count, let rgb = UInt32(parts[index + 1]) {
                    recolor = (PlatformColor(rgb: rgb), parts[(index + 2)...].map(String.init))
                }
                mode = .animated(tinted: flags.contains("tint"), loops: flags.contains("loop"), recolor: recolor)
            }
            return LoomMediaControl(LoomInlineLottieMedia(sticker, mode: mode, context: context))
        case "menuEmoji":
            guard let id = value.split(separator: ":").first.flatMap({ Int64($0) }) else { return nil }
            return LoomMediaControl(LoomMenuEmojiMedia(id, context: context))
        case "emoji": return Int64(value).map { LoomMediaControl(LoomEmojiMedia($0, context: context)) }
        case "sticker":
            guard let source = LoomStickerSource(source) else { return nil }
            return LoomMediaControl(LoomStickerFileMedia(source, context: context))
        case "peerStatus":
            let parts = value.split(separator: ":")
            guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
            return LoomPeerStatusMedia(PeerId(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context)
        default: return nil
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let tint = element.style.foreground.flatMap { PlatformColor(theme.color($0, default: "text")) }
        if let emoji = content as? LoomMenuEmojiMedia { emoji.update(hot: element.style.image.hasSuffix(":hot")) }
        if let sticker = content as? LoomStickerFileMedia, let source = LoomStickerSource(element.style.image) { sticker.set(source) }
        if let lottie = content as? LoomInlineLottieMedia, let source = LoomMediaSource(element.style.image) { lottie.updateData(source) }
        content.update(size: element.frame.size, tint: tint)
        if let menu = content as? LoomMenuLottieMedia { menu.update(hot: element.style.image.hasSuffix(":hot")) }
        hasOpacityKeyframes = Self.hasOpacityKeyframes(element)
        if view.alphaValue != element.style.opacity { view.alphaValue = element.style.opacity }
    }
}

private final class LoomMenuEmojiMedia: LoomMediaContent {
    private let sticker: InlineStickerItemLayer
    private var hot = false

    init(_ id: Int64, context: AccountContext) {
        let size = NSMakeSize(18, 18)
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: id, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1))
        super.init(context: context)
        sticker.frame = size.bounds
        slot.view.layer?.addSublayer(sticker)
        sticker.isPlayable = true
    }

    func update(hot: Bool) {
        if hot && !self.hot { sticker.playAgain() }
        self.hot = hot
    }
}

let menuIconFrames = MenuIconFrames { image in
    guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.bitmapInfo.rawValue == LoomBitmap.bgra,
          let space = image.colorSpace, let data = image.dataProvider?.data as Data? else { return nil }
    return (data, space)
}

private final class LoomMenuLottieMedia: LoomMediaContent {
    private let sticker: LocalAnimatedSticker
    private let player = LottieLayerPlayer(frame: menuIconSize.bounds)
    private var hot = false

    init(_ sticker: LocalAnimatedSticker) {
        self.sticker = sticker
        super.init(context: nil)
        slot.view.layer?.addSublayer(player.layer)
    }

    override func load(_ size: NSSize) {
        let color = tint ?? theme.colors.text
        let scale = Int(System.backingScale)
        player.set(nil)
        player.layer.contents = sticker.menuIcon(color, scale: scale)
        guard player.layer.contents == nil else { return }
        menuIconFrames.load(sticker, color: color, scale: scale) { [weak self] image in
            guard let self, self.player.animation == nil, (self.tint ?? theme.colors.text) == color else { return }
            self.player.layer.contents = image
        }
    }

    func update(hot: Bool) {
        defer { self.hot = hot }
        guard hot, !self.hot, !TelegramUtilsHooks.shared.isLite(.menu_animations),
              sticker.skinMenuIcon == nil else { return }
        if player.animation != nil {
            if player.currentState != .playing { player.playAgain() }
        } else if let animation = menuIconFrames.animation(sticker, color: tint ?? theme.colors.text, scale: Int(System.backingScale)) {
            player.layer.contents = nil
            player.set(animation.withUpdatedPolicy(.once), saveContext: true)
        }
    }
}

private class LoomMediaContent {
    let slot = LoomLayerSlot()
    weak var context: AccountContext?
    private(set) var size: NSSize = .zero
    private(set) var tint: PlatformColor?

    init(context: AccountContext?) {
        self.context = context
        slot.onMove = { [weak self] windowChanged in
            if windowChanged { self?.viewDidMoveToWindow() }
            else { self?.playbackChanged() }
        }
    }

    func update(size: NSSize, tint: PlatformColor?) {
        guard size != self.size || tint != self.tint, size.width > 0, size.height > 0 else { return }
        self.size = size
        self.tint = tint
        load(size)
    }

    func load(_ size: NSSize) {}
    func playbackChanged() {}

    var playable = false {
        didSet { if playable != oldValue { playbackChanged() } }
    }

    func viewDidMoveToWindow() { playbackChanged() }
}

private final class LoomInlineLottieMedia: LoomMediaContent {
    enum Mode {
        case once, still(tinted: Bool), data(LoomMediaSource)
        case animated(tinted: Bool, loops: Bool, recolor: (color: PlatformColor, keyPaths: [String])?)
    }

    private struct DataPlayback: Equatable {
        let id: String
        let revision: Int
        let policy: LottiePlayPolicy
        let replay: String?
        let size: NSSize
    }

    private var sticker: LocalAnimatedSticker?
    private var mode: Mode = .once
    private var playerLayer: InlineStickerItemLayer?
    private var dataSource: LoomMediaSource?
    private var dataPlayer: LottieLayerPlayer?
    private var shownData: DataPlayback?
    var onPlaybackEvent: ((Value) -> Void)?

    convenience init(_ sticker: LocalAnimatedSticker?, mode: Mode, context: AccountContext) {
        self.init(context: context)
        self.sticker = sticker
        self.mode = mode
        if case let .data(source) = mode { dataSource = source }
    }

    func updateData(_ source: LoomMediaSource) {
        guard case .data = mode, source.isData else { return }
        dataSource = source
        reloadData()
    }

    private func loadData(_ size: NSSize) {
        dataPlayer?.layer.removeFromSuperlayer()
        let player = LottieLayerPlayer(frame: size.bounds)
        slot.view.layer?.addSublayer(player.layer)
        dataPlayer = player
        shownData = nil
        reloadData()
    }

    private func reloadData() {
        guard let player = dataPlayer, let source = dataSource else { return }
        guard let payload = source.payload else {
            shownData = nil
            player.set(nil)
            return
        }
        let current = player.currentFrame.map(Int.init) ?? source.from ?? 0
        let held = !source.playing || (source.loop && !playable) ? current : nil
        let waiting = !source.autoplay && source.replay == nil
        let still = source.still || source.last || waiting
        let policy = LottiePlayPolicy.media(loop: source.loop, still: still, held: held, from: source.last ? source.to ?? .max : source.from, to: source.to)
        let next = DataPlayback(id: source.name, revision: payload.revision, policy: policy, replay: source.replay, size: size)
        guard next != shownData else { return }
        shownData = next
        let animation = LottieAnimation(compressed: payload.data, key: LottieAnimationEntryKey(key: .bundle("loom.data.\(source.name).\(payload.revision)"), size: size),
                                        cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: source.flags.contains("tint") ? tint.map { [.init(keyPath: "", color: $0)] } ?? [] : [])
        if held == nil, !still {
            let report: (@escaping (Int) -> Value) -> () -> Void = { [weak self, weak player] event in
                return {
                    guard let self, let player, self.dataPlayer === player else { return }
                    self.onPlaybackEvent?(event(Int(player.currentFrame ?? 0)))
                }
            }
            if source.loop {
                animation.triggerOn = (.last, report(LoomMediaPlaybackEvent.looped(frame:)), {})
            } else { animation.onFinish = report(LoomMediaPlaybackEvent.ended(frame:)) }
        }
        player.set(animation, reset: true)
    }

    override func load(_ size: NSSize) {
        if case .data = mode {
            loadData(size)
            return
        }
        guard let sticker, let context else { return }
        let tintColors: [LottieColor] = tint.map { [.init(keyPath: "", color: $0)] } ?? []
        let colors: [LottieColor]
        let policy: LottiePlayPolicy
        switch mode {
        case let .still(tinted):
            let current = InlineStickerItemLayer(account: context.account, file: sticker.file, size: size, playPolicy: .framesCount(1),
                                                getColors: tinted ? { _ in tintColors } : nil, synchronyous: tinted)
            current.superview = slot.view
            current.isPlayable = tinted || playable
            playerLayer?.removeFromSuperlayer()
            slot.view.layer?.addSublayer(current)
            playerLayer = current
            return
        case .data:
            return
        case .once:
            policy = .onceEnd
            colors = tintColors
        case let .animated(tinted, loops, recolor):
            policy = loops ? .loop : sticker.parameters.playPolicy ?? .loop
            if tinted, tint != nil {
                colors = tintColors
            } else { colors = recolor.map { r in r.keyPaths.map { .init(keyPath: $0, color: r.color) } } ?? [] }
        }
        let current = InlineStickerItemLayer(account: context.account, file: sticker.file, size: size, playPolicy: policy, getColors: { _ in colors })
        if case .once = mode { current.isPlayable = true }
        if case .animated = mode { current.superview = slot.view }
        current.frame = size.bounds
        playerLayer?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        playerLayer = current
        playbackChanged()
    }

    override func viewDidMoveToWindow() {
        if case .animated = mode, playerLayer == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() {
        if case .data = mode { reloadData() }
        if case .animated = mode { playerLayer?.isPlayable = playable }
        if case .still(tinted: false) = mode { playerLayer?.isPlayable = playable }
    }
}

private final class LoomEmojiMedia: LoomMediaContent {
    private var fileId: Int64 = 0
    private var sticker: InlineStickerItemLayer?

    convenience init(_ fileId: Int64, context: AccountContext) {
        self.init(context: context)
        self.fileId = fileId
    }

    override func load(_ size: NSSize) {
        guard let context else { return }
        sticker?.removeFromSuperlayer()
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                          emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        layer.superview = slot.view
        sticker = layer
        slot.view.layer?.addSublayer(layer)
        playbackChanged()
    }

    override func playbackChanged() { sticker?.isPlayable = playable }
}

private struct LoomStickerSource: Equatable {
    let fileId: Int64
    let inline: Bool
    let tinted: Bool
    let play: Bool?
    let once: Bool

    init?(_ name: String) {
        guard let fileId = LoomStickerFiles.fileId(name) else { return nil }
        let flags = name.dropFirst(LoomStickerFiles.prefix.count).split(separator: ":").dropFirst()
        self.fileId = fileId
        self.inline = flags.contains("inline")
        self.tinted = flags.contains("tint")
        self.play = flags.contains("play") ? true : flags.contains("still") ? false : nil
        self.once = flags.contains("once")
    }
}

private final class LoomStickerFileMedia: LoomMediaContent {
    private var source: LoomStickerSource?
    private var player: InlineStickerItemLayer?
    private var shown: (file: TelegramMediaFile, size: NSSize, tint: PlatformColor?, inline: Bool)?
    private let stillWatch = MetaDisposable()
    private var stillFallback: NSTextField?
    private var retriedStills = Set<MediaId>()

    convenience init(_ source: LoomStickerSource, context: AccountContext) {
        self.init(context: context)
        self.source = source
    }

    deinit { stillWatch.dispose() }

    func set(_ source: LoomStickerSource) {
        let previous = self.source
        self.source = source
        if size != .zero, previous?.fileId != source.fileId || previous?.inline != source.inline || previous?.tinted != source.tinted { load(size) }
        else if previous?.play != source.play { playbackChanged() }
    }

    override func load(_ size: NSSize) {
        guard let context, let source, let file = LoomStickerFiles.owner(of: slot.view)?.file(id: source.fileId) else { return }
        let color = source.tinted && !source.inline ? tint : nil
        guard shown?.file.fileId != file.fileId || shown?.size != size || shown?.tint != color || shown?.inline != source.inline else { return }
        if source.inline || shown?.file.fileId != file.fileId { removeStillFallback() }
        let colors: [LottieColor] = color.map { [.init(keyPath: "", color: $0)] } ?? []
        let fitted = source.inline ? size : file.dimensions?.size.aspectFitted(size) ?? size
        let current = InlineStickerItemLayer(account: context.account, file: file, size: fitted, playPolicy: source.once ? .onceEnd : .loop, getColors: color == nil ? nil : { _ in colors })
        current.superview = slot.view
        current.frame = CGRect(origin: CGPoint(x: floor((size.width - fitted.width) / 2), y: floor((size.height - fitted.height) / 2)), size: fitted)
        current.isHidden = stillFallback != nil
        player?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        player = current
        shown = (file, size, color, source.inline)
        playbackChanged()
        if stillFallback != nil { showStillFallback(file, size: size) } else { watchStill(file, tinted: color != nil, context: context) }
    }

    override func viewDidMoveToWindow() {
        if slot.view.window != nil, stillFallback != nil, let file = shown?.file, retriedStills.insert(file.fileId).inserted {
            stillWatch.set(nil)
            removeStillFallback()
            player?.removeFromSuperlayer()
            player = nil
            shown = nil
        }
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() { player?.isPlayable = source?.play ?? playable }

    private func watchStill(_ file: TelegramMediaFile, tinted: Bool, context: AccountContext) {
        guard source?.inline == false, source?.play == false, !tinted, file.isCustomEmoji else { stillWatch.set(nil); return }
        let fileId = file.fileId
        let completed = context.account.postbox.mediaBox.resourceData(file.resource) |> filter(\.complete) |> take(1) |> delay(2.0, queue: .mainQueue()) |> deliverOnMainQueue
        stillWatch.set(completed.start(next: { [weak self] in self?.checkStill(fileId, data: $0) }))
    }

    private func checkStill(_ fileId: MediaId, data: MediaResourceData) {
        guard source?.play == false, let shown, shown.tint == nil, shown.file.fileId == fileId, let player, player.contents == nil else { return }
        traceMissingStill(shown.file, data: data)
        showStillFallback(shown.file, size: shown.size)
        let poll = Signal<Void, NoError>.single(()) |> delay(1.0, queue: .mainQueue()) |> restart |> take(30) |> deliverOnMainQueue
        stillWatch.set(poll.start(next: { [weak self] in self?.resolveStillFallback(fileId) }))
    }

    private func resolveStillFallback(_ fileId: MediaId) {
        guard let shown, shown.file.fileId == fileId, stillFallback != nil, player?.contents != nil else { return }
        removeStillFallback()
        stillWatch.set(nil)
    }

    private func showStillFallback(_ file: TelegramMediaFile, size: NSSize) {
        guard let text = file.customEmojiText ?? file.stickerText, !text.isEmpty else { return }
        let label = stillFallback ?? {
            let field = NSTextField(labelWithString: text)
            slot.view.addSubview(field)
            stillFallback = field
            return field
        }()
        label.font = .systemFont(ofSize: floor(size.height * 0.875))
        label.stringValue = text
        label.sizeToFit()
        label.frame = NSRect(x: floor((size.width - label.frame.width) / 2), y: floor((size.height - label.frame.height) / 2), width: label.frame.width, height: label.frame.height)
        player?.isHidden = true
    }

    private func removeStillFallback() {
        stillFallback?.removeFromSuperview()
        stillFallback = nil
        player?.isHidden = false
    }

    private func traceMissingStill(_ file: TelegramMediaFile, data: MediaResourceData) {
        #if DEBUG
        let head = MediaBoxContent.read(path: data.storagePath, offset: 0, count: 16).map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unreadable"
        let route: String
        if file.mimeType == "image/webp" {
            route = "inline-layer(webp)"
        } else if file.isVideoSticker || file.fileName == "webm-preview" {
            route = "inline-layer(video)"
        } else { route = "inline-layer(lottie)" }
        let dimensions = file.dimensions.map { "\($0.width)x\($0.height)" } ?? "none"
        let line = "sticker still missing: resource=\(file.resource.id.stringRepresentation) mime=\(file.mimeType) fileName=\(file.fileName ?? "none") size=\(file.size.map { String($0) } ?? "none") stored=\(data.size) dimensions=\(dimensions) animated=\(file.isAnimatedSticker) video=\(file.isVideoSticker) route=\(route) head=\(head) attempt=\(retriedStills.contains(file.fileId) ? 2 : 1)"
        if !NewsTraceMonitor.log(line) { NSLog("%@", line) }
        #endif
    }
}

private final class LoomPeerStatusMedia: LoomNativeControl {
    private let peerId: PeerId
    private let left: Bool
    private let selected: Bool
    private weak var context: AccountContext?
    private let badge: LoomPeerStatusBadge
    private var resolved = false
    private let disposable = MetaDisposable()

    var view: NSView { badge.view }

    init?(_ peerId: PeerId, left: Bool, selected: Bool, context: AccountContext) {
        guard let badge = LoomPeerStatusBadge(context: context.loomUI.context) else { return nil }
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.context = context
        self.badge = badge
    }

    deinit { disposable.dispose() }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if view.alphaValue != element.style.opacity { view.alphaValue = element.style.opacity }
        guard !resolved, view.superview != nil, let context else { return }
        resolved = true
        if let peer = screenPeer() {
            badge.set(peer, left: left, selected: selected, context: context)
        } else {
            disposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self, weak context] peer in
                guard let self, let context, let peer else { return }
                self.badge.set(peer._asPeer(), left: self.left, selected: self.selected, context: context)
            }))
        }
    }

    private func screenPeer() -> Peer? {
        var parent = view.superview
        while let current = parent {
            if current is LoomView { return (LoomScreenController.owner(of: current)?.images as? any LoomPeerAvatarSource)?.peer(peerId) }
            parent = current.superview
        }
        return nil
    }
}

private extension Value {
    var localizedArgument: CVarArg {
        switch self {
        case let .int(value): return value
        case let .double(value): return value
        case let .bool(value): return value ? 1 : 0
        default: return text
        }
    }
}

final class LoomAudioObserver: NSObject, APDelegate {
    private let update: (Value) -> Void
    private weak var controller: APController?
    private var last: LoomRecord?

    init(_ update: @escaping (Value) -> Void) { self.update = update }

    static func messageId(_ key: String) -> MessageId? {
        let parts = key.split(separator: "_")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    static func record(_ controller: APController?) -> LoomRecord {
        guard let song = controller?.currentSong else { return ["id": .string(""), "inlineId": .string(""), "playing": .bool(false)] }
        let id: MessageId?
        let inlineId: Int64?
        switch song.stableId {
        case let .message(message):
            id = message.id
            inlineId = nil
        case let .id(value):
            id = value.base as? MessageId
            inlineId = value.base as? Int64
        }
        let phase: String = switch song.state {
        case .waiting: "waiting"
        case .playing: "playing"
        case .paused: "paused"
        case .stoped: "stopped"
        case .fetching: "fetching"
        }
        return ["id": .string(id.map(LoomMediaImages.key) ?? ""), "inlineId": .string(inlineId.map { String($0) } ?? ""),
                "playing": .bool(phase == "playing"), "resource": .string(song.resource.id.stringRepresentation), "phase": .string(phase)]
    }

    func attach(_ controller: APController?) {
        if self.controller !== controller {
            self.controller?.remove(listener: self)
            self.controller = controller
            controller?.add(listener: self)
        }
        publish()
    }

    private func publish() {
        let value = LoomAudioObserver.record(controller)
        guard value != last else { return }
        last = value
        var timestamped = value
        timestamped["changedAt"] = .double(ProcessInfo.processInfo.systemUptime)
        update(.record(timestamped))
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { publish() }
}

enum LoomPeerRecords {
    static func marks(_ peer: Peer) -> (badge: Value, mark: Value, markWidth: Value, leftMark: Value, trust: Value) {
        let id = String(peer.id.toInt64())
        var badge = "", mark = "", width = 16, left = ""
        if PremiumStatusControl.hasControl(peer, left: false) {
            if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
                mark = "peerStatus:\(id)"
                width = Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)
            } else if peer.isVerified {
                badge = "icon.peerVerified"
            } else if peer.isScam {
                badge = "icon.peerScam"
            } else if peer.isFake {
                badge = "icon.peerFake"
            } else if peer.isPremium { badge = "icon.peerPremium" }
        }
        if PremiumStatusControl.hasControl(peer, left: true) {
            left = "peerStatus:\(id):left"
        }
        return (.string(badge), .string(mark), .int(width), .string(left), .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""))
    }
    static func avatars(_ call: LoomCall, _ context: AccountContext) -> (any LoomPeerAvatarSource)? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return nil }
        if screen.media == nil { screen.media = context.loomMedia }
        if let avatars = screen.images as? any LoomPeerAvatarSource { return avatars }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
        return avatars
    }

    static func record(_ view: PeerView, _ context: AccountContext) -> Value? {
        guard let peer = peerViewMainPeer(view) else { return nil }
        var online = false
        if let user = peer as? TelegramUser, user.botInfo == nil, let presence = view.peerPresences[peer.id] as? TelegramUserPresence {
            online = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(Date().timeIntervalSince1970)).1
        }
        let m = marks(peer)
        let monoforumMain = (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] }
        return shape.make([
            .string(LoomPeerAvatars.name(peer.id)),
            m.badge,
            .bool(peer.isBot),
            .bool(peer.isChannel),
            .bool(peer.isCommunity),
            .bool(peer.isFake),
            .bool(peer.isGroup || peer.isSupergroup),
            .string(String(peer.id.toInt64())),
            m.leftMark,
            m.mark,
            m.markWidth,
            .bool(peer.isMonoForum),
            .int(Int(peer.sendPaidMessageStars?.value ?? 0)),
            .bool(peer.isPremium),
            .bool(peer.isScam),
            .string(stringStatus(for: view, context: context).status),
            .string(online ? "accent" : "secondary"),
            .string(peer.isMonoForum ? (monoforumMain?.displayTitle ?? peer.displayTitle) : peer.displayTitle),
            m.trust,
            .bool(peer is TelegramUser),
            .string(peer.addressName ?? ""),
            .bool(peer.isVerified),
        ])
    }

    private static let shape = LoomShape.builder(["avatar", "badge", "bot", "channel", "community", "fake", "group", "id", "leftMark", "mark", "markWidth", "monoforum", "paidStars", "premium", "scam", "status", "statusColor", "title", "trust", "user", "username", "verified"])
}

final class TelegramInlinePeerAvatar: LoomInlineMedia {
    private final class Placement: NSObject, CALayerDelegate {
        let avatar = CALayer(), side: CGFloat
        init(side: CGFloat) { self.side = side }
        func layoutSublayers(of layer: CALayer) {
            withoutLayerActions { avatar.frame = CGRect(x: 0, y: layer.contentsAreFlipped() ? 3 : layer.bounds.height - 3 - side, width: side, height: side) }
        }
    }
    private let holder = CALayer(), placement: Placement, disposable: Disposable
    var layer: CALayer { holder }
    init(account: Account, peer: Peer, side: CGFloat) {
        placement = Placement(side: side); holder.delegate = placement; holder.addSublayer(placement.avatar)
        placement.avatar.contentsGravity = .resize
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
        let avatar = placement.avatar
        disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: System.backingScale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { img, _ in avatar.contents = img })
        holder.setNeedsLayout()
    }
    deinit { disposable.dispose() }
    func setPlayable(_ playable: Bool) {}
}
