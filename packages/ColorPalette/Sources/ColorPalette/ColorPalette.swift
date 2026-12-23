import Colors
import Foundation
import PlatformServices
import Strings

public final class InputViewTheme: ValueEquatable {
    public final class Quote: ValueEquatable {
        public let foreground: PeerNameColors.Colors
        public let icon: PlatformImage
        public let collapse: PlatformImage
        public let expand: PlatformImage
        public init(foreground: PeerNameColors.Colors,
                    icon: PlatformImage,
                    collapse: PlatformImage,
                    expand: PlatformImage
        ) {
            self.foreground = foreground
            self.collapse = collapse
            self.expand = expand
            self.icon = icon
        }
        
        public func isValueEqual(to rhs: Quote) -> Bool {
            return foreground == rhs.foreground && icon == rhs.icon && collapse == rhs.collapse && expand == rhs.expand
        }
    }
    
    public let quote: Quote
    public let indicatorColor: PlatformColor
    public let backgroundColor: PlatformColor
    public let selectingColor: PlatformColor
    public let textColor: PlatformColor
    public let accentColor: PlatformColor
    public let fontSize: CGFloat
    public let grayTextColor: PlatformColor
    public init(quote: Quote, indicatorColor: PlatformColor, backgroundColor: PlatformColor, selectingColor: PlatformColor, textColor: PlatformColor, accentColor: PlatformColor, grayTextColor: PlatformColor, fontSize: CGFloat) {
        self.quote = quote
        self.indicatorColor = indicatorColor
        self.backgroundColor = backgroundColor
        self.selectingColor = selectingColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.fontSize = fontSize
        self.grayTextColor = grayTextColor
    }
    
    public func isValueEqual(to rhs: InputViewTheme) -> Bool {
        return quote == rhs.quote && indicatorColor == rhs.indicatorColor && backgroundColor == rhs.backgroundColor && selectingColor == rhs.selectingColor
            && textColor == rhs.textColor && fontSize == rhs.fontSize && grayTextColor == rhs.grayTextColor && accentColor == rhs.accentColor
    }

    private func copy(quote: PeerNameColors.Colors? = nil, textColor: PlatformColor? = nil, grayTextColor: PlatformColor? = nil, fontSize: CGFloat? = nil) -> InputViewTheme {
        return InputViewTheme(
            quote: Quote(foreground: quote ?? self.quote.foreground, icon: self.quote.icon, collapse: self.quote.collapse, expand: self.quote.expand),
            indicatorColor: indicatorColor, backgroundColor: backgroundColor, selectingColor: selectingColor, textColor: textColor ?? self.textColor,
            accentColor: accentColor, grayTextColor: grayTextColor ?? self.grayTextColor, fontSize: fontSize ?? self.fontSize
        )
    }

    private static let currentLock = NSLock()
    private static var currentValue = InputViewTheme(quote: .init(foreground: .init(main: PlatformColor.accent), icon: PlatformImage.empty, collapse: PlatformImage.empty, expand: PlatformImage.empty), indicatorColor: PlatformColor.accent, backgroundColor: PlatformColor.grayBackground, selectingColor: PlatformColor.selectText, textColor: PlatformColor.text, accentColor: PlatformColor.accent, grayTextColor: PlatformColor.grayText, fontSize: 13)
    public static var current: InputViewTheme {
        get { currentLock.lock(); defer { currentLock.unlock() }; return currentValue }
        set { currentLock.lock(); currentValue = newValue; currentLock.unlock() }
    }
    public func withUpdatedQuote(_ colors: PeerNameColors.Colors) -> InputViewTheme { copy(quote: colors) }
    public func withUpdatedPlaceholderColor(_ color: PlatformColor) -> InputViewTheme { copy(grayTextColor: color) }
    public func withUpdatedFontSize(_ fontSize: CGFloat) -> InputViewTheme { copy(fontSize: fontSize) }
}

#if canImport(CoreGraphics)
import CoreGraphics

public struct SearchTheme {
    public let backgroundColor: PlatformColor
    public let searchImage:CGImage
    public let clearImage:CGImage
    public let placeholder:()->String
    public let textColor: PlatformColor
    public let placeholderColor: PlatformColor
    public init(_ backgroundColor: PlatformColor, _ searchImage:CGImage, _ clearImage:CGImage, _ placeholder:@escaping()->String, _ textColor: PlatformColor, _ placeholderColor: PlatformColor) {
        self.backgroundColor = backgroundColor
        self.searchImage = searchImage
        self.clearImage = clearImage
        self.placeholder = placeholder
        self.textColor = textColor
        self.placeholderColor = placeholderColor
    }
}
#endif

public enum PaletteWallpaper : Equatable {
    case none
    case url(String)
    case builtin
    case color(PlatformColor)
    public init?(_ string: String) {
        switch string {
        case "none":
            self = .none
        case "builtin":
            self = .builtin
        default:
            if string.hasPrefix("t.me/bg/") || string.hasPrefix("https://t.me/bg/") || string.hasPrefix("http://t.me/bg/") {
                self = .url(string)
            } else if let color = PlatformColor(hexString: string) {
                self = .color(color)
            } else {
                return nil
            }
        }
    }
    
    public var toString: String {
        switch self {
        case .builtin:
            return "builtin"
        case .none:
            return "none"
        case let .color(color):
            return color.hexString
        case let .url(string):
            return string
        }
    }
}

extension ColorPalette {
    public func isValueEqual(to rhs: ColorPalette) -> Bool {
        return self === rhs || isNative == rhs.isNative && isDark == rhs.isDark && tinted == rhs.tinted && name == rhs.name && copyright == rhs.copyright
            && accentList == rhs.accentList && parent == rhs.parent && wallpaper == rhs.wallpaper && colorSignature == rhs.colorSignature
    }
}

public struct PaletteAccentColor : ValueEquatable {
    public func isValueEqual(to rhs: PaletteAccentColor) -> Bool {
        let lhs = self
        return lhs.accent.argb == rhs.accent.argb && lhs.messages == rhs.messages
    }
    
    public let accent: PlatformColor
    public let messages: [PlatformColor]?
    public init(_ accent: PlatformColor, _ messages: [PlatformColor]? = nil) {
        self.accent = accent.withAlphaComponent(1.0)
        self.messages = messages?.map {
            $0.withAlphaComponent(1.0)
        }
    }
}

