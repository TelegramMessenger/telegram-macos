import ChatInputText; import ChatListUI
import ColorPalette
import DataUsageUI
import FeatureNavigation
import Foundation
import InputDataUI; import InputTextView
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramLinks
import TelegramMedia
import TelegramTheme; import TelegramUtils
import ThemeSettings

public enum AppTheme {
    private static let symbolImages = NSCache<NSString, LoomPixelImage>()

    public static func symbolImage(_ name: String, colors: ColorPalette) -> LoomPixelImage? {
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
        if let cached = symbolImages.object(forKey: key) { return cached }
        if let drawing = skin?.image(named: parts[1]), drawing.size.width > 0, drawing.size.height > 0 {
            let image = drawing.precomposed(color, flipVertical: parts.count == 5, zoom: CGFloat(size) / max(drawing.size.width, drawing.size.height))
            symbolImages.setObject(image, forKey: key)
            return image
        }
        guard let base = Hosts.current.symbol(parts[1], color: color, size: size, weight: .regular) else { return nil }
        let image = parts.count == 5 ? TelegramLoomImages.flipped(base) : base
        symbolImages.setObject(image, forKey: key)
        return image
    }

    private static let imageSpecs: [String: TelegramLoomImages.Spec] = {
        var table: [String: TelegramLoomImages.Spec] = [:]
        let symbols: [(String, String, CGFloat, LoomFontWeight, KeyPath<ColorPalette, PlatformColor>)] = [
            ("shortcutLibraryPinned", "checkmark.circle.fill", 15, .regular, \.accent), ("shortcutLibraryMore", "ellipsis", 14, .semibold, \.grayIcon),
            ("automationSchedule", "clock.fill", 15, .bold, \.underSelectedColor), ("automationWatch", "bell.fill", 15, .bold, \.underSelectedColor),
            ("automationPaused", "pause.fill", 15, .bold, \.underSelectedColor), ("taskFinished", "checkmark", 15, .bold, \.underSelectedColor),
            ("taskFailed", "xmark", 15, .bold, \.underSelectedColor), ("taskStopped", "stop.fill", 15, .bold, \.underSelectedColor),
            ("richEditorClose", "xmark", 16, .medium, \.text),
        ]
        for (name, sym, size, weight, path) in symbols {
            table["icon." + name] = .made { Hosts.current.symbol(sym, color: $0[keyPath: path], size: size, weight: weight) }
        }
        return table
    }()

