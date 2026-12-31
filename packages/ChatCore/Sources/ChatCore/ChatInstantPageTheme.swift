import Colors; import Foundation
import InstantPageRendering
import TelegramTheme

public enum ChatInstantPageTheme {
    public static func buildInstantPageTheme(for theme: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool, quoteAccentColor: PlatformColor? = nil) -> InstantPageTheme {
        let isDark = theme.colors.isDark
        let palette = theme.colors

        let bodyFont = presentation.fonts.normal(theme.fontSize)
        let bodyLineSpacingFactor = self.chatBodyLineSpacingFactor(ascent: bodyFont.ascender, descent: bodyFont.descender)

        let primary = theme.chat.bubble(isIncoming, isBubbled).text
        let secondary = theme.chat.bubble(isIncoming, isBubbled).grayText
        let link = theme.chat.bubble(isIncoming, isBubbled).link
        let quoteAccent = quoteAccentColor ?? link

        let codeBg: PlatformColor
        let borderColor: PlatformColor
        if isBubbled {
            let bubbleBg = isIncoming ? palette.bubbleBackground_incoming : palette.blendedOutgoingColors
            codeBg = bubbleBg.darker(amount: isDark ? -0.06 : 0.04)
            borderColor = primary.withAlphaComponent(0.15)
        } else {
            codeBg = palette.grayBackground
            borderColor = palette.border
        }

        let buttonAccent = isIncoming ? palette.accent : theme.chat.bubble(isIncoming, isBubbled).activity
        let buttonPrimaryFill = isIncoming ? palette.accent : theme.chat.bubble(isIncoming, isBubbled).activityBackground
        let buttonPrimaryForeground: PlatformColor
        if isIncoming {
            // Hex, not `.white`: this reaches TLottie as the tint for a monochrome custom emoji in a
            // button label, and its component readers raise on a Generic Gray colour.
            buttonPrimaryForeground = palette.underSelectedColor
        } else if isDark && isBubbled {
            buttonPrimaryForeground = palette.blendedOutgoingColors
        } else {
            buttonPrimaryForeground = theme.chat.bubble(isIncoming, isBubbled).activityForeground
        }
        let buttonPanelFill = buttonPrimaryFill.withAlphaComponent(0.1)
        let buttonRegularFill = isIncoming && !isDark ? PlatformColor(rgb: 0x000000, alpha: 0.05) : buttonPanelFill
        let checklistBorderColor = isDark || !isIncoming ? buttonPrimaryFill.withAlphaComponent(buttonPrimaryFill.alphaComponent * 0.25) : PlatformColor(rgb: 0x000000, alpha: 0.1)
        let usesMonochromeButtonPalette = isDark && !isIncoming && isBubbled
        let buttonDangerColor = usesMonochromeButtonPalette ? buttonAccent : palette.redUI
        let buttonSuccessColor = usesMonochromeButtonPalette ? buttonAccent : (isDark ? PlatformColor(rgb: 0x30cf30) : PlatformColor(rgb: 0x26972c))

        let separatorBaseAlpha: CGFloat = isDark ? 0.5 : (isIncoming ? 0.6 : 0.65)

        return InstantPageTheme(
            type: isDark ? .dark : .light,
            pageBackgroundColor: .clear,
            textCategories: InstantPageTextCategories(
                kicker: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: 13.0, lineSpacingFactor: 0.85), color: secondary),
                header: InstantPageTextAttributes(font: InstantPageFont(style: .serif, size: 24.0, lineSpacingFactor: 1.0, weight: .medium), color: primary),
                subheader: InstantPageTextAttributes(font: InstantPageFont(style: .serif, size: 22.0, lineSpacingFactor: 1.0, weight: .medium), color: primary),
                paragraph: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: bodyFont.pointSize, lineSpacingFactor: bodyLineSpacingFactor), color: primary),
                caption: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: 12.0, lineSpacingFactor: 1.0), color: secondary),
                credit: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: 11.0, lineSpacingFactor: 1.0), color: secondary),
                table: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: bodyFont.pointSize, lineSpacingFactor: 1.0), color: primary),
                article: InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: 14.0, lineSpacingFactor: 1.0), color: primary)
            ),
            serif: false,
            codeBlockBackgroundColor: codeBg,
            linkColor: link,
            textHighlightColor: link.withAlphaComponent(0.1),
            linkHighlightColor: link.withAlphaComponent(0.1),
            markerColor: isDark ? PlatformColor(rgb: 0xffd54f).withAlphaComponent(0.35) : PlatformColor(rgb: 0xfef3bc),
            panelBackgroundColor: buttonPanelFill,
            panelHighlightedBackgroundColor: buttonPrimaryFill.withAlphaComponent(0.25),
            panelPrimaryColor: isIncoming ? primary : buttonAccent,
            panelSecondaryColor: secondary,
            panelAccentColor: buttonAccent,
            tableBorderColor: borderColor,
            tableHeaderColor: buttonRegularFill,
            controlColor: buttonPrimaryFill,
            imageTintColor: nil,
            overlayPanelColor: isDark ? PlatformColor(rgb: 0x000000, alpha: 0.2) : PlatformColor(rgb: 0xffffff, alpha: 0.7),
            separatorColor: secondary.withAlphaComponent(secondary.alphaComponent * separatorBaseAlpha).blended(withFraction: 0.3, of: buttonAccent.withAlphaComponent(buttonAccent.alphaComponent * 0.2)),
            quoteAccentColor: quoteAccent,
            buttonDangerColor: buttonDangerColor,
            buttonSuccessColor: buttonSuccessColor,
            checklistBorderColor: checklistBorderColor,
            checkboxFill: buttonPrimaryFill,
            checkboxForeground: buttonPrimaryForeground
        )
    }

    private static func chatBodyLineSpacingFactor(ascent: CGFloat, descent: CGFloat) -> CGFloat {
        let chatLineHeight = floor(ascent - descent)
        let chatLineSpacing = floor(chatLineHeight * 0.12)
        let richLineHeight = floor(ascent + descent)
        guard richLineHeight > 0.0 else {
            return 1.12
        }
        let requiredRichSpacing = max(0.0, chatLineHeight + chatLineSpacing - richLineHeight)
        return (requiredRichSpacing + 0.5) / richLineHeight
    }
}
