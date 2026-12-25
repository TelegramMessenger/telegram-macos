import Foundation

package struct AssistantAnswer {
    package private(set) var asked: Int32?
    package private(set) var bubble: Int32?
    package private(set) var card: Int32?
    package private(set) var turn: String?
    package private(set) var isOver = false
    private let started: TimeInterval
    private let resumesCard: Bool
    private var speaker: AssistantSpeaker?
    private var shown: String
    private var words = ""
    private var isQueued = false

    package init(started: TimeInterval, by speaker: AssistantSpeaker? = nil, turn: String? = nil, card: Int32? = nil, shown: String = "") {
        self.started = started
        self.speaker = speaker
        self.turn = turn
        self.card = card
        resumesCard = card != nil
        self.shown = shown
    }

    package mutating func begin(in history: some AssistantHistoryRecords, placeholder: Int32? = nil) -> [AssistantHistoryEdit] {
        asked = history.records.last { $0.outgoing }?.id
        let resumed = history.records.filter { $0.id == placeholder || $0.id == card }
        speaker = speaker ?? resumed.compactMap(\.agent).first.map { AssistantSpeaker(agent: $0) }
        if let placeholder, resumed.contains(where: { $0.id == placeholder }) {
            bubble = placeholder
            return [.write("", in: placeholder)]
        }
        guard card == nil || placeholder != nil else { return [] }
        return [open(history.nextId)]
    }

    package mutating func join(_ turn: String) -> [AssistantHistoryEdit] {
        self.turn = turn
        return [bubble, card].compactMap { $0 }.map { .link($0, turn: turn) }
    }

    package mutating func queue() {
        isQueued = true
    }

    package mutating func leaveQueue() -> Bool {
        defer { isQueued = false }
        return isQueued
    }

    package mutating func write(_ delta: String, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        if let bubble {
            words += delta
            return [.write(delta, in: bubble)]
        }
        let next = history.nextId
        words = delta
        if let card, let last = history.records.last, last.id == card, last.widget != nil {
            bubble = card
            self.card = next
            return [.moveCard(card, to: next)] + linked(next) + [.write(delta, in: card)]
        }
        return [open(next)] + linked(next) + [.write(delta, in: next)]
    }

    package mutating func show(_ steps: String, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        guard !isOver else { return [] }
        if let card { return [.updateCard(card, data: steps)] }
        defer {
            shown += words
            words = ""
            bubble = nil
        }
        if let bubble, trimmed(words).isEmpty {
            card = bubble
            return [.showCard(bubble, data: steps)] + linked(bubble)
        }
        let next = history.nextId
        card = next
        return (bubble.map { [.closeBubble($0, text: words)] } ?? []) + [.addCard(next, data: steps, by: speaker)] + linked(next)
    }

    package mutating func dropCard() -> [AssistantHistoryEdit] {
        defer { card = nil }
        return card.map { [.remove($0)] } ?? []
    }

    package mutating func finish(_ reply: String, steps: String?, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        var edits = end(.done, steps: steps, in: history)
        let text = trimmed(!shown.isEmpty && reply.hasPrefix(shown) ? String(reply.dropFirst(shown.count)) : reply)
        if text.isEmpty {
            edits += (card.map { [.keepCard($0)] } ?? []) + (bubble.map { [.remove($0)] } ?? [])
        } else {
            edits.append(.answer(text, in: bubble, by: speaker, to: asked))
        }
        return trimmed(reply).isEmpty ? edits : edits + [.announce]
    }

    package mutating func stop(steps: String?, in history: some AssistantHistoryRecords, now: TimeInterval, continueAfter: Int32?) -> [AssistantHistoryEdit] {
        let edits = end(.stopped, steps: steps, in: history) + keepWords()
        guard steps == nil, !resumesCard else { return edits }
        return edits + [.addStopped(history.nextId, start: Int32(started), end: Int32(now), continueAfter: continueAfter, by: speaker)]
    }

    package mutating func fail(steps: String?, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        end(.failed, steps: steps, in: history) + keepWords()
    }

    package mutating func suspend(in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        isOver = true
        if let bubble, words.isEmpty { return linked(bubble) }
        let edits = bubble.map { [AssistantHistoryEdit.closeBubble($0, text: words)] } ?? []
        let next = history.nextId
        return edits + [open(next)] + linked(next)
    }

    package mutating func abandon() {
        isOver = true
    }

    private mutating func open(_ id: Int32) -> AssistantHistoryEdit {
        bubble = id
        return .openBubble(id, by: speaker)
    }

    private mutating func end(_ state: AssistantCardState, steps: String?, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        defer { isOver = true }
        if let steps { return show(steps, in: history) }
        guard resumesCard, let card else { return [] }
        return [.settleCard(card, state)]
    }

    private func keepWords() -> [AssistantHistoryEdit] {
        bubble.map { [.keep(words, in: $0)] } ?? []
    }

    private func linked(_ id: Int32) -> [AssistantHistoryEdit] {
        turn.map { [.link(id, turn: $0)] } ?? []
    }
}
