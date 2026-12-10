import AppKit
import TGUIKit
import ColorPalette
import TelegramTheme
import Localization
import LoomCompiler
import LoomCore
import LoomUI
import LoomTelegram
import InputDataUI
import InputTextView
import ChatListUI

enum LabLoom {
    static let environment = LoomUIEnvironment(themeKey: { ObjectIdentifier(TelegramTheme.theme) }, retheme: { retheme(&$0, TelegramTheme.theme) }) { context(TelegramTheme.theme) }

    static let cardIcon: CGImage = {
        let context = CGContext(data: nil, width: 64, height: 42, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 64, height: 42), cornerWidth: 6, cornerHeight: 6, transform: nil))
        context.fillPath()
        return context.makeImage()!
    }()

    private static let bundleLock = NSLock()
    private static var builtBundles: [String: Bundle] = [:]

    static func bundle(_ package: String) -> Bundle {
        let source = Repo.url("packages/\(package)/Sources/\(package)/Loom")
        let key = source.standardizedFileURL.resolvingSymlinksInPath().path
        bundleLock.lock()
        defer { bundleLock.unlock() }
        if let cached = builtBundles[key] {
            return cached
        }
        LoomHostProfile.current = .telegram
        let prelude = LoomPrelude.telegram
        let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let identity = LoomScreenBuild.identity(tool: tool, prelude: prelude)
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-lab-loom")
            .appendingPathComponent(LoomScreenBuild.digest(key))
        let root = base.appendingPathComponent(package)
        let result = LoomScreenBuild.buildFolder(
            source: source,
            output: root.appendingPathComponent("Loom"),
            cache: base.appendingPathComponent(".cache").appendingPathComponent(package),
            identity: identity,
            prelude: { try LoomCompiler.PreparedPrelude(prelude) },
            libraries: { LoomTelegramLibraries.registry() },
            log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
        guard result.ok, let bundle = Bundle(url: root) else {
            fatalError("Failed to compile Loom screens for \(package) at \(source.path)")
        }
        builtBundles[key] = bundle
        return bundle
    }

    static func theme(_ presentation: TelegramPresentationTheme) -> LoomTheme {
        let colors = presentation.colors
        var lazy: [String: () -> CGImage?] = [
            "next": { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.grayText.withAlphaComponent(0.5)) },
            "icon.glassClose": { presentation.icons.glass_close },
            "icon.joinGroupCall": { TelegramThemeHooks.shared.image(.iconJoinGroupCall).precomposed(colors.underSelectedColor) },
            "icon.joinGroupCallClose": { upright(presentation.icons.glass_close) },
            "icon.pipCloseWhite": { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.white) },
            "icon.pipCloseBlack": { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.black) },
            "check": { generateCheckSelected(foregroundColor: colors.accent, backgroundColor: colors.underSelectedColor) },
            "icon.notificationSoundAdd": { upright(presentation.icons.notification_sound_add) },
            "icon.fragmentMonetization": { Assets.named("Icon_Fragment_Monetization").precomposed(colors.underSelectedColor) },
            "icon.fragmentAds": { Assets.named("Icon_Fragment_Ads").precomposed(colors.accent) },
            "icon.fragmentSplitRevenue": { Assets.named("Icon_Fragment_SplitRevenue").precomposed(colors.accent) },
            "icon.fragmentTonPayment": { Assets.named("Icon_Fragment_TonPayment").precomposed(colors.accent) },
            "icon.deleteItem": { presentation.icons.deleteItem },
            "icon.menuMore": { NSImage(named: "Icon_Menu_More")?.precomposed(colors.text, flipVertical: false) },
            "icon.menuSelected": { NSImage(named: "Icon_Menu_Selected")?.precomposed(colors.text, flipVertical: false) },
            "icon.fastCopyLink": { presentation.icons.fast_copy_link },
            "icon.chatSearch": { presentation.icons.chatSearch },
            "icon.chatActions": { presentation.icons.chatActions },
            "icon.chatActionsActive": { presentation.icons.chatActionsActive },
            "icon.chatActionsText": { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(colors.text) },
            "icon.peerMediaEmpty": { presentation.icons.mediaEmptyShared },
            "icon.storyMediaDelete": { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(colors.text) },
            "icon.messageActionForward": { TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).precomposed(colors.text) },
            "icon.chatHeaderDismiss": { presentation.icons.chat_header_dismiss },
            "icon.chatHeaderTranslate": { presentation.icons.chat_header_translate },
            "icon.chatHeaderTranslateActions": { presentation.icons.chat_header_translate_actions },
            "icon.chatHeaderBotSettings": { presentation.icons.chat_header_bot_settings },
            "icon.peerInfoAddMember": { upright(presentation.icons.peerInfoAddMember) },
            "icon.communityAvatarStack": { Assets.named("Icon_Community_AvatarStack").precomposed() },
            "icon.chatToggleSelected": { presentation.icons.chatToggleSelected },
            "icon.chatGroupToggleSelected": { presentation.icons.chatGroupToggleSelected },
            "icon.chatGroupToggleUnselected": { presentation.icons.chatGroupToggleUnselected },
            "icon.storySearchViews": { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(.white) },
            "icon.storySearchContacts": { TelegramThemeHooks.shared.image(.iconPeerStoryContacts).precomposed(.white) },
            "icon.chatToggleUnselected": { presentation.icons.chatToggleUnselected },
            "icon.resort": { presentation.icons.resort },
            "icon.walletTransactionGram": { Assets.named("Wallet_TransactionGram").precomposed() },
            "icon.invitePrivacyLink": { TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor) },
            "icon.giftTransferChevron": { TelegramThemeHooks.shared.image(.iconAffiliateChevron).precomposed(colors.grayIcon.withAlphaComponent(0.8)) },
            "icon.registerAddPhoto": { TelegramThemeHooks.shared.image(.iconRegisterAddPhoto).precomposed(colors.underSelectedColor) },
            "icon.newsFeedbackHidden": { Assets.named("menu_eye_slash").precomposed(colors.grayIcon) },
            "icon.newsFeedbackDislike": { presentation.icons.msg_emoji_dislike },
            "icon.newsExpanded": { Assets.named("NewsExpanded").precomposed(colors.revealAction_accent_foreground) },
            "icon.usernameExpired": { TelegramThemeHooks.shared.image(.iconExportedInvitationExpired).precomposed(.white) },
            "icon.stickersAddFeatured": { presentation.icons.stickersAddFeatured },
            "icon.chatListPinned": { upright(presentation.icons.pinnedImage) },
            "icon.peerVerified": { presentation.icons.verifyDialog },
            "icon.peerVerifiedActive": { presentation.icons.verifyDialogActive },
            "icon.chatListMuted": { upright(presentation.icons.dialogMuteImage) },
            "icon.peerMediaDownloadFileStart": { presentation.icons.peerMediaDownloadFileStart },
            "icon.peerMediaDownloadFilePause": { presentation.icons.peerMediaDownloadFilePause },
            "icon.automationSchedule": { NSImage(systemSymbolName: "clock.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .bold))?.precomposed(colors.underSelectedColor) },
            "icon.automationPaused": { NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .bold))?.precomposed(colors.underSelectedColor) },
        ]
        for (name, image) in ChatListLoomLibrary.namedImages(icons: presentation.icons, upright: upright) { lazy[name] = image }
        let resolved = LazyImages(lazy)
        let images = LoomThemeImages { resolved.image($0) ?? symbolImage($0, colors: colors) }
        var theme = loomTheme(colors, images: images.image)
        theme.imageScale = System.backingScale
        theme.prefetchImages = images.prefetch
        return theme
    }

    static func retheme(_ context: inout LoomUIContext, _ presentation: TelegramPresentationTheme) {
        let fieldTheme = theme(presentation)
        context.theme = fieldTheme
        context.previewNativeControl = { element, size, scale in
            element.kind == .textField && !LoomRichInputControl.isRich(element) ? LoomInputControl.preview(element, size: size, scale: scale, theme: fieldTheme) : nil
        }
    }

    static func context(_ presentation: TelegramPresentationTheme) -> LoomUIContext {
        var context = LoomUIContext(theme: theme(presentation), localize: _NSLocalizedString)
        context.libraries = LoomTelegramLibraries.registry()
        context.nativeControls = [.textField, .toggle]
        context.format = { key, args in
            let text = translate(key: key, args.map { $0.localizedArgument })
            return text == "UndefinedKey" ? nil : text
        }
        context.makeNativeControl = { element, changed in
            switch element.kind {
            case .textField: return LoomRichInputControl.isRich(element) ? LoomRichInputControl(element, changed: changed) : LoomInputControl(element, changed: changed)
            case .toggle: return LabSwitchControl(changed)
            default: return nil
            }
        }
        if ProcessInfo.processInfo.environment["SCREENLAB_NO_HOSTED_GLASS"] == nil { context.makeGlass = { LabLiquidGlass($0) } }
        if ProcessInfo.processInfo.environment["SCREENLAB_NO_GLASS_GROUP"] == nil { context.makeGlassGroup = { LabGlassGroup(spacing: $0) } }
        context.measureNativeControl = { element, width in
            element.kind == .textField ? (LoomRichInputControl.isRich(element) ? LoomRichInputControl.measure(element, maxWidth: width) : LoomInputControl.measure(element, maxWidth: width)) : nil
        }
        retheme(&context, presentation)
        return context
    }

    static func upright(_ image: CGImage) -> CGImage {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    static func loomTheme(_ colors: ColorPalette, images: @escaping (String) -> CGImage? = { _ in nil }) -> LoomTheme {
        let map: [String: NSColor] = [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "muted": colors.listGrayText, "accent": colors.accent,
            "accentText": colors.underSelectedColor, "background": colors.listBackground, "card": colors.background,
            "chatBadge": colors.badge, "chatBadgeMuted": colors.badgeMuted,
            "surface": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
            "grayIcon": colors.grayIcon, "indicator": colors.indicatorColor, "accentSelect": colors.accentSelect,
            "listSelection": colors.listSelectionBackground, "listSelectionText": colors.listSelectionText, "listSelectionGray": colors.listSelectionGrayText,
            "chatBadgeSelected": colors.hasSubtleListSelection ? colors.badge : colors.underSelectedColor, "chatBadgeSelectedText": colors.hasSubtleListSelection ? colors.background : colors.accentSelect,
            "chatHolderSelected": colors.hasSubtleListSelection ? colors.grayText.withAlphaComponent(0.15) : colors.underSelectedColor, "chatHolderSelectedText": colors.hasSubtleListSelection ? colors.grayText : colors.accentSelect,
            "chatPillSelected": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "chatPillSelectedText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accentSelect,
            "surfaceDarker": colors.grayBackground.darker(), "cardLighter": colors.background.lighter(),
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": NSColor(0xff9500), "purple": NSColor(0xaf52de), "pink": NSColor(0xff2d55),
            "indigo": NSColor(0x5856d6), "teal": NSColor(0x30b0c7), "yellow": NSColor(0xffcc00),
            "chartLightBlue": NSColor(0x5ac8fa), "chartBlue": NSColor(0x3478f6), "chartGreen": NSColor(0x34c759),
        ]
        var cg: [String: CGColor] = [:]
        for (k, v) in map { cg[k] = v.cgColor }
        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (18, "semibold"), "title": (15, "medium"), "title2": (14, "medium"), "headline": (13, "medium"),
            "body": (13, "regular"), "row": (14, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"),
            "caption": (11.5, "regular"), "footnote": (11, "regular"),
        ]
        return LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { name in
            name.hasPrefix("icon.paymentCard.") ? cardIcon : images(name) ?? symbolImage(name, colors: colors)
        })
    }
}

