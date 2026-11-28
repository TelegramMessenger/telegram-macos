import Foundation

public struct ChatLoop: Codable, Equatable {
    public enum Pace: String, Codable {
        case fixed
        case selfPaced = "self_paced"
    }

    public let id: Int
    public let chat: String
    public let agent: Int?
    public let session: String
    public let prompt: String
    public let pace: Pace
    public let interval: Int?
    public var scheduled: Date
    public var nextRun: Date
    public var runs: Int
    public var quiet: Int
    public var failures: Int
    public var lastRun: Date?
    public var lastReply: String?
    public var reason: String?
    public var fallback: Bool
    public let created: Date
    public let expires: Date

    public var title: String {
        let line = prompt.split(separator: "\n").first.map(String.init) ?? prompt
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }

    public var paceText: String {
        guard pace == .fixed, let interval else {
            return "self-paced" //TODOLANG
        }
        return "every " + LoopCommand.describe(interval) //TODOLANG
    }

    public func json(running: Bool) -> [String: Any] {
        var json: [String: Any] = ["id": id, "chat": chat, "prompt": prompt, "title": title, "pace": pace.rawValue, "pace_text": paceText, "next": Int(nextRun.timeIntervalSince1970), "runs": runs, "quiet": quiet, "running": running, "expires": Int(expires.timeIntervalSince1970)]
        json["interval"] = interval
        json["agent"] = agent
        json["reason"] = reason
        json["last_run"] = lastRun.map { Int($0.timeIntervalSince1970) }
        return json
    }
}

public enum LoopCommand: Equatable {
    case start(prompt: String, interval: Int?, note: String?)
    case list
    case stop(id: Int?)
    case stopAll
    case invalid(String)

    public static let usage = CoreL10n.tr("chatLoops.repeat.a.prompt.in.this.chat.loop.5m") //TODOLANG

    static let minimumInterval = 60
    static let maximumInterval = 7 * 24 * 3600

    public static func parse(_ rest: String) -> LoopCommand {
        let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first?.lowercased() else {
            return .list
        }
        if words.count == 1, first == "list" || first == "ls" {
            return .list
        }
        if ["stop", "cancel", "off", "end"].contains(first) {
            guard words.count <= 2 else {
                return .invalid(CoreL10n.tr("chatLoops.use.loop.stop.id.or.loop.stop.all")) //TODOLANG
            }
            guard let target = words.dropFirst().first?.lowercased() else {
                return .stop(id: nil)
            }
            if target == "all" {
                return .stopAll
            }
            guard let id = Int(target.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) else {
                return .invalid(CoreL10n.tr("chatLoops.use.loop.stop.id.or.loop.stop.all")) //TODOLANG
            }
            return .stop(id: id)
        }
        var prompt = text
        var seconds: Int?
        if let leading = interval(words[0]) {
            seconds = leading
            prompt = String(text.dropFirst(words[0].count))
        } else if words.count > 1, words[0].lowercased() == "every", let leading = interval(words[1]) ?? interval("1" + words[1]) {
            seconds = leading
            prompt = words.dropFirst(2).joined(separator: " ")
        } else if let trailing = trailingInterval(words) {
            seconds = trailing.seconds
            prompt = words.dropLast(trailing.count).joined(separator: " ")
        }
        prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return .invalid(CoreL10n.tr("chatLoops.what.should.the.loop.do.for.example.loop")) //TODOLANG
        }
        guard let seconds else {
            return .start(prompt: prompt, interval: nil, note: nil)
        }
        let bounded = min(seconds, maximumInterval)
        let rounded = min(maximumInterval, max(minimumInterval, (bounded + 59) / 60 * 60))
        let note = rounded != seconds ? CoreL10n.tr("chatLoops.runs.every.the.closest.the.loop.can.do", CoreL10n.argument(describe(rounded)), CoreL10n.argument(describe(seconds, exact: true))) : nil //TODOLANG
        return .start(prompt: prompt, interval: rounded, note: note)
    }

    static func interval(_ word: String) -> Int? {
        let lowered = word.lowercased()
        let digits = lowered.prefix(while: \.isNumber)
        guard let value = Int(digits), value > 0 else {
            return nil
        }
        return seconds(value, unit: String(lowered.dropFirst(digits.count)))
    }

    static func seconds(_ value: Int, unit: String) -> Int? {
        let factor: Int
        switch unit {
        case "s", "sec", "secs", "second", "seconds":
            factor = 1
        case "m", "min", "mins", "minute", "minutes":
            factor = 60
        case "h", "hr", "hrs", "hour", "hours":
            factor = 3600
        case "d", "day", "days":
            factor = 86400
        default:
            return nil
        }
        let (result, overflow) = value.multipliedReportingOverflow(by: factor)
        return overflow ? nil : result
    }

    static func trailingInterval(_ words: [String]) -> (seconds: Int, count: Int)? {
        let lowered = words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        guard lowered.count >= 3, let every = lowered.lastIndex(of: "every"), every > 0 else {
            return nil
        }
        let tail = Array(lowered[(every + 1)...])
        switch tail.count {
        case 1:
            guard let value = interval(tail[0]) ?? seconds(1, unit: tail[0]) else {
                return nil
            }
            return (value, 2)
        case 2:
            guard let number = Int(tail[0]), number > 0, let value = seconds(number, unit: tail[1]) else {
                return nil
            }
            return (value, 3)
        default:
            return nil
        }
    }

    public static func describe(_ seconds: Int, exact: Bool = false) -> String {
        if exact, seconds < 60 || seconds % 60 != 0 {
            return seconds == 1 ? "1 second" : "\(seconds) seconds" //TODOLANG
        }
        let minutes = max(1, seconds / 60)
        if minutes % 1440 == 0 {
            let days = minutes / 1440
            return days == 1 ? "day" : "\(days) days" //TODOLANG
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "hour" : "\(hours) hours" //TODOLANG
        }
        return minutes == 1 ? "minute" : "\(minutes) min" //TODOLANG
    }
}

