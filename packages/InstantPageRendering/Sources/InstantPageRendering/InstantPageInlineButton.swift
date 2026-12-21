import Cocoa
import CoreText
import TelegramCore
import LoomAppKit; import FoundationUtils
import Emoji
import TelegramTheme
import TelegramUtils
import InputView

public enum InstantPageButtonUIIcon {
    case url
    case share
    case profile
    case web
    case copy
    case payment
}

public struct InstantPageButtonUIModel {
    public let button: InstantPageButton
    public let isEnabled: Bool
    public let icon: InstantPageButtonUIIcon?

    public init(button: InstantPageButton, isEnabled: Bool = true) {
        self.button = button
        let actionEnabled = button.action != .disabled && !instantPageButtonHasDisabledMarker(button.text)
        self.isEnabled = isEnabled && actionEnabled
        if let icon = instantPageButtonIcon(button.action) {
            self.icon = icon
        } else if !actionEnabled {
            switch button.text.plainText {
            case "Open":
                self.icon = .url
            case "Profile":
                self.icon = .profile
            default:
                self.icon = nil
            }
        } else {
            self.icon = nil
        }
    }
}

func instantPageDisabledButtonText(_ text: RichText) -> RichText {
    return .concat([text, .fixed(.plain(""))])
}

private func instantPageButtonHasDisabledMarker(_ text: RichText) -> Bool {
    guard case let .concat(items) = text, case .fixed(.plain(""))? = items.last else { return false }
    return true
}

public struct InstantPageInlineButtonEmojiItem {
    public let frame: CGRect
    public let emoji: TextInputTextCustomEmojiAttribute
}

public enum InstantPageInlineButtonPresentation: Equatable {
    case pill
    case plain

    public var horizontalPadding: CGFloat {
        return self == .pill ? instantPageInlineButtonHorizontalPadding : 0.0
    }

    public var verticalPadding: CGFloat {
        return self == .pill ? instantPageInlineButtonVerticalPadding : 0.0
    }

    public var drawsChrome: Bool {
        return self == .pill
    }
}

public func instantPageButtonLabelOrigin(attachment: InstantPageInlineButtonAttachment, frame: CGRect) -> CGPoint {
    let labelWidth = attachment.size.width - attachment.horizontalPadding * 2.0
    return CGPoint(
        x: frame.minX + max(attachment.horizontalPadding, (frame.width - labelWidth) / 2.0),
        y: frame.minY + (frame.height - attachment.size.height) / 2.0 + attachment.verticalPadding
    )
}

public final class InstantPageInlineButtonAttachment: NSObject {
    public let model: InstantPageButtonUIModel
    public let presentation: InstantPageInlineButtonPresentation
    public var button: InstantPageButton { return self.model.button }
    public var isEnabled: Bool { return self.model.isEnabled }
    public var icon: InstantPageButtonUIIcon? { return self.model.icon }
    public var isPressed: Bool = false
    public let labelString: InstantPageText
    public let size: CGSize
    public let ascent: CGFloat
    public let descent: CGFloat
    public let labelEmojiItems: [InstantPageInlineButtonEmojiItem]
    public let isEmojiOnly: Bool
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat
    public let isTruncated: Bool

    public init(button: InstantPageButton, presentation: InstantPageInlineButtonPresentation, labelString: InstantPageText, size: CGSize, ascent: CGFloat, descent: CGFloat, labelEmojiItems: [InstantPageInlineButtonEmojiItem], isEmojiOnly: Bool, horizontalPadding: CGFloat, verticalPadding: CGFloat, isTruncated: Bool = false, isEnabled: Bool = true) {
        self.model = InstantPageButtonUIModel(button: button, isEnabled: isEnabled)
        self.presentation = presentation
        self.labelString = labelString
        self.size = size
        self.ascent = ascent
        self.descent = descent
        self.labelEmojiItems = labelEmojiItems
        self.isEmojiOnly = isEmojiOnly
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.isTruncated = isTruncated
    }
}

let instantPageInlineButtonHorizontalPadding: CGFloat = 7.0
var instantPageInlineButtonVerticalPadding: CGFloat {
    return max(0.0, 1.0 - System.pixel / 2.0)
}

let instantPageInlineButtonFontSize: CGFloat = 13.0
let instantPageBlockButtonFontSize: CGFloat = 14.0
private let instantPageInlineButtonEmojiScale: CGFloat = 0.75

func instantPageButtonLabelWithFittedEmoji(_ labelString: InstantPageText, preserveBodyEmojiSize: Bool = false) -> InstantPageText {
    var result = labelString
    result.update { span in
        guard span.emoji != nil else { return }
        let font = span.font ?? NSFont.systemFont(ofSize: 17.0)
        var side = font.ascender - font.descender
        if preserveBodyEmojiSize { side += 4.0 * font.pointSize / 17.0 }
        span.face.metrics = instantPageRunDelegate(ascent: font.ascender, descent: -font.descender, width: side)
    }
    return result
}