public enum PaletteColor: Int, CaseIterable, CodingKey {
    case basicAccent, background, text, grayText, link, accent, redUI, greenUI, blackTransparent, grayTransparent, grayUI, darkGrayText
    case accentSelect, selectText, border, grayBackground, grayForeground, grayIcon, accentIcon, badgeMuted, badge, indicatorColor, selectMessage
    case monospacedPre, monospacedCode, monospacedPreBubble_incoming, monospacedPreBubble_outgoing, monospacedCodeBubble_incoming, monospacedCodeBubble_outgoing
    case selectTextBubble_incoming, selectTextBubble_outgoing, bubbleBackground_incoming, bubbleBorder_incoming, bubbleBorder_outgoing
    case grayTextBubble_incoming, grayTextBubble_outgoing, grayIconBubble_incoming, grayIconBubble_outgoing, accentIconBubble_incoming, accentIconBubble_outgoing
    case linkBubble_incoming, linkBubble_outgoing, textBubble_incoming, textBubble_outgoing, selectMessageBubble
    case fileActivityBackground, fileActivityForeground, fileActivityBackgroundBubble_incoming, fileActivityBackgroundBubble_outgoing, fileActivityForegroundBubble_incoming, fileActivityForegroundBubble_outgoing
    case waveformBackground, waveformForeground, waveformBackgroundBubble_incoming, waveformBackgroundBubble_outgoing, waveformForegroundBubble_incoming, waveformForegroundBubble_outgoing
    case webPreviewActivity, webPreviewActivityBubble_incoming, webPreviewActivityBubble_outgoing, redBubble_incoming, redBubble_outgoing, greenBubble_incoming, greenBubble_outgoing
    case chatReplyTitle, chatReplyTextEnabled, chatReplyTextDisabled, chatReplyTitleBubble_incoming, chatReplyTitleBubble_outgoing
    case chatReplyTextEnabledBubble_incoming, chatReplyTextEnabledBubble_outgoing, chatReplyTextDisabledBubble_incoming, chatReplyTextDisabledBubble_outgoing
    case groupPeerNameRed, groupPeerNameOrange, groupPeerNameViolet, groupPeerNameGreen, groupPeerNameCyan, groupPeerNameLightBlue, groupPeerNameBlue
    case peerAvatarRedTop, peerAvatarRedBottom, peerAvatarOrangeTop, peerAvatarOrangeBottom, peerAvatarVioletTop, peerAvatarVioletBottom
    case peerAvatarGreenTop, peerAvatarGreenBottom, peerAvatarCyanTop, peerAvatarCyanBottom, peerAvatarBlueTop, peerAvatarBlueBottom, peerAvatarPinkTop, peerAvatarPinkBottom
    case bubbleBackgroundHighlight_incoming, bubbleBackgroundHighlight_outgoing, chatDateActive, chatDateText
    case revealAction_neutral1_background, revealAction_neutral1_foreground, revealAction_neutral2_background, revealAction_neutral2_foreground
    case revealAction_destructive_background, revealAction_destructive_foreground, revealAction_constructive_background, revealAction_constructive_foreground
    case revealAction_accent_background, revealAction_accent_foreground, revealAction_warning_background, revealAction_warning_foreground
    case revealAction_inactive_background, revealAction_inactive_foreground
    case chatBackground, listBackground, listGrayText, grayHighlight, focusAnimationColor, premium, vibrant

    static let all = allCases
    static let exportOrder: [PaletteColor] = all.filter { $0 != .premium } + [.premium]

    fileprivate var legacyName: String? {
        switch self {
        case .accentIcon: return "blueIcon"
        case .accentIconBubble_incoming: return "blueIconBubble_incoming"
        case .accentIconBubble_outgoing: return "blueIconBubble_outgoing"
        default: return nil
        }
    }

    fileprivate var isOpaque: Bool {
        switch self {
        case .background, .grayBackground, .grayForeground, .text, .link, .grayText, .accent, .textBubble_incoming, .textBubble_outgoing,
             .grayTextBubble_incoming, .grayTextBubble_outgoing, .bubbleBackground_incoming, .linkBubble_incoming, .linkBubble_outgoing, .chatBackground:
            return true
        default:
            return false
        }
    }

    fileprivate var keepsAlpha: Bool {
        switch self {
        case .listBackground, .listGrayText, .grayHighlight, .focusAnimationColor, .premium, .vibrant:
            return true
        default:
            return false
        }
    }
}

struct PaletteInfo {
    var isNative: Bool
    var isDark: Bool
    var tinted: Bool
    var name: String
    var parent: TelegramBuiltinTheme
    var wallpaper: PaletteWallpaper
    var copyright: String
    var accentList: [PaletteAccentColor]
}

public class ColorPalette : ValueEquatable {
    public let isNative: Bool
    public let isDark: Bool
    public let tinted: Bool
    public let name: String
    public let copyright: String
    public let accentList: [PaletteAccentColor]
    public let parent: TelegramBuiltinTheme
    public let wallpaper: PaletteWallpaper
    public let colorSignature: UInt64
    private let storedListSelectionBackground: PlatformColor
    public var listSelectionBackground: PlatformColor { storedListSelectionBackground }
    public let elevatedBackground: PlatformColor
    @usableFromInline let colors: ContiguousArray<PlatformColor>
    let outgoing: [PlatformColor]
    @usableFromInline let isLive: Bool
    private let storedUnderSelectedColor: PlatformColor

    init(_ info: PaletteInfo, colors: [PlatformColor], outgoing: [PlatformColor], live lookup: ((PaletteColor) -> PlatformColor)? = nil) {
        precondition(colors.count == PaletteColor.all.count)
        self.isNative = info.isNative
        self.isDark = info.isDark
        self.tinted = info.tinted
        self.name = info.name
        self.copyright = info.copyright
        self.accentList = info.accentList
        self.parent = info.parent
        self.wallpaper = info.wallpaper
        self.colors = ContiguousArray(colors)
        self.outgoing = outgoing
        self.colorSignature = ColorPalette.signature(colors, outgoing)
        self.isLive = lookup != nil
        let color = lookup ?? { colors[$0.rawValue] }
        let background = color(.background)
        self.storedUnderSelectedColor = ColorPalette.underSelectedColor(accent: color(.accent), background: background, parent: info.parent)
        if info.parent.isMonochrome {
            self.storedListSelectionBackground = monochromeGray(info.isDark ? 0.38 : 0.91)
            self.elevatedBackground = info.isDark ? monochromeGray(0.26) : background
        } else {
            self.storedListSelectionBackground = color(.accentSelect)
            self.elevatedBackground = info.isDark ? background.blended(withFraction: 0.06, of: color(.text)) : background
        }
    }

