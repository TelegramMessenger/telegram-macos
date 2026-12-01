import Cocoa
import TGUIKit
import TelegramTheme

func webAppAlertInformation(_ template: (MarkdownTemplateValues) -> String) -> NSAttributedString {
    let values = MarkdownTemplateValues()
    let attributes = MarkdownAttributes(
        body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.darkGrayText),
        bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.darkGrayText),
        link: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.accent),
        linkAttribute: { _ in nil }
    )
    return values.render(template(values), attributes: attributes, transform: { $0.detectBold(with: .medium(.text)) })
}
