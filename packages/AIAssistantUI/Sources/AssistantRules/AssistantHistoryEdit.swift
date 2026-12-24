import Foundation

package struct AssistantSpeaker: Hashable {
    package let agent: Int
    package let round: Int?
    package let summary: Bool

    package init(agent: Int, round: Int? = nil, summary: Bool = false) {
        self.agent = agent
        self.round = round
        self.summary = summary
    }
}

package enum AssistantCardState: String {
    case done
    case failed
    case stopped
}

package enum AssistantHistoryEdit: Equatable {
    case openBubble(Int32, by: AssistantSpeaker?)
    case write(String, in: Int32)
    case closeBubble(Int32, text: String)
    case answer(String, in: Int32?, by: AssistantSpeaker?, to: Int32?)
    case reply(String, in: Int32, by: AssistantSpeaker)
    case addCard(Int32, data: String, by: AssistantSpeaker?)
    case showCard(Int32, data: String)
    case updateCard(Int32, data: String)
    case moveCard(Int32, to: Int32)
    case settleCard(Int32, AssistantCardState)
    case keepCard(Int32)
    case addStopped(Int32, start: Int32, end: Int32, continueAfter: Int32?, by: AssistantSpeaker?)
    case addError(String, by: AssistantSpeaker)
    case announce
    case askAgain(Int32)
    case expire(Int32)
    case failCompaction(Int32)
    case replaceStoppedText(Int32)
    case link(Int32, turn: String)
    case remove(Int32)

    static func keep(_ words: String, in bubble: Int32) -> AssistantHistoryEdit {
        let text = trimmed(words)
        return text.isEmpty ? .remove(bubble) : .closeBubble(bubble, text: text)
    }
}

func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}