    public convenience init(
        isNative: Bool, isDark: Bool, tinted: Bool, name: String, parent: TelegramBuiltinTheme, wallpaper: PaletteWallpaper, copyright: String,
        accentList: [PaletteAccentColor], basicAccent: PlatformColor, background: PlatformColor, text: PlatformColor, grayText: PlatformColor, link: PlatformColor,
        accent: PlatformColor, redUI: PlatformColor, greenUI: PlatformColor, blackTransparent: PlatformColor, grayTransparent: PlatformColor, grayUI: PlatformColor,
        darkGrayText: PlatformColor, accentSelect: PlatformColor, selectText: PlatformColor, border: PlatformColor, grayBackground: PlatformColor, grayForeground: PlatformColor,
        grayIcon: PlatformColor, accentIcon: PlatformColor, badgeMuted: PlatformColor, badge: PlatformColor, indicatorColor: PlatformColor, selectMessage: PlatformColor,
        monospacedPre: PlatformColor, monospacedCode: PlatformColor, monospacedPreBubble_incoming: PlatformColor, monospacedPreBubble_outgoing: PlatformColor,
        monospacedCodeBubble_incoming: PlatformColor, monospacedCodeBubble_outgoing: PlatformColor, selectTextBubble_incoming: PlatformColor,
        selectTextBubble_outgoing: PlatformColor, bubbleBackground_incoming: PlatformColor, bubbleBackground_outgoing: [PlatformColor], bubbleBorder_incoming: PlatformColor,
        bubbleBorder_outgoing: PlatformColor, grayTextBubble_incoming: PlatformColor, grayTextBubble_outgoing: PlatformColor, grayIconBubble_incoming: PlatformColor,
        grayIconBubble_outgoing: PlatformColor, accentIconBubble_incoming: PlatformColor, accentIconBubble_outgoing: PlatformColor, linkBubble_incoming: PlatformColor,
        linkBubble_outgoing: PlatformColor, textBubble_incoming: PlatformColor, textBubble_outgoing: PlatformColor, selectMessageBubble: PlatformColor,
        fileActivityBackground: PlatformColor, fileActivityForeground: PlatformColor, fileActivityBackgroundBubble_incoming: PlatformColor,
        fileActivityBackgroundBubble_outgoing: PlatformColor, fileActivityForegroundBubble_incoming: PlatformColor,
        fileActivityForegroundBubble_outgoing: PlatformColor, waveformBackground: PlatformColor, waveformForeground: PlatformColor,
        waveformBackgroundBubble_incoming: PlatformColor, waveformBackgroundBubble_outgoing: PlatformColor, waveformForegroundBubble_incoming: PlatformColor,
        waveformForegroundBubble_outgoing: PlatformColor, webPreviewActivity: PlatformColor, webPreviewActivityBubble_incoming: PlatformColor,
        webPreviewActivityBubble_outgoing: PlatformColor, redBubble_incoming: PlatformColor, redBubble_outgoing: PlatformColor, greenBubble_incoming: PlatformColor,
        greenBubble_outgoing: PlatformColor, chatReplyTitle: PlatformColor, chatReplyTextEnabled: PlatformColor, chatReplyTextDisabled: PlatformColor,
        chatReplyTitleBubble_incoming: PlatformColor, chatReplyTitleBubble_outgoing: PlatformColor, chatReplyTextEnabledBubble_incoming: PlatformColor,
        chatReplyTextEnabledBubble_outgoing: PlatformColor, chatReplyTextDisabledBubble_incoming: PlatformColor, chatReplyTextDisabledBubble_outgoing: PlatformColor,
        groupPeerNameRed: PlatformColor, groupPeerNameOrange: PlatformColor, groupPeerNameViolet: PlatformColor, groupPeerNameGreen: PlatformColor,
        groupPeerNameCyan: PlatformColor, groupPeerNameLightBlue: PlatformColor, groupPeerNameBlue: PlatformColor, peerAvatarRedTop: PlatformColor,
        peerAvatarRedBottom: PlatformColor, peerAvatarOrangeTop: PlatformColor, peerAvatarOrangeBottom: PlatformColor, peerAvatarVioletTop: PlatformColor,
        peerAvatarVioletBottom: PlatformColor, peerAvatarGreenTop: PlatformColor, peerAvatarGreenBottom: PlatformColor, peerAvatarCyanTop: PlatformColor,
        peerAvatarCyanBottom: PlatformColor, peerAvatarBlueTop: PlatformColor, peerAvatarBlueBottom: PlatformColor, peerAvatarPinkTop: PlatformColor,
        peerAvatarPinkBottom: PlatformColor, bubbleBackgroundHighlight_incoming: PlatformColor, bubbleBackgroundHighlight_outgoing: PlatformColor,
        chatDateActive: PlatformColor, chatDateText: PlatformColor, revealAction_neutral1_background: PlatformColor, revealAction_neutral1_foreground: PlatformColor,
        revealAction_neutral2_background: PlatformColor, revealAction_neutral2_foreground: PlatformColor, revealAction_destructive_background: PlatformColor,
        revealAction_destructive_foreground: PlatformColor, revealAction_constructive_background: PlatformColor, revealAction_constructive_foreground: PlatformColor,
        revealAction_accent_background: PlatformColor, revealAction_accent_foreground: PlatformColor, revealAction_warning_background: PlatformColor,
        revealAction_warning_foreground: PlatformColor, revealAction_inactive_background: PlatformColor, revealAction_inactive_foreground: PlatformColor,
        chatBackground: PlatformColor, listBackground: PlatformColor, listGrayText: PlatformColor, grayHighlight: PlatformColor, focusAnimationColor: PlatformColor,
        premium: PlatformColor, vibrant: PlatformColor
    ) {
        let info = PaletteInfo(isNative: isNative, isDark: isDark, tinted: tinted, name: name, parent: parent, wallpaper: wallpaper, copyright: copyright, accentList: accentList)
        let colors = [
            basicAccent, background, text, grayText, link, accent, redUI, greenUI, blackTransparent, grayTransparent, grayUI, darkGrayText,
            accentSelect, selectText, border, grayBackground, grayForeground, grayIcon, accentIcon, badgeMuted, badge, indicatorColor, selectMessage,
            monospacedPre, monospacedCode, monospacedPreBubble_incoming, monospacedPreBubble_outgoing, monospacedCodeBubble_incoming,
            monospacedCodeBubble_outgoing, selectTextBubble_incoming, selectTextBubble_outgoing, bubbleBackground_incoming, bubbleBorder_incoming,
            bubbleBorder_outgoing, grayTextBubble_incoming, grayTextBubble_outgoing, grayIconBubble_incoming, grayIconBubble_outgoing,
            accentIconBubble_incoming, accentIconBubble_outgoing, linkBubble_incoming, linkBubble_outgoing, textBubble_incoming, textBubble_outgoing,
            selectMessageBubble, fileActivityBackground, fileActivityForeground, fileActivityBackgroundBubble_incoming,
            fileActivityBackgroundBubble_outgoing, fileActivityForegroundBubble_incoming, fileActivityForegroundBubble_outgoing, waveformBackground,
            waveformForeground, waveformBackgroundBubble_incoming, waveformBackgroundBubble_outgoing, waveformForegroundBubble_incoming,
            waveformForegroundBubble_outgoing, webPreviewActivity, webPreviewActivityBubble_incoming, webPreviewActivityBubble_outgoing,
            redBubble_incoming, redBubble_outgoing, greenBubble_incoming, greenBubble_outgoing, chatReplyTitle, chatReplyTextEnabled,
            chatReplyTextDisabled, chatReplyTitleBubble_incoming, chatReplyTitleBubble_outgoing, chatReplyTextEnabledBubble_incoming,
            chatReplyTextEnabledBubble_outgoing, chatReplyTextDisabledBubble_incoming, chatReplyTextDisabledBubble_outgoing, groupPeerNameRed,
            groupPeerNameOrange, groupPeerNameViolet, groupPeerNameGreen, groupPeerNameCyan, groupPeerNameLightBlue, groupPeerNameBlue,
            peerAvatarRedTop, peerAvatarRedBottom, peerAvatarOrangeTop, peerAvatarOrangeBottom, peerAvatarVioletTop, peerAvatarVioletBottom,
            peerAvatarGreenTop, peerAvatarGreenBottom, peerAvatarCyanTop, peerAvatarCyanBottom, peerAvatarBlueTop, peerAvatarBlueBottom,
            peerAvatarPinkTop, peerAvatarPinkBottom, bubbleBackgroundHighlight_incoming, bubbleBackgroundHighlight_outgoing, chatDateActive,
            chatDateText, revealAction_neutral1_background, revealAction_neutral1_foreground, revealAction_neutral2_background,
            revealAction_neutral2_foreground, revealAction_destructive_background, revealAction_destructive_foreground,
            revealAction_constructive_background, revealAction_constructive_foreground, revealAction_accent_background,
            revealAction_accent_foreground, revealAction_warning_background, revealAction_warning_foreground, revealAction_inactive_background,
            revealAction_inactive_foreground, chatBackground, listBackground, listGrayText, grayHighlight, focusAnimationColor, premium, vibrant
        ]
        self.init(normalizing: info, colors: colors, outgoing: bubbleBackground_outgoing)
    }