extension ToolCatalog {
    static let loopTools: [[String: Any]] = [
        tool(ChatLoops.nextTool, "Only inside a run of a loop the user started with /loop: choose when it runs again, or end it. For a self-paced loop, call it at the end of every run with delay_seconds matched to how fast the thing you watch changes (a deploy: 60 to 300; an inbox: 900 to 1800; a slow page: 3600) and a short reason the user sees; without it the loop checks once more in 20 minutes and then ends. stop: true ends any loop once the job is done or can't go on. quiet: true marks this run as nothing new, so your answer isn't posted (same as answering \(SilentReplyFilter.token)).",
             ["delay_seconds": ["type": "integer", "description": "60 to 3600; self-paced loops only."], "reason": ["type": "string", "description": "Why this delay or why it stops, in a few words, e.g. \"build still running, about 4 min left\"."], "stop": ["type": "boolean", "description": "true ends the loop after this run."], "quiet": ["type": "boolean", "description": "true: nothing new this run, don't post the answer."]])
    ]
}

public final class ChatLoops {
    public static let maximumPerChat = 10
    public static let maximum = 50
    public static let lifetime: TimeInterval = 7 * 24 * 3600
    public static let fallbackDelay: TimeInterval = 20 * 60
    public static let delayRange = 60 ... 3600
    public static let maximumJitter = 120
    public static let maximumFailures = 3
    static let restartRetryDelay: TimeInterval = 120
    static let limitRetryDelay: TimeInterval = 30 * 60
    public static let tickInterval: TimeInterval = 5
    public static let nextTool = "loop_next"

    public typealias Run = (_ loop: ChatLoop, _ prompt: String) -> Result<String, HarnessFailure>

    struct Decision: Equatable {
        var delay: Int?
        var reason: String?
        var stop: Bool
        var quiet: Bool
    }

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal
    private let now: () -> Date
    private let jitter: (Int) -> Int
    private let isReady: () -> Bool
    private let isBusy: (String) -> Bool
    private let run: Run
    private let deliver: (_ chat: String, _ text: String) -> Void
    private let dispatch: (@escaping () -> Void) -> Void
    private var items: [ChatLoop] = []
    private let ids: IdCounter
    private var running: [Int: String] = [:]
    private var decisions: [Int: Decision] = [:]
    private var ticking = false
    private let wake = NSCondition()
    private var nudged = false
    public var onChange: (() -> Void)?
    public var agentExists: ((Int) -> Bool)?

