import EditorButtonLayout
import Foundation
import PlatformServices
import RichTextEditorCore

private let plainTypeface = Platform.current.fonts.typeface(named: "Helvetica", size: 12)

func richTextStringIsSingleEmoji(_ string: String) -> Bool {
    isSingleButtonEmoji(string) { plainTypeface.glyphCount(in: $0) }
}

@available(macOS 12, *)
func richTextButtonBadgeReserve(_ button: ButtonRef, metrics: RichTextButtonMetrics) -> CGFloat {
    let inset = max(5.0, (metrics.blockRowHeight * 0.3).rounded())
    let smallIconReserve = 8.0 + inset * 2.0
    let largeIconReserve = 10.0 + inset * 2.0
    switch button.action {
    case let .url(url):
        return richTextStringIsSingleEmoji(url) ? 0.0 : smallIconReserve
    case .copyText:
        return smallIconReserve
    case .userProfile:
        return largeIconReserve
    case .disabled:
        switch button.labelText {
        case "Open": return smallIconReserve
        case "Profile": return largeIconReserve
        default: return 0.0
        }
    case .unsupported:
        return metrics.blockIconReserve
    }
}

@available(macOS 12, *)
func richTextPackButtonRow(
    buttons: [ButtonRef],
    alignment: ButtonRowAlignment,
    availableWidth: CGFloat,
    metrics: RichTextButtonMetrics,
    isRTL: Bool,
    measure: (ButtonRef, CGFloat?, CGFloat) -> ButtonTextAttachment
) -> (attachments: [ButtonTextAttachment], frames: [CGRect], totalHeight: CGFloat) {
    let placement: ButtonRowLayout.Alignment
    switch alignment {
    case .justify: placement = .justify
    case .left: placement = .left
    case .center: placement = .center
    case .right: placement = .right
    }
    let layout = ButtonRowLayout(height: metrics.blockRowHeight, spacing: metrics.blockSpacing,
                                 limit: metrics.maximumButtonsPerRow, padding: metrics.blockHorizontalPadding,
                                 minimumPadding: metrics.blockMinimumHorizontalPadding)
    return layout.pack(count: buttons.count, alignment: placement, width: availableWidth, isRTL: isRTL) { index in
        let button = buttons[index]
        return (button.isLink, richTextButtonBadgeReserve(button, metrics: metrics))
    } measure: { index, width, padding in
        let attachment = measure(buttons[index], width, padding)
        return (attachment, attachment.size.width, attachment.isTruncated)
    }
}