    convenience init(normalizing info: PaletteInfo, colors: [PlatformColor], outgoing: [PlatformColor]) {
        var colors = colors
        for key in PaletteColor.all where key.isOpaque {
            colors[key.rawValue] = colors[key.rawValue].withAlphaComponent(1.0)
        }
        let outgoing = outgoing.map { $0.withAlphaComponent(1.0) }
        let blendedOutgoing = outgoing.reduce(outgoing.first!) { $0.blended(withFraction: 0.5, of: $1) }
        func keepReadable(_ keys: [PaletteColor], on background: PlatformColor, replacement: PlatformColor) {
            for key in keys where colors[key.rawValue].isTooCloseHSV(to: background) {
                colors[key.rawValue] = replacement.brightnessAdjustedColor
            }
        }
        let background = colors[PaletteColor.background.rawValue]
        keepReadable([.link, .text, .accent, .accentIcon, .grayIcon, .grayText, .accentSelect], on: background, replacement: background)
        keepReadable([.textBubble_incoming], on: colors[PaletteColor.bubbleBackground_incoming.rawValue], replacement: blendedOutgoing)
        keepReadable([.textBubble_outgoing, .grayTextBubble_incoming, .grayTextBubble_outgoing, .grayIconBubble_incoming, .grayIconBubble_outgoing,
                      .accentIconBubble_incoming, .accentIconBubble_outgoing], on: blendedOutgoing, replacement: blendedOutgoing)
        for key in PaletteColor.all where !key.keepsAlpha {
            let color = colors[key.rawValue]
            colors[key.rawValue] = color.withAlphaComponent(max(0.6, color.alphaComponent))
        }
        self.init(info, colors: colors, outgoing: outgoing)
    }

    private static func signature(_ colors: [PlatformColor], _ outgoing: [PlatformColor]) -> UInt64 {
        var signature: UInt64 = 0xcbf29ce484222325
        func combine(_ color: PlatformColor) { signature = (signature ^ UInt64(color.argb)) &* 0x100000001b3 }
        for key in PaletteColor.all {
            combine(colors[key.rawValue])
            if key == .bubbleBackground_incoming {
                outgoing.forEach(combine)
            }
        }
        return signature
    }

    var info: PaletteInfo {
        return PaletteInfo(isNative: isNative, isDark: isDark, tinted: tinted, name: name, parent: parent, wallpaper: wallpaper, copyright: copyright, accentList: accentList)
    }

    @inlinable public final subscript(key: PaletteColor) -> PlatformColor {
        return isLive ? liveColor(key) : colors[key.rawValue]
    }

    @usableFromInline func liveColor(_ key: PaletteColor) -> PlatformColor {
        return colors[key.rawValue]
    }

    public var bubbleBackground_outgoing: [PlatformColor] {
        return outgoing
    }

