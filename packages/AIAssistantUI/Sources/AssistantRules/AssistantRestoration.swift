import Foundation

package enum AssistantUnfinished: Equatable {
    case words
    case steps(since: TimeInterval?)
    case task(Int)
    case question(canAskAgain: Bool)
    case compaction
    case stoppedText
}

package struct AssistantRestoration {
    package struct Turn: Equatable {
        package let id: String
        package fileprivate(set) var bubble: Int32?
        package fileprivate(set) var card: Int32?
        package fileprivate(set) var started: TimeInterval?
    }

    package private(set) var edits: [AssistantHistoryEdit] = []
    package private(set) var turns: [Turn] = []
    package private(set) var tasks: [(record: Int32, task: Int)] = []

    package init(_ records: [(id: Int32, turn: String?, unfinished: AssistantUnfinished)]) {
        let waiting = records.last { $0.unfinished == .words && $0.turn != nil }
        if let waiting, let turn = waiting.turn {
            turns.append(Turn(id: turn, bubble: waiting.id))
            edits.append(.write("", in: waiting.id))
        }
        for (id, turn, unfinished) in records {
            switch unfinished {
            case .words:
                if id != waiting?.id { edits.append(.remove(id)) }
            case let .steps(started):
                guard let turn else {
                    edits.append(.settleCard(id, .failed))
                    continue
                }
                let index = turns.firstIndex { $0.id == turn } ?? turns.count
                if index == turns.count { turns.append(Turn(id: turn)) }
                (turns[index].card, turns[index].started) = (id, started)
            case let .task(task):
                tasks.append((id, task))
            case let .question(canAskAgain):
                edits.append(canAskAgain ? .askAgain(id) : .expire(id))
            case .compaction:
                edits.append(.failCompaction(id))
            case .stoppedText:
                edits.append(.replaceStoppedText(id))
            }
        }
    }
}
