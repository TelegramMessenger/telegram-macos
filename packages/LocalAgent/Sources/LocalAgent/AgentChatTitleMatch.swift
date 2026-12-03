import Foundation

enum AgentChatTitleMatch {
    private static let lookalikes: [Character: Character] = [
        "а": "a", "в": "b", "е": "e", "ё": "e", "з": "3", "и": "u", "й": "u", "к": "k", "м": "m", "н": "h", "о": "o",
        "п": "n", "р": "p", "с": "c", "т": "t", "у": "y", "х": "x", "ь": "b", "ч": "4", "ш": "w", "г": "r", "л": "n"
    ]

    static func skeleton(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var result = ""
        for character in folded {
            if let mapped = lookalikes[character] {
                result.append(mapped)
            } else if character.isLetter || character.isNumber {
                result.append(character)
            }
        }
        return result
    }

    static func best(_ reference: String, among chats: [LocalAgentChat]) -> LocalAgentChat? {
        let wanted = skeleton(reference)
        guard !wanted.isEmpty else {
            return nil
        }
        let titled = chats.map { (chat: $0, skeleton: skeleton($0.title)) }
        if let exact = titled.first(where: { $0.skeleton == wanted }) {
            return exact.chat
        }
        guard wanted.count >= 3 else {
            return nil
        }
        let prefixed = titled.filter { $0.skeleton.hasPrefix(wanted) }
        if prefixed.count == 1 {
            return prefixed[0].chat
        }
        let containing = titled.filter { $0.skeleton.contains(wanted) }
        return containing.count == 1 ? containing[0].chat : nil
    }
}