    @inlinable public final var basicAccent: PlatformColor { self[.basicAccent] }
    @inlinable public final var background: PlatformColor { self[.background] }
    @inlinable public final var text: PlatformColor { self[.text] }
    @inlinable public final var grayText: PlatformColor { self[.grayText] }
    @inlinable public final var link: PlatformColor { self[.link] }
    @inlinable public final var accent: PlatformColor { self[.accent] }
    @inlinable public final var redUI: PlatformColor { self[.redUI] }
    @inlinable public final var greenUI: PlatformColor { self[.greenUI] }
    @inlinable public final var blackTransparent: PlatformColor { self[.blackTransparent] }
    @inlinable public final var grayTransparent: PlatformColor { self[.grayTransparent] }
    @inlinable public final var grayUI: PlatformColor { self[.grayUI] }
    @inlinable public final var darkGrayText: PlatformColor { self[.darkGrayText] }
    @inlinable public final var accentSelect: PlatformColor { self[.accentSelect] }
    @inlinable public final var selectText: PlatformColor { self[.selectText] }
    @inlinable public final var border: PlatformColor { self[.border] }
    @inlinable public final var grayBackground: PlatformColor { self[.grayBackground] }
    @inlinable public final var grayForeground: PlatformColor { self[.grayForeground] }
    @inlinable public final var grayIcon: PlatformColor { self[.grayIcon] }
    @inlinable public final var accentIcon: PlatformColor { self[.accentIcon] }
    @inlinable public final var badgeMuted: PlatformColor { self[.badgeMuted] }
    @inlinable public final var badge: PlatformColor { self[.badge] }
    @inlinable public final var indicatorColor: PlatformColor { self[.indicatorColor] }
    @inlinable public final var selectMessage: PlatformColor { self[.selectMessage] }
    @inlinable public final var monospacedPre: PlatformColor { self[.monospacedPre] }
    @inlinable public final var monospacedCode: PlatformColor { self[.monospacedCode] }
    @inlinable public final var monospacedPreBubble_incoming: PlatformColor { self[.monospacedPreBubble_incoming] }
    @inlinable public final var monospacedPreBubble_outgoing: PlatformColor { self[.monospacedPreBubble_outgoing] }
    @inlinable public final var monospacedCodeBubble_incoming: PlatformColor { self[.monospacedCodeBubble_incoming] }
    @inlinable public final var monospacedCodeBubble_outgoing: PlatformColor { self[.monospacedCodeBubble_outgoing] }
    @inlinable public final var selectTextBubble_incoming: PlatformColor { self[.selectTextBubble_incoming] }
    @inlinable public final var selectTextBubble_outgoing: PlatformColor { self[.selectTextBubble_outgoing] }
    @inlinable public final var bubbleBackground_incoming: PlatformColor { self[.bubbleBackground_incoming] }
    @inlinable public final var bubbleBorder_incoming: PlatformColor { self[.bubbleBorder_incoming] }
    @inlinable public final var bubbleBorder_outgoing: PlatformColor { self[.bubbleBorder_outgoing] }
    @inlinable public final var grayTextBubble_incoming: PlatformColor { self[.grayTextBubble_incoming] }
    @inlinable public final var grayTextBubble_outgoing: PlatformColor { self[.grayTextBubble_outgoing] }
    @inlinable public final var grayIconBubble_incoming: PlatformColor { self[.grayIconBubble_incoming] }
    @inlinable public final var grayIconBubble_outgoing: PlatformColor { self[.grayIconBubble_outgoing] }
    @inlinable public final var accentIconBubble_incoming: PlatformColor { self[.accentIconBubble_incoming] }
    @inlinable public final var accentIconBubble_outgoing: PlatformColor { self[.accentIconBubble_outgoing] }
    @inlinable public final var linkBubble_incoming: PlatformColor { self[.linkBubble_incoming] }
    @inlinable public final var linkBubble_outgoing: PlatformColor { self[.linkBubble_outgoing] }
    @inlinable public final var textBubble_incoming: PlatformColor { self[.textBubble_incoming] }
    @inlinable public final var textBubble_outgoing: PlatformColor { self[.textBubble_outgoing] }
    @inlinable public final var selectMessageBubble: PlatformColor { self[.selectMessageBubble] }
    @inlinable public final var fileActivityBackground: PlatformColor { self[.fileActivityBackground] }
    @inlinable public final var fileActivityForeground: PlatformColor { self[.fileActivityForeground] }
    @inlinable public final var fileActivityBackgroundBubble_incoming: PlatformColor { self[.fileActivityBackgroundBubble_incoming] }
    @inlinable public final var fileActivityBackgroundBubble_outgoing: PlatformColor { self[.fileActivityBackgroundBubble_outgoing] }
    @inlinable public final var fileActivityForegroundBubble_incoming: PlatformColor { self[.fileActivityForegroundBubble_incoming] }
    @inlinable public final var fileActivityForegroundBubble_outgoing: PlatformColor { self[.fileActivityForegroundBubble_outgoing] }
    @inlinable public final var waveformBackground: PlatformColor { self[.waveformBackground] }
    @inlinable public final var waveformForeground: PlatformColor { self[.waveformForeground] }
    @inlinable public final var waveformBackgroundBubble_incoming: PlatformColor { self[.waveformBackgroundBubble_incoming] }
    @inlinable public final var waveformBackgroundBubble_outgoing: PlatformColor { self[.waveformBackgroundBubble_outgoing] }
    @inlinable public final var waveformForegroundBubble_incoming: PlatformColor { self[.waveformForegroundBubble_incoming] }
    @inlinable public final var waveformForegroundBubble_outgoing: PlatformColor { self[.waveformForegroundBubble_outgoing] }
    @inlinable public final var webPreviewActivity: PlatformColor { self[.webPreviewActivity] }
    @inlinable public final var webPreviewActivityBubble_incoming: PlatformColor { self[.webPreviewActivityBubble_incoming] }
    @inlinable public final var webPreviewActivityBubble_outgoing: PlatformColor { self[.webPreviewActivityBubble_outgoing] }
    @inlinable public final var redBubble_incoming: PlatformColor { self[.redBubble_incoming] }
    @inlinable public final var redBubble_outgoing: PlatformColor { self[.redBubble_outgoing] }
    @inlinable public final var greenBubble_incoming: PlatformColor { self[.greenBubble_incoming] }
    @inlinable public final var greenBubble_outgoing: PlatformColor { self[.greenBubble_outgoing] }
    @inlinable public final var chatReplyTitle: PlatformColor { self[.chatReplyTitle] }
    @inlinable public final var chatReplyTextEnabled: PlatformColor { self[.chatReplyTextEnabled] }
    @inlinable public final var chatReplyTextDisabled: PlatformColor { self[.chatReplyTextDisabled] }
    @inlinable public final var chatReplyTitleBubble_incoming: PlatformColor { self[.chatReplyTitleBubble_incoming] }
    @inlinable public final var chatReplyTitleBubble_outgoing: PlatformColor { self[.chatReplyTitleBubble_outgoing] }
    @inlinable public final var chatReplyTextEnabledBubble_incoming: PlatformColor { self[.chatReplyTextEnabledBubble_incoming] }
    @inlinable public final var chatReplyTextEnabledBubble_outgoing: PlatformColor { self[.chatReplyTextEnabledBubble_outgoing] }
    @inlinable public final var chatReplyTextDisabledBubble_incoming: PlatformColor { self[.chatReplyTextDisabledBubble_incoming] }
    @inlinable public final var chatReplyTextDisabledBubble_outgoing: PlatformColor { self[.chatReplyTextDisabledBubble_outgoing] }
    @inlinable public final var groupPeerNameRed: PlatformColor { self[.groupPeerNameRed] }
    @inlinable public final var groupPeerNameOrange: PlatformColor { self[.groupPeerNameOrange] }
    @inlinable public final var groupPeerNameViolet: PlatformColor { self[.groupPeerNameViolet] }
    @inlinable public final var groupPeerNameGreen: PlatformColor { self[.groupPeerNameGreen] }
    @inlinable public final var groupPeerNameCyan: PlatformColor { self[.groupPeerNameCyan] }
    @inlinable public final var groupPeerNameLightBlue: PlatformColor { self[.groupPeerNameLightBlue] }
    @inlinable public final var groupPeerNameBlue: PlatformColor { self[.groupPeerNameBlue] }
    @inlinable public final var peerAvatarRedTop: PlatformColor { self[.peerAvatarRedTop] }
    @inlinable public final var peerAvatarRedBottom: PlatformColor { self[.peerAvatarRedBottom] }
    @inlinable public final var peerAvatarOrangeTop: PlatformColor { self[.peerAvatarOrangeTop] }
    @inlinable public final var peerAvatarOrangeBottom: PlatformColor { self[.peerAvatarOrangeBottom] }
    @inlinable public final var peerAvatarVioletTop: PlatformColor { self[.peerAvatarVioletTop] }
    @inlinable public final var peerAvatarVioletBottom: PlatformColor { self[.peerAvatarVioletBottom] }
    @inlinable public final var peerAvatarGreenTop: PlatformColor { self[.peerAvatarGreenTop] }
    @inlinable public final var peerAvatarGreenBottom: PlatformColor { self[.peerAvatarGreenBottom] }
    @inlinable public final var peerAvatarCyanTop: PlatformColor { self[.peerAvatarCyanTop] }
    @inlinable public final var peerAvatarCyanBottom: PlatformColor { self[.peerAvatarCyanBottom] }
    @inlinable public final var peerAvatarBlueTop: PlatformColor { self[.peerAvatarBlueTop] }
    @inlinable public final var peerAvatarBlueBottom: PlatformColor { self[.peerAvatarBlueBottom] }
    @inlinable public final var peerAvatarPinkTop: PlatformColor { self[.peerAvatarPinkTop] }
    @inlinable public final var peerAvatarPinkBottom: PlatformColor { self[.peerAvatarPinkBottom] }
    @inlinable public final var bubbleBackgroundHighlight_incoming: PlatformColor { self[.bubbleBackgroundHighlight_incoming] }
    @inlinable public final var bubbleBackgroundHighlight_outgoing: PlatformColor { self[.bubbleBackgroundHighlight_outgoing] }
    @inlinable public final var chatDateActive: PlatformColor { self[.chatDateActive] }
    @inlinable public final var chatDateText: PlatformColor { self[.chatDateText] }
    @inlinable public final var revealAction_neutral1_background: PlatformColor { self[.revealAction_neutral1_background] }
    @inlinable public final var revealAction_neutral1_foreground: PlatformColor { self[.revealAction_neutral1_foreground] }
    @inlinable public final var revealAction_neutral2_background: PlatformColor { self[.revealAction_neutral2_background] }
    @inlinable public final var revealAction_neutral2_foreground: PlatformColor { self[.revealAction_neutral2_foreground] }
    @inlinable public final var revealAction_destructive_background: PlatformColor { self[.revealAction_destructive_background] }
    @inlinable public final var revealAction_destructive_foreground: PlatformColor { self[.revealAction_destructive_foreground] }
    @inlinable public final var revealAction_constructive_background: PlatformColor { self[.revealAction_constructive_background] }
    @inlinable public final var revealAction_constructive_foreground: PlatformColor { self[.revealAction_constructive_foreground] }
    @inlinable public final var revealAction_accent_background: PlatformColor { self[.revealAction_accent_background] }
    @inlinable public final var revealAction_accent_foreground: PlatformColor { self[.revealAction_accent_foreground] }
    @inlinable public final var revealAction_warning_background: PlatformColor { self[.revealAction_warning_background] }
    @inlinable public final var revealAction_warning_foreground: PlatformColor { self[.revealAction_warning_foreground] }
    @inlinable public final var revealAction_inactive_background: PlatformColor { self[.revealAction_inactive_background] }
    @inlinable public final var revealAction_inactive_foreground: PlatformColor { self[.revealAction_inactive_foreground] }
    @inlinable public final var chatBackground: PlatformColor { self[.chatBackground] }
    @inlinable public final var listBackground: PlatformColor { self[.listBackground] }
    @inlinable public final var listGrayText: PlatformColor { self[.listGrayText] }
    @inlinable public final var grayHighlight: PlatformColor { self[.grayHighlight] }
    @inlinable public final var focusAnimationColor: PlatformColor { self[.focusAnimationColor] }
    @inlinable public final var premium: PlatformColor { self[.premium] }
    @inlinable public final var vibrant: PlatformColor { self[.vibrant] }

