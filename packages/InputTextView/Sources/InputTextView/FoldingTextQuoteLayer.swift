import Foundation
import InputView

extension NSAttributedString {
    public var quoteSplitRanges: [NSRange] {
        var results = [NSRange]()
        let text = string as NSString

        var rangeStart = 0
        var insideBlockquote = false

        func appendRange(until end: Int, trimLeadingNewline: Bool) {
            if trimLeadingNewline, rangeStart < end, text.character(at: rangeStart) == 0x0A {
                rangeStart += 1
            }
            if rangeStart < end {
                results.append(NSRange(location: rangeStart, length: end - rangeStart))
            }
            rangeStart = end
        }

        enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: length), options: []) { (quote, range, _) in
            let isQuote = quote != nil
            guard isQuote != insideBlockquote else { return }
            appendRange(until: range.location, trimLeadingNewline: !insideBlockquote)
            insideBlockquote = isQuote
        }
        appendRange(until: length, trimLeadingNewline: true)
        return results
    }
}
