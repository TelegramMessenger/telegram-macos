import Colors; import Foundation
import Strings
import ColorPalette
import TelegramTheme
import WidgetSandbox

public struct HTMLBubbleAppearance: ValueEquatable {
    public let key: String
    public let css: String
    public let dark: Bool
    public let incoming: Bool
    var widgetTheme: WidgetTheme = WidgetTheme()
    var textSelectionColor: PlatformColor?

    public func isValueEqual(to rhs: HTMLBubbleAppearance) -> Bool {
        let lhs = self
        return lhs.key == rhs.key
    }
}

public enum HTMLBubbleStyle {
    private static let lock = NSLock()
    private static var cache: [String: HTMLBubbleAppearance] = [:]

    public static func appearance(theme: TelegramPresentationTheme, incoming: Bool) -> HTMLBubbleAppearance {
        let bubbled = theme.bubbled
        let palette = theme.colors
        let text = theme.chat.bubble(incoming, bubbled).text
        let gray = theme.chat.bubble(incoming, bubbled).grayText
        let link = theme.chat.bubble(incoming, bubbled).link

        let colors = [
            css(palette.accent.blended(withFraction: 0.15, of: .black)),
            css(palette.accent),
            css(palette.background),
            css(palette.border),
            css(palette.text),
            css(palette.grayText),
            css(palette.border),
            css(palette.greenUI),
            css(palette.redUI),
            css(palette.peerAvatarOrangeTop),
            css(palette.peerAvatarVioletTop),
            css(palette.peerAvatarCyanTop),
            css(palette.background),
        ]
        let widgetTheme = self.widgetTheme(chat: theme.chat, palette: theme.colors, bubbled: theme.bubbled, fontSize: theme.fontSize, incoming: incoming)
        let widgetKey = widgetTheme.params.sorted { $0.key < $1.key }.map { $0.value }.joined(separator: ",")
        let selectionBackground = flatten(theme.chat.bubble(incoming, bubbled).bubbleBackground, over: palette.background)
        let selectionColor = selectionOverlayColor(theme.chat.bubble(incoming, bubbled).selectText, over: selectionBackground)
        let key = css(selectionColor, alpha: selectionColor.alphaComponent) + "|" + colors.joined(separator: ",") + "|\(css(text))|\(css(gray))|\(css(link))|\(theme.fontSize)|\(palette.isDark)|\(incoming)|\(widgetKey)"

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let appearance = HTMLBubbleAppearance(key: key, css: "", dark: palette.isDark, incoming: incoming, widgetTheme: widgetTheme, textSelectionColor: selectionColor)

        lock.lock()
        if cache.count > 32 {
            cache.removeAll()
        }
        cache[key] = appearance
        lock.unlock()
        return appearance
    }

    static let widgetTextPadding = "7px 11px"

    static func widgetLineHeight(fontSize: CGFloat) -> Double {
        let font = presentation.fonts.normal(fontSize)
        let height = (font.ascender - font.descender + font.leading) / max(fontSize, 1)
        return min(max((Double(height) * 1000).rounded() / 1000, 1), 3)
    }

    static func widgetTheme(chat: TelegramChatColors, palette: ColorPalette, bubbled: Bool, fontSize: CGFloat, incoming: Bool) -> WidgetTheme {
        let background = chat.bubble(incoming, bubbled).bubbleBackground
        let opaque = flatten(background, over: palette.background)
        let bg = hex(opaque, over: opaque)
        let text = hex(chat.bubble(incoming, bubbled).text, over: opaque)
        let hint = hex(chat.bubble(incoming, bubbled).grayText, over: opaque)
        let link = chat.bubble(incoming, bubbled).link
        let linkHex = hex(link, over: opaque)
        let accent = incoming || !bubbled ? palette.accent : chat.bubble(incoming, bubbled).activity
        let button = hex(accent, over: opaque)
        let buttonText = incoming || !bubbled ? hex(palette.underSelectedColor, over: palette.accent) : bg
        let separator = incoming || !bubbled ? palette.border : chat.bubble(incoming, bubbled).grayText.withAlphaComponent(0.3)
        let params: [String: String] = [
            "bg_color": bg,
            "text_color": text,
            "hint_color": hint,
            "link_color": linkHex,
            "button_color": button,
            "button_text_color": buttonText,
            "secondary_bg_color": hex(link.withAlphaComponent(0.1), over: opaque),
            "accent_text_color": linkHex,
            "subtitle_text_color": hint,
            "destructive_text_color": hex(chat.bubble(incoming, bubbled).redUI, over: opaque),
            "section_bg_color": bg,
            "section_header_text_color": hint,
            "section_separator_color": hex(separator, over: opaque),
            "header_bg_color": bg,
            "bottom_bar_bg_color": bg,
        ]
        let tokens = WidgetButtonTokens(bg: button, text: buttonText, radius: "10px", font: "500 \(Int(fontSize.rounded()))px system-ui")
        let textTokens = WidgetTextTokens(fontSize: Double(fontSize), lineHeight: widgetLineHeight(fontSize: fontSize), padding: widgetTextPadding)
        return WidgetTheme(colorScheme: palette.isDark ? .dark : .light, params: params, button: tokens, text: textTokens)
    }

    static func selectionOverlayColor(_ selection: PlatformColor, over background: PlatformColor) -> PlatformColor {
        let color = selection.sRGB
        guard color.alphaComponent >= 1 else {
            return color.withAlphaComponent(min(color.alphaComponent, 0.35))
        }
        let base = background.sRGB
        let target = [color.redComponent, color.greenComponent, color.blueComponent]
        let under = [base.redComponent, base.greenComponent, base.blueComponent]
        let alpha = zip(target, under).map { value, background -> CGFloat in
            if value < background { return (background - value) / max(background, .ulpOfOne) }
            return (value - background) / max(1 - background, .ulpOfOne)
        }.max() ?? 0
        guard alpha > 0 else { return .clear }
        let components = zip(target, under).map { value, background in
            min(1, max(0, (value - background * (1 - alpha)) / alpha))
        }
        return PlatformColor(red: components[0], green: components[1], blue: components[2], alpha: min(alpha, 0.35))
    }

    private static func flatten(_ color: PlatformColor, over background: PlatformColor) -> PlatformColor {
        let rgb = color.sRGB
        let base = background.sRGB
        let alpha = rgb.alphaComponent
        let mix: (CGFloat, CGFloat) -> CGFloat = { value, under in
            return max(0, min(1, value * alpha + under * (1 - alpha)))
        }
        return PlatformColor(red: mix(rgb.redComponent, base.redComponent), green: mix(rgb.greenComponent, base.greenComponent), blue: mix(rgb.blueComponent, base.blueComponent), alpha: 1)
    }

    private static func hex(_ color: PlatformColor, over background: PlatformColor) -> String {
        let rgb = color.sRGB
        let base = background.sRGB
        let alpha = rgb.alphaComponent
        let mix: (CGFloat, CGFloat) -> Int = { value, under in
            return Int((max(0, min(1, value * alpha + under * (1 - alpha))) * 255).rounded())
        }
        return String(format: "#%02x%02x%02x", mix(rgb.redComponent, base.redComponent), mix(rgb.greenComponent, base.greenComponent), mix(rgb.blueComponent, base.blueComponent))
    }

    private static func css(_ color: PlatformColor, alpha: CGFloat? = nil) -> String {
        let rgb = color.sRGB
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        let a = alpha ?? rgb.alphaComponent
        return "rgba(\(r),\(g),\(b),\(String(format: "%.3f", a)))"
    }
}
