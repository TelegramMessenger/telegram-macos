import ChatListUI
import ColorPalette
import DataUsageUI
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import PlatformServices
import TelegramIconsTheme
import TelegramTheme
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
        LoomSkinThemeKeys.cascade(&loomTheme.colors)
        loomTheme.prefetchImages = images.prefetch
        loomTheme.wallpaperProvider = { (LoomWallpaperMode(presentation.backgroundMode), 0) }
        return loomTheme
    }
}
