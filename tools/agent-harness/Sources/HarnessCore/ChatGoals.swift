import Foundation

public enum GoalCommand: Equatable {
    case status
    case clear
    case resume
    case set(condition: String, turns: Int, seconds: Int)
    case invalid(String)

    public static let name = "goal"
    public static let suggestion = (command: "goal", description: CoreL10n.tr("chatGoals.keep.working.until.a.goal.is.met.e")) //TODOLANG
    public static let maxCondition = 4000
    public static let defaultTurns = 25
    public static let maxTurns = 100
    public static let defaultSeconds = 3 * 3600
    public static let maxSeconds = 24 * 3600
    public static let minSeconds = 60
    static let clearWords: Set<String> = ["clear", "stop", "off", "reset", "cancel", "none"]

    public static func parse(_ text: String) -> GoalCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "/" + name
        guard trimmed.lowercased().hasPrefix(prefix) else {
            return nil
        }
        let rest = trimmed.dropFirst(prefix.count)
        guard rest.isEmpty || rest.first?.isWhitespace == true else {
            return nil
        }
        let argument = String(rest.prefix(upTo: rest.range(of: contextMark)?.lowerBound ?? rest.endIndex)).trimmingCharacters(in: .whitespacesAndNewlines)
        if argument.isEmpty || argument.lowercased() == "status" {
            return .status
        }
        if clearWords.contains(argument.lowercased()) {
            return .clear
        }
        if argument.lowercased() == "resume" {
            return .resume
        }
        var condition = argument
        var turns: Int?
        var seconds: Int?
        if let (value, range) = option("turns", in: condition) {
            turns = Int(value)
            condition.removeSubrange(range)
        }
        if let (value, range) = option("time", in: condition) {
            seconds = duration(value)
            condition.removeSubrange(range)
            if seconds == nil {
                return .invalid(CoreL10n.tr("chatGoals.write.the.time.like.time.90m.2h.or")) //TODOLANG
            }
        }
        condition = condition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !condition.isEmpty else {
            return .invalid(CoreL10n.tr("chatGoals.say.what.done.looks.like.e.g.goal")) //TODOLANG
        }
        guard condition.count <= maxCondition else {
            return .invalid(CoreL10n.tr("chatGoals.the.goal.is.too.long.keep.it.under")) //TODOLANG
        }
        let clause = clauses(condition)
        let finalTurns = max(1, min(maxTurns, turns ?? clause.turns ?? defaultTurns))
        let finalSeconds = max(minSeconds, min(maxSeconds, seconds ?? clause.seconds ?? defaultSeconds))
        return .set(condition: condition, turns: finalTurns, seconds: finalSeconds)
    }

    static func option(_ name: String, in text: String) -> (String, Range<String.Index>)? {
        guard let regex = try? NSRegularExpression(pattern: "(?:^|\\s)--\(name)(?:=|\\s+)(\\S+)", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range, in: text), let value = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return (String(text[value]), whole)
    }

    static let contextMark = "\n\n["

    public static func context(_ text: String) -> String {
        guard let range = text.range(of: contextMark) else {
            return ""
        }
        return String(text[range.lowerBound...])
    }

    public static func duration(_ value: String) -> Int? {
        let lowered = value.lowercased()
        guard let regex = try? NSRegularExpression(pattern: "^(?:(\\d+(?:\\.\\d+)?)d)?(?:(\\d+(?:\\.\\d+)?)h)?(?:(\\d+(?:\\.\\d+)?)m(?:in)?)?(?:(\\d+)s)?$"),
              let match = regex.firstMatch(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) else {
            return nil
        }
        let units: [Double] = [86400, 3600, 60, 1]
        var total = 0.0
        var any = false
        for (index, unit) in units.enumerated() {
            if let range = Range(match.range(at: index + 1), in: lowered), let number = Double(lowered[range]) {
                total += number * unit
                any = true
            }
        }
        return any && total > 0 ? Int(min(total, 1e12)) : nil
    }

    static func clauses(_ text: String) -> (turns: Int?, seconds: Int?) {
        let lead = "(?:within|in at most|in under|in no more than|stop after|after at most|at most|for at most|max(?:imum)?(?: of)?|no more than|up to)"
        var turns: Int?
        var seconds: Int?
        if let regex = try? NSRegularExpression(pattern: "\(lead)\\s+(\\d+)\\s+(?:turns?|rounds?|tries|attempts|iterations?)\\b", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            turns = Int(text[range])
        }
        if let regex = try? NSRegularExpression(pattern: "\(lead)\\s+(\\d+(?:\\.\\d+)?)\\s*(days?|d|hours?|hrs?|h|minutes?|mins?|m)\\b", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let number = Range(match.range(at: 1), in: text).flatMap({ Double(text[$0]) }),
           let unit = Range(match.range(at: 2), in: text).map({ text[$0].lowercased() }) {
            let scale: Double = unit.hasPrefix("d") ? 86400 : unit.hasPrefix("h") ? 3600 : 60
            seconds = Int(min(number * scale, 1e12))
        }
        return (turns, seconds)
    }
}

