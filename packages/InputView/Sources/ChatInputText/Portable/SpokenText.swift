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
        let scalars = (embedded.isEmpty ? string : replacing(embedded, in: string)).unicodeScalars, spaces = CharacterSet.whitespacesAndNewlines
        guard let first = scalars.firstIndex(where: { !spaces.contains($0) }),
              let last = scalars.lastIndex(where: { !spaces.contains($0) }) else { return "" }
        return String(scalars[first...last])
    }

    private static func replacing(_ embedded: [(range: NSRange, spoken: String?)], in string: String) -> String {
        var units = Array(string.utf16), replaced = false
        for (range, spoken) in embedded.sorted(by: { $0.range.location > $1.range.location }) where NSMaxRange(range) <= units.count {
            let name = spoken.flatMap { string.localizedCaseInsensitiveContains($0) ? nil : " \($0) " } ?? ""
            units.replaceSubrange(range.location..<NSMaxRange(range), with: name.utf16)
            replaced = true
        }
        guard replaced else { return string }
        let space: UInt16 = 0x20, newline: UInt16 = 0x0A
        var result: [UInt16] = [], gap: UInt16?
        result.reserveCapacity(units.count)
        for unit in units {
            if unit == space || unit == 0x2009 || unit == 0x200A || unit == 0x202F {
                gap = gap == nil ? unit : space
                continue
            }
            if let gap, gap != space || (result.last != newline && unit != newline) { result.append(gap) }
            gap = nil
            result.append(unit)
        }
        return String(decoding: result, as: UTF16.self)
    }
}