private final class LazyImages {
    private let makers: [String: () -> CGImage?]
    private var made: [String: CGImage] = [:]

    init(_ makers: [String: () -> CGImage?]) {
        self.makers = makers
    }

    func image(_ name: String) -> CGImage? {
        if let image = made[name] { return image }
        guard let image = makers[name]?() else { return nil }
        made[name] = image
        return image
    }
}

extension LabLoom {
    private static let symbolImages = NSCache<NSString, CGImage>()

    static func symbolImage(_ name: String, colors: ColorPalette) -> CGImage? {
        guard name.hasPrefix("symbol:") else { return nil }
        let parts = name.split(separator: ":").map(String.init)
        guard parts.count == 4 || (parts.count == 5 && parts[4] == "row"), let size = Double(parts[2]) else { return nil }
        let color = parts[3] == "accent" ? colors.accent : parts[3] == "gray" ? colors.grayText : parts[3] == "red" ? colors.redUI : colors.text
        let key = "\(name)|\(String(describing: color))" as NSString
        if let cached = symbolImages.object(forKey: key) { return cached }
        guard let base = NSImage(systemSymbolName: parts[1], accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else { return nil }
        var image = base.precomposed(color)
        if parts.count == 5, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: image.bitmapInfo.rawValue) {
            context.interpolationQuality = .none
            context.translateBy(x: 0, y: CGFloat(image.height))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            image = context.makeImage() ?? image
        }
        symbolImages.setObject(image, forKey: key)
        return image
    }
}