    private static func image(_ name: String, presentation: TelegramPresentationTheme) -> LoomPixelImage? {
        let colors = presentation.colors, icons = presentation.icons
        switch name {
        case "icon.chatSelectionUnselected": return presentation.chat_toggle_unselected
        case "icon.editAccountCamera": return LoomImageTransform.tinted(icons[.chatAttachCamera], color: .white, space: deviceColorSpace)
        case "icon.widgetCarouselPrevious": return TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.text, flipHorizontal: true)
        case "icon.quickSwitcherAddAccountActive": return TelegramLoomImages.flipped(TelegramThemeHooks.shared.image(.iconAccountAddAccount).precomposed(colors.underSelectedColor, flipVertical: true))
        case "icon.affiliateLinkBadge": return TelegramThemeHooks.shared.image(.iconAffiliateLinkSmallBadge).cgImage(scale: System.backingScale)
        case "icon.inviteLinkAccentGlyph": return TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor.sRGB.lightness < 0.5 ? .black : .white)
        case "icon.passcodeTouchId": return LoomImage(icons[.passcodeTouchId], size: CGSize(width: 16, height: 16)).precomposed()
        case "icon.starReactionCount": return TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white, zoom: 0.875)
        case "icon.videoPlayerScrubber": return generateShapeImage(CGSize(width: 8, height: 8), fill: .circle(.white))
        case "icon.affiliateBadge":
            let image = TelegramThemeHooks.shared.image(.iconAffiliateBadge).precomposed()
            return generateShapeImage(CGSize(width: 35, height: 35), fill: .roundedRect(colors.background, radius: 17.5), icon: image, placement: .focused(image.systemSize))
        case "icon.createPhoneCall": return TelegramLoomImages.flipped(TelegramThemeHooks.shared.image(.iconCreatePhoneCall).precomposed(colors.accent, flipVertical: true))
        case "icon.peerPremium": return generatePremium(false, color: colors.accent, small: true)
        case "icon.peerPremiumActive": return generatePremium(false, color: colors.listSelectionText, small: true)
        case "icon.newBadge": return generateTextIcon_NewBadge(bgColor: colors.accent, textColor: colors.underSelectedColor)
        case "icon.roundVideoMute": return TelegramThemeHooks.shared.image(.iconVideoMessageMutedIcon).cgImage
        case "icon.communityHidden": return TelegramThemeHooks.shared.image(.iconCommunityHidden).cgImage
        default: return name.hasPrefix("resource:") ? AppScenes.picture(name) : nil
        }
    }

    public static func images(specs: [String: TelegramLoomImages.Spec] = [:], custom: @escaping (String, TelegramPresentationTheme) -> LoomPixelImage? = { _, _ in nil }) -> TelegramLoomImages.Host {
        TelegramLoomImages.Host(specs: imageSpecs.merging(specs) { $1 }, fallbacks: {
            [ChatListRowItem.namedImages(icons: $1), NetworkUsageLoomImages.named($0), StorageUsageLoomImages.named()]
        }, custom: { image($0, presentation: $1) ?? custom($0, $1) }, symbol: { symbolImage($0, colors: $1) })
    }

    public static func preview(_ palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode) -> LoomPixelImage {
        renderThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode) { TelegramThemeHooks.shared.image($0) }
    }

    static func export(named name: String?) {
        let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper).withUpdatedName(name ?? theme.cloudTheme?.title ?? theme.colors.name)
        let file = NSTemporaryDirectory() + "tmac.palette"
        try? palette.toString.write(to: URL(fileURLWithPath: file), atomically: true, encoding: .utf8)
        FeatureFilePanelsHooks.savePanel(file: file, ext: "palette", for: InputDataUIHooks.shared.mainWindow(), defaultName: "\(palette.name).palette") { path in
            if name != nil, let path { Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
    }

    private static func nativeLink(_ value: Any) -> Any {
        if let markdown = value as? LoomMarkdownLink { return inAppLink.callback(markdown.target, { _ in }) }
        guard let target = value as? String else { return value }
        if LoomText.isValidEmail(target) || URL(string: target)?.scheme?.isEmpty == false { return inAppLink.external(link: target, false) }
        return inAppLink.callback(target, { _ in })
    }

    public static func context(_ theme: LoomTheme, libraries: LoomLibraries) -> LoomUIContext {
        var context = LoomUIContext(theme: theme, localize: AppScreenUpdates.localized)
        context.libraries = libraries
        context.hostTextFields()
        context.format = { AppScreenUpdates.string($0) == nil ? Value.localized($0, $1) : nil }
        context.copyText = { LoomView.copyTextToPasteboard($0) }
        context.textMenu = { $0.showTextMenu($1, nativeLink: nativeLink) }
        context.copyAttributedText = { text in
            let (copy, rtf) = ChatAttributedTextValue.legacy(text) { LinkHooks.shared.copiedLinkURL(nativeLink($0)) }
            return copyToClipboard(copy.state, rtf: rtf)
        }
        return context
    }

    public static func loomTheme(_ presentation: TelegramPresentationTheme, images host: TelegramLoomImages.Host = images(), bundledIcons: Bool = false) -> LoomTheme {
        let colors = presentation.colors
        let imageScale = System.backingScale
        let resolve = TelegramLoomImages.resolver(presentation, host: host)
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
        loomTheme.colors["themePreviewService"] = presentation.chatServiceItemColor.cgColor
        loomTheme.colors["themePreviewServiceSelected"] = presentation.chatServiceItemColor.darker().cgColor
        LoomSkinThemeKeys.cascade(&loomTheme.colors)
        loomTheme.prefetchImages = images.prefetch
        loomTheme.wallpaperProvider = { (LoomWallpaperMode(presentation.backgroundMode), 0) }
        return loomTheme
    }

    public static func downloadAndApplyCloudTheme(context: any AccountContextProtocol, theme cloudTheme: TelegramTheme, palette: ColorPalette? = nil, install: Bool = false) -> Signal<Never, Void> {
        let cloudSettings = cloudTheme.effectiveSettings(for: palette ?? theme.colors)
        guard cloudSettings != nil || cloudTheme.file != nil else { return .complete() }
        return Signal { subscriber in
            let disposables = DisposableSet()
            func apply(_ palette: ColorPalette, associated: AssociatedWallpaper? = nil, cached: Wallpaper? = nil) {
                _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
                    var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(cloudTheme)
                    let updated = (palette.isDark ? settings.defaultDark : settings.defaultDay).updateCloud { current in
                        let wallpaper = associated ?? current?.wallpaper ?? AssociatedWallpaper(cloud: nil, wallpaper: palette.wallpaper.wallpaper)
                        return DefaultCloudTheme(cloud: cloudTheme, palette: palette, wallpaper: wallpaper)
                    }
                    settings = palette.isDark ? settings.withUpdatedDefaultDark(updated) : settings.withUpdatedDefaultDay(updated)
                    if let associated {
                        let active = cached.map { AssociatedWallpaper(cloud: associated.cloud, wallpaper: $0) } ?? associated
                        settings = settings.withUpdatedDefaultIsDark(palette.isDark).updateWallpaper {
                            $0.withUpdatedWallpaper(active.wallpaper).withUpdatedAssociated(active)
                        }.saveDefaultWallpaper()
                    }
                    if let cloudSettings {
                        settings = settings.withSavedAssociatedTheme().saveDefaultAccent(color: cloudSettings.accent)
                    }
                    return settings
                }).start()
                subscriber.putCompletion()
            }

            func cache(_ cloud: TelegramWallpaper, palette: ColorPalette, settings: WallpaperSettings? = nil) {
                let wallpaper = settings.map { Wallpaper(cloud).withUpdatedSettings($0) } ?? Wallpaper(cloud)
                disposables.add(moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper).start(next: { cached in
                    let associated = AssociatedWallpaper(cloud: cloud, wallpaper: cloudSettings == nil ? wallpaper : cached)
                    apply(palette, associated: associated, cached: cached)
                }))
            }

            func shouldReplaceWallpaper() -> Bool {
                install || theme.wallpaper.wallpaper == theme.wallpaper.associated?.wallpaper
            }

            if let cloudSettings {
                let palette = cloudSettings.palette
                if let wallpaper = cloudSettings.wallpaper, shouldReplaceWallpaper() {
                    cache(wallpaper, palette: palette)
                } else if install, let wallpaper = palette.wallpaper.wallpaper.cloudWallpaper {
                    cache(wallpaper, palette: palette)
                } else {
                    apply(palette)
                }
            } else if let file = cloudTheme.file {
                let mediaBox = context.account.postbox.mediaBox
                disposables.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .file, reference: .standalone(resource: file.resource)).start())
                let resource = mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)
                disposables.add(resource.start(next: { data in
                    guard let palette = data.read().flatMap({ String(data: $0, encoding: .utf8) }).flatMap({ importPalette(contents: $0) }) else { return }
                    guard shouldReplaceWallpaper() else { return apply(palette) }
                    switch palette.wallpaper {
                    case .none:
                        apply(palette, associated: AssociatedWallpaper(cloud: nil, wallpaper: .none))
                    case .builtin:
                        cache(.builtin(WallpaperSettings()), palette: palette, settings: WallpaperSettings())
                    case let .color(color):
                        cache(.color(color.argb), palette: palette, settings: WallpaperSettings())
                    case let .url(string):
                        guard case let .wallpaper(_, preview) = parseInAppLink(string as NSString, options: InAppLinkParsingOptions(hasContext: true)) else { return apply(palette) }
                        switch preview {
                        case let .slug(slug, settings):
                            if let cloud = theme.wallpaper.associated?.cloud, case let .file(values) = cloud, values.settings == settings {
                                cache(cloud, palette: palette, settings: settings)
                            } else {
                                disposables.add(getWallpaper(network: context.account.network, slug: slug).start(next: {
                                    cache($0, palette: palette, settings: settings)
                                }, error: { _ in subscriber.putCompletion() }))
                            }
                        case let .gradient(_, colors, settings):
                            let values = colors.map { $0 & 0xffffff }
                            let gradient = WallpaperSettings(colors: values, rotation: settings.rotation)
                            cache(.gradient(.init(id: nil, colors: values, settings: gradient)), palette: palette, settings: gradient)
                        }
                    }
                }))
            }
            return disposables
        }
        |> runOn(.mainQueue())
        |> deliverOnMainQueue
    }
}
