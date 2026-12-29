import ChatCore
import Foundation
import RichTextEditorCore
import RichTextEditorViews
import TelegramCore
import InputView

public enum RichTextComposerPasteMerge {
    public static func surroundingBlocks(_ state: ChatTextInputState) -> (before: [Block], after: [Block]) {
        let length = state.inputText.utf16.count
        let selection = state.selectionRange.clamped(to: 0 ..< length)
        let entities = state.messageTextEntities()
        func blocks(_ range: Range<Int>) -> [Block] {
            guard !range.isEmpty else { return [] }
            let text = (state.inputText as NSString).substring(with: NSRange(range))
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let clipped: [MessageTextEntity] = entities.compactMap { entity in
                let part = entity.range.clamped(to: range)
                guard !part.isEmpty else { return nil }
                return MessageTextEntity(range: (part.lowerBound - range.lowerBound) ..< (part.upperBound - range.lowerBound), type: entity.type)
            }
            return richTextDocument(text: text, entities: clipped).blocks
        }
        return (blocks(0 ..< selection.lowerBound), blocks(selection.upperBound ..< length))
    }

    public static func merge(fragment: [Block], before: [Block], after: [Block]) -> [Block] {
        merge(fragment, before, after, make: Block.paragraph) { if case let .paragraph(p) = $0 { p } else { nil } }
    }

    public static func merge(outgoing: [RichTextOutgoingBlock], before: [Block], after: [Block], joiningParagraphs: Bool) -> [RichTextOutgoingBlock] {
        let head = outgoingBlocks(fromSelection: before), tail = outgoingBlocks(fromSelection: after)
        guard joiningParagraphs else { return head + outgoing + tail }
        return merge(outgoing, head, tail, make: RichTextOutgoingBlock.paragraph) { if case let .paragraph(p) = $0 { p } else { nil } }
    }

    private static func merge<T>(_ fragment: [T], _ before: [T], _ after: [T], make: (ParagraphBlock) -> T, paragraph: (T) -> ParagraphBlock?) -> [T] {
        var head = before, blocks = fragment, tail = after
        if var prefix = head.last.flatMap(paragraph), let first = blocks.first.flatMap(paragraph) {
            prefix.runs += first.runs
            blocks[0] = make(prefix)
            head.removeLast()
        }
        if var suffix = tail.first.flatMap(paragraph), let last = blocks.last.flatMap(paragraph) {
            suffix.runs = last.runs + suffix.runs
            blocks[blocks.count - 1] = make(suffix)
            tail.removeFirst()
        }
        return head + blocks + tail
    }

    public static func clearComposer(_ chatInteraction: ChatInteraction) {
        guard !chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return }
        chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState()) } }
    }
}