func instantPageInlineButtonLabelWithInsetEmoji(_ labelString: InstantPageText) -> InstantPageText {
    var result = InstantPageText()
    let string = labelString.string as NSString
    var start = 0
    string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byComposedCharacterSequences) { substring, range, _, _ in
        guard let substring, substring.isSingleEmoji,
              let span = labelString.span(at: range.location), span.emoji == nil,
              let font = span.font,
              let scaledFont = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * instantPageInlineButtonEmojiScale) else { return }
        result.append(labelString.slice(NSRange(start..<range.location)))
        var emoji = labelString.slice(range)
        emoji.update { $0.face.font = scaledFont }
        result.append(emoji)
        start = NSMaxRange(range)
    }
    guard start > 0 else { return labelString }
    result.append(labelString.slice(NSRange(start..<labelString.length)))
    return result
}

private func instantPageButtonTruncatedLabel(_ labelString: InstantPageText, availableWidth: CGFloat) -> InstantPageText {
    guard var tail = labelString.spans.last else { return labelString }
    tail.face.text = "…"
    let ellipsis = InstantPageText(tail)
    let widthForText = availableWidth - CTLineGetTypographicBounds(ellipsis.label.line, nil, nil, nil)
    guard widthForText > 0 else { return ellipsis }
    let fittingCount = CTTypesetterSuggestClusterBreak(labelString.label.typesetter, 0, widthForText)
    guard fittingCount > 0 else { return ellipsis }
    var result = labelString.slice(NSRange(location: 0, length: min(fittingCount, labelString.length)))
    result.append(tail)
    return result
}

func instantPageInlineButtonAttachment(button: InstantPageButton, presentation: InstantPageInlineButtonPresentation, labelString: InstantPageText, maxWidth: CGFloat? = nil, allowBareEmoji: Bool = false, horizontalPadding: CGFloat? = nil, isEnabled: Bool = true) -> InstantPageInlineButtonAttachment {
    let hPad = horizontalPadding ?? presentation.horizontalPadding
    let vPad = presentation.verticalPadding

    let preservesBodyEmojiSize = presentation == .plain

    func measure(_ label: InstantPageText) -> (line: CTLine, width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        let line = label.label.line
        var ascent: CGFloat = 0.0
        var descent: CGFloat = 0.0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        return (line, width, ascent, descent)
    }

    var effectiveLabel = instantPageButtonLabelWithFittedEmoji(labelString, preserveBodyEmojiSize: preservesBodyEmojiSize)
    var metrics = measure(effectiveLabel)
    var isTruncated = false
    if let maxWidth, effectiveLabel.length > 0 {
        let availableWidth = max(0.0, maxWidth - hPad * 2.0)
        isTruncated = availableWidth == 0.0 || metrics.width > availableWidth
        if isTruncated && availableWidth > 0.0 {
            effectiveLabel = instantPageButtonTruncatedLabel(effectiveLabel, availableWidth: availableWidth)
            metrics = measure(effectiveLabel)
        }
    }

    var labelEmojiItems: [InstantPageInlineButtonEmojiItem] = []
    let labelHeight = metrics.ascent + metrics.descent
    let fullRange = NSRange(location: 0, length: effectiveLabel.length)
    let labelText = allowBareEmoji ? effectiveLabel.string as NSString : nil
    var residue = ""
    effectiveLabel.forEachSpan(in: fullRange) { span, range in
        guard let emoji = span.emoji else {
            if let labelText { residue += labelText.substring(with: range) }
            return
        }
        let lowerX = CTLineGetOffsetForStringIndex(metrics.line, range.location, nil)
        let upperX = CTLineGetOffsetForStringIndex(metrics.line, range.location + range.length, nil)
        let width = abs(upperX - lowerX)
        let height = preservesBodyEmojiSize ? width : labelHeight
        let y = preservesBodyEmojiSize ? (labelHeight - height) / 2.0 : 0.0
        let frame = CGRect(x: min(lowerX, upperX), y: y, width: width, height: height)
        labelEmojiItems.append(.init(frame: frame, emoji: emoji))
    }
    var isEmojiOnly = false
    if allowBareEmoji {
        let text = residue.trimmingCharacters(in: .whitespacesAndNewlines)
        if labelEmojiItems.count == 1 {
            isEmojiOnly = text.isEmpty
        } else if labelEmojiItems.isEmpty, text.count == 1 {
            let pictographic = CharacterSet.symbols.union(.nonBaseCharacters)
            isEmojiOnly = text.isSingleEmoji || text.unicodeScalars.allSatisfy { pictographic.contains($0) }
        }
    }

    let pillHPad = isEmojiOnly ? 0.0 : hPad
    let pillVPad = isEmojiOnly ? 0.0 : vPad
    let pillSize = CGSize(width: metrics.width + pillHPad * 2.0, height: labelHeight + pillVPad * 2.0)

    return InstantPageInlineButtonAttachment(
        button: button,
        presentation: presentation,
        labelString: effectiveLabel,
        size: pillSize,
        ascent: metrics.ascent + pillVPad,
        descent: metrics.descent + pillVPad,
        labelEmojiItems: labelEmojiItems,
        isEmojiOnly: isEmojiOnly,
        horizontalPadding: pillHPad,
        verticalPadding: pillVPad,
        isTruncated: isTruncated,
        isEnabled: isEnabled
    )
}

