import Postbox
import TelegramUtils
import TelegramMedia
import SwiftSignalKit
import LoomAppKit; import PlatformLoom; import Colors; import FoundationUtils; import ImageDecodeXPC
import TelegramTheme
import LoomCompilerXPC
#if DEBUG
import LoomTools
#endif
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
    LoomMediaControl.bundledAnimations["walletNoResults"] = { walletResourceURL("ChatListNoResults", withExtension: "tgs") }
    installLoomHostFonts()
    LoomMediaControl.menuIcons.registerNames(Platform.current.application.registerNativeImage)
    LoomImageNames.named = TelegramVectorIcons.bundledNamed
    LoomSkinHost.bundledIcons = bundledIconsContext
    PremiumStatusControl.prefetch()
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

func telegramLoomRetheme(_ context: inout LoomUIContext, _ presentation: TelegramPresentationTheme) {
    let loomTheme = telegramLoomTheme(presentation)
    context.theme = loomTheme
    context.previewNativeControl = { element, size, scale in
        element.kind == .textField && !LoomRichInputControl.isRich(element) ? LoomInputControl.preview(element, size: size, scale: scale, theme: loomTheme) : nil
    }
}

private let loomAppImageSpecs: [String: TelegramLoomImages.Spec] = {
    var table: [String: TelegramLoomImages.Spec] = [:]
    let accented: [(TelegramLoomImages.Tint, [(String, String)])] = [(.derived(walletDefaultAccent(for:)), [
        ("icon.Wallet_InfoFast", "Wallet_InfoFast"), ("icon.Wallet_InfoCheap", "Wallet_InfoCheap"), ("icon.Wallet_InfoVerified", "Wallet_InfoVerified"), ("icon.Wallet_InfoSend", "Wallet_InfoSend"),
        ("icon.Wallet_InfoTrade", "Wallet_InfoTrade"), ("icon.Wallet_InfoStore", "Wallet_InfoStore"), ("icon.Wallet_InfoUseful", "Wallet_InfoUseful"), ("icon.Wallet_InfoHidden", "Wallet_InfoHidden"),
        ("icon.Wallet_InfoWarning", "Wallet_InfoWarning"), ("icon.Wallet_InfoShield", "Wallet_InfoShield"),
    ])]
    for (tint, entries) in accented { for (name, asset) in entries { table[name] = .namedAsset(asset, tint) } }
    table["icon.Wallet_TransactionGram.accent"] = .namedAsset("Wallet_TransactionGram", .derived(walletDefaultAccent(for:)))
    let files: [(String, String, TelegramLoomImages.Tint)] = [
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
    for sym in ["bubble.left.and.text.bubble.right", "checkmark.shield", "macwindow", "waveform"] {
        let name = "symbol:\(sym):18:accent"
        table[name] = .made { AppTheme.symbolImage(name, colors: $0) ?? AIAssistantArtwork.badge(size: 18) }
    }
    return table
}()

private let loomImageHost = AppTheme.images(specs: loomAppImageSpecs, custom: loomAppImage)

private func loomAppImage(_ name: String, presentation: TelegramPresentationTheme) -> CGImage? {
    switch name {
    case "icon.dictator", "icon.dictator:installed": return DictatorArtwork.icon(size: 20)
    case "ai.logo": return AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84)
    case "icon.walletStakingMinus": return Hosts.current.symbol("minus.circle.fill", color: .white, size: 17, weight: .regular) ?? TelegramVectorIcons.named(NSImage.removeTemplateName)?.precomposed(.white)
    case "icon.walletStakingPlus":
        let color = presentation.colors.underSelectedColor
        return Hosts.current.symbol("plus.circle.fill", color: color, size: 17, weight: .regular) ?? TelegramVectorIcons.named(NSImage.addTemplateName)?.precomposed(color)
    default: return name.hasPrefix("resource:") ? LoomImage(named: String(name.dropFirst("resource:".count)))?.nsImage._cgImage : nil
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

func telegramLoomTheme(_ presentation: TelegramPresentationTheme, bundledIcons: Bool = false) -> LoomTheme { AppTheme.loomTheme(presentation, images: loomImageHost, bundledIcons: bundledIcons) }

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
        return Value.localized(key, args)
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