public struct ChatGoal: Codable, Equatable {
    public enum Status: String, Codable {
        case active
        case paused
        case achieved
        case impossible
        case exhausted
        case stopped
        case failed

        public var isOpen: Bool {
            return self == .active || self == .paused
        }
    }

    public struct Turn: Codable, Equatable {
        public let role: String
        public let text: String
        public var tools: [String]
    }

    public let id: String
    public let chat: String
    public let key: String
    public let agent: Int?
    public let condition: String
    public let maxTurns: Int
    public let maxSeconds: Int
    public let startedAt: Date
    public var status: Status = .active
    public var turns = 0
    public var quietTurns = 0
    public var lastReason: String?
    public var pausedReason: String?
    public var finishedAt: Date?
    public var retries = 0
    public var checkIns = 0
    public var waitingSince: Date?
    public var log: [Turn] = []
    public var resumedPast: String?

    public static let logLimit = 24
    public static let turnTextLimit = 3000

    public func elapsed(now: Date) -> TimeInterval {
        return (finishedAt ?? now).timeIntervalSince(startedAt)
    }

    public func json(now: Date = Date()) -> [String: Any] {
        var json: [String: Any] = ["id": id, "chat": chat, "condition": condition, "status": status.rawValue, "turns": turns, "max_turns": maxTurns, "max_seconds": maxSeconds, "started": Int(startedAt.timeIntervalSince1970), "elapsed": Int(elapsed(now: now))]
        json["reason"] = lastReason
        json["paused"] = pausedReason
        json["finished"] = finishedAt.map { Int($0.timeIntervalSince1970) }
        if let agent {
            json["agent"] = agent
        }
        return json
    }
}

public enum GoalVerdict: Equatable {
    case met(String)
    case notMet(String)
    case impossible(String)

    public static func parse(_ raw: String) -> GoalVerdict? {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let object = (try? JSONSerialization.jsonObject(with: Data(raw[start...end].utf8))) as? [String: Any],
              let verdict = (object["verdict"] as? String)?.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_") else {
            return nil
        }
        let reason = (object["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch verdict {
        case "met", "achieved", "done", "yes", "complete", "completed":
            return .met(reason)
        case "not_met", "notmet", "not_yet", "no", "in_progress", "continue":
            return .notMet(reason)
        case "impossible", "failed", "cannot", "can't", "unreachable":
            return .impossible(reason)
        default:
            return nil
        }
    }
}

public enum GoalFailure: Equatable {
    case retry
    case pause(String)
    case stop
    case clear(String)

    public static func classify(_ error: Error) -> GoalFailure {
        if let error = error as? AgentLinkError {
            switch error {
            case .cancelled:
                return .stop
            case .notConnected, .agentNotReady, .transport:
                return .retry
            case let .agent(status, message):
                if let paused = pauseReason(message) {
                    return .pause(paused)
                }
                if PendingRequests.isInterruption(error) || status == 500 || status == 502 || status == 503 {
                    return .retry
                }
                return .clear(message)
            }
        }
        let message = (error as? HarnessFailure)?.message ?? "\(error)"
        if let paused = pauseReason(message) {
            return .pause(paused)
        }
        if (error as? HarnessFailure)?.retryable == true {
            return .retry
        }
        return .clear(message)
    }