private func multipliedAlpha(_ color: NSColor, _ alpha: CGFloat) -> NSColor {
    return (color.usingColorSpace(.sRGB) ?? color).withAlphaComponent(min(1, max(0, color.alphaComponent * alpha)))
}

private func instantPageButtonPillColors(
    _ color: ReplyMarkupButton.Style.Color?,
    theme: InstantPageTheme,
    isInline: Bool,
    isLink: Bool
) -> (fill: NSColor?, label: NSColor) {
    if isLink {
        return (nil, theme.linkColor)
    }
    let fill: NSColor
    let label: NSColor
    switch color {
    case .none:
        fill = isInline ? theme.panelBackgroundColor : theme.tableHeaderColor
        label = isInline ? theme.panelAccentColor : theme.panelPrimaryColor
    case .some(.primary):
        fill = theme.checkboxFill
        label = theme.checkboxForeground
    case .some(.danger):
        fill = multipliedAlpha(theme.buttonDangerColor, 0.15)
        label = theme.buttonDangerColor
    case .some(.success):
        fill = multipliedAlpha(theme.buttonSuccessColor, 0.15)
        label = theme.buttonSuccessColor
    }
    return (fill, label)
}

let instantPageButtonDisabledAlpha: CGFloat = 0.4

public func instantPageButtonColors(
    _ attachment: InstantPageInlineButtonAttachment,
    theme: InstantPageTheme,
    isInline: Bool,
    isDisabled: Bool
) -> (fill: NSColor?, label: NSColor) {
    let colors: (fill: NSColor?, label: NSColor)
    if attachment.presentation == .plain {
        let label = attachment.labelString.spans.first?.color
        colors = (nil, label ?? theme.panelAccentColor)
    } else {
        colors = instantPageButtonPillColors(attachment.button.color, theme: theme, isInline: isInline, isLink: attachment.button.isLink)
    }
    return (colors.fill, isDisabled ? multipliedAlpha(colors.label, instantPageButtonDisabledAlpha) : colors.label)
}

private func instantPageButtonIcon(_ action: ReplyMarkupButtonAction) -> InstantPageButtonUIIcon? {
    switch action {
    case let .url(url):
        return url.isSingleEmoji ? nil : .url
    case .urlAuth:
        return .url
    case .switchInline:
        return .share
    case .openUserProfile:
        return .profile
    case .openWebApp, .openWebView:
        return .web
    case .copyText:
        return .copy
    case .payment:
        return .payment
    default:
        return nil
    }
}

public func instantPageButtonActionIcon(_ icon: InstantPageButtonUIIcon?) -> CGImage? {
    guard let icon else {
        return nil
    }
    let presentation = theme
    switch icon {
    case .url:
        return presentation.chat.serviceIcon(.actionUrl, theme: presentation)
    case .share:
        return presentation.chat.serviceIcon(.actionShare, theme: presentation)
    case .profile:
        return presentation.chat.serviceIcon(.actionProfile, theme: presentation)
    case .web:
        return presentation.chat.serviceIcon(.actionWebUrl, theme: presentation)
    case .copy:
        return presentation.chat.serviceIcon(.actionCopy, theme: presentation)
    case .payment:
        return presentation.chat.serviceIcon(.invoice, theme: presentation)
    }
}

public func instantPageButtonIconInsets(pillHeight: CGFloat) -> (horizontal: CGFloat, vertical: CGFloat) {
    return (horizontal: max(5.0, round(pillHeight * 0.3)), vertical: max(4.0, round(pillHeight * 0.2)))
}

func instantPageButtonIconAllowance(_ button: InstantPageButton, pillHeight: CGFloat) -> CGFloat {
    guard let icon = instantPageButtonActionIcon(InstantPageButtonUIModel(button: button).icon) else {
        return 0.0
    }
    return CGFloat(icon.width) / System.backingScale + instantPageButtonIconInsets(pillHeight: pillHeight).horizontal * 2.0
}
