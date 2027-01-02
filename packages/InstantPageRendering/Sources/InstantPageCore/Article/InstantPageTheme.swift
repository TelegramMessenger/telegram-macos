import Colors; import Foundation
import InAppSettings

public struct InstantPageTextAttributes {
    public let font: InstantPageFont
    public let color: PlatformColor
    
    public init(font: InstantPageFont, color: PlatformColor) {
        self.font = font
        self.color = color
    }
    
    public func withUpdatedFontStyles(sizeMultiplier: CGFloat, forceSerif: Bool) -> InstantPageTextAttributes {
        return InstantPageTextAttributes(font: InstantPageFont(style: forceSerif ? .serif : self.font.style, size: floor(self.font.size * sizeMultiplier), lineSpacingFactor: self.font.lineSpacingFactor, weight: self.font.weight), color: self.color)
    }
}

public struct InstantPageTextCategories {
    public let kicker: InstantPageTextAttributes
    public let header: InstantPageTextAttributes
    public let subheader: InstantPageTextAttributes
    public let paragraph: InstantPageTextAttributes
    public let caption: InstantPageTextAttributes
    public let credit: InstantPageTextAttributes
    public let table: InstantPageTextAttributes
    public let article: InstantPageTextAttributes
    
    public func withUpdatedFontStyles(sizeMultiplier: CGFloat, forceSerif: Bool) -> InstantPageTextCategories {
        return InstantPageTextCategories(kicker: self.kicker.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), header: self.header.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), subheader: self.subheader.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), paragraph: self.paragraph.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), caption: self.caption.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), credit: self.credit.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), table: self.table.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), article: self.article.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif))
    }
    public init(kicker: InstantPageTextAttributes, header: InstantPageTextAttributes, subheader: InstantPageTextAttributes, paragraph: InstantPageTextAttributes, caption: InstantPageTextAttributes, credit: InstantPageTextAttributes, table: InstantPageTextAttributes, article: InstantPageTextAttributes) {
        self.kicker = kicker
        self.header = header
        self.subheader = subheader
        self.paragraph = paragraph
        self.caption = caption
        self.credit = credit
        self.table = table
        self.article = article
    }
}

public final class InstantPageTheme {
    public let pageBackgroundColor: PlatformColor
    
    public let textCategories: InstantPageTextCategories
    
    public let codeBlockBackgroundColor: PlatformColor
    
    public let linkColor: PlatformColor
    public let linkHighlightColor: PlatformColor
    public let markerColor: PlatformColor
    
    public let panelBackgroundColor: PlatformColor
    public let panelPrimaryColor: PlatformColor
    public let panelSecondaryColor: PlatformColor
    public let panelAccentColor: PlatformColor
    
    public let tableBorderColor: PlatformColor
    public let tableHeaderColor: PlatformColor
    public let controlColor: PlatformColor
    
    public let overlayPanelColor: PlatformColor

    public let separatorColor: PlatformColor
    public let quoteAccentColor: PlatformColor

    public let buttonDangerColor: PlatformColor
    public let buttonSuccessColor: PlatformColor
    public let checklistBorderColor: PlatformColor

    public let checkboxFill: PlatformColor
    public let checkboxForeground: PlatformColor

