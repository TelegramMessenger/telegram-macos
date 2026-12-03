import Foundation

struct ChatInputReplyMarkupTransition {
    static let duration: Double = 0.2

    static func replacesVisibleKeyboard<Buttons: Equatable>(wasShown: Bool, isShown: Bool, previous: Buttons?, next: Buttons) -> Bool {
        guard wasShown, isShown, let previous else {
            return false
        }
        return previous != next
    }
}
