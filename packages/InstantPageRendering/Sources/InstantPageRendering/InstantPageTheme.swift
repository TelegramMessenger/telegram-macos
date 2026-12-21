import Cocoa
import InAppSettings

public enum InstantPageFontStyle {
    case sans
    case serif
}

public struct InstantPageFont {
    public enum Weight {
        case regular
        case medium
        case semibold
    }

    public let style: InstantPageFontStyle
    public let size: CGFloat
    public let lineSpacingFactor: CGFloat
    public let weight: Weight

    public init(style: InstantPageFontStyle, size: CGFloat, lineSpacingFactor: CGFloat, weight: Weight = .regular) {
        self.style = style
        self.size = size
        self.lineSpacingFactor = lineSpacingFactor
        self.weight = weight
    }
}

public struct InstantPageTextAttributes {
    public let font: InstantPageFont
    public let color: NSColor
    public let underline: Bool
    
    public init(font: InstantPageFont, color: NSColor, underline: Bool = false) {
        self.font = font
        self.color = color
        self.underline = underline
    }
    
    public func withUnderline(_ underline: Bool) -> InstantPageTextAttributes {
        return InstantPageTextAttributes(font: self.font, color: self.color, underline: underline)
    }
    
    public func withUpdatedFontStyles(sizeMultiplier: CGFloat, forceSerif: Bool) -> InstantPageTextAttributes {
        return InstantPageTextAttributes(font: InstantPageFont(style: forceSerif ? .serif : self.font.style, size: floor(self.font.size * sizeMultiplier), lineSpacingFactor: self.font.lineSpacingFactor, weight: self.font.weight), color: self.color, underline: self.underline)
    }
}

public enum InstantPageTextCategoryType {
    case kicker
    case header
    case subheader
    case paragraph
    case caption
    case credit
    case table
    case article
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
    
    public func attributes(type: InstantPageTextCategoryType, link: Bool) -> InstantPageTextAttributes {
        let attributes: InstantPageTextAttributes
        switch type {
        case .kicker: attributes = self.kicker
        case .header: attributes = self.header
        case .subheader: attributes = self.subheader
        case .paragraph: attributes = self.paragraph
        case .caption: attributes = self.caption
        case .credit: attributes = self.credit
        case .table: attributes = self.table
        case .article: attributes = self.article
        }
        return attributes.withUnderline(link)
    }
    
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
    public let type: InstantPageThemeType
    public let pageBackgroundColor: NSColor
    
    public let textCategories: InstantPageTextCategories
    public let serif: Bool
    
    public let codeBlockBackgroundColor: NSColor
    
    public let linkColor: NSColor
    public let textHighlightColor: NSColor
    public let linkHighlightColor: NSColor
    public let markerColor: NSColor
    
    public let panelBackgroundColor: NSColor
    public let panelHighlightedBackgroundColor: NSColor
    public let panelPrimaryColor: NSColor
    public let panelSecondaryColor: NSColor
    public let panelAccentColor: NSColor
    
    public let tableBorderColor: NSColor
    public let tableHeaderColor: NSColor
    public let controlColor: NSColor
    
    public let imageTintColor: NSColor?
    
    public let overlayPanelColor: NSColor

    public let separatorColor: NSColor
    public let quoteAccentColor: NSColor

    public let buttonDangerColor: NSColor
    public let buttonSuccessColor: NSColor
    public let checklistBorderColor: NSColor

    public let checkboxFill: NSColor
    public let checkboxForeground: NSColor

