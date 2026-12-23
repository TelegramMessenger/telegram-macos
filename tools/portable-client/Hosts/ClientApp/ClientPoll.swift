import Foundation
import FoundationUtils
import Postbox
import TelegramCore

struct ClientVote: Equatable {
    var picked: [Data] = []
    var isSending = false
}

struct ClientPoll {
    enum Tap: Equatable { case none, pick([Data]), send([Data]), wait }
    enum Mark: String { case chosen, correct, incorrect }

    struct Option {
        let id: Data
        let text: String
        let entities: [MessageTextEntity]
        let percent: Int?
        let share: CGFloat
        let mark: Mark?
        let isSelected: Bool
        let isPicked: Bool
    }

    private struct Shuffle: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
            return mixed ^ (mixed >> 31)
        }
    }

    let source: TelegramMediaPoll
    let options: [Option]
    let vote: ClientVote
    let isVoted: Bool
    let isMultiple: Bool
    let isQuiz: Bool
    let hidesResults: Bool

    init(_ poll: TelegramMediaPoll, vote: ClientVote = ClientVote()) {
        var order = Array(poll.options.indices)
        if poll.shuffleAnswers {
            var shuffle = Shuffle(state: UInt64(bitPattern: poll.pollId.id))
            order.shuffle(using: &shuffle)
        }
        let answers = order.map { poll.options[$0] }
        let voters = Dictionary((poll.results.voters ?? []).map { ($0.opaqueIdentifier, $0) }) { first, _ in first }
        let voted = voters.values.contains(where: \.selected), hidden = poll.hideResultsUntilClose && !poll.isClosed, shown = (voted || poll.isClosed) && !hidden
        switch poll.kind {
        case let .poll(multiple): (isQuiz, isMultiple) = (false, multiple)
        case let .quiz(multiple): (isQuiz, isMultiple) = (true, multiple)
        }
        let quiz = isQuiz
        let percents = countNicePercent(votes: answers.map { Int(voters[$0.opaqueIdentifier]?.count ?? 0) }, total: Int(poll.results.totalVoters ?? 0)), largest = percents.max() ?? 0
        options = zip(answers, percents).map { answer, percent in
            let voter = voters[answer.opaqueIdentifier], selected = voter?.selected == true, correct = voter?.isCorrect == true
            let mark: Mark? = !selected && !(shown && quiz && correct) ? nil : shown && quiz ? (correct ? .correct : .incorrect) : .chosen
            return Option(id: answer.opaqueIdentifier, text: answer.text.isEmpty ? " " : answer.text, entities: answer.entities, percent: shown ? percent : nil,
                          share: shown && largest > 0 ? CGFloat(percent) / CGFloat(largest) : 0, mark: mark, isSelected: selected, isPicked: vote.picked.contains(answer.opaqueIdentifier))
        }
        (source, self.vote, isVoted, hidesResults) = (poll, vote, voted, hidden)
    }

    static func voted(_ message: Message) -> Bool { message.media.contains { ($0 as? TelegramMediaPoll)?.results.voters?.contains(where: \.selected) == true } }

    var canVote: Bool { !source.isClosed && !isVoted }
    var needsButton: Bool { canVote && isMultiple }
    var canSend: Bool { needsButton && !vote.picked.isEmpty && !vote.isSending }
    var total: Int { Int(source.results.totalVoters ?? 0) }

    var solution: TelegramMediaPollResults.Solution? {
        guard isVoted || source.isClosed, let solution = source.results.solution, !solution.text.isEmpty else { return nil }
        return solution
    }

    var kindKey: String {
        if source.isClosed { return "Chat.Poll.Type.Closed" }
        let isPublic = source.publicity == .public
        return "Chat.Poll.Type." + (isQuiz ? isPublic ? "Quiz" : "AnonymousQuiz" : isPublic ? "Public" : "Anonymous")
    }

    var totalKey: String {
        let kind = "Chat." + (isQuiz ? "Quiz" : "Poll") + ".TotalVotes"
        if total > 0 { return isQuiz ? kind : kind + "1" }
        return kind + (source.isClosed ? "ResultEmpty" : "Empty")
    }

    func tap(_ id: Data) -> Tap {
        if hidesResults, isVoted { return .wait }
        guard canVote, !vote.isSending, options.contains(where: { $0.id == id }) else { return .none }
        guard isMultiple else { return .send([id]) }
        return .pick(vote.picked.contains(id) ? vote.picked.filter { $0 != id } : vote.picked + [id])
    }
}
