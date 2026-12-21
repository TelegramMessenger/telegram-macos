import ChatCore
import Foundation
import RichTextEditorCore
import TelegramCore
import InputView

public enum RichTextComposerPasteMerge {
    public static func surroundingBlocks(_ state: ChatTextInputState) -> (before: [Block], after: [Block]) {
        let length = state.inputText.utf16.count
        let lower = min(max(0, state.selectionRange.lowerBound), length)
        let upper = min(max(lower, state.selectionRange.upperBound), length)
        let entities = state.messageTextEntities()
        func blocks(_ range: NSRange) -> [Block] {
            guard range.length > 0 else { return [] }
            let text = (state.inputText as NSString).substring(with: range)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let clipped: [MessageTextEntity] = entities.compactMap { entity in
                let entityLower = max(entity.range.lowerBound, range.location)
                let entityUpper = min(entity.range.upperBound, range.location + range.length)
                guard entityLower < entityUpper else { return nil }
                return MessageTextEntity(range: (entityLower - range.location) ..< (entityUpper - range.location), type: entity.type)
            }
            return richTextDocument(text: text, entities: clipped).blocks
        }
        return (blocks(NSMakeRange(0, lower)), blocks(NSMakeRange(upper, length - upper)))
    }

    public static func merge(fragment: [Block], before: [Block], after: [Block]) -> [Block] {
        guard !fragment.isEmpty else { return before + after }
        var head = before
        var tail = after
        var blocks = fragment
        if case let .paragraph(headParagraph)? = head.last, case let .paragraph(first)? = blocks.first {
            var merged = headParagraph
            merged.runs = headParagraph.runs + first.runs
            blocks[0] = .paragraph(merged)
            head.removeLast()
        }
        if case let .paragraph(tailParagraph)? = tail.first, case let .paragraph(last)? = blocks.last {
            var merged = tailParagraph
            merged.runs = last.runs + tailParagraph.runs
            blocks[blocks.count - 1] = .paragraph(merged)
            tail.removeFirst()
        }
        return head + blocks + tail
    }

    public static func clearComposer(_ chatInteraction: ChatInteraction) {
        guard !chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return }
        chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState()) } }
    }
}
