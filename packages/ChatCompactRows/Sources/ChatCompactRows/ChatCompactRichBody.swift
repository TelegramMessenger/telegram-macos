import Foundation
import Colors
import ChatDrawnRows
import ChatModeTypes
import LoomUI
import Postbox
import InputView

public struct ChatCompactRichBody {
    public let selectable: ChatHostSelectableText
    public var host: LoomHostTextLayout { selectable.host }

    public init?(paragraph: ChatTextSpans.Paragraph, width: CGFloat, selectText: PlatformColor, strokeLinks: Bool, mayItems: Bool, spoilerColor: PlatformColor, spoilerRevealed: Bool,
                 interactions: TextViewInteractions) {
        let prepared = ChatLoomPreparedText(paragraph.layout(width: width), interactions: interactions,
                                            strokeLinks: strokeLinks, spoilerColor: spoilerRevealed ? nil : spoilerColor)
        guard let selectable = prepared.selectable(mayItems: mayItems, selectText: selectText) else { return nil }
        self.selectable = selectable
    }

    public init?(_ spans: ChatTextSpans, width: CGFloat, selectText: PlatformColor, strokeLinks: Bool, mayItems: Bool, spoilerColor: PlatformColor, spoilerRevealed: Bool,
                 interactions: TextViewInteractions) {
        guard let selectable = ChatHostSelectableText(spans, width: width, mode: .textView, interactions: interactions, mayItems: mayItems, alwaysStaticItems: true,
                                                      selectText: selectText, strokeLinks: strokeLinks, spoilerColor: spoilerRevealed ? nil : spoilerColor) else { return nil }
        self.selectable = selectable
    }

    public func runs(origin: CGPoint, part: String = "t", messageId: MessageId? = nil) -> [ChatLoomDrawnTextRun] {
        ChatLoomDrawnHostText.runs(part: part, layout: selectable, origin: origin, fold: nil, messageId: messageId)
    }
}
