import AppKit
import TGUIKit
import LoomUI

struct NewsCompactBodyContent {
    let text: NSAttributedString
    let shaped: NSAttributedString

    init(text: NSAttributedString) {
        self.text = text
        let entireText = NSRange(location: 0, length: text.length)
        var displayCopy: NSMutableAttributedString?
        text.enumerateAttribute(TextInputAttributes.embedded, in: entireText, options: .longestEffectiveRangeNotRequired) { value, range, _ in
            guard value is AnyHashable else { return }
            if displayCopy == nil { displayCopy = NSMutableAttributedString(attributedString: text) }
            displayCopy?.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        }
        let displayed = displayCopy ?? text
        var strike = false
        text.enumerateAttribute(.strikethroughStyle, in: entireText, options: .longestEffectiveRangeNotRequired) { value, _, stop in
            if value != nil {
                strike = true
                stop.pointee = true
            }
        }
        var shapeCopy: NSMutableAttributedString?
        if strike {
            let copy = NSMutableAttributedString(attributedString: displayed)
            copy.removeAttribute(.strikethroughStyle, range: entireText)
            shapeCopy = copy
        }
        for key in [TextInputAttributes.embedded, TextInputAttributes.formattedDate] {
            text.enumerateAttribute(key, in: entireText) { value, range, _ in
                guard value != nil else { return }
                if shapeCopy == nil { shapeCopy = NSMutableAttributedString(attributedString: displayed) }
                shapeCopy?.addAttribute(key, value: String(range.location), range: range)
            }
        }
        self.shaped = shapeCopy ?? displayed
    }
}

final class NewsCompactBodyLayout {
    let width: CGFloat
    let shape: TextSystem.AttributedParagraphShape

    init(content: NewsCompactBodyContent, width: CGFloat) {
        self.width = width
        shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, lineLimit: 3)
    }

    var size: CGSize { shape.size }
}
