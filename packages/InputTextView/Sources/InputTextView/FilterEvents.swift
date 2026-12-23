import Foundation

func digitsOnlyFilterAllows(_ characters: String?) -> Bool {
    guard let characters else { return false }
    return characters.trimmingCharacters(in: CharacterSet(charactersIn: "1234567890\u{7f}")).isEmpty
}
