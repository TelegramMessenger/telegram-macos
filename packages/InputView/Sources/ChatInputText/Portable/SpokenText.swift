import Foundation

public enum SpokenText {
    public static let spokenTextAttribute = NSAttributedString.Key("TGUIKitAccessibilitySpokenText")

    public static func spokenText(_ string: NSAttributedString) -> String {
        var embedded: [(range: NSRange, spoken: String?)] = []
        string.enumerateAttribute(TextInputAttributes.embedded, in: NSMakeRange(0, string.length), options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
            if value != nil {
                embedded.append((range, string.attribute(spokenTextAttribute, at: range.location, effectiveRange: nil) as? String))
            }
        }
        return spokenText(string.string, embedded: embedded)
    }

    public static func spokenText(_ string: String, embedded: [(range: NSRange, spoken: String?)]) -> String {
        let result = NSMutableString(string: string)
        var replaced = false
        for (range, spoken) in embedded.sorted(by: { $0.range.location > $1.range.location }) where NSMaxRange(range) <= result.length {
            if let spoken, !string.localizedCaseInsensitiveContains(spoken) {
                result.replaceCharacters(in: range, with: " \(spoken) ")
            } else {
                result.replaceCharacters(in: range, with: "")
            }
            replaced = true
        }
        var text = result as String
        if replaced {
            text = text.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