    public var blendedOutgoingColors: PlatformColor {
        let first = bubbleBackground_outgoing.first!
        return bubbleBackground_outgoing.reduce(first, {
            $0.blended(withFraction: 0.5, of: $1.withAlphaComponent(1))
        })
    }

    public var underSelectedColor: PlatformColor {
        return storedUnderSelectedColor
    }

    public var listSelectionText: PlatformColor {
        return parent.isMonochrome ? text : underSelectedColor
    }

    public var listSelectionGrayText: PlatformColor {
        return parent.isMonochrome ? darkGrayText : underSelectedColor
    }

    public var hasSubtleListSelection: Bool {
        return parent.isMonochrome
    }

    static func underSelectedColor(accent: PlatformColor, background: PlatformColor, parent: TelegramBuiltinTheme) -> PlatformColor {
        if parent.isMonochrome, abs(accent.lightness - background.lightness) > 0.5 {
            return background
        }
        return onFill(accent)
    }

    public func onFillColor(_ fill: PlatformColor) -> PlatformColor {
        return ColorPalette.onFill(fill)
    }

    private static func onFill(_ fill: PlatformColor) -> PlatformColor {
        func apcaContrast(text: PlatformColor, background: PlatformColor) -> CGFloat {
            func apcaLuminance(_ color: PlatformColor) -> CGFloat {
                let color = color.sRGB
                let y = 0.2126729 * pow(color.redComponent, 2.4) + 0.7151522 * pow(color.greenComponent, 2.4) + 0.0721750 * pow(color.blueComponent, 2.4)
                return y < 0.022 ? y + pow(0.022 - y, 1.414) : y
            }

            let textY = apcaLuminance(text)
            let backgroundY = apcaLuminance(background)
            if abs(backgroundY - textY) < 0.0005 {
                return 0
            }
            if backgroundY > textY {
                let sapc = (pow(backgroundY, 0.56) - pow(textY, 0.57)) * 1.14
                return sapc < 0.1 ? 0 : (sapc - 0.027) * 100
            }
            let sapc = (pow(backgroundY, 0.65) - pow(textY, 0.62)) * 1.14
            return sapc > -0.1 ? 0 : (sapc + 0.027) * 100
        }

        let white = PlatformColor(0xffffff)
        let black = PlatformColor(0x000000)
        let onWhite = abs(apcaContrast(text: white, background: fill))
        let onBlack = abs(apcaContrast(text: black, background: fill))
        return onWhite < 45 && onBlack > onWhite + 15 ? black : white
    }

    public func peerColors(_ index: Int) -> (top: PlatformColor, bottom: PlatformColor) {
        let colors: [(top: PlatformColor, bottom: PlatformColor)] = [
            (peerAvatarRedTop, peerAvatarRedBottom),
            (peerAvatarOrangeTop, peerAvatarOrangeBottom),
            (peerAvatarVioletTop, peerAvatarVioletBottom),
            (peerAvatarGreenTop, peerAvatarGreenBottom),
            (peerAvatarCyanTop, peerAvatarCyanBottom),
            (peerAvatarBlueTop, peerAvatarBlueBottom),
            (peerAvatarPinkTop, peerAvatarPinkBottom)
        ]

        return colors[abs(index) % colors.count]
    }

    public var namedColors: [(name: String, color: PlatformColor)] {
        let derived = [("underSelectedColor", storedUnderSelectedColor), ("listSelectionBackground", listSelectionBackground), ("elevatedBackground", elevatedBackground)]
        return PaletteColor.exportOrder.map { ($0.stringValue, colors[$0.rawValue]) } + derived
    }