    static let errorReplyMarks = ["retrying won't help", "your api key was rejected", "is out of credits, so i can't answer", "rejected the model key", "is rate limiting requests", "usage limit for dictator is reached", "usage limit for teleharness is reached", "didn't accept this sign-in"]

    public static func replyPauseReason(_ text: String) -> String? {
        let lowered = text.lowercased()
        guard text == ChatGoals.lockdownPause || errorReplyMarks.contains(where: lowered.contains) else {
            return nil
        }
        return pauseReason(text)
    }

    public static func pauseReason(_ text: String) -> String? {
        guard text.count < 800 else {
            return nil
        }
        if text == ChatGoals.lockdownPause {
            return text
        }
        let lowered = text.lowercased()
        let limits = ["usage limit", "rate limit", "rate limiting", "out of credits", "insufficient_quota", "credits exhausted", "http 429", "quota"]
        if limits.contains(where: lowered.contains) {
            return CoreL10n.tr("chatGoals.the.model.provider.s.limit.is.reached.switch") //TODOLANG
        }
        let keys = ["rejected the model key", "api key was rejected", "http 401", "invalid api key", "unauthorized", "didn't accept this sign-in", "sign in again"]
        if keys.contains(where: lowered.contains) {
            return CoreL10n.tr("chatGoals.the.model.provider.refused.the.key.or.sign") //TODOLANG
        }
        return nil
    }
}

public final class ChatGoals {
    public static let lockdownPause = CoreL10n.tr("chatGoals.lockdown.mode.is.on.in.telegram.so.the") //TODOLANG
    public struct TurnResult {
        public let reply: String
        public let tools: [String]

        public init(reply: String, tools: [String]) {
            self.reply = reply
            self.tools = tools
        }
    }

    public static let quietLimit = 3
    public static let retryLimit = 3
    public static let retryDelays: [TimeInterval] = [10, 30, 90]
    public static let busyPoll: TimeInterval = 60
    public static let firstCheckIn: TimeInterval = 30 * 60
    public static let maxCheckInGap: TimeInterval = 2 * 3600
    public static let maxCheckIns = 3
    public static let progressEvent = "goal_progress"

