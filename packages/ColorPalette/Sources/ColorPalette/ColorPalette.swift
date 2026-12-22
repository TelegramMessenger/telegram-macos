import Colors
import Cocoa
import Strings

public final class InputViewTheme: ValueEquatable {
    public final class Quote: ValueEquatable {
        public let foreground: PeerNameColors.Colors
        public let icon: NSImage
        public let collapse: NSImage
        public let expand: NSImage
        public init(foreground: PeerNameColors.Colors,
                    icon: NSImage,
                    collapse: NSImage,
                    expand: NSImage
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
    public let indicatorColor: NSColor
    public let backgroundColor: NSColor
    public let selectingColor: NSColor
    public let textColor: NSColor
    public let accentColor: NSColor
    public let fontSize: CGFloat
    public let grayTextColor: NSColor
    public init(quote: Quote, indicatorColor: NSColor, backgroundColor: NSColor, selectingColor: NSColor, textColor: NSColor, accentColor: NSColor, grayTextColor: NSColor, fontSize: CGFloat) {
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

    private func copy(quote: PeerNameColors.Colors? = nil, textColor: NSColor? = nil, grayTextColor: NSColor? = nil, fontSize: CGFloat? = nil) -> InputViewTheme {
        return InputViewTheme(
            quote: Quote(foreground: quote ?? self.quote.foreground, icon: self.quote.icon, collapse: self.quote.collapse, expand: self.quote.expand),
            indicatorColor: indicatorColor, backgroundColor: backgroundColor, selectingColor: selectingColor, textColor: textColor ?? self.textColor,
            accentColor: accentColor, grayTextColor: grayTextColor ?? self.grayTextColor, fontSize: fontSize ?? self.fontSize
        )
    }

    private static let currentLock = NSLock()
    private static var currentValue = InputViewTheme(quote: .init(foreground: .init(main: NSColor.accent), icon: NSImage(size: NSSize(width: 1, height: 1)), collapse: NSImage(size: NSSize(width: 1, height: 1)), expand: NSImage(size: NSSize(width: 1, height: 1))), indicatorColor: NSColor.accent, backgroundColor: NSColor.grayBackground, selectingColor: NSColor.selectText, textColor: NSColor.textColor, accentColor: NSColor.accent, grayTextColor: NSColor.grayText, fontSize: 13)
    public static var current: InputViewTheme {
        get { currentLock.lock(); defer { currentLock.unlock() }; return currentValue }
        set { currentLock.lock(); currentValue = newValue; currentLock.unlock() }
    }
    public func withUpdatedQuote(_ colors: PeerNameColors.Colors) -> InputViewTheme { copy(quote: colors) }
    public func withUpdatedPlaceholderColor(_ color: NSColor) -> InputViewTheme { copy(grayTextColor: color) }
    public func withUpdatedFontSize(_ fontSize: CGFloat) -> InputViewTheme { copy(fontSize: fontSize) }
}
public struct SearchTheme {
    public let backgroundColor: NSColor
    public let searchImage:CGImage
    public let clearImage:CGImage
    public let placeholder:()->String
    public let textColor: NSColor
    public let placeholderColor: NSColor
    public init(_ backgroundColor: NSColor, _ searchImage:CGImage, _ clearImage:CGImage, _ placeholder:@escaping()->String, _ textColor: NSColor, _ placeholderColor: NSColor) {
        self.backgroundColor = backgroundColor
        self.searchImage = searchImage
        self.clearImage = clearImage
        self.placeholder = placeholder
        self.textColor = textColor
        self.placeholderColor = placeholderColor
    }
    
}

public enum PaletteWallpaper : Equatable {
    case none
    case url(String)
    case builtin
    case color(NSColor)
    public init?(_ string: String) {
        switch string {
        case "none":
            self = .none
        case "builtin":
            self = .builtin
        default:
            if string.hasPrefix("t.me/bg/") || string.hasPrefix("https://t.me/bg/") || string.hasPrefix("http://t.me/bg/") {
                self = .url(string)
            } else if let color = NSColor(hexString: string) {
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
    
    public let accent: NSColor
    public let messages: [NSColor]?
    public init(_ accent: NSColor, _ messages: [NSColor]? = nil) {
        self.accent = accent.withAlphaComponent(1.0)
        self.messages = messages?.map {
            $0.withAlphaComponent(1.0)
        }
    }

    public init(argb: UInt32, messages: [UInt32]? = nil) {
        self.init(NSColor(argb: argb), messages?.map(NSColor.init(argb:)))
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
    public let listSelectionBackground: NSColor
    public let elevatedBackground: NSColor
    @usableFromInline let colors: ContiguousArray<NSColor>
    let outgoing: [NSColor]
    @usableFromInline let isLive: Bool
    private let storedUnderSelectedColor: NSColor

    init(_ info: PaletteInfo, colors: [NSColor], outgoing: [NSColor], live lookup: ((PaletteColor) -> NSColor)? = nil) {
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
            self.listSelectionBackground = monochromeGray(info.isDark ? 0.38 : 0.91)
            self.elevatedBackground = info.isDark ? monochromeGray(0.26) : background
        } else {
            self.listSelectionBackground = color(.accentSelect)
            self.elevatedBackground = info.isDark ? background.blended(withFraction: 0.06, of: color(.text)) ?? background : background
        }
    }

    public convenience init(
        isNative: Bool, isDark: Bool, tinted: Bool, name: String, parent: TelegramBuiltinTheme, wallpaper: PaletteWallpaper, copyright: String,
        accentList: [PaletteAccentColor], basicAccent: NSColor, background: NSColor, text: NSColor, grayText: NSColor, link: NSColor,
        accent: NSColor, redUI: NSColor, greenUI: NSColor, blackTransparent: NSColor, grayTransparent: NSColor, grayUI: NSColor,
        darkGrayText: NSColor, accentSelect: NSColor, selectText: NSColor, border: NSColor, grayBackground: NSColor, grayForeground: NSColor,
        grayIcon: NSColor, accentIcon: NSColor, badgeMuted: NSColor, badge: NSColor, indicatorColor: NSColor, selectMessage: NSColor,
        monospacedPre: NSColor, monospacedCode: NSColor, monospacedPreBubble_incoming: NSColor, monospacedPreBubble_outgoing: NSColor,
        monospacedCodeBubble_incoming: NSColor, monospacedCodeBubble_outgoing: NSColor, selectTextBubble_incoming: NSColor,
        selectTextBubble_outgoing: NSColor, bubbleBackground_incoming: NSColor, bubbleBackground_outgoing: [NSColor], bubbleBorder_incoming: NSColor,
        bubbleBorder_outgoing: NSColor, grayTextBubble_incoming: NSColor, grayTextBubble_outgoing: NSColor, grayIconBubble_incoming: NSColor,
        grayIconBubble_outgoing: NSColor, accentIconBubble_incoming: NSColor, accentIconBubble_outgoing: NSColor, linkBubble_incoming: NSColor,
        linkBubble_outgoing: NSColor, textBubble_incoming: NSColor, textBubble_outgoing: NSColor, selectMessageBubble: NSColor,
        fileActivityBackground: NSColor, fileActivityForeground: NSColor, fileActivityBackgroundBubble_incoming: NSColor,
        fileActivityBackgroundBubble_outgoing: NSColor, fileActivityForegroundBubble_incoming: NSColor,
        fileActivityForegroundBubble_outgoing: NSColor, waveformBackground: NSColor, waveformForeground: NSColor,
        waveformBackgroundBubble_incoming: NSColor, waveformBackgroundBubble_outgoing: NSColor, waveformForegroundBubble_incoming: NSColor,
        waveformForegroundBubble_outgoing: NSColor, webPreviewActivity: NSColor, webPreviewActivityBubble_incoming: NSColor,
        webPreviewActivityBubble_outgoing: NSColor, redBubble_incoming: NSColor, redBubble_outgoing: NSColor, greenBubble_incoming: NSColor,
        greenBubble_outgoing: NSColor, chatReplyTitle: NSColor, chatReplyTextEnabled: NSColor, chatReplyTextDisabled: NSColor,
        chatReplyTitleBubble_incoming: NSColor, chatReplyTitleBubble_outgoing: NSColor, chatReplyTextEnabledBubble_incoming: NSColor,
        chatReplyTextEnabledBubble_outgoing: NSColor, chatReplyTextDisabledBubble_incoming: NSColor, chatReplyTextDisabledBubble_outgoing: NSColor,
        groupPeerNameRed: NSColor, groupPeerNameOrange: NSColor, groupPeerNameViolet: NSColor, groupPeerNameGreen: NSColor,
        groupPeerNameCyan: NSColor, groupPeerNameLightBlue: NSColor, groupPeerNameBlue: NSColor, peerAvatarRedTop: NSColor,
        peerAvatarRedBottom: NSColor, peerAvatarOrangeTop: NSColor, peerAvatarOrangeBottom: NSColor, peerAvatarVioletTop: NSColor,
        peerAvatarVioletBottom: NSColor, peerAvatarGreenTop: NSColor, peerAvatarGreenBottom: NSColor, peerAvatarCyanTop: NSColor,
        peerAvatarCyanBottom: NSColor, peerAvatarBlueTop: NSColor, peerAvatarBlueBottom: NSColor, peerAvatarPinkTop: NSColor,
        peerAvatarPinkBottom: NSColor, bubbleBackgroundHighlight_incoming: NSColor, bubbleBackgroundHighlight_outgoing: NSColor,
        chatDateActive: NSColor, chatDateText: NSColor, revealAction_neutral1_background: NSColor, revealAction_neutral1_foreground: NSColor,
        revealAction_neutral2_background: NSColor, revealAction_neutral2_foreground: NSColor, revealAction_destructive_background: NSColor,
        revealAction_destructive_foreground: NSColor, revealAction_constructive_background: NSColor, revealAction_constructive_foreground: NSColor,
        revealAction_accent_background: NSColor, revealAction_accent_foreground: NSColor, revealAction_warning_background: NSColor,
        revealAction_warning_foreground: NSColor, revealAction_inactive_background: NSColor, revealAction_inactive_foreground: NSColor,
        chatBackground: NSColor, listBackground: NSColor, listGrayText: NSColor, grayHighlight: NSColor, focusAnimationColor: NSColor,
        premium: NSColor, vibrant: NSColor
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

    convenience init(normalizing info: PaletteInfo, colors: [NSColor], outgoing: [NSColor]) {
        var colors = colors
        for key in PaletteColor.all where key.isOpaque {
            colors[key.rawValue] = colors[key.rawValue].withAlphaComponent(1.0)
        }
        let outgoing = outgoing.map { $0.withAlphaComponent(1.0) }
        let blendedOutgoing = outgoing.reduce(outgoing.first!) { $0.blended(withFraction: 0.5, of: $1)! }
        func keepReadable(_ keys: [PaletteColor], on background: NSColor, replacement: NSColor) {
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
            colors[key.rawValue] = color.withAlphaComponent(max(0.6, color.alpha))
        }
        self.init(info, colors: colors, outgoing: outgoing)
    }

    private static func signature(_ colors: [NSColor], _ outgoing: [NSColor]) -> UInt64 {
        var signature: UInt64 = 0xcbf29ce484222325
        var argbByObject: [ObjectIdentifier: UInt32] = [:]
        argbByObject.reserveCapacity(colors.count + outgoing.count)
        func argb(_ color: NSColor, _ known: inout UInt32?) -> UInt32 {
            let argb = known ?? color.argb
            known = argb
            return argb
        }
        func combine(_ color: NSColor) {
            signature = (signature ^ UInt64(argb(color, &argbByObject[ObjectIdentifier(color)]))) &* 0x100000001b3
        }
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

    @inlinable public final subscript(key: PaletteColor) -> NSColor {
        return isLive ? liveColor(key) : colors[key.rawValue]
    }

    @usableFromInline func liveColor(_ key: PaletteColor) -> NSColor {
        return colors[key.rawValue]
    }

    public var bubbleBackground_outgoing: [NSColor] {
        return outgoing
    }

    @inlinable public final var basicAccent: NSColor { self[.basicAccent] }
    @inlinable public final var background: NSColor { self[.background] }
    @inlinable public final var text: NSColor { self[.text] }
    @inlinable public final var grayText: NSColor { self[.grayText] }
    @inlinable public final var link: NSColor { self[.link] }
    @inlinable public final var accent: NSColor { self[.accent] }
    @inlinable public final var redUI: NSColor { self[.redUI] }
    @inlinable public final var greenUI: NSColor { self[.greenUI] }
    @inlinable public final var blackTransparent: NSColor { self[.blackTransparent] }
    @inlinable public final var grayTransparent: NSColor { self[.grayTransparent] }
    @inlinable public final var grayUI: NSColor { self[.grayUI] }
    @inlinable public final var darkGrayText: NSColor { self[.darkGrayText] }
    @inlinable public final var accentSelect: NSColor { self[.accentSelect] }
    @inlinable public final var selectText: NSColor { self[.selectText] }
    @inlinable public final var border: NSColor { self[.border] }
    @inlinable public final var grayBackground: NSColor { self[.grayBackground] }
    @inlinable public final var grayForeground: NSColor { self[.grayForeground] }
    @inlinable public final var grayIcon: NSColor { self[.grayIcon] }
    @inlinable public final var accentIcon: NSColor { self[.accentIcon] }
    @inlinable public final var badgeMuted: NSColor { self[.badgeMuted] }
    @inlinable public final var badge: NSColor { self[.badge] }
    @inlinable public final var indicatorColor: NSColor { self[.indicatorColor] }
    @inlinable public final var selectMessage: NSColor { self[.selectMessage] }
    @inlinable public final var monospacedPre: NSColor { self[.monospacedPre] }
    @inlinable public final var monospacedCode: NSColor { self[.monospacedCode] }
    @inlinable public final var monospacedPreBubble_incoming: NSColor { self[.monospacedPreBubble_incoming] }
    @inlinable public final var monospacedPreBubble_outgoing: NSColor { self[.monospacedPreBubble_outgoing] }
    @inlinable public final var monospacedCodeBubble_incoming: NSColor { self[.monospacedCodeBubble_incoming] }
    @inlinable public final var monospacedCodeBubble_outgoing: NSColor { self[.monospacedCodeBubble_outgoing] }
    @inlinable public final var selectTextBubble_incoming: NSColor { self[.selectTextBubble_incoming] }
    @inlinable public final var selectTextBubble_outgoing: NSColor { self[.selectTextBubble_outgoing] }
    @inlinable public final var bubbleBackground_incoming: NSColor { self[.bubbleBackground_incoming] }
    @inlinable public final var bubbleBorder_incoming: NSColor { self[.bubbleBorder_incoming] }
    @inlinable public final var bubbleBorder_outgoing: NSColor { self[.bubbleBorder_outgoing] }
    @inlinable public final var grayTextBubble_incoming: NSColor { self[.grayTextBubble_incoming] }
    @inlinable public final var grayTextBubble_outgoing: NSColor { self[.grayTextBubble_outgoing] }
    @inlinable public final var grayIconBubble_incoming: NSColor { self[.grayIconBubble_incoming] }
    @inlinable public final var grayIconBubble_outgoing: NSColor { self[.grayIconBubble_outgoing] }
    @inlinable public final var accentIconBubble_incoming: NSColor { self[.accentIconBubble_incoming] }
    @inlinable public final var accentIconBubble_outgoing: NSColor { self[.accentIconBubble_outgoing] }
    @inlinable public final var linkBubble_incoming: NSColor { self[.linkBubble_incoming] }
    @inlinable public final var linkBubble_outgoing: NSColor { self[.linkBubble_outgoing] }
    @inlinable public final var textBubble_incoming: NSColor { self[.textBubble_incoming] }
    @inlinable public final var textBubble_outgoing: NSColor { self[.textBubble_outgoing] }
    @inlinable public final var selectMessageBubble: NSColor { self[.selectMessageBubble] }
    @inlinable public final var fileActivityBackground: NSColor { self[.fileActivityBackground] }
    @inlinable public final var fileActivityForeground: NSColor { self[.fileActivityForeground] }
    @inlinable public final var fileActivityBackgroundBubble_incoming: NSColor { self[.fileActivityBackgroundBubble_incoming] }
    @inlinable public final var fileActivityBackgroundBubble_outgoing: NSColor { self[.fileActivityBackgroundBubble_outgoing] }
    @inlinable public final var fileActivityForegroundBubble_incoming: NSColor { self[.fileActivityForegroundBubble_incoming] }
    @inlinable public final var fileActivityForegroundBubble_outgoing: NSColor { self[.fileActivityForegroundBubble_outgoing] }
    @inlinable public final var waveformBackground: NSColor { self[.waveformBackground] }
    @inlinable public final var waveformForeground: NSColor { self[.waveformForeground] }
    @inlinable public final var waveformBackgroundBubble_incoming: NSColor { self[.waveformBackgroundBubble_incoming] }
    @inlinable public final var waveformBackgroundBubble_outgoing: NSColor { self[.waveformBackgroundBubble_outgoing] }
    @inlinable public final var waveformForegroundBubble_incoming: NSColor { self[.waveformForegroundBubble_incoming] }
    @inlinable public final var waveformForegroundBubble_outgoing: NSColor { self[.waveformForegroundBubble_outgoing] }
    @inlinable public final var webPreviewActivity: NSColor { self[.webPreviewActivity] }
    @inlinable public final var webPreviewActivityBubble_incoming: NSColor { self[.webPreviewActivityBubble_incoming] }
    @inlinable public final var webPreviewActivityBubble_outgoing: NSColor { self[.webPreviewActivityBubble_outgoing] }
    @inlinable public final var redBubble_incoming: NSColor { self[.redBubble_incoming] }
    @inlinable public final var redBubble_outgoing: NSColor { self[.redBubble_outgoing] }
    @inlinable public final var greenBubble_incoming: NSColor { self[.greenBubble_incoming] }
    @inlinable public final var greenBubble_outgoing: NSColor { self[.greenBubble_outgoing] }
    @inlinable public final var chatReplyTitle: NSColor { self[.chatReplyTitle] }
    @inlinable public final var chatReplyTextEnabled: NSColor { self[.chatReplyTextEnabled] }
    @inlinable public final var chatReplyTextDisabled: NSColor { self[.chatReplyTextDisabled] }
    @inlinable public final var chatReplyTitleBubble_incoming: NSColor { self[.chatReplyTitleBubble_incoming] }
    @inlinable public final var chatReplyTitleBubble_outgoing: NSColor { self[.chatReplyTitleBubble_outgoing] }
    @inlinable public final var chatReplyTextEnabledBubble_incoming: NSColor { self[.chatReplyTextEnabledBubble_incoming] }
    @inlinable public final var chatReplyTextEnabledBubble_outgoing: NSColor { self[.chatReplyTextEnabledBubble_outgoing] }
    @inlinable public final var chatReplyTextDisabledBubble_incoming: NSColor { self[.chatReplyTextDisabledBubble_incoming] }
    @inlinable public final var chatReplyTextDisabledBubble_outgoing: NSColor { self[.chatReplyTextDisabledBubble_outgoing] }
    @inlinable public final var groupPeerNameRed: NSColor { self[.groupPeerNameRed] }
    @inlinable public final var groupPeerNameOrange: NSColor { self[.groupPeerNameOrange] }
    @inlinable public final var groupPeerNameViolet: NSColor { self[.groupPeerNameViolet] }
    @inlinable public final var groupPeerNameGreen: NSColor { self[.groupPeerNameGreen] }
    @inlinable public final var groupPeerNameCyan: NSColor { self[.groupPeerNameCyan] }
    @inlinable public final var groupPeerNameLightBlue: NSColor { self[.groupPeerNameLightBlue] }
    @inlinable public final var groupPeerNameBlue: NSColor { self[.groupPeerNameBlue] }
    @inlinable public final var peerAvatarRedTop: NSColor { self[.peerAvatarRedTop] }
    @inlinable public final var peerAvatarRedBottom: NSColor { self[.peerAvatarRedBottom] }
    @inlinable public final var peerAvatarOrangeTop: NSColor { self[.peerAvatarOrangeTop] }
    @inlinable public final var peerAvatarOrangeBottom: NSColor { self[.peerAvatarOrangeBottom] }
    @inlinable public final var peerAvatarVioletTop: NSColor { self[.peerAvatarVioletTop] }
    @inlinable public final var peerAvatarVioletBottom: NSColor { self[.peerAvatarVioletBottom] }
    @inlinable public final var peerAvatarGreenTop: NSColor { self[.peerAvatarGreenTop] }
    @inlinable public final var peerAvatarGreenBottom: NSColor { self[.peerAvatarGreenBottom] }
    @inlinable public final var peerAvatarCyanTop: NSColor { self[.peerAvatarCyanTop] }
    @inlinable public final var peerAvatarCyanBottom: NSColor { self[.peerAvatarCyanBottom] }
    @inlinable public final var peerAvatarBlueTop: NSColor { self[.peerAvatarBlueTop] }
    @inlinable public final var peerAvatarBlueBottom: NSColor { self[.peerAvatarBlueBottom] }
    @inlinable public final var peerAvatarPinkTop: NSColor { self[.peerAvatarPinkTop] }
    @inlinable public final var peerAvatarPinkBottom: NSColor { self[.peerAvatarPinkBottom] }
    @inlinable public final var bubbleBackgroundHighlight_incoming: NSColor { self[.bubbleBackgroundHighlight_incoming] }
    @inlinable public final var bubbleBackgroundHighlight_outgoing: NSColor { self[.bubbleBackgroundHighlight_outgoing] }
    @inlinable public final var chatDateActive: NSColor { self[.chatDateActive] }
    @inlinable public final var chatDateText: NSColor { self[.chatDateText] }
    @inlinable public final var revealAction_neutral1_background: NSColor { self[.revealAction_neutral1_background] }
    @inlinable public final var revealAction_neutral1_foreground: NSColor { self[.revealAction_neutral1_foreground] }
    @inlinable public final var revealAction_neutral2_background: NSColor { self[.revealAction_neutral2_background] }
    @inlinable public final var revealAction_neutral2_foreground: NSColor { self[.revealAction_neutral2_foreground] }
    @inlinable public final var revealAction_destructive_background: NSColor { self[.revealAction_destructive_background] }
    @inlinable public final var revealAction_destructive_foreground: NSColor { self[.revealAction_destructive_foreground] }
    @inlinable public final var revealAction_constructive_background: NSColor { self[.revealAction_constructive_background] }
    @inlinable public final var revealAction_constructive_foreground: NSColor { self[.revealAction_constructive_foreground] }
    @inlinable public final var revealAction_accent_background: NSColor { self[.revealAction_accent_background] }
    @inlinable public final var revealAction_accent_foreground: NSColor { self[.revealAction_accent_foreground] }
    @inlinable public final var revealAction_warning_background: NSColor { self[.revealAction_warning_background] }
    @inlinable public final var revealAction_warning_foreground: NSColor { self[.revealAction_warning_foreground] }
    @inlinable public final var revealAction_inactive_background: NSColor { self[.revealAction_inactive_background] }
    @inlinable public final var revealAction_inactive_foreground: NSColor { self[.revealAction_inactive_foreground] }
    @inlinable public final var chatBackground: NSColor { self[.chatBackground] }
    @inlinable public final var listBackground: NSColor { self[.listBackground] }
    @inlinable public final var listGrayText: NSColor { self[.listGrayText] }
    @inlinable public final var grayHighlight: NSColor { self[.grayHighlight] }
    @inlinable public final var focusAnimationColor: NSColor { self[.focusAnimationColor] }
    @inlinable public final var premium: NSColor { self[.premium] }
    @inlinable public final var vibrant: NSColor { self[.vibrant] }

    public var blendedOutgoingColors: NSColor {
        let first = bubbleBackground_outgoing.first!
        return bubbleBackground_outgoing.reduce(first, {
            $0.blended(withFraction: 0.5, of: $1.withAlphaComponent(1))!
        })
    }

    public var underSelectedColor: NSColor {
        return storedUnderSelectedColor
    }

    public var listSelectionText: NSColor {
        return parent.isMonochrome ? text : underSelectedColor
    }

    public var listSelectionGrayText: NSColor {
        return parent.isMonochrome ? darkGrayText : underSelectedColor
    }

    public var hasSubtleListSelection: Bool {
        return parent.isMonochrome
    }

    static func underSelectedColor(accent: NSColor, background: NSColor, parent: TelegramBuiltinTheme) -> NSColor {
        if parent.isMonochrome, abs(accent.lightness - background.lightness) > 0.5 {
            return background
        }
        return onFill(accent)
    }

    public func onFillColor(_ fill: NSColor) -> NSColor {
        return ColorPalette.onFill(fill)
    }

    private static func onFill(_ fill: NSColor) -> NSColor {
        func apcaContrast(text: NSColor, background: NSColor) -> CGFloat {
            func apcaLuminance(_ color: NSColor) -> CGFloat {
                let rgb = color.usingColorSpace(.sRGB) ?? color
                let y = 0.2126729 * pow(rgb.redComponent, 2.4) + 0.7151522 * pow(rgb.greenComponent, 2.4) + 0.0721750 * pow(rgb.blueComponent, 2.4)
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

        let white = NSColor(0xffffff)
        let black = NSColor(0x000000)
        let onWhite = abs(apcaContrast(text: white, background: fill))
        let onBlack = abs(apcaContrast(text: black, background: fill))
        return onWhite < 45 && onBlack > onWhite + 15 ? black : white
    }

    public func peerColors(_ index: Int) -> (top: NSColor, bottom: NSColor) {
        let colors: [(top: NSColor, bottom: NSColor)] = [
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

    public var namedColors: [(name: String, color: NSColor)] {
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

    public func withMediaBubbleColors(fill: NSColor, text: NSColor, accent: NSColor) -> ColorPalette {
        let highlight = fill.blended(withFraction: 0.12, of: text) ?? fill
        let colors = PaletteColor.all.map { key -> NSColor in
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
        let hsv = accent.hsv
        let adjusted = NSColor(hue: hsv.0, saturation: hsv.1, brightness: max(hsv.2, 0.18), alpha: 1)

        let outgoing: [NSColor]
        let blended: NSColor
        if let messages = color.messages, let first = messages.first {
            outgoing = messages
            blended = messages.reduce(first) { $0.blended(withFraction: 0.5, of: $1)! }
        } else {
            if parent == .dayClassic {
                let hsb = adjusted.hsb
                blended = NSColor(hue: hsb.0, saturation: hsb.1 > 0 && hsb.2 > 0 ? 0.14 : 0, brightness: 0.79 + hsb.2 * 0.21, alpha: 1)
            } else {
                blended = accent
            }
            outgoing = [blended]
        }

        let first = outgoing[0]
        let light = first.lightness > 0.75
        let white = NSColor(rgb: 0xffffff)
        let text = light ? NSColor(rgb: 0) : white
        let shade = light
            ? first.withMultiplied(hue: 1.344 * 0.75, saturation: 4.554 * 1.1, brightness: 0.549)
            : text.withMultiplied(hue: 0.956, saturation: 0.17, brightness: 1.0)
        let secondary = light ? shade.withAlphaComponent(0.8) : shade
        let backgroundActivity = light ? secondary.withAlphaComponent(1) : white
        let silentWaveform = NSColor(0xffffff, 0)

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
    let accent: NSColor
    let white: NSColor
    let primaryText: NSColor
    let secondaryText: NSColor
    let backgroundActivity: NSColor
    let link: NSColor
    let fileForeground: NSColor
    let replyText: NSColor
    let incomingWaveform: NSColor
    let waveformForeground: NSColor
    let waveformBackground: NSColor
    let border: NSColor
    let highlight: NSColor
    let selection: NSColor?
    let tint: TintedPaletteColors?

    func color(for key: PaletteColor) -> NSColor? {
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
    let background: NSColor
    let border: NSColor
    let graySurface: NSColor
    let incomingBubble: NSColor
    let incomingBorder: NSColor
    let chatBackground: NSColor
    let selection: NSColor
    let listBackground: NSColor
    let grayHighlight: NSColor

    init(_ accent: NSColor) {
        func color(_ saturation: CGFloat, _ brightness: CGFloat) -> NSColor {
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
    outgoingColors: [NSColor], from source: ColorPalette? = nil,
    color: (String) throws -> NSColor?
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

public func makeThemePalette(
    isNative: Bool, isDark: Bool, tinted: Bool, name: String, parent: TelegramBuiltinTheme,
    wallpaper: PaletteWallpaper?, copyright: String, accentList: [PaletteAccentColor],
    outgoingARGB: [UInt32], argb: (String) throws -> UInt32?
) rethrows -> ColorPalette {
    try makeThemePalette(
        isNative: isNative, isDark: isDark, tinted: tinted, name: name, parent: parent,
        wallpaper: wallpaper, copyright: copyright, accentList: accentList,
        outgoingColors: outgoingARGB.map(NSColor.init(argb:)), color: { try argb($0).map(NSColor.init(argb:)) }
    )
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
public let systemPalette: ColorPalette = {
    let palette = PaletteFile.builtin("system")
    if #available(macOS 10.14, *) {
        return LiveSystemPalette(palette)
    }
    return palette
}()

private func monochromeGray(_ lightness: CGFloat) -> NSColor {
    let linear = lightness * lightness * lightness
    let encoded = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    let value = UInt32(max(0, min(255, (encoded * 255).rounded())))
    return NSColor(value << 16 | value << 8 | value)
}

public extension ColorPalette {
    var appearance: NSAppearance {
        guard parent == .system || isDark else {
            return NSAppearance(named: .aqua)!
        }
        if #available(macOS 10.14, *) {
            return NSAppearance(named: .darkAqua)!
        }
        return NSAppearance(named: .vibrantDark)!
    }
}
