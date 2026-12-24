import Foundation
import FoundationUtils
import Postbox
import TelegramCore

public struct ChatPollRules {
    public enum Mark: String { case chosen, correct, incorrect }
    public enum Tap: Equatable { case none, pick([Data]), send([Data]), wait, results(Data?) }

    public struct Vote: Equatable {
        public let picked: [Data], isSending: Bool

        public init(picked: [Data] = [], isSending: Bool = false) { (self.picked, self.isSending) = (picked, isSending) }
    }

    public struct Option {
        public let source: TelegramMediaPollOption
        public let percent: Int?, share: Float?, voteCount: Int32, recentVoters: [PeerId]
        public let isSelected: Bool, isCorrect: Bool?, isPicked: Bool

        public var id: Data { source.opaqueIdentifier }
        public var text: String { source.text.isEmpty ? " " : source.text }
        public var mark: Mark? { isCorrect == true ? .correct : !isSelected ? nil : isCorrect == false ? .incorrect : .chosen }
    }

    public let poll: TelegramMediaPoll, vote: Vote, options: [Option]
    public let isVoted: Bool, isMultiple: Bool, isQuiz: Bool, isBotQuiz: Bool, isPending: Bool

    public init(_ poll: TelegramMediaPoll, vote: Vote = Vote(), isPending: Bool = false, isBotQuiz: Bool = false) {
        switch poll.kind {
        case let .poll(multiple): (isQuiz, isMultiple) = (false, multiple)
        case let .quiz(multiple): (isQuiz, isMultiple) = (true, multiple)
        }
        let answers = Self.ordered(poll), total = poll.results.totalVoters, quiz = isQuiz
        let voters = Dictionary((poll.results.voters ?? []).map { ($0.opaqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let voted = poll.results.voters?.contains(where: \.selected) == true, hidden = poll.hideResultsUntilClose && !poll.isClosed
        let percents = countNicePercent(votes: answers.map { Int(voters[$0.opaqueIdentifier]?.count ?? 0) }, total: Int(total ?? 0)), largest = percents.max() ?? 0
        options = zip(answers, percents).map { answer, percent in
            let voter = voters[answer.opaqueIdentifier], isPicked = vote.picked.contains(answer.opaqueIdentifier)
            guard !hidden, voted || poll.isClosed, let voter, total != nil else {
                let isEmpty = !hidden && (poll.isClosed || voted && total ?? 0 != 0)
                return Option(source: answer, percent: isEmpty ? 0 : nil, share: isEmpty ? 0 : nil, voteCount: 0, recentVoters: [],
                              isSelected: hidden && voter?.selected == true, isCorrect: nil, isPicked: isPicked)
            }
            return Option(source: answer, percent: percent, share: largest == 0 ? 0 : Float(percent) / Float(largest), voteCount: voter.count ?? 0, recentVoters: voter.recentVoters,
                          isSelected: voter.selected, isCorrect: quiz ? voter.isCorrect : nil, isPicked: isPicked)
        }
        (self.poll, self.vote, isVoted, self.isPending, self.isBotQuiz) = (poll, vote, voted, isPending, isBotQuiz)
    }

    public var total: Int { Int(poll.results.totalVoters ?? 0) }
    public var hidesResults: Bool { poll.hideResultsUntilClose && !poll.isClosed }
    public var hasSelected: Bool { options.contains(where: \.isSelected) }

    public var solution: TelegramMediaPollResults.Solution? { hasSelected || poll.isClosed ? poll.results.solution : nil }
    public var showsTimeLeft: Bool { poll.deadlineTimeout != nil && !poll.isClosed && (poll.hideResultsUntilClose || !hasSelected) }

    public func closes(sent date: Int32) -> Int32? { poll.deadlineTimeout.map { Int32(clamping: Int64(date) + Int64($0)) } }

    public func takesOptions(limit: Int) -> Bool {
        poll.openAnswers && !poll.isClosed && poll.pollId.namespace == Namespaces.Media.CloudPoll && poll.options.count < limit
    }

    private var takesVote: Bool { !isPending && !poll.isClosed && !vote.isSending && !hasSelected }

    public var collectsAnswers: Bool { isMultiple && !poll.isClosed && !hasSelected }
    public var isButtonEnabled: Bool { !isPending && (!isMultiple || hasSelected || options.contains(where: \.isPicked)) }
    public var button: Tap { takesVote ? .send(vote.picked) : showsVoters(of: nil) }

    public func tap(_ id: Data) -> Tap {
        guard options.contains(where: { $0.id == id }) else { return .none }
        if takesVote {
            let picked = vote.picked.contains(id) ? vote.picked.filter { $0 != id } : vote.picked + [id]
            return isMultiple ? .pick(picked) : .send(picked)
        }
        if hidesResults, hasSelected { return .wait }
        return (hasSelected || poll.isClosed) && poll.publicity == .public && !isPending && !vote.isSending ? showsVoters(of: id) : .none
    }

    private func showsVoters(of id: Data?) -> Tap { !isBotQuiz && total > 0 ? .results(id) : .none }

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

    private static func ordered(_ poll: TelegramMediaPoll) -> [TelegramMediaPollOption] {
        guard poll.shuffleAnswers else { return poll.options }
        var shuffle = Shuffle(state: UInt64(bitPattern: poll.pollId.id))
        return Array(poll.options.indices).shuffled(using: &shuffle).map { poll.options[$0] }
    }
}
