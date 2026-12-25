import Foundation
import InputView
import CaptionText

extension NSAttributedString {
    public var quoteSplitRanges: [NSRange] {
        var quoted = IndexSet()
        enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: length), options: []) { (quote, range, _) in
            if quote != nil { quoted.insert(integersIn: range.location ..< NSMaxRange(range)) }
        }
        return LoomCaptionSpans.splitQuoteRanges(in: string as NSString, quoted: quoted)
    }
}