    public init(type: InstantPageThemeType, pageBackgroundColor: NSColor, textCategories: InstantPageTextCategories, serif: Bool, codeBlockBackgroundColor: NSColor, linkColor: NSColor, textHighlightColor: NSColor, linkHighlightColor: NSColor, markerColor: NSColor, panelBackgroundColor: NSColor, panelHighlightedBackgroundColor: NSColor, panelPrimaryColor: NSColor, panelSecondaryColor: NSColor, panelAccentColor: NSColor, tableBorderColor: NSColor, tableHeaderColor: NSColor, controlColor: NSColor, imageTintColor: NSColor?, overlayPanelColor: NSColor, separatorColor: NSColor, quoteAccentColor: NSColor, buttonDangerColor: NSColor = NSColor(rgb: 0xff3b30), buttonSuccessColor: NSColor = NSColor(rgb: 0x34c759), checklistBorderColor: NSColor? = nil, checkboxFill: NSColor = NSColor(rgb: 0x007aff), checkboxForeground: NSColor = NSColor(rgb: 0xffffff)) {
        self.type = type
        self.pageBackgroundColor = pageBackgroundColor
        self.textCategories = textCategories
        self.serif = serif
        self.codeBlockBackgroundColor = codeBlockBackgroundColor
        self.linkColor = linkColor
        self.textHighlightColor = textHighlightColor
        self.linkHighlightColor = linkHighlightColor
        self.markerColor = markerColor
        self.panelBackgroundColor = panelBackgroundColor
        self.panelHighlightedBackgroundColor = panelHighlightedBackgroundColor
        self.panelPrimaryColor = panelPrimaryColor
        self.panelSecondaryColor = panelSecondaryColor
        self.panelAccentColor = panelAccentColor
        self.tableBorderColor = tableBorderColor
        self.tableHeaderColor = tableHeaderColor
        self.controlColor = controlColor
        self.imageTintColor = imageTintColor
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
        return InstantPageTheme(type: type, pageBackgroundColor: pageBackgroundColor, textCategories: self.textCategories.withUpdatedFontStyles(sizeMultiplier: sizeMultiplier, forceSerif: forceSerif), serif: forceSerif, codeBlockBackgroundColor: codeBlockBackgroundColor, linkColor: linkColor, textHighlightColor: textHighlightColor, linkHighlightColor: linkHighlightColor, markerColor: markerColor, panelBackgroundColor: panelBackgroundColor, panelHighlightedBackgroundColor: panelHighlightedBackgroundColor, panelPrimaryColor: panelPrimaryColor, panelSecondaryColor: panelSecondaryColor, panelAccentColor: panelAccentColor, tableBorderColor: tableBorderColor, tableHeaderColor: tableHeaderColor, controlColor: controlColor, imageTintColor: imageTintColor, overlayPanelColor: overlayPanelColor, separatorColor: separatorColor, quoteAccentColor: quoteAccentColor, buttonDangerColor: buttonDangerColor, buttonSuccessColor: buttonSuccessColor, checklistBorderColor: checklistBorderColor, checkboxFill: checkboxFill, checkboxForeground: checkboxForeground)
    }

    public func headingTextAttributes(level: Int32, link: Bool) -> InstantPageTextAttributes {
        let clampedLevel = max(Int32(1), min(level, Int32(6)))

        switch clampedLevel {
        case 1:
            return self.textCategories.header.withUnderline(link)
        case 2:
            return self.textCategories.subheader.withUnderline(link)
        default:
            break
        }

        let subheaderAttributes = self.textCategories.subheader
        let baseSize = CGFloat(23 - clampedLevel)
        let sizeMultiplier = subheaderAttributes.font.size / 22.0
        let attributes = InstantPageTextAttributes(
            font: InstantPageFont(style: .serif, size: floor(baseSize * sizeMultiplier), lineSpacingFactor: subheaderAttributes.font.lineSpacingFactor, weight: .medium),
            color: subheaderAttributes.color,
            underline: subheaderAttributes.underline
        )
        return attributes.withUnderline(link)
    }
}