    public init(url: URL?, journal: Journal, now: @escaping () -> Date = Date.init, jitter: @escaping (Int) -> Int = { $0 > 0 ? Int.random(in: 0 ... $0) : 0 }, isReady: @escaping () -> Bool = { true }, isBusy: @escaping (String) -> Bool = { _ in false }, dispatch: @escaping (@escaping () -> Void) -> Void = { work in DispatchQueue.global(qos: .utility).async(execute: work) }, run: @escaping Run, deliver: @escaping (_ chat: String, _ text: String) -> Void) {
        self.url = url
        ids = IdCounter(beside: url)
        self.journal = journal
        self.now = now
        self.jitter = jitter
        self.isReady = isReady
        self.isBusy = isBusy
        self.dispatch = dispatch
        self.run = run
        self.deliver = deliver
        if let stored = StateFile.load([ChatLoop].self, from: url, dates: true, journal: journal) {
            items = stored
        }
    }

    public var all: [ChatLoop] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func loops(chat: String) -> [ChatLoop] {
        return all.filter { $0.chat == chat }
    }

    public func isRunning(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running[id] != nil
    }

    public func json(chat: String) -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return items.filter { $0.chat == chat }.map { $0.json(running: running[$0.id] != nil) }
    }

    public func start(chat: String, agent: Int?, session: String, prompt: String, interval: Int?) -> Result<ChatLoop, HarnessFailure> {
        let date = now()
        lock.lock()
        guard items.count < ChatLoops.maximum else {
            lock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("chatLoops.there.are.already.loops.stop.one.first.with", ChatLoops.maximum))) //TODOLANG
        }
        guard items.filter({ $0.chat == chat }).count < ChatLoops.maximumPerChat else {
            lock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("chatLoops.this.chat.already.has.loops.stop.one.first", ChatLoops.maximumPerChat))) //TODOLANG
        }
        let loop = ChatLoop(id: ids.take(after: items.map(\.id)), chat: chat, agent: agent, session: session, prompt: prompt, pace: interval == nil ? .selfPaced : .fixed, interval: interval, scheduled: date, nextRun: date, runs: 0, quiet: 0, failures: 0, lastRun: nil, lastReply: nil, reason: nil, fallback: false, created: date, expires: date.addingTimeInterval(ChatLoops.lifetime))
        items.append(loop)
        saveLocked()
        lock.unlock()
        nudge()
        journal.log("loops", "#\(loop.id) started in chat \(chat) (\(loop.paceText))")
        onChange?()
        return .success(loop)
    }

    @discardableResult
    public func stop(chat: String, id: Int) -> ChatLoop? {
        return remove { $0.chat == chat && $0.id == id }.first
    }

    @discardableResult
    public func stopAll(chat: String) -> [ChatLoop] {
        return remove { $0.chat == chat }
    }

    @discardableResult
    public func stopAll(session: String) -> [ChatLoop] {
        return remove { $0.session == session }
    }

    @discardableResult
    public func removeAll(agent: Int) -> [ChatLoop] {
        return remove { $0.agent == agent }
    }

    @discardableResult
    public func stopRunning(session: String) -> ChatLoop? {
        lock.lock()
        let ids = Set(running.filter { $0.value == session }.map(\.key))
        lock.unlock()
        return remove { ids.contains($0.id) }.first
    }

    private func remove(_ matches: (ChatLoop) -> Bool) -> [ChatLoop] {
        lock.lock()
        let removed = items.filter(matches)
        items.removeAll(where: matches)
        if !removed.isEmpty {
            saveLocked()
        }
        lock.unlock()
        for loop in removed {
            journal.log("loops", "#\(loop.id) stopped")
        }
        if !removed.isEmpty {
            onChange?()
        }
        return removed
    }

    public func next(session: String?, delay: Int?, reason: String?, stop: Bool, quiet: Bool) -> Result<[String: Any], HarnessFailure> {
        lock.lock()
        let candidates = running.filter { session == nil || $0.value == session }
        guard candidates.count == 1, let id = candidates.first?.key, let loop = items.first(where: { $0.id == id }) else {
            lock.unlock()
            return .failure(HarnessFailure(candidates.isEmpty ? "loop_next only works inside a loop's own run, which a user starts with /loop." : "several loops are running at once and Dictator couldn't tell which one called; try again."))
        }
        let clamped = delay.map { min(ChatLoops.delayRange.upperBound, max(ChatLoops.delayRange.lowerBound, $0)) }
        let trimmedReason = reason.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)) }.flatMap { $0.isEmpty ? nil : $0 }
        decisions[id] = Decision(delay: loop.pace == .selfPaced ? clamped : nil, reason: trimmedReason, stop: stop, quiet: quiet)
        lock.unlock()
        if stop {
            return .success(["loop": id, "stopping": true, "message": "The loop ends after this run. Finish your answer: it is posted unless it is \(SilentReplyFilter.token)."])
        }
        guard loop.pace == .selfPaced else {
            return .success(["loop": id, "message": "This loop runs \(loop.paceText), so its schedule doesn't change; only stop: true ends it early."])
        }
        guard let clamped else {
            return .failure(HarnessFailure("give delay_seconds (60 to 3600), or stop: true to end the loop"))
        }
        return .success(["loop": id, "delay_seconds": clamped, "message": clamped != delay ? "Next run in \(clamped) seconds (kept within 60 to 3600)." : "Next run in \(clamped) seconds."])
    }

    public func start() {
        lock.lock()
        guard !ticking else {
            lock.unlock()
            return
        }
        ticking = true
        lock.unlock()
        Thread.detachNewThread { [weak self] in
            while let self, self.isTicking {
                autoreleasepool { self.tick() }
                let delay = self.sleepAfterTick()
                self.wake.lock()
                if !self.nudged {
                    self.wake.wait(until: Date().addingTimeInterval(delay))
                }
                self.nudged = false
                self.wake.unlock()
            }
        }
    }

    static let idleTick: TimeInterval = 60

    func sleepAfterTick() -> TimeInterval {
        let date = now()
        lock.lock()
        let next = items.map(\.nextRun).min()
        lock.unlock()
        guard let next else {
            return ChatLoops.idleTick
        }
        return min(ChatLoops.idleTick, max(ChatLoops.tickInterval, next.timeIntervalSince(date)))
    }

    private func nudge() {
        wake.lock()
        nudged = true
        wake.signal()
        wake.unlock()
    }

    public func stopTicking() {
        lock.lock()
        ticking = false
        lock.unlock()
        nudge()
    }

    private var isTicking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ticking
    }

    public func tick() {
        if let agentExists {
            for loop in remove({ $0.agent.map { !agentExists($0) } ?? false }) {
                deliver(loop.chat, CoreL10n.tr("chatLoops.loop.ended.its.agent.was.removed", CoreL10n.argument(loop.id))) //TODOLANG
            }
        }
        guard isReady() else {
            return
        }
        let date = now()
        lock.lock()
        let busySessions = Set(running.values)
        var claimed = Set<String>()
        var due: [ChatLoop] = []
        for loop in items.sorted(by: { $0.nextRun < $1.nextRun }) where loop.nextRun <= date && running[loop.id] == nil && !busySessions.contains(loop.session) && !claimed.contains(loop.session) {
            claimed.insert(loop.session)
            due.append(loop)
        }
        lock.unlock()
        for loop in due where !isBusy(loop.session) {
            lock.lock()
            guard running[loop.id] == nil, items.contains(where: { $0.id == loop.id }) else {
                lock.unlock()
                continue
            }
            running[loop.id] = loop.session
            decisions[loop.id] = nil
            lock.unlock()
            onChange?()
            dispatch { [weak self] in
                self?.perform(loop, at: date)
            }
        }
    }

    private func perform(_ loop: ChatLoop, at date: Date) {
        let final = date >= loop.expires
        let result = run(loop, ChatLoops.prompt(loop, final: final))
        var posts: [String] = []
        lock.lock()
        let decision = decisions.removeValue(forKey: loop.id)
        running.removeValue(forKey: loop.id)
        guard let index = items.firstIndex(where: { $0.id == loop.id }) else {
            lock.unlock()
            onChange?()
            return
        }
        var current = items[index]
        current.runs += 1
        current.lastRun = date
        var ended: String?
        var retryAfter: TimeInterval?
        switch result {
        case let .success(reply):
            current.failures = 0
            let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            if Automations.isSilent(text) || decision?.quiet == true {
                current.quiet += 1
            } else {
                current.quiet = 0
                current.lastReply = String(text.prefix(1500))
                posts.append("🔁 **\(current.title)**\n\n\(text)")
            }
        case let .failure(error):
            if GoalFailure.pauseReason(error.message) != nil {
                retryAfter = ChatLoops.limitRetryDelay
            } else if error.retryable {
                retryAfter = ChatLoops.restartRetryDelay
            } else {
                retryAfter = ChatLoops.fallbackDelay
                current.failures += 1
                posts.append(CoreL10n.tr("chatLoops.this.run.failed", CoreL10n.argument(current.title), CoreL10n.argument(error.message))) //TODOLANG
                if current.failures >= ChatLoops.maximumFailures {
                    ended = CoreL10n.tr("chatLoops.loop.stopped.after.failed.runs.in.a.row", CoreL10n.argument(current.id), CoreL10n.argument(ChatLoops.maximumFailures)) //TODOLANG
                }
            }
        }
        if ended == nil {
            if final {
                ended = CoreL10n.tr("chatLoops.loop.ended.loops.run.for.7.days.at", CoreL10n.argument(current.id)) //TODOLANG
            } else if decision?.stop == true {
                ended = CoreL10n.tr("chatLoops.loop.is.done", CoreL10n.argument(current.id), CoreL10n.argument(decision?.reason.map { ": \($0)" } ?? ".")) //TODOLANG
            } else if current.pace == .fixed, let interval = current.interval {
                let step = TimeInterval(interval)
                var scheduled = current.scheduled.addingTimeInterval(step)
                while scheduled <= date {
                    scheduled = scheduled.addingTimeInterval(step)
                }
                current.scheduled = scheduled
                let spread = interval <= 60 ? 0 : min(ChatLoops.maximumJitter, interval / 10)
                current.nextRun = scheduled.addingTimeInterval(TimeInterval(min(spread, max(0, jitter(spread)))))
            } else if decision == nil, let retryAfter {
                current.nextRun = date.addingTimeInterval(retryAfter)
                current.scheduled = current.nextRun
                current.reason = CoreL10n.tr("chatLoops.the.last.run.couldn.t.finish.so.it") //TODOLANG
            } else if let delay = decision?.delay {
                current.nextRun = date.addingTimeInterval(TimeInterval(delay))
                current.scheduled = current.nextRun
                current.reason = decision?.reason
                current.fallback = false
            } else if current.fallback {
                ended = CoreL10n.tr("chatLoops.loop.ended.the.agent.didn.t.choose.when", CoreL10n.argument(current.id)) //TODOLANG
            } else {
                current.nextRun = date.addingTimeInterval(ChatLoops.fallbackDelay)
                current.scheduled = current.nextRun
                current.reason = CoreL10n.tr("chatLoops.the.agent.didn.t.choose.a.time.so") //TODOLANG
                current.fallback = true
            }
        }
        if let ended {
            items.remove(at: index)
            posts.append("🔁 " + ended)
        } else {
            items[index] = current
        }
        saveLocked()
        lock.unlock()
        journal.log("loops", "#\(loop.id) ran (run \(current.runs)\(ended != nil ? ", ended" : ""))")
        for post in posts {
            deliver(loop.chat, post)
        }
        onChange?()
    }

    static func prompt(_ loop: ChatLoop, final: Bool) -> String {
        var notes: [String] = []
        if loop.runs == 0 {
            var intro = "[The user started a loop in this chat with /loop (loop #\(loop.id), \(loop.paceText)). Every run is a turn in this chat, but the user isn't watching it, so don't ask questions. Post only what is new or needs their attention; when nothing changed or there is nothing worth telling them, answer exactly \(SilentReplyFilter.token) and nothing is posted."
            if loop.pace == .selfPaced {
                intro += " You choose when it runs again: at the end of every run call mcp__tasks__\(nextTool) with delay_seconds (60 to 3600, matched to how fast the thing you watch changes) and a short reason, or stop: true when the job is done or can't go on. If you don't, it runs once more after 20 minutes and then ends."
            } else {
                intro += " It runs \(loop.paceText) until the user stops it (/loop stop \(loop.id)); if the job is done for good, call mcp__tasks__\(nextTool) with stop: true to end it."
            }
            notes.append(intro + "]")
        } else {
            notes.append("[Loop #\(loop.id), run \(loop.runs + 1). Report only what is new since the last run, or answer \(SilentReplyFilter.token).]")
        }
        if final {
            notes.append("[This is the loop's last run: loops end after 7 days. Mention it in one short line if you post anything.]")
        }
        return (notes + [loop.prompt]).joined(separator: "\n\n")
    }

    private func saveLocked() {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(items).write(to: url, options: .atomic)
    }
}
