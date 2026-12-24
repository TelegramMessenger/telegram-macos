import Foundation

public extension String {
    var withoutColorizer: String { replacingOccurrences(of: "\u{fe0f}", with: "", options: .literal) }

    static func spokenLabel(_ text: String) -> String {
        let scalars = text.unicodeScalars, spaces = CharacterSet.whitespacesAndNewlines, arrows = ">›→❯".unicodeScalars
        guard let first = scalars.firstIndex(where: { !spaces.contains($0) }),
              let last = scalars.lastIndex(where: { !spaces.contains($0) }) else { return "" }
        let end = scalars[first...last].lastIndex { !arrows.contains($0) && !$0.properties.isWhitespace } ?? first
        return String(scalars[first...end])
    }
}