private final class LabSwitchControl: LoomNativeControl {
    private let switchView = SwitchView()
    var view: NSView { switchView }

    init(_ changed: @escaping (Value) -> Void) {
        switchView.autoswitch = true
        switchView.stateChanged = { [weak switchView] in
            guard let switchView else { return }
            changed(.bool(switchView.isOn))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        if style.offTint != nil || style.disabledTint != nil {
            let colors = presentation.colors
            func color(_ ref: ColorRef?, _ token: String, _ fallback: NSColor) -> NSColor {
                ref == nil ? fallback : NSColor(cgColor: theme.color(ref, default: token)) ?? fallback
            }
            let appearance = SwitchViewAppearance(backgroundColor: colors.background, stateOnColor: color(style.tint, "accent", colors.accent), stateOffColor: color(style.offTint, "track", colors.grayForeground), disabledColor: color(style.disabledTint, "disabledTrack", colors.grayTransparent), borderColor: colors.border)
            if switchView.presentation != appearance { switchView.presentation = appearance }
        }
        let on = style.value != 0
        if switchView.isOn != on { switchView.setIsOn(on, animated: animated) }
        let enabled = !style.disabled
        switchView.userInteractionEnabled = enabled
        switchView.isEnabled = enabled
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

final class LabLiquidGlass: LoomHostedGlass {
    let glass: LiquidGlassView
    var view: NSView { glass }

    init(_ spec: LoomGlassSpec) {
        let force: LiquidGlassAppearance? = spec.appearance == "dark" ? .forceDark : spec.appearance == "light" ? .forceLight : nil
        glass = LiquidGlassView(frame: .zero, cornerRadius: spec.radius, hasShadow: spec.shadow, hasBorder: spec.border, tintAlpha: spec.tintAlpha, forceAppearance: force, customTint: spec.tint.flatMap { NSColor(cgColor: $0) })
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        update(spec, size: size, transition: transition, layout: .standalone)
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        glass.cornerRadius = spec.radius
        glass.hasShadow = spec.shadow
        glass.hasBorder = spec.border
        glass.tintAlpha = spec.tintAlpha
        glass.customTint = spec.tint.flatMap { NSColor(cgColor: $0) }
        guard layout != .deferred else { return }
        if layout == .grouped {
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        glass.frame = CGRect(origin: .zero, size: size)
        glass.updateLayout(size: size, transition: .immediate)
    }
}

final class LabGlassGroup: LoomHostedGlassGroup {
    private let container: GlassContainerView
    private var placed: [ObjectIdentifier: CGRect] = [:]
    var view: NSView { container }

    init(spacing: CGFloat) {
        container = GlassContainerView(frame: .zero, flipped: true, spacing: spacing)
    }

    func add(_ glass: LoomHostedGlass) {
        guard let member = glass as? LabLiquidGlass else { return }
        placed[ObjectIdentifier(member.glass)] = nil
        container.addGhost(member.glass)
    }

    func remove(_ glass: LoomHostedGlass) {
        guard let member = glass as? LabLiquidGlass else { return }
        container.removeGhost(member.glass)
        placed[ObjectIdentifier(member.glass)] = nil
        let effect: NSView = member.glass.effectView
        if effect.superview !== member.glass { member.glass.addSubview(effect, positioned: .below, relativeTo: nil) }
        effect.frame = member.glass.bounds
    }

    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
        guard let members = glasses as? [LabLiquidGlass] else { return false }
        return container.setGhostOrder(members.map(\.glass))
    }

    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
        guard let member = glass as? LabLiquidGlass else { return [] }
        let key = ObjectIdentifier(member.glass)
        if placed[key] != frame || transition == nil {
            placed[key] = frame
            container.setGhostFrame(member.glass, frame: frame, duration: transition?.duration ?? 0, timingFunction: transition?.timingFunction)
        }
        let effect: NSView = member.glass.effectView
        return [(effect.superview === member.glass ? member.glass : effect).layer].compactMap { $0 }
    }

    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
        guard let member = glass as? LabLiquidGlass else { return }
        container.setGhostTransform(member.glass, transform: transform, spring: spring.map {
            GlassTouchEffect.SpringParameters(mass: $0.mass, stiffness: $0.stiffness, damping: $0.damping, initialVelocity: 0)
        })
    }

    func layout(size: CGSize) {
        container.updateLayout(size: size, transition: .immediate)
    }
}
