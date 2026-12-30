import Foundation
import TelegramCore
import TelegramRust

public struct ChatPollRules {
    public enum Mark: String { case chosen, correct, incorrect }
    public enum Tap: Equatable { case none, pick([Data]), send([Data]), wait, results(Data?) }

    public struct Vote: Equatable {
        public let picked: [Data], isSending: Bool

        public init(picked: [Data] = [], isSending: Bool = false) { (self.picked, self.isSending) = (picked, isSending) }
    }

    public struct Option {
        public let source: TelegramMediaPollOption
        public let percent: Int?, share: Float?, voteCount: Int32, recentVoters: [EnginePeer.Id]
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
        let voters = poll.results.voters ?? []
        var req: [UInt8] = []
        Self.put64(UInt64(bitPattern: poll.pollId.id), to: &req)
        let flags: UInt8 = (isQuiz ? 1 : 0) | (isMultiple ? 2 : 0) | (poll.isClosed ? 4 : 0)
            | (poll.publicity == .public ? 8 : 0) | (poll.hideResultsUntilClose ? 16 : 0)
            | (poll.shuffleAnswers ? 32 : 0) | (poll.openAnswers ? 64 : 0)
            | (poll.pollId.namespace == Namespaces.Media.CloudPoll ? 128 : 0)
        req.append(contentsOf: [flags, poll.results.totalVoters != nil ? 1 : 0])
        Self.put32(UInt32(bitPattern: poll.results.totalVoters ?? 0), to: &req)
        Self.put32(UInt32(poll.options.count), to: &req)
        for option in poll.options { Self.putData(option.opaqueIdentifier, to: &req) }
        Self.put32(UInt32(voters.count), to: &req)
        for voter in voters {
            Self.putData(voter.opaqueIdentifier, to: &req)
            req.append((voter.selected ? 1 : 0) | (voter.count != nil ? 2 : 0) | (voter.isCorrect ? 4 : 0))
            Self.put32(UInt32(bitPattern: voter.count ?? 0), to: &req)
        }
        Self.put32(UInt32(vote.picked.count), to: &req)
        for id in vote.picked { Self.putData(id, to: &req) }
        var out = [UInt8](repeating: 0, count: 5 + poll.options.count * 25)
        var built: [Option] = []
        var voted = false
        if telegram_poll_rules_plan(0, req, req.count, &out, out.count) == TELEGRAM_RUST_DONE {
            voted = out[0] != 0
            let count = Int(Self.get32(out, at: 1))
            built.reserveCapacity(count)
            for i in 0 ..< count {
                let at = 5 + i * 25
                let optIdx = Int(Self.get32(out, at: at)), voterPlus = Int(Self.get32(out, at: at + 4)), af = out[at + 8]
                let percent: Int? = (af & 1) != 0 ? Int(Int64(bitPattern: Self.get64(out, at: at + 9))) : nil
                let share: Float? = (af & 2) != 0 ? Float(bitPattern: Self.get32(out, at: at + 17)) : nil
                let voteCount = Int32(bitPattern: Self.get32(out, at: at + 21))
                let recent = voterPlus > 0 ? voters[voterPlus - 1].recentVoters : []
                let correct: Bool? = (af & 8) != 0 ? ((af & 16) != 0) : nil
                built.append(Option(source: poll.options[optIdx], percent: percent, share: share, voteCount: voteCount,
                                    recentVoters: recent, isSelected: (af & 4) != 0, isCorrect: correct, isPicked: (af & 32) != 0))
            }
        }
        (self.poll, self.vote, self.options, self.isVoted, self.isPending, self.isBotQuiz) = (poll, vote, built, voted, isPending, isBotQuiz)
    }

    public var total: Int { Int(poll.results.totalVoters ?? 0) }
    public var hidesResults: Bool { poll.hideResultsUntilClose && !poll.isClosed }
    public var hasSelected: Bool { options.contains(where: \.isSelected) }
    public var isAnsweredRight: Bool { poll.results.voters?.allSatisfy { $0.selected == $0.isCorrect } == true }
    public var solution: TelegramMediaPollResults.Solution? { hasSelected || poll.isClosed ? poll.results.solution : nil }
    private var absoluteDeadline: Int32? { poll.deadlineDate.flatMap { $0 > 0 ? $0 : nil } }
    public var showsTimeLeft: Bool { (poll.deadlineTimeout != nil || absoluteDeadline != nil) && !poll.isClosed && (poll.hideResultsUntilClose || !hasSelected) }
    public func closes(sent date: Int32) -> Int32? { poll.deadlineTimeout.map { Int32(clamping: Int64(date) + Int64($0)) } ?? absoluteDeadline }
    public func takesOptions(limit: Int) -> Bool { poll.openAnswers && !poll.isClosed && poll.pollId.namespace == Namespaces.Media.CloudPoll && poll.options.count < limit }
    private var takesVote: Bool { !isPending && !poll.isClosed && !vote.isSending && !hasSelected }

    public var isButtonEnabled: Bool { !isPending && (poll.isClosed || !isMultiple || hasSelected || !vote.isSending && options.contains(where: \.isPicked)) }
    public var button: Tap { !isButtonEnabled ? .none : takesVote ? .send(vote.picked) : showsVoters(of: nil) }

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
    private static func put32(_ v: UInt32, to b: inout [UInt8]) { b.append(contentsOf: [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 24)]) }
    private static func put64(_ v: UInt64, to b: inout [UInt8]) { put32(UInt32(truncatingIfNeeded: v), to: &b); put32(UInt32(truncatingIfNeeded: v >> 32), to: &b) }
    private static func putData(_ d: Data, to b: inout [UInt8]) { put32(UInt32(d.count), to: &b); b.append(contentsOf: d) }
    private static func get32(_ b: [UInt8], at i: Int) -> UInt32 { UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24) }
    private static func get64(_ b: [UInt8], at i: Int) -> UInt64 { UInt64(get32(b, at: i)) | (UInt64(get32(b, at: i + 4)) << 32) }
}