    public var toString: String {
        var string: String = ""
        string += "isDark = \(self.isDark ? 1 : 0)\n"
        string += "tinted = \(self.tinted ? 1 : 0)\n"
        string += "name = \(self.name)\n"
        string += "//Fallback for parameters which didn't define. Available values: day, dayClassic, dark, nightAccent\n"
        string += "parent = \(self.parent.rawValue)\n"
        string += "copyright = \(self.copyright)\n"
        for (name, color) in namedColors {
            if name == "chatBackground" {
                string += "//Parameter is usually using for minimalistic chat mode, but also works as fallback for bubbles if wallpaper not installed\n"
            }
            string += "\(name) = \(color.hexString.lowercased())\n"
        }
        if !bubbleBackground_outgoing.isEmpty {
            string += "bubbleBackground_outgoing = \(bubbleBackground_outgoing.map { $0.hexString.lowercased() }.joined(separator: ","))\n"
        }
        string += "//Parameter only affects bubble chat mode. Available values: none, builtin, hexColor or url to cloud backgound like a t.me/bg/%slug%\n"
        string += "wallpaper = \(wallpaper.toString)\n"
        return string
    }

    public func withoutAccentColor() -> ColorPalette {
        switch self.name {
        case whitePalette.name:
            return whitePalette
        case "Night Blue":
            return nightAccentPalette
        case nightAccentPalette.name:
            return nightAccentPalette
        case darkPalette.name:
            return darkPalette
        case dayClassicPalette.name:
            return dayClassicPalette
        case systemPalette.name:
            return systemPalette
        case monochromePalette.name:
            return monochromePalette
        case monochromeDarkPalette.name:
            return monochromeDarkPalette
        case "Mojave":
            return darkPalette
        default:
            return self
        }
    }

    public func withMediaBubbleColors(fill: PlatformColor, text: PlatformColor, accent: PlatformColor) -> ColorPalette {
        let highlight = fill.blended(withFraction: 0.12, of: text)
        let colors = PaletteColor.all.map { key -> PlatformColor in
            switch key {
            case .background, .bubbleBackground_incoming, .bubbleBorder_incoming, .bubbleBorder_outgoing, .fileActivityForegroundBubble_incoming,
                 .fileActivityForegroundBubble_outgoing, .chatBackground, .listBackground:
                return fill
            case .text, .monospacedPreBubble_incoming, .monospacedPreBubble_outgoing, .monospacedCodeBubble_incoming, .monospacedCodeBubble_outgoing,
                 .textBubble_incoming, .textBubble_outgoing, .chatReplyTextEnabledBubble_incoming, .chatReplyTextEnabledBubble_outgoing:
                return text
            case .grayText, .link, .accent, .accentSelect, .accentIcon, .grayTextBubble_incoming, .grayTextBubble_outgoing, .grayIconBubble_incoming,
                 .grayIconBubble_outgoing, .accentIconBubble_incoming, .accentIconBubble_outgoing, .linkBubble_incoming, .linkBubble_outgoing,
                 .fileActivityBackgroundBubble_incoming, .fileActivityBackgroundBubble_outgoing, .waveformForegroundBubble_incoming,
                 .waveformForegroundBubble_outgoing, .webPreviewActivity, .webPreviewActivityBubble_incoming, .webPreviewActivityBubble_outgoing,
                 .chatReplyTitleBubble_incoming, .chatReplyTitleBubble_outgoing, .chatReplyTextDisabledBubble_incoming, .chatReplyTextDisabledBubble_outgoing:
                return accent
            case .bubbleBackgroundHighlight_incoming, .bubbleBackgroundHighlight_outgoing:
                return highlight
            default:
                return self[key]
            }
        }
        return ColorPalette(info, colors: colors, outgoing: [fill])
    }

    public func withUpdatedName(_ name: String) -> ColorPalette {
        var info = self.info
        info.name = name
        return ColorPalette(info, colors: PaletteColor.all.map { self[$0] }, outgoing: bubbleBackground_outgoing)
    }

    public func withUpdatedWallpaper(_ wallpaper: PaletteWallpaper) -> ColorPalette {
        var info = self.info
        info.wallpaper = wallpaper
        let outgoing = bubbleBackground_outgoing
        return ColorPalette(normalizing: info, colors: PaletteColor.all.map { self[$0] }, outgoing: outgoing)
    }

    public func withAccentColor(_ color: PaletteAccentColor, disableTint: Bool = false) -> ColorPalette {
        let accent = color.accent
        let hsb = accent.hsb
        let adjusted = PlatformColor(hue: hsb.0, saturation: hsb.1, brightness: max(hsb.2, 0.18), alpha: 1)

        let outgoing: [PlatformColor]
        let blended: PlatformColor
        if let messages = color.messages, let first = messages.first {
            outgoing = messages
            blended = messages.reduce(first) { $0.blended(withFraction: 0.5, of: $1) }
        } else {
            if parent == .dayClassic {
                let hsb = adjusted.hsb
                blended = PlatformColor(hue: hsb.0, saturation: hsb.1 > 0 && hsb.2 > 0 ? 0.14 : 0, brightness: 0.79 + hsb.2 * 0.21, alpha: 1)
            } else {
                blended = accent
            }
            outgoing = [blended]
        }

        let first = outgoing[0]
        let light = first.lightness > 0.75
        let white = PlatformColor(rgb: 0xffffff)
        let text = light ? PlatformColor(rgb: 0) : white
        let shade = light
            ? first.withMultiplied(hue: 1.344 * 0.75, saturation: 4.554 * 1.1, brightness: 0.549)
            : text.withMultiplied(hue: 0.956, saturation: 0.17, brightness: 1.0)
        let secondary = light ? shade.withAlphaComponent(0.8) : shade
        let backgroundActivity = light ? secondary.withAlphaComponent(1) : white
        let silentWaveform = PlatformColor(0xffffff, 0)

        let tintColors = tinted && !disableTint ? TintedPaletteColors(adjusted) : nil
        let replacements = PaletteAccentColors(
            accent: accent, white: white, primaryText: text, secondaryText: secondary,
            backgroundActivity: backgroundActivity, link: light ? secondary : white,
            fileForeground: light ? white : accent, replyText: light ? text : secondary,
            incomingWaveform: accent.withAlphaComponent(0.6),
            waveformForeground: light ? secondary : silentWaveform,
            waveformBackground: light ? shade.withAlphaComponent(0.4) : silentWaveform,
            border: blended.withAlphaComponent(0.7),
            highlight: (light ? first : blended).withMultiplied(hue: 1.024, saturation: 0.9, brightness: 0.9),
            selection: light ? first.lighter(amount: 0.2) : nil, tint: tintColors
        )
        let colors = PaletteColor.all.map { replacements.color(for: $0) ?? self[$0] }
        return ColorPalette(normalizing: info, colors: colors, outgoing: outgoing)
    }
}


private struct PaletteAccentColors {
    let accent: PlatformColor
    let white: PlatformColor
    let primaryText: PlatformColor
    let secondaryText: PlatformColor
    let backgroundActivity: PlatformColor
    let link: PlatformColor
    let fileForeground: PlatformColor
    let replyText: PlatformColor
    let incomingWaveform: PlatformColor
    let waveformForeground: PlatformColor
    let waveformBackground: PlatformColor
    let border: PlatformColor
    let highlight: PlatformColor
    let selection: PlatformColor?
    let tint: TintedPaletteColors?