    public var runTurn: (ChatGoal, String) -> Result<TurnResult, Error> = { _, _ in .failure(HarnessFailure("the agent isn't running")) }
    public var evaluate: (String, String) -> Result<String, HarnessFailure> = { _, _ in .failure(HarnessFailure("the model is not available")) }
    public var post: (String, String) -> Void = { _, _ in }
    public var report: ([String: Any]) -> Void = { _ in }
    public var isBusy: (ChatGoal) -> Bool = { _ in false }
    public var schedule: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
    }
    public var now: () -> Date = Date.init
    public var onChange: (() -> Void)?

    private let url: URL?
    private let journal: Journal
    private let lock = NSLock()
    private var goals: [String: ChatGoal] = [:]
    private var finished: [String: ChatGoal] = [:]
    private var working: Set<String> = []
    private var again: Set<String> = []
    private let queue = DispatchQueue(label: "agent-harness.goals", qos: .utility, attributes: .concurrent)

    private struct Stored: Codable {
        var goals: [ChatGoal]
        var finished: [ChatGoal]?
    }

    public init(url: URL?, journal: Journal) {
        self.url = url
        self.journal = journal
        if let stored = StateFile.load(Stored.self, from: url, dates: true, journal: journal) {
            for goal in stored.goals where goal.status.isOpen {
                goals[goal.chat] = goal
            }
            for goal in stored.finished ?? [] {
                finished[goal.chat] = goal
            }
        }
    }

    public func goal(chat: String) -> ChatGoal? {
        lock.lock()
        defer { lock.unlock() }
        return goals[chat]
    }

    public func lastFinished(chat: String) -> ChatGoal? {
        lock.lock()
        defer { lock.unlock() }
        return finished[chat]
    }

    public var active: [ChatGoal] {
        lock.lock()
        defer { lock.unlock() }
        return goals.values.filter { $0.status == .active }.sorted { $0.startedAt < $1.startedAt }
    }

    @discardableResult
    public func set(chat: String, key: String, agent: Int?, condition: String, turns: Int, seconds: Int) -> ChatGoal {
        let goal = ChatGoal(id: UUID().uuidString, chat: chat, key: key, agent: agent, condition: condition, maxTurns: turns, maxSeconds: seconds, startedAt: now())
        lock.lock()
        let replaced = goals[chat]
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        if let replaced {
            journal.log("goals", "chat \(chat): a new goal replaces \"\(replaced.condition.prefix(60))\"")
        }
        journal.log("goals", "chat \(chat): goal set (\(turns) turns, \(ChatGoals.duration(TimeInterval(seconds)))): \(condition.prefix(120))")
        announce(goal)
        return goal
    }

    public static func directive(_ goal: ChatGoal) -> String {
        return """
        [Goal for this chat: \(goal.condition)
        Work toward it on your own over as many turns as it takes. After each of your replies an independent check reads this conversation and decides whether the goal is met. It can't run commands or open files itself, so show the evidence in your replies: command output, test results, links or what you checked. Budget: \(goal.maxTurns) turns and \(ChatGoals.duration(TimeInterval(goal.maxSeconds))). If the goal can't be reached, say so plainly and why. Don't ask the user to confirm each step; ask only when you truly need their decision or access.]
        """ //TODOLANG
    }

    public static func continuation(_ goal: ChatGoal, reason: String) -> String {
        return "[Goal not met yet: \(reason.isEmpty ? "the check found no proof yet" : reason) Keep working toward: \(goal.condition)\nTurn \(goal.turns + 1) of \(goal.maxTurns).]" //TODOLANG
    }

    public static let checkInNote = "[Goal check-in: background work you started for this goal is still running. Check its progress: keep waiting if it's moving, and fix or stop it if it's stuck.]" //TODOLANG

    public func clear(chat: String, goal id: String? = nil) -> ChatGoal? {
        lock.lock()
        guard let current = goals[chat], id == nil || current.id == id, var goal = goals.removeValue(forKey: chat) else {
            lock.unlock()
            return nil
        }
        goal.status = .stopped
        goal.finishedAt = now()
        finished[chat] = goal
        saveLocked()
        lock.unlock()
        journal.log("goals", "chat \(chat): goal cleared")
        announce(goal)
        return goal
    }

    public func resume(chat: String) -> ChatGoal? {
        lock.lock()
        guard var goal = goals[chat], goal.status == .paused else {
            lock.unlock()
            return nil
        }
        goal.status = .active
        goal.pausedReason = nil
        goal.quietTurns = 0
        goal.retries = 0
        goal.resumedPast = goal.log.last(where: { $0.role == "agent" })?.text
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        journal.log("goals", "chat \(chat): goal resumed")
        announce(goal)
        return goal
    }

    public func forget(chat: String) {
        lock.lock()
        let removed = goals.removeValue(forKey: chat) != nil || finished.removeValue(forKey: chat) != nil
        if removed {
            saveLocked()
        }
        lock.unlock()
    }

    public func forget(agent: Int) {
        lock.lock()
        let chats = goals.values.filter { $0.agent == agent }.map(\.chat)
        for chat in chats {
            goals.removeValue(forKey: chat)
        }
        if !chats.isEmpty {
            saveLocked()
        }
        lock.unlock()
    }

    public func userMessage(chat: String, text: String) {
        lock.lock()
        guard var goal = goals[chat] else {
            lock.unlock()
            return
        }
        ChatGoals.append(&goal, ChatGoal.Turn(role: "user", text: text, tools: []))
        if goal.status == .paused {
            goal.status = .active
            goal.pausedReason = nil
            goal.quietTurns = 0
            goal.retries = 0
        }
        goals[chat] = goal
        saveLocked()
        lock.unlock()
    }

    public func turnFinished(chat: String, reply: String, tools: [String]) {
        guard record(chat: chat, reply: reply, tools: tools) else {
            return
        }
        kick(chat)
    }

    public func turnFailed(chat: String, error: Error) {
        guard goal(chat: chat)?.status == .active else {
            return
        }
        handle(chat: chat, failure: GoalFailure.classify(error))
    }

    public func resumeAll(skipping chats: Set<String> = []) {
        for goal in active where !chats.contains(goal.chat) {
            kick(goal.chat)
        }
    }

    public func kickNow(chat: String) {
        kick(chat)
    }

    private func kick(_ chat: String, goal id: String? = nil) {
        lock.lock()
        guard goals[chat]?.status == .active, id == nil || goals[chat]?.id == id else {
            lock.unlock()
            return
        }
        if working.contains(chat) {
            again.insert(chat)
            lock.unlock()
            return
        }
        working.insert(chat)
        lock.unlock()
        queue.async { [weak self] in
            self?.work(chat)
        }
    }

    private func work(_ chat: String) {
        while true {
            step(chat)
            lock.lock()
            if again.remove(chat) != nil, goals[chat]?.status == .active {
                lock.unlock()
                continue
            }
            working.remove(chat)
            lock.unlock()
            return
        }
    }

    @discardableResult
    private func record(chat: String, reply: String, tools: [String]) -> Bool {
        lock.lock()
        guard var goal = goals[chat], goal.status == .active else {
            lock.unlock()
            return false
        }
        ChatGoals.append(&goal, ChatGoal.Turn(role: "agent", text: reply, tools: tools))
        goal.resumedPast = nil
        goal.turns += 1
        goal.quietTurns = tools.isEmpty ? goal.quietTurns + 1 : 0
        goal.retries = 0
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        return true
    }

    static func append(_ goal: inout ChatGoal, _ turn: ChatGoal.Turn) {
        let text = turn.text.count > ChatGoal.turnTextLimit ? String(turn.text.prefix(ChatGoal.turnTextLimit / 2)) + "\n…\n" + String(turn.text.suffix(ChatGoal.turnTextLimit / 2)) : turn.text
        goal.log.append(ChatGoal.Turn(role: turn.role, text: text, tools: Array(turn.tools.prefix(30))))
        if goal.log.count > ChatGoal.logLimit {
            goal.log.removeFirst(goal.log.count - ChatGoal.logLimit)
        }
    }

    private func step(_ chat: String) {
        guard let goal = goal(chat: chat), goal.status == .active else {
            return
        }
        if let last = goal.log.last, last.role == "agent", last.text != goal.resumedPast, let reason = GoalFailure.replyPauseReason(last.text) {
            pause(chat, reason, goal: goal.id)
            return
        }
        if isBusy(goal) {
            waitForBackground(chat, goal: goal.id)
            return
        }
        clearWaiting(chat, goal: goal.id)
        let verdict = judge(goal)
        guard let verdict else {
            return
        }
        switch verdict {
        case let .met(reason):
            finish(chat, .achieved, reason: reason, goal: goal.id)
        case let .impossible(reason):
            finish(chat, .impossible, reason: reason, goal: goal.id)
        case let .notMet(reason):
            continueGoal(chat, reason: reason, goal: goal.id)
        }
    }

    private func judge(_ goal: ChatGoal) -> GoalVerdict? {
        let user = ChatGoals.evaluatorPrompt(goal, now: now())
        for attempt in 0 ..< 2 {
            switch evaluate(ChatGoals.evaluatorSystem, user) {
            case let .success(raw):
                if let verdict = GoalVerdict.parse(raw) {
                    return verdict
                }
                journal.log("goals", "chat \(goal.chat): the goal check answered without a verdict (attempt \(attempt + 1))")
            case let .failure(error):
                journal.log("goals", "chat \(goal.chat): the goal check failed: \(error.message)")
                handle(chat: goal.chat, failure: GoalFailure.classify(error), goal: goal.id)
                return nil
            }
        }
        return .notMet("The check couldn't read its own answer, so keep going and show clear proof.") //TODOLANG
    }

    private func continueGoal(_ chat: String, reason: String, goal id: String) {
        lock.lock()
        guard var goal = goals[chat], goal.status == .active, goal.id == id else {
            lock.unlock()
            return
        }
        goal.lastReason = reason
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        announce(goal)
        if goal.quietTurns >= ChatGoals.quietLimit {
            pause(chat, CoreL10n.tr("chatGoals.the.agent.answered.times.in.a.row.without", CoreL10n.argument(goal.quietTurns)), goal: id) //TODOLANG
            return
        }
        if goal.turns >= goal.maxTurns {
            finish(chat, .exhausted, reason: CoreL10n.tr("chatGoals.used.all.turns.last.check", CoreL10n.argument(goal.maxTurns), CoreL10n.argument(reason)), goal: id) //TODOLANG
            return
        }
        if goal.elapsed(now: now()) >= TimeInterval(goal.maxSeconds) {
            finish(chat, .exhausted, reason: CoreL10n.tr("chatGoals.used.the.budget.last.check", CoreL10n.argument(ChatGoals.duration(TimeInterval(goal.maxSeconds))), CoreL10n.argument(reason)), goal: id) //TODOLANG
            return
        }
        run(chat, text: ChatGoals.continuation(goal, reason: reason), goal: id)
    }

    private func run(_ chat: String, text: String, goal id: String) {
        guard let goal = goal(chat: chat), goal.status == .active, goal.id == id else {
            return
        }
        journal.log("goals", "chat \(chat): turn \(goal.turns + 1) of \(goal.maxTurns)")
        switch runTurn(goal, text) {
        case let .success(result):
            guard self.goal(chat: chat)?.id == goal.id else {
                return
            }
            if !result.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                post(chat, result.reply)
            }
            if record(chat: chat, reply: result.reply, tools: result.tools) {
                lock.lock()
                again.insert(chat)
                lock.unlock()
            }
        case let .failure(error):
            handle(chat: chat, failure: GoalFailure.classify(error), goal: id)
        }
    }

    private func handle(chat: String, failure: GoalFailure, goal id: String? = nil) {
        switch failure {
        case .retry:
            lock.lock()
            guard var goal = goals[chat], goal.status == .active, id == nil || goal.id == id else {
                lock.unlock()
                return
            }
            goal.retries += 1
            let attempt = goal.retries
            let current = goal.id
            goals[chat] = goal
            saveLocked()
            lock.unlock()
            guard attempt <= ChatGoals.retryLimit else {
                pause(chat, CoreL10n.tr("chatGoals.the.agent.kept.failing.to.answer.after.tries", CoreL10n.argument(ChatGoals.retryLimit)), goal: current) //TODOLANG
                return
            }
            let delay = ChatGoals.retryDelays[min(attempt - 1, ChatGoals.retryDelays.count - 1)]
            journal.log("goals", "chat \(chat): the agent isn't answering; retrying the goal in \(Int(delay))s (\(attempt) of \(ChatGoals.retryLimit))")
            schedule(delay) { [weak self] in
                self?.kick(chat, goal: current)
            }
        case let .pause(reason):
            pause(chat, reason, goal: id)
        case .stop:
            _ = clear(chat: chat, goal: id)
        case let .clear(message):
            finish(chat, .failed, reason: CoreL10n.tr("chatGoals.the.goal.stopped.after.an.error.it.can", CoreL10n.argument(message)), goal: id) //TODOLANG
        }
    }

    private func pause(_ chat: String, _ reason: String, goal id: String? = nil) {
        lock.lock()
        guard var goal = goals[chat], goal.status == .active, id == nil || goal.id == id else {
            lock.unlock()
            return
        }
        goal.status = .paused
        goal.pausedReason = reason
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        journal.log("goals", "chat \(chat): goal paused: \(reason)")
        post(chat, CoreL10n.tr("chatGoals.goal.paused", CoreL10n.argument(reason))) //TODOLANG
        announce(goal)
    }

    private func finish(_ chat: String, _ status: ChatGoal.Status, reason: String, goal id: String?) {
        lock.lock()
        guard let current = goals[chat], id == nil || current.id == id, var goal = goals.removeValue(forKey: chat) else {
            lock.unlock()
            return
        }
        goal.status = status
        goal.lastReason = reason
        goal.finishedAt = now()
        finished[chat] = goal
        saveLocked()
        lock.unlock()
        let summary = CoreL10n.tr("chatGoals.value", CoreL10n.argument(CoreL10n.tr("common.turn.count", goal.turns)), CoreL10n.argument(ChatGoals.duration(goal.elapsed(now: now())))) //TODOLANG
        let text: String
        switch status {
        case .achieved:
            text = CoreL10n.tr("chatGoals.goal.achieved", CoreL10n.argument(ChatGoals.short(goal.condition)), CoreL10n.argument(reason), CoreL10n.argument(summary)) //TODOLANG
        case .impossible:
            text = CoreL10n.tr("chatGoals.goal.can.t.be.met", CoreL10n.argument(reason), CoreL10n.argument(summary)) //TODOLANG
        case .exhausted:
            text = CoreL10n.tr("chatGoals.goal.stopped.summary", CoreL10n.argument(reason), CoreL10n.argument(summary)) //TODOLANG
        default:
            text = CoreL10n.tr("chatGoals.goal.stopped", CoreL10n.argument(reason)) //TODOLANG
        }
        journal.log("goals", "chat \(chat): goal \(status.rawValue) after \(goal.turns) \(goal.turns == 1 ? "turn" : "turns") · \(ChatGoals.duration(goal.elapsed(now: now())))")
        post(chat, text)
        announce(goal)
    }

    private func waitForBackground(_ chat: String, goal id: String) {
        lock.lock()
        guard var goal = goals[chat], goal.id == id else {
            lock.unlock()
            return
        }
        let current = now()
        if goal.elapsed(now: current) >= TimeInterval(goal.maxSeconds) {
            lock.unlock()
            finish(chat, .exhausted, reason: CoreL10n.tr("chatGoals.used.the.budget.while.background.work.was.still", CoreL10n.argument(ChatGoals.duration(TimeInterval(goal.maxSeconds)))), goal: id) //TODOLANG
            return
        }
        let since = goal.waitingSince ?? current
        goal.waitingSince = since
        let due = since.addingTimeInterval(ChatGoals.checkInDelay(after: goal.checkIns))
        let checkIn = current >= due && goal.checkIns < ChatGoals.maxCheckIns
        if checkIn {
            goal.checkIns += 1
            goal.waitingSince = current
        }
        goals[chat] = goal
        saveLocked()
        lock.unlock()
        if checkIn {
            run(chat, text: ChatGoals.checkInNote, goal: id)
            return
        }
        schedule(ChatGoals.busyPoll) { [weak self] in
            self?.kick(chat, goal: id)
        }
    }

    private func clearWaiting(_ chat: String, goal id: String) {
        lock.lock()
        if var goal = goals[chat], goal.id == id, goal.waitingSince != nil {
            goal.waitingSince = nil
            goals[chat] = goal
            saveLocked()
        }
        lock.unlock()
    }

    public static func checkInDelay(after checkIns: Int) -> TimeInterval {
        return min(maxCheckInGap, firstCheckIn * pow(2, Double(checkIns)))
    }

    public static let evaluatorSystem = """
    You judge whether an AI agent has reached the user's goal, using only the conversation you are given. You can't run commands, open files or check anything yourself: judge what the conversation shows. Answer with one JSON object and nothing else:
    {"verdict": "met" | "not_met" | "impossible", "reason": "<one or two sentences>"}
    - met: the conversation shows clear evidence that the goal's end state is reached (for example command output, test results, a confirmation from a tool). The agent saying it's done without evidence is not enough.
    - not_met: more work is needed. Say concretely what is missing or what to do next.
    - impossible: the goal can't be reached at all (access only the user can give, a contradiction, something the agent can't do). Say why.
    If the goal itself mentions a turn or time limit, the harness enforces it; judge only the end state.
    """

    public static let evaluatorLimit = 16000

    public static func evaluatorPrompt(_ goal: ChatGoal, now: Date) -> String {
        var lines: [String] = []
        var total = 0
        for turn in goal.log.reversed() {
            let who = turn.role == "user" ? "User" : "Agent"
            let tools = turn.tools.isEmpty ? "" : "\n(\(who == "Agent" ? "tools used" : "attached"): \(turn.tools.joined(separator: ", ")))"
            let line = "\(who): \(turn.text)\(tools)"
            guard total + line.count <= evaluatorLimit || lines.isEmpty else {
                break
            }
            total += line.count
            lines.append(String(line.prefix(evaluatorLimit)))
        }
        return """
        Goal: \(goal.condition)
        Progress: \(goal.turns) of \(goal.maxTurns) turns, \(duration(goal.elapsed(now: now))) of \(duration(TimeInterval(goal.maxSeconds))).

        Conversation since the goal was set (oldest first):
        \(lines.reversed().joined(separator: "\n\n"))
        """
    }

    public func statusText(chat: String) -> String {
        let current = now()
        if let goal = goal(chat: chat) {
            var parts = [CoreL10n.tr("chatGoals.goal", CoreL10n.argument(goal.condition)), CoreL10n.tr("chatGoals.turn.of.of", CoreL10n.argument(goal.status == .paused ? "Paused" : "Running"), CoreL10n.argument(goal.turns), CoreL10n.argument(goal.maxTurns), CoreL10n.argument(ChatGoals.duration(goal.elapsed(now: current))), CoreL10n.argument(ChatGoals.duration(TimeInterval(goal.maxSeconds))))] //TODOLANG
            if let paused = goal.pausedReason {
                parts.append(paused)
            } else if let reason = goal.lastReason {
                parts.append(CoreL10n.tr("chatGoals.last.check", CoreL10n.argument(reason))) //TODOLANG
            }
            parts.append(CoreL10n.tr("chatGoals.goal.clear.stops.it")) //TODOLANG
            return parts.joined(separator: "\n")
        }
        if let last = lastFinished(chat: chat) {
            let word: String
            switch last.status {
            case .achieved: word = CoreL10n.tr("chatGoals.achieved") //TODOLANG
            case .impossible: word = CoreL10n.tr("chatGoals.couldn.t.be.met") //TODOLANG
            case .exhausted: word = CoreL10n.tr("chatGoals.ran.out.of.budget") //TODOLANG
            case .failed: word = CoreL10n.tr("chatGoals.stopped.after.an.error") //TODOLANG
            default: word = CoreL10n.tr("common.stopped.title") //TODOLANG
            }
            return CoreL10n.tr("chatGoals.no.goal.is.set.the.last.one.after", CoreL10n.argument(last.condition), CoreL10n.argument(word), CoreL10n.argument(CoreL10n.tr("common.turn.count", last.turns)), CoreL10n.argument(ChatGoals.duration(last.elapsed(now: current))), CoreL10n.argument(last.lastReason.map { "\n\($0)" } ?? "")) //TODOLANG
        }
        return CoreL10n.tr("chatGoals.no.goal.is.set.try.goal.all.tests") //TODOLANG
    }

    private func announce(_ goal: ChatGoal) {
        var params = goal.json(now: now())
        params["chat"] = goal.chat
        report(params)
        onChange?()
    }

    public static func short(_ text: String) -> String {
        let line = text.split(separator: "\n").first.map(String.init) ?? text
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let value = Int(max(0, seconds))
        if value < 60 {
            return "\(value) s"
        }
        if value < 3600 {
            return "\(value / 60) min"
        }
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let stored = Stored(goals: Array(goals.values), finished: Array(finished.values))
        try? encoder.encode(stored).write(to: url, options: .atomic)
    }
}
