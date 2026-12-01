import Foundation
import Localization

public enum AIAssistantPastedText {
    public static let minimumLines = 8
    public static let minimumCharacters = 800

    public static func lineCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else {
            return 0
        }
        return trimmed.components(separatedBy: .newlines).count
    }

    public static func isLong(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return lineCount(text) >= minimumLines || text.count >= minimumCharacters
    }

    public static func size(_ text: String) -> String {
        let lines = lineCount(text)
        if lines > 1 {
            return strings().aiAssistantPastedTextLinesCountOther(lines)
        }
        let count = text.count
        if count >= 1000 {
            let thousands = Double(count) / 1000
            return strings().aiAssistantPastedTextThousandsCharactersCountOther(count, thousands >= 10 ? String(Int(thousands.rounded())) : String(format: "%.1f", thousands))
        }
        return strings().aiAssistantPastedTextCharactersCountOther(count)
    }

    public static let word = strings().aiAssistantPastedTextPasted

    public static let space = "\u{00A0}"

    public static let tokenPattern: NSRegularExpression = {
        return try! NSRegularExpression(pattern: "\\[" + NSRegularExpression.escapedPattern(for: word) + space + "#([0-9]{1,6})" + space + "·" + space + "([^\\]\\s]{1,12}(?:" + space + "[^\\]\\s]{1,12}){0,2})\\]")
    }()

    public static func token(id: Int, text: String) -> String {
        return "[" + [word, "#\(id)", "·", size(text).replacingOccurrences(of: " ", with: space)].joined(separator: space) + "]"
    }

    public static func tokenId(_ token: String) -> Int? {
        let range = NSRange(location: 0, length: (token as NSString).length)
        guard let match = tokenPattern.firstMatch(in: token, range: range), match.range == range, let idRange = Range(match.range(at: 1), in: token) else {
            return nil
        }
        return Int(token[idRange])
    }

    public static func tokenTitle(_ token: String) -> String? {
        let range = NSRange(location: 0, length: (token as NSString).length)
        guard let match = tokenPattern.firstMatch(in: token, range: range), match.range == range, let sizeRange = Range(match.range(at: 2), in: token) else {
            return nil
        }
        return word + " · " + token[sizeRange].replacingOccurrences(of: space, with: " ")
    }

    public static func accessibilityLabel(_ text: String) -> String {
        return strings().aiAssistantPastedTextAccessibilityLabel + size(text)
    }

    public static func expand(_ text: String, pastes: [Int: String]) -> String {
        guard !pastes.isEmpty else {
            return text
        }
        let result = NSMutableString(string: text)
        let matches = tokenPattern.matches(in: text, range: NSRange(location: 0, length: result.length))
        for match in matches.reversed() {
            guard let idRange = Range(match.range(at: 1), in: text), let id = Int(text[idRange]), let pasted = pastes[id] else {
                continue
            }
            result.replaceCharacters(in: match.range, with: pasted)
        }
        return result as String
    }
}