private func readerTextCategories(text: UInt32, secondary: UInt32) -> InstantPageTextCategories {
    let textColor = NSColor(rgb: text)
    let secondaryColor = NSColor(rgb: secondary)
    func attributes(_ size: CGFloat, spacing: CGFloat = 1.0, color: NSColor) -> InstantPageTextAttributes {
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
    _ type: InstantPageThemeType,
    background: UInt32, text: UInt32, secondary: UInt32,
    code: UInt32, link: UInt32, highlight: (UInt32, CGFloat), linkAlpha: CGFloat, marker: UInt32,
    panel: UInt32, pressed: UInt32, accent: UInt32, border: UInt32, header: UInt32, control: UInt32,
    panelText: UInt32 = 0, overlay: UInt32? = nil, imageTint: UInt32? = nil
) -> InstantPageTheme {
    let backgroundColor = NSColor(rgb: background)
    let textColor = NSColor(rgb: text)
    let secondaryColor = NSColor(rgb: secondary)
    return InstantPageTheme(
        type: type, pageBackgroundColor: backgroundColor,
        textCategories: readerTextCategories(text: text, secondary: secondary), serif: false,
        codeBlockBackgroundColor: NSColor(rgb: code), linkColor: NSColor(rgb: link),
        textHighlightColor: NSColor(rgb: highlight.0, alpha: highlight.1),
        linkHighlightColor: NSColor(rgb: link, alpha: linkAlpha), markerColor: NSColor(rgb: marker),
        panelBackgroundColor: NSColor(rgb: panel), panelHighlightedBackgroundColor: NSColor(rgb: pressed),
        panelPrimaryColor: NSColor(rgb: panelText), panelSecondaryColor: secondaryColor,
        panelAccentColor: NSColor(rgb: accent), tableBorderColor: NSColor(rgb: border),
        tableHeaderColor: NSColor(rgb: header), controlColor: NSColor(rgb: control),
        imageTintColor: imageTint.map { NSColor(rgb: $0) }, overlayPanelColor: overlay.map { NSColor(rgb: $0) } ?? backgroundColor,
        separatorColor: secondaryColor, quoteAccentColor: textColor
    )
}

private let lightTheme = readerTheme(
    .light, background: 0xffffff, text: 0x000000, secondary: 0x79828b,
    code: 0xf5f8fc, link: 0x007ee5, highlight: (0, 0.12), linkAlpha: 0.07, marker: 0xfef3bc,
    panel: 0xf3f4f5, pressed: 0xe7e7e7, accent: 0x007ee5, border: 0xe2e2e2, header: 0xf4f4f4, control: 0xc7c7cd
)

private let sepiaTheme = readerTheme(
    .sepia, background: 0xf8f1e2, text: 0x4f321d, secondary: 0x927e6b,
    code: 0xefe7d6, link: 0xd19600, highlight: (0, 0.1), linkAlpha: 0.1, marker: 0xe5ddcd,
    panel: 0xefe7d6, pressed: 0xe3dccb, accent: 0xd19601, border: 0xddd1b8, header: 0xf0e7d4, control: 0xddd1b8
)

private let grayTheme = readerTheme(
    .gray, background: 0x5a5a5c, text: 0xcecece, secondary: 0xa0a0a0,
    code: 0x555556, link: 0x5ac8fa, highlight: (0, 0.16), linkAlpha: 0.13, marker: 0x4b4b4b,
    panel: 0x555556, pressed: 0x505051, accent: 0x54b9f8, border: 0x484848, header: 0x555556, control: 0x484848,
    panelText: 0xcecece, imageTint: 0xcecece
)

private let darkTheme = readerTheme(
    .dark, background: 0x000000, text: 0xb0b0b0, secondary: 0x6a6a6a,
    code: 0x131313, link: 0x5ac8fa, highlight: (0xffffff, 0.1), linkAlpha: 0.2, marker: 0x313131,
    panel: 0x131313, pressed: 0x1f1f1f, accent: 0x50b6f3, border: 0x303030, header: 0x131313, control: 0x303030,
    panelText: 0xb0b0b0, overlay: 0x232323, imageTint: 0xb0b0b0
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
