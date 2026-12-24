import TelegramCore

package let markdownTaskListUncheckedNumber = "\u{001f}tg-md-task:unchecked"
package let markdownTaskListCheckedNumber = "\u{001f}tg-md-task:checked"

public func instantPageRichTextFromBlocks(_ blocks: [InstantPageBlock]) -> RichText {
    var parts: [RichText] = []
    for block in blocks {
        let text: RichText
        switch block {
        case let .paragraph(value), let .title(value), let .subtitle(value), let .header(value),
             let .subheader(value), let .kicker(value), let .footer(value),
             let .heading(value, _), let .preformatted(value, _):
            text = value
        default:
            continue
        }
        if !parts.isEmpty { parts.append(.plain("\n")) }
        parts.append(text)
    }
    if parts.isEmpty { return .empty }
    if parts.count == 1 { return parts[0] }
    return .concat(parts)
}