    public init(pageBackgroundColor: PlatformColor, textCategories: InstantPageTextCategories, codeBlockBackgroundColor: PlatformColor, linkColor: PlatformColor, linkHighlightColor: PlatformColor, markerColor: PlatformColor, panelBackgroundColor: PlatformColor, panelPrimaryColor: PlatformColor, panelSecondaryColor: PlatformColor, panelAccentColor: PlatformColor, tableBorderColor: PlatformColor, tableHeaderColor: PlatformColor, controlColor: PlatformColor, overlayPanelColor: PlatformColor, separatorColor: PlatformColor, quoteAccentColor: PlatformColor, buttonDangerColor: PlatformColor = PlatformColor(rgb: 0xff3b30), buttonSuccessColor: PlatformColor = PlatformColor(rgb: 0x34c759), checklistBorderColor: PlatformColor? = nil, checkboxFill: PlatformColor = PlatformColor(rgb: 0x007aff), checkboxForeground: PlatformColor = PlatformColor(rgb: 0xffffff)) {
        self.pageBackgroundColor = pageBackgroundColor
        self.textCategories = textCategories
        self.codeBlockBackgroundColor = codeBlockBackgroundColor
        self.linkColor = linkColor
        self.linkHighlightColor = linkHighlightColor
        self.markerColor = markerColor
        self.panelBackgroundColor = panelBackgroundColor
        self.panelPrimaryColor = panelPrimaryColor
        self.panelSecondaryColor = panelSecondaryColor
        self.panelAccentColor = panelAccentColor
        self.tableBorderColor = tableBorderColor
        self.tableHeaderColor = tableHeaderColor
        self.controlColor = controlColor
        self.overlayPanelColor = overlayPanelColor
        self.separatorColor = separatorColor
        self.quoteAccentColor = quoteAccentColor
        self.buttonDangerColor = buttonDangerColor
        self.buttonSuccessColor = buttonSuccessColor
        self.checklistBorderColor = checklistBorderColor ?? tableBorderColor
        self.checkboxFill = checkboxFill
        self.checkboxForeground = checkboxForeground
    }

    public func withUpdatedFontStyles(sizeMultiplier: CGFloat, forceSerif: Bool) -> InstantPageTheme {
        return InstantPageTheme(pageBackgroundColor: pageBackgroundColor, textCategories: self.textCategories.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), codeBlockBackgroundColor: codeBlockBackgroundColor, linkColor: linkColor, linkHighlightColor: linkHighlightColor, markerColor: markerColor, panelBackgroundColor: panelBackgroundColor, panelPrimaryColor: panelPrimaryColor, panelSecondaryColor: panelSecondaryColor, panelAccentColor: panelAccentColor, tableBorderColor: tableBorderColor, tableHeaderColor: tableHeaderColor, controlColor: controlColor, overlayPanelColor: overlayPanelColor, separatorColor: separatorColor, quoteAccentColor: quoteAccentColor, buttonDangerColor: buttonDangerColor, buttonSuccessColor: buttonSuccessColor, checklistBorderColor: checklistBorderColor, checkboxFill: checkboxFill, checkboxForeground: checkboxForeground)
    }

    public func headingTextAttributes(level: Int32) -> InstantPageTextAttributes {
        let clampedLevel = max(Int32(1), min(level, Int32(6)))

        switch clampedLevel {
        case 1:
            return self.textCategories.header
        case 2:
            return self.textCategories.subheader
        default:
            break
        }

        let subheaderAttributes = self.textCategories.subheader
        let baseSize = CGFloat(23 - clampedLevel)
        let sizeMultiplier = subheaderAttributes.font.size / 22.0
        return InstantPageTextAttributes(
            font: InstantPageFont(style: .serif, size: floor(baseSize * sizeMultiplier), lineSpacingFactor: subheaderAttributes.font.lineSpacingFactor, weight: .medium),
            color: subheaderAttributes.color
        )
    }
}

private func readerTextCategories(text: UInt32, secondary: UInt32) -> InstantPageTextCategories {
    let textColor = PlatformColor(rgb: text)
    let secondaryColor = PlatformColor(rgb: secondary)
    func attributes(_ size: CGFloat, spacing: CGFloat = 1.0, color: PlatformColor) -> InstantPageTextAttributes {
        return InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: size, lineSpacingFactor: spacing), color: color)
    }
    return InstantPageTextCategories(
        kicker: attributes(15, spacing: 0.685, color: textColor),
        header: attributes(24, spacing: 0.685, color: textColor),
        subheader: attributes(19, spacing: 0.685, color: textColor),
        paragraph: attributes(17, color: textColor),
        caption: attributes(15, color: secondaryColor),
        credit: attributes(13, color: secondaryColor),
        table: attributes(15, color: textColor),
        article: attributes(18, color: textColor)
    )
}

