import XCTest
@testable import AssistantRules

struct ChatRecord: AssistantHistoryRecord {
    var id: Int32
    var outgoing = false
    var text = ""
    var widget: String?
    var turn: String?
    var speaker: AssistantSpeaker?
    var agent: Int? { speaker?.agent }
}

struct Chat: AssistantHistoryRecords {
    var records: [ChatRecord] = []
    var nextId: Int32 = 1
    var writing: [Int32: String] = [:]
    var announced: [String] = []

    init(_ questions: String...) {
        questions.forEach { ask($0) }
    }

    @discardableResult
    mutating func add(_ text: String = "", outgoing: Bool = false, card: String? = nil, turn: String? = nil, by speaker: AssistantSpeaker? = nil) -> Int32 {
        records.append(ChatRecord(id: nextId, outgoing: outgoing, text: text, widget: card, turn: turn, speaker: speaker))
        nextId += 1
        return nextId - 1
    }

    mutating func ask(_ text: String) {
        add(text, outgoing: true)
    }

    private mutating func change(_ id: Int32, _ change: (inout ChatRecord) -> Void) {
        records.firstIndex { $0.id == id }.map { change(&records[$0]) }
    }

    mutating func apply(_ edits: [AssistantHistoryEdit]) {
        for edit in edits {
            switch edit {
            case let .openBubble(id, speaker):
                writing[id] = ""
                XCTAssertEqual(add(by: speaker), id)
            case let .write(words, id):
                writing[id, default: ""] += words
            case let .closeBubble(id, text):
                writing[id] = nil
                change(id) { $0.text = text }
            case let .answer(text, id, speaker, question):
                let id = id ?? add(by: speaker)
                writing[id] = nil
                change(id) { $0.text = text + (question.map { " (to \($0))" } ?? "") }
            case let .reply(text, id, speaker):
                writing[id] = nil
                change(id) { ($0.text, $0.speaker) = (text, speaker) }
            case let .addCard(id, data, speaker):
                XCTAssertEqual(add(card: data, by: speaker), id)
            case let .showCard(id, data):
                writing[id] = nil
                change(id) { ($0.text, $0.widget) = ("", data) }
            case let .updateCard(id, data):
                change(id) { $0.widget = data }
            case let .moveCard(id, moved):
                let card = records.first { $0.id == id }
                change(id) { ($0.text, $0.widget) = ("", nil) }
                XCTAssertEqual(add(card: card?.widget, by: card?.speaker), moved)
            case let .settleCard(id, state):
                change(id) { $0.widget = $0.widget.map { "\($0), \(state)" } }
            case let .keepCard(id):
                change(id) { $0.widget = $0.widget.map { $0 + ", kept" } }
            case let .addStopped(id, start, end, question, speaker):
                XCTAssertEqual(add(card: "stopped \(start)-\(end)" + (question.map { " after \($0)" } ?? ""), by: speaker), id)
            case let .addError(text, speaker):
                add("! " + text, by: speaker)
            case .askAgain, .expire, .failCompaction, .replaceStoppedText:
                XCTFail("\(edit)")
            case .announce:
                announced.append(lines.last ?? "")
            case let .link(id, turn):
                change(id) { $0.turn = turn }
            case let .remove(id):
                writing[id] = nil
                records.removeAll { $0.id == id }
            }
        }
    }

    var lines: [String] {
        records.map { record in
            let content = record.outgoing ? "> " + record.text : record.widget.map { "[\($0)]" } ?? writing[record.id].map { $0 + "…" } ?? record.text
            return content + (record.turn.map { " #" + $0 } ?? "") + (record.speaker.map { " @\($0.agent)" + ($0.round.map { " round \($0)" } ?? "") + ($0.summary ? " summary" : "") } ?? "")
        }
    }
}
