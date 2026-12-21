import Foundation

public extension String {
    var withoutColorizer: String { replacingOccurrences(of: "\u{fe0f}", with: "", options: .literal) }

    static func spokenLabel(_ text: String) -> String {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.replacingOccurrences(of: #"(?<=.)(?:\s*[>›→❯])+$"#, with: "", options: .regularExpression)
    }
}