private func readerTheme(
    background: UInt32, text: UInt32, secondary: UInt32,
    code: UInt32, link: UInt32, linkAlpha: CGFloat, marker: UInt32,
    panel: UInt32, accent: UInt32, border: UInt32, header: UInt32, control: UInt32,
    panelText: UInt32 = 0, overlay: UInt32? = nil
) -> InstantPageTheme {
    let backgroundColor = PlatformColor(rgb: background)
    let textColor = PlatformColor(rgb: text)
    let secondaryColor = PlatformColor(rgb: secondary)
    return InstantPageTheme(
        pageBackgroundColor: backgroundColor,
        textCategories: readerTextCategories(text: text, secondary: secondary),
        codeBlockBackgroundColor: PlatformColor(rgb: code), linkColor: PlatformColor(rgb: link),
        linkHighlightColor: PlatformColor(rgb: link, alpha: linkAlpha), markerColor: PlatformColor(rgb: marker),
        panelBackgroundColor: PlatformColor(rgb: panel),
        panelPrimaryColor: PlatformColor(rgb: panelText), panelSecondaryColor: secondaryColor,
        panelAccentColor: PlatformColor(rgb: accent), tableBorderColor: PlatformColor(rgb: border),
        tableHeaderColor: PlatformColor(rgb: header), controlColor: PlatformColor(rgb: control),
        overlayPanelColor: overlay.map { PlatformColor(rgb: $0) } ?? backgroundColor,
        separatorColor: secondaryColor, quoteAccentColor: textColor
    )
}

private let lightTheme = readerTheme(
    background: 0xffffff, text: 0x000000, secondary: 0x79828b,
    code: 0xf5f8fc, link: 0x007ee5, linkAlpha: 0.07, marker: 0xfef3bc,
    panel: 0xf3f4f5, accent: 0x007ee5, border: 0xe2e2e2, header: 0xf4f4f4, control: 0xc7c7cd
)

private let sepiaTheme = readerTheme(
    background: 0xf8f1e2, text: 0x4f321d, secondary: 0x927e6b,
    code: 0xefe7d6, link: 0xd19600, linkAlpha: 0.1, marker: 0xe5ddcd,
    panel: 0xefe7d6, accent: 0xd19601, border: 0xddd1b8, header: 0xf0e7d4, control: 0xddd1b8
)

private let grayTheme = readerTheme(
    background: 0x5a5a5c, text: 0xcecece, secondary: 0xa0a0a0,
    code: 0x555556, link: 0x5ac8fa, linkAlpha: 0.13, marker: 0x4b4b4b,
    panel: 0x555556, accent: 0x54b9f8, border: 0x484848, header: 0x555556, control: 0x484848,
    panelText: 0xcecece
)

private let darkTheme = readerTheme(
    background: 0x000000, text: 0xb0b0b0, secondary: 0x6a6a6a,
    code: 0x131313, link: 0x5ac8fa, linkAlpha: 0.2, marker: 0x313131,
    panel: 0x131313, accent: 0x50b6f3, border: 0x303030, header: 0x131313, control: 0x303030,
    panelText: 0xb0b0b0, overlay: 0x232323
)

public func instantPageThemeForType(_ type: InstantPageThemeType, settings: InstantViewAppearance) -> InstantPageTheme {
    let theme: InstantPageTheme
    switch type {
    case .light: theme = lightTheme
    case .sepia: theme = sepiaTheme
    case .gray: theme = grayTheme
    case .dark: theme = darkTheme
    }
    return theme.withUpdatedFontStyles(sizeMultiplier: 1.0, forceSerif: settings.fontSerif)
}
