import Foundation

package struct AssistantGroupAnswer {
    private struct Bubble {
        let id: Int32
        var words = ""
    }

    private let started: TimeInterval
    package let asked: Int32?
    package private(set) var replies: [String] = []
    package private(set) var isOver = false
    private var turns: [Int: AssistantSpeaker] = [:]
    private var bubbles: [AssistantSpeaker: Bubble] = [:]

    package init(started: TimeInterval, in history: some AssistantHistoryRecords) {
        self.started = started
        asked = history.records.last { $0.outgoing }?.id
    }

    package mutating func start(_ speaker: AssistantSpeaker, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        turns[speaker.agent] = speaker
        return open(speaker, in: history)
    }

    package mutating func write(_ words: String, by agent: Int, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        let speaker = turns[agent] ?? AssistantSpeaker(agent: agent)
        let edits = start(speaker, in: history)
        bubbles[speaker]?.words += words
        return edits + (bubbles[speaker].map { [.write(words, in: $0.id)] } ?? [])
    }

    package mutating func reply(_ text: String, by speaker: AssistantSpeaker, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        let turn = turn(of: speaker), text = trimmed(text)
        let edits = open(turn, in: history)
        guard let bubble = leave(turn) else { return edits }
        guard !text.isEmpty else { return edits + [.remove(bubble.id)] }
        replies.append(text)
        return edits + [.reply(text, in: bubble.id, by: speaker)]
    }

    package mutating func pass(_ speaker: AssistantSpeaker) -> [AssistantHistoryEdit] {
        leave(turn(of: speaker)).map { [.remove($0.id)] } ?? []
    }

    package mutating func fail(_ agent: Int, error: String) -> [AssistantHistoryEdit] {
        close(agent) + [.addError(error, by: AssistantSpeaker(agent: agent))]
    }

    package mutating func stop(_ agent: Int, in history: some AssistantHistoryRecords, now: TimeInterval) -> [AssistantHistoryEdit] {
        guard turns[agent] != nil else { return [] }
        return close(agent) + [stopped(in: history, now: now, by: AssistantSpeaker(agent: agent))]
    }

    package mutating func stop(in history: some AssistantHistoryRecords, now: TimeInterval) -> [AssistantHistoryEdit] {
        finish() + [stopped(in: history, now: now, by: nil)]
    }

    package mutating func finish() -> [AssistantHistoryEdit] {
        defer { abandon() }
        return bubbles.values.sorted { $0.id < $1.id }.map { .keep($0.words, in: $0.id) }
    }

    package mutating func abandon() {
        isOver = true
        turns = [:]
        bubbles = [:]
    }

    private func turn(of speaker: AssistantSpeaker) -> AssistantSpeaker {
        bubbles[speaker] != nil ? speaker : turns[speaker.agent] ?? speaker
    }

    private mutating func open(_ speaker: AssistantSpeaker, in history: some AssistantHistoryRecords) -> [AssistantHistoryEdit] {
        guard bubbles[speaker] == nil else { return [] }
        bubbles[speaker] = Bubble(id: history.nextId)
        return [.openBubble(history.nextId, by: speaker)]
    }

    private mutating func leave(_ speaker: AssistantSpeaker) -> Bubble? {
        if turns[speaker.agent] == speaker { turns[speaker.agent] = nil }
        return bubbles.removeValue(forKey: speaker)
    }

    private mutating func close(_ agent: Int) -> [AssistantHistoryEdit] {
        turns[agent].flatMap { leave($0) }.map { [.keep($0.words, in: $0.id)] } ?? []
    }

    private func stopped(in history: some AssistantHistoryRecords, now: TimeInterval, by speaker: AssistantSpeaker?) -> AssistantHistoryEdit {
        .addStopped(history.nextId, start: Int32(started), end: Int32(now), continueAfter: nil, by: speaker)
    }
}
