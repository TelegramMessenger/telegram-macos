import Cocoa
import InputTextView
import LoomUI
import TGUIKit

struct ChatCompactRichBody {
    let host: LoomHostTextLayout
    private let layout: TextViewLayout

    init?(_ text: NSAttributedString, width: CGFloat, selectText: NSColor, strokeLinks: Bool, mayItems: Bool, spoilerColor: NSColor, spoilerRevealed: Bool) {
        let layout = TextViewLayout(text, selectText: selectText, strokeLinks: strokeLinks, alwaysStaticItems: true,
                                    disableTooltips: false, mayItems: mayItems, spoilerColor: spoilerColor, isSpoilerRevealed: spoilerRevealed)
        layout.measure(width: width)
        guard ChatLoomDrawnHostText.admissible(layout),
              let host = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: [.links, .entities, .richText]) else { return nil }
        self.layout = layout
        self.host = host
    }

    func runs(origin: CGPoint) -> [ChatLoomDrawnTextRun] {
        ChatLoomDrawnHostText.runs(part: "t", layout: layout, origin: origin, fold: nil, messageId: nil)
    }

    static func applies(to text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if attributes.keys.contains(where: { $0 == TextInputAttributes.spoiler || $0 == TextInputAttributes.embedded }) {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}
