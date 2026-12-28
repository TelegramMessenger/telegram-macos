import Foundation

public func spokenTextCleanup(_ text: String) -> String { text.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression).replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression) }
