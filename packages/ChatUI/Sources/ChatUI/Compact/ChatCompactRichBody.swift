import Foundation
import Colors
import ChatModeTypes
import LoomUI
import TelegramCore
import InputView

struct ChatCompactRichBody {
    let selectable: ChatHostSelectableText
    var host: LoomHostTextLayout { selectable.host }

    init?(paragraph: ChatTextSpans.Paragraph, width: CGFloat, selectText: PlatformColor, strokeLinks: Bool, mayItems: Bool, spoilerColor: PlatformColor, spoilerRevealed: Bool,
                 interactions: TextViewInteractions) {
        let prepared = ChatLoomPreparedText(paragraph.layout(width: width), interactions: interactions,
                                            strokeLinks: strokeLinks, spoilerColor: spoilerRevealed ? nil : spoilerColor)
        guard let selectable = prepared.selectable(mayItems: mayItems, selectText: selectText) else { return nil }
        self.selectable = selectable
    }

    init?(_ spans: ChatTextSpans, width: CGFloat, selectText: PlatformColor, strokeLinks: Bool, mayItems: Bool, spoilerColor: PlatformColor, spoilerRevealed: Bool,
                 interactions: TextViewInteractions) {
        guard let selectable = ChatHostSelectableText(spans, width: width, mode: .textView, interactions: interactions, mayItems: mayItems, alwaysStaticItems: true,
                                                      selectText: selectText, strokeLinks: strokeLinks, spoilerColor: spoilerRevealed ? nil : spoilerColor) else { return nil }
        self.selectable = selectable
    }

    func runs(origin: CGPoint, part: String = "t", messageId: EngineMessage.Id? = nil) -> [ChatLoomDrawnTextRun] {
        ChatLoomDrawnHostText.runs(part: part, layout: selectable, origin: origin, fold: nil, messageId: messageId)
    }
}
