import EditorButtonLayout
import Foundation
import RichTextEditorCore
import Strings

@available(macOS 12, *)
func richTextButtonBadgeReserve(_ button: ButtonRef) -> CGFloat {
    switch button.action {
    case let .url(url):
        return url.isSingleEmoji ? 0.0 : ButtonRowBox.badgeReserve
    case .copyText, .unsupported:
        return ButtonRowBox.badgeReserve
    case .userProfile:
        return ButtonRowBox.profileBadgeReserve
    case .disabled:
        switch button.labelText {
        case "Open": return ButtonRowBox.badgeReserve
        case "Profile": return ButtonRowBox.profileBadgeReserve
        default: return 0.0
        }
    }
}

@available(macOS 12, *)
func richTextPackButtonRow(
    buttons: [ButtonRef],
    alignment: ButtonRowAlignment,
    availableWidth: CGFloat,
    isRTL: Bool,
    mapper: AttributedStringMapper
) -> (attachments: [ButtonTextAttachment], frames: [CGRect], totalHeight: CGFloat) {
    let placement: ButtonRowLayout.Alignment
    switch alignment {
    case .justify: placement = .justify
    case .left: placement = .left
    case .center: placement = .center
    case .right: placement = .right
    }
    return ButtonRowBox.layout.pack(count: buttons.count, alignment: placement, width: availableWidth, isRTL: isRTL) { index in
        let button = buttons[index]
        return (button.isLink, richTextButtonBadgeReserve(button))
    } measure: { index, width, padding in
        let attachment = mapper.buttonAttachment(button: buttons[index], isBlockPill: true, maxWidth: width, horizontalPadding: padding)
        return (attachment, attachment.size.width, attachment.isTruncated)
    }
}
