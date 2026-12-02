import Foundation

enum TextInputAttributes {
    public static let quote = NSAttributedString.Key(rawValue: "Attribute__Blockquote")
}
enum CurrentSplit {
    public static func breakString(_ string: NSAttributedString) -> [NSRange] {

        var results = [NSRange]()
        let length = string.length
        let text = string.string as NSString

        var rangeStart = 0
        var insideBlockquote = false

        string.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: length), options: []) { (quote, range, _) in
            if quote != nil {
                if !insideBlockquote {
                    if rangeStart < range.location {
                        var textRange = NSRange(location: rangeStart, length: range.location - rangeStart)
                        if text.character(at: textRange.location) == 0x0A {
                            textRange = NSRange(location: textRange.location + 1, length: textRange.length - 1)
                        }
                        if textRange.length > 0 {
                            results.append(textRange)
                        }
                    }
                    rangeStart = range.location
                    insideBlockquote = true
                }
            } else {
                if insideBlockquote {
                    let blockquoteRange = NSRange(location: rangeStart, length: range.location - rangeStart)
                    if blockquoteRange.length > 0 {
                        results.append(blockquoteRange)
                    }
                    rangeStart = range.location
                    insideBlockquote = false
                }
            }
        }

        if rangeStart < length {
            var finalRange = NSRange(location: rangeStart, length: length - rangeStart)
            if text.character(at: finalRange.location) == 0x0A {
                finalRange = NSRange(location: finalRange.location + 1, length: finalRange.length - 1)
            }
            if finalRange.length > 0 {
                results.append(finalRange)
            }
        }

        return results
    }

}
enum ReferenceSplit {
    public static func breakString(_ string: NSAttributedString) -> [NSRange] {

        var results = [NSRange]()
        let length = string.length

        var rangeStart = 0
        var insideBlockquote = false

        string.enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { (attributes, range, _) in
            if attributes[TextInputAttributes.quote] != nil {
                if !insideBlockquote {
                    if rangeStart < range.location {
                        var textRange = NSRange(location: rangeStart, length: range.location - rangeStart)
                        if string.attributedSubstring(from: textRange).string.hasPrefix("\n") {
                            textRange = NSRange(location: textRange.location + 1, length: textRange.length - 1)
                        }
                        if textRange.length > 0 {
                            results.append(textRange)
                        }
                    }
                    rangeStart = range.location
                    insideBlockquote = true
                }
            } else {
                if insideBlockquote {
                    let blockquoteRange = NSRange(location: rangeStart, length: range.location - rangeStart)
                    if blockquoteRange.length > 0 {
                        results.append(blockquoteRange)
                    }
                    rangeStart = range.location
                    insideBlockquote = false
                }
            }
        }

        if rangeStart < length {
            var finalRange = NSRange(location: rangeStart, length: length - rangeStart)
            if string.attributedSubstring(from: finalRange).string.hasPrefix("\n") {
                finalRange = NSRange(location: finalRange.location + 1, length: finalRange.length - 1)
            }
            if finalRange.length > 0 {
                results.append(finalRange)
            }
        }

        return results
    }
}