    func color(for key: PaletteColor) -> PlatformColor? {
        switch key {
        case .link, .accent, .accentSelect, .accentIcon, .badge, .fileActivityBackground, .fileActivityBackgroundBubble_incoming, .waveformForeground,
             .waveformForegroundBubble_incoming, .webPreviewActivity, .chatReplyTitle, .chatReplyTitleBubble_incoming:
            return accent
        case .monospacedPreBubble_outgoing, .monospacedCodeBubble_outgoing, .textBubble_outgoing:
            return primaryText
        case .grayTextBubble_outgoing, .grayIconBubble_outgoing, .chatReplyTitleBubble_outgoing, .chatReplyTextDisabledBubble_outgoing:
            return secondaryText
        case .accentIconBubble_outgoing, .linkBubble_outgoing:
            return link
        case .fileActivityBackgroundBubble_outgoing, .webPreviewActivityBubble_outgoing:
            return backgroundActivity
        case .fileActivityForegroundBubble_incoming:
            return white
        case .fileActivityForegroundBubble_outgoing:
            return fileForeground
        case .waveformBackgroundBubble_incoming:
            return incomingWaveform
        case .waveformBackgroundBubble_outgoing:
            return waveformBackground
        case .waveformForegroundBubble_outgoing:
            return waveformForeground
        case .chatReplyTextEnabledBubble_outgoing:
            return replyText
        case .bubbleBorder_outgoing:
            return border
        case .bubbleBackgroundHighlight_outgoing:
            return highlight
        case .selectTextBubble_outgoing:
            return selection
        case .background:
            return tint?.background
        case .border:
            return tint?.border
        case .grayBackground, .grayForeground:
            return tint?.graySurface
        case .selectMessage:
            return tint?.selection
        case .bubbleBackground_incoming:
            return tint?.incomingBubble
        case .bubbleBorder_incoming, .bubbleBackgroundHighlight_incoming:
            return tint?.incomingBorder
        case .chatBackground:
            return tint?.chatBackground
        case .listBackground:
            return tint?.listBackground
        case .grayHighlight:
            return tint?.grayHighlight
        default:
            return nil
        }
    }
}

private struct TintedPaletteColors {
    let background: PlatformColor
    let border: PlatformColor
    let graySurface: PlatformColor
    let incomingBubble: PlatformColor
    let incomingBorder: PlatformColor
    let chatBackground: PlatformColor
    let selection: PlatformColor
    let listBackground: PlatformColor
    let grayHighlight: PlatformColor

    init(_ accent: PlatformColor) {
        func color(_ saturation: CGFloat, _ brightness: CGFloat) -> PlatformColor {
            accent.withMultiplied(hue: 1.024, saturation: saturation, brightness: brightness)
        }
        background = color(0.585, 0.25)
        border = color(0.585, 0.3)
        graySurface = color(0.573, 0.18)
        incomingBubble = color(0.573, 0.28)
        incomingBorder = color(0.573, 0.38)
        chatBackground = color(0.570, 0.14)
        selection = color(0.570, 0.3)
        listBackground = color(0.572, 0.16)
        grayHighlight = background.darker(amount: 0.08)
    }
}

public func makeThemePalette(
    isNative: Bool, isDark: Bool, tinted: Bool, name: String, parent: TelegramBuiltinTheme,
    wallpaper: PaletteWallpaper?, copyright: String, accentList: [PaletteAccentColor],
    outgoingColors: [PlatformColor], from source: ColorPalette? = nil,
    color: (String) throws -> PlatformColor?
) rethrows -> ColorPalette {
    let gradient = try outgoingColors.isEmpty ? [color("bubbleBackgroundTop_outgoing"), color("bubbleBackgroundBottom_outgoing")].compactMap { $0 } : outgoingColors
    let fallback = source ?? parent.palette
    let outgoing = gradient.isEmpty ? fallback.bubbleBackground_outgoing : gradient
    let colors = try PaletteColor.all.map { key in
        try color(key.stringValue) ?? key.legacyName.flatMap(color) ?? fallback[key]
    }
    let info = PaletteInfo(
        isNative: isNative, isDark: isDark, tinted: tinted, name: name, parent: parent,
        wallpaper: wallpaper ?? fallback.wallpaper, copyright: copyright, accentList: accentList
    )
    return ColorPalette(normalizing: info, colors: colors, outgoing: outgoing)
}

public enum TelegramBuiltinTheme : String {
    case day = "day"
    case dayClassic = "dayClassic"
    case dark = "dark"
    case nightAccent = "nightAccent"
    case system = "system"
    case monochrome = "monochrome"
    case monochromeDark = "monochromeDark"

    private static let names: [String: TelegramBuiltinTheme] = [
        "Day": .day, "day": .day, "Day Classic": .dayClassic, "dayClassic": .dayClassic, "Dark": .dark, "dark": .dark,
        "Tinted Blue": .nightAccent, "Night Blue": .nightAccent, "nightAccent": .nightAccent, "System": .system, "system": .system,
        "Monochrome": .monochrome, "monochrome": .monochrome, "Monochrome Dark": .monochromeDark, "monochromeDark": .monochromeDark,
    ]

    public init?(rawValue: String) {
        guard let theme = TelegramBuiltinTheme.names[rawValue] else {
            return nil
        }
        self = theme
    }

    public init?(paletteName name: String) {
        guard let theme = TelegramBuiltinTheme(rawValue: name), theme.palette.name == name else {
            return nil
        }
        self = theme
    }

    public var isMonochrome: Bool {
        switch self {
        case .monochrome, .monochromeDark:
            return true
        default:
            return false
        }
    }

    public var palette: ColorPalette {
        switch self {
        case .day:
            return whitePalette
        case .dark:
            return darkPalette
        case .dayClassic:
            return dayClassicPalette
        case .system:
            return systemPalette
        case .nightAccent:
            return nightAccentPalette
        case .monochrome:
            return monochromePalette
        case .monochromeDark:
            return monochromeDarkPalette
        }
    }
}

public let whitePalette = PaletteFile.builtin("day")
public let nightAccentPalette = PaletteFile.builtin("nightAccent")
public let dayClassicPalette = PaletteFile.builtin("dayClassic")
public let darkPalette = PaletteFile.builtin("dark")
public let monochromePalette = PaletteFile.builtin("monochrome")
public let monochromeDarkPalette = PaletteFile.builtin("monochromeDark")
public let systemPalette: ColorPalette = LiveSystemPalette(PaletteFile.builtin("system"))

private func monochromeGray(_ lightness: CGFloat) -> PlatformColor {
    let linear = lightness * lightness * lightness
    let encoded = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    let value = UInt32(max(0, min(255, (encoded * 255).rounded())))
    return PlatformColor(value << 16 | value << 8 | value)
}

public extension ColorPalette { var appearance: PlatformAppearance { parent == .system || isDark ? .dark : .light } }
