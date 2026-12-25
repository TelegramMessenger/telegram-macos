import Foundation

package struct ChatSendingBatch {
    package enum SlowModeRefusal {
        case tooLong, several, forwardWithComment
    }

    package let text: String
    package let forwardGroups: [Int64?]

    package init(text: String, forwardGroups: [Int64?]) {
        (self.text, self.forwardGroups) = (text, forwardGroups)
    }

    package var hasText: Bool {
        text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    package var slowModeRefusal: SlowModeRefusal? {
        if text.utf16.count > 4096 { return .tooLong }
        var albums = Set<Int64>()
        let forwards = forwardGroups.filter { $0.map { albums.insert($0).inserted } ?? true }.count
        return forwards > 1 ? .several : forwards == 1 && hasText ? .forwardWithComment : nil
    }
}
