import Foundation

public struct BackgroundTask: Equatable, Codable {
    public enum Status: String, Codable {
        case running
        case finished
        case failed
        case stopped
    }

    public struct Entry: Equatable, Codable {
        public enum Kind: String, Codable {
            case text
            case tool
            case status
        }

        public let kind: Kind
        public var text: String
        public var tool: String?
        public var call: String?
        public var emoji: String?
        public let started: Date
        public var ended: Date?
        public var output: String?

        public var json: [String: Any] {
            var json: [String: Any] = ["kind": kind.rawValue, "text": text, "started": Int(started.timeIntervalSince1970)]
            if let tool {
                json["tool"] = tool
            }
            if let emoji {
                json["emoji"] = emoji
            }
            if let ended {
                json["ended"] = Int(ended.timeIntervalSince1970)
            }
            return json
        }
    }

    public static let maxEntries = 400
    public static let maxEntryText = 6000
    public static let maxEntryOutput = 800

    public let id: Int
    public let title: String
    public let prompt: String
    public let chat: String
    public let startedAt: Date
    public var status: Status = .running
    public var finishedAt: Date?
    public var result: String?
    public var attempts: Int = 1
    public var transcript: [Entry]?
    public var session: String?
    public var agent: Int?
    public var agentName: String?
    public var agentSession: String?
    public var lane: String?
    public var wake: Bool?
    public var depth: Int?
    public var briefing: String?
    public var unreported: String?
    public var delegatedBy: String?
    public var relay: String?
    public var source: String?
    public var external: Bool?

    public var isExternal: Bool {
        return external == true
    }

    public var isDelegated: Bool {
        return agent != nil
    }

    public var callerSession: String {
        return session ?? chat
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["id": id, "title": title, "status": status.rawValue, "started": ISO8601DateFormatter().string(from: startedAt)]
        if let agentName {
            json["agent"] = agentName
        }
        if let source {
            json["source"] = source
        }
        let end = finishedAt ?? Date()
        json["seconds"] = Int(end.timeIntervalSince(startedAt))
        if let result {
            json["result"] = String(result.prefix(1500))
        }
        return json
    }

    public var originalPrompt: String {
        return prompt.components(separatedBy: "\n\nOriginal task:\n").last ?? prompt
    }

    public var detailJSON: [String: Any] {
        var json = self.json
        json["chat"] = chat
        json["prompt"] = originalPrompt
        json["attempts"] = attempts
        if let result {
            json["result"] = result
        }
        if let finishedAt {
            json["ended"] = Int(finishedAt.timeIntervalSince1970)
        }
        json["transcript"] = (transcript ?? []).map(\.json)
        return json
    }

    static func record(_ step: [String: Any], into entries: inout [Entry], now: Date = Date()) {
        switch step["type"] as? String {
        case "tool":
            guard let call = step["id"] as? String else {
                return
            }
            let finished = step["status"] as? String == "completed"
            if let index = entries.lastIndex(where: { $0.kind == .tool && $0.call == call }) {
                if finished, entries[index].ended == nil {
                    entries[index].ended = now
                }
                if let label = step["label"] as? String, !label.isEmpty, entries[index].text.isEmpty {
                    entries[index].text = label
                }
                return
            }
            entries.append(Entry(kind: .tool, text: step["label"] as? String ?? "", tool: step["tool"] as? String ?? "", call: call, emoji: step["emoji"] as? String, started: now, ended: finished ? now : nil))
        case "tool_io":
            guard let call = step["id"] as? String, let output = step["output"] as? String, let index = entries.lastIndex(where: { $0.kind == .tool && $0.call == call }) else {
                return
            }
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            entries[index].output = trimmed.count > BackgroundTask.maxEntryOutput ? String(trimmed.prefix(BackgroundTask.maxEntryOutput)) + "…" : trimmed
            return
        case "status":
            guard let text = step["text"] as? String, !text.isEmpty, entries.last(where: { $0.kind == .status })?.text != text else {
                return
            }
            entries.append(Entry(kind: .status, text: text, started: now, ended: now))
        default:
            return
        }
        if entries.count > BackgroundTask.maxEntries {
            entries.removeFirst(entries.count - BackgroundTask.maxEntries)
        }
    }

    static func record(text chunk: String, into entries: inout [Entry], now: Date = Date()) {
        guard !chunk.isEmpty else {
            return
        }
        if let last = entries.indices.last, entries[last].kind == .text {
            if entries[last].text.count < BackgroundTask.maxEntryText {
                entries[last].text += chunk
            }
            entries[last].ended = now
            return
        }
        entries.append(Entry(kind: .text, text: chunk, started: now, ended: now))
        if entries.count > BackgroundTask.maxEntries {
            entries.removeFirst(entries.count - BackgroundTask.maxEntries)
        }
    }

    static func settle(_ entries: inout [Entry], result: String?, now: Date = Date()) {
        for index in entries.indices where entries[index].ended == nil {
            entries[index].ended = now
        }
        entries = entries.compactMap { entry in
            guard entry.kind == .text else {
                return entry
            }
            var entry = entry
            entry.text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return entry.text.isEmpty ? nil : entry
        }
        if let last = entries.last, last.kind == .text, let result, last.text == result.trimmingCharacters(in: .whitespacesAndNewlines) {
            entries.removeLast()
        }
    }
}

public struct VoiceNote: Equatable {
    public let duration: Int
    public let waveform: Data?

    public init(duration: Int, waveform: Data?) {
        self.duration = duration
        self.waveform = waveform
    }
}

public struct AgentAddressee: Equatable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public struct AgentSender: Codable, Equatable {
    public let agent: Int?
    public let name: String
    public let emoji: String?

    public static let assistant = AgentSender(agent: nil, name: CoreL10n.tr("common.assistant"), emoji: nil) //TODOLANG

    public init(agent: Int?, name: String, emoji: String?) {
        self.agent = agent
        self.name = name
        self.emoji = emoji
    }

    public init(_ agent: CustomAgent?) {
        guard let agent else {
            self = .assistant
            return
        }
        self.init(agent: agent.id, name: agent.name, emoji: agent.shownAvatar.emoji)
    }

    public var label: String {
        return emoji.map { "\($0) \(name)" } ?? name
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["name": name]
        if let agent {
            json["agent"] = agent
        }
        if let emoji {
            json["emoji"] = emoji
        }
        return json
    }
}

public final class BackgroundTasks {
    public static let maxRunning = 3
    public static let maxDelegations = 5
    public static let maxDelegationDepth = 4
    public static let maxAttempts = 3
    public static let timeout = 3600
    public static let assistantEvent = "assistant_message"
    public static let progressEvent = "task_progress"

    private let condition = NSCondition()
    private let journal: Journal
    private let link: () -> AgentLink?
    private let deliver: ([String: Any]) -> Bool
    private let report: ([String: Any]) -> Void
    private let isAppConnected: () -> Bool
    private let waitForApp: () -> Bool
    private struct Stored: Codable {
        struct Delivery: Codable {
            let chat: String
            let text: String
            var from: AgentSender? = nil
            var agent: Int? = nil
            var agentName: String? = nil
            var after: Int? = nil
        }

        var tasks: [BackgroundTask]
        var outbox: [Delivery]
        var nextId: Int
        var exchanges: [Delivery]? = nil

        init(tasks: [BackgroundTask], outbox: [Delivery], nextId: Int) {
            self.tasks = tasks
            self.nextId = nextId
            var plain: [Delivery] = []
            var exchanges: [Delivery] = []
            for item in outbox {
                if item.agent == nil {
                    plain.append(item)
                } else {
                    var exchange = item
                    exchange.after = plain.count
                    exchanges.append(exchange)
                }
            }
            self.outbox = plain
            self.exchanges = exchanges.isEmpty ? nil : exchanges
        }

        var deliveries: [Delivery] {
            var result: [Delivery] = []
            var waiting = (exchanges ?? [])[...]
            for (index, item) in outbox.enumerated() {
                while let next = waiting.first, (next.after ?? Int.max) <= index {
                    result.append(next)
                    waiting.removeFirst()
                }
                result.append(item)
            }
            result.append(contentsOf: waiting)
            return result.map {
                var item = $0
                item.after = nil
                return item
            }
        }
    }

    private let url: URL?
    private var tasks: [BackgroundTask] = []
    private var abandoned: [String: Date] = [:]
    private var outbox: [Stored.Delivery] = []
    private var nextId = 1
    private var delivering = false
    private var interrupted: Set<Int> = []
    private var wakeDepth: [String: [Int]] = [:]
    private var stoppers: [Int: () -> Void] = [:]
    public var onChange: (() -> Void)?
    public var divert: ((_ chat: String, _ text: String) -> Bool)?
    public var divertDelivery: (([String: Any]) -> Bool)?
    public var onGaveUp: ((BackgroundTask) -> Void)?
    public var review: ((BackgroundTask, String) -> ReportReview.Verdict?)?
    public var conversation: ((String) -> String?)?
    public var memberName: ((String) -> String?)?
    public var onDelegationEnded: ((BackgroundTask) -> Void)?
    public var onRunStopped: ((_ runKey: String) -> Void)?
    public var appFeatures: () -> Set<String> = { [] }
    public var sentFiles: SentFiles?
    var deliveryPause: TimeInterval = 5
    private var saveScheduled = false
    private(set) var writes = 0
    var deliveryAnswer: DeliveryAnswer?

    public init(url: URL? = nil, journal: Journal, link: @escaping () -> AgentLink?, isAppConnected: @escaping () -> Bool, waitForApp: (() -> Bool)? = nil, report: @escaping ([String: Any]) -> Void = { _ in }, deliver: @escaping ([String: Any]) -> Bool) {
        self.url = url
        self.journal = journal
        self.link = link
        self.isAppConnected = isAppConnected
        self.waitForApp = waitForApp ?? isAppConnected
        self.report = report
        self.deliver = deliver
        if let stored = StateFile.load(Stored.self, from: url, journal: journal) {
            tasks = stored.tasks
            outbox = stored.deliveries.filter { !BackgroundTasks.isBlank($0.text) }
            nextId = max(stored.nextId, (tasks.map(\.id).max() ?? 0) + 1)
            for index in tasks.indices where tasks[index].isExternal && tasks[index].status == .running {
                tasks[index].status = .failed
                tasks[index].finishedAt = Date()
                tasks[index].result = BackgroundTasks.externalRestarted
            }
            interrupted = Set(tasks.filter { $0.status == .running }.map(\.id))
            for index in tasks.indices where tasks[index].status != .running {
                if let report = tasks[index].unreported {
                    outbox.append(Stored.Delivery(chat: tasks[index].chat, text: report))
                    tasks[index].unreported = nil
                }
            }
        }
    }

    final class DeliveryAnswer {
        private static let key = "org.telegram.agent-harness.delivery-unanswered"
        var timeout: TimeInterval = 30

        func note(_ outcome: ActionOutcome) {
            if case let .failure(message) = outcome {
                Thread.current.threadDictionary[DeliveryAnswer.key] = BackgroundTasks.isUnanswered(message)
            } else {
                Thread.current.threadDictionary[DeliveryAnswer.key] = false
            }
        }

        func takeUnanswered() -> Bool {
            let value = Thread.current.threadDictionary[DeliveryAnswer.key] as? Bool ?? false
            Thread.current.threadDictionary[DeliveryAnswer.key] = nil
            return value
        }
    }

    static func isUnanswered(_ failure: String) -> Bool {
        let unanswered: [ActionBrokerError] = [.timedOut, .appNotConnected, .appStopped]
        return unanswered.contains { $0.description == failure }
    }

    public convenience init(url: URL? = nil, journal: Journal, broker: ActionBroker, link: @escaping () -> AgentLink?) {
        let answer = DeliveryAnswer()
        self.init(url: url, journal: journal, link: link, isAppConnected: { broker.isAppConnected }, waitForApp: { broker.waitForReconnect() }, report: { params in
            if broker.isAppConnected {
                _ = broker.notify(event: BackgroundTasks.progressEvent, params: params)
            }
        }) { params in
            let outcome = broker.notifyOnce(event: BackgroundTasks.assistantEvent, params: params, timeout: answer.timeout)
            answer.note(outcome)
            switch outcome {
            case .success:
                return true
            case let .failure(message):
                return message == ActionBrokerError.unconfirmed.description
            }
        }
        deliveryAnswer = answer
        sentFiles = broker.sentFiles
        appFeatures = { broker.appFeatures }
    }

    public var all: [BackgroundTask] {
        condition.lock()
        defer { condition.unlock() }
        return tasks
    }

    public static let maxKept = 50

    private func pruneLocked() {
        let finished = tasks.filter { $0.status != .running }
        guard finished.count > BackgroundTasks.maxKept else {
            return
        }
        let dropped = Set(finished.sorted { $0.id < $1.id }.prefix(finished.count - BackgroundTasks.maxKept).map(\.id))
        tasks.removeAll { dropped.contains($0.id) }
    }

    private func saveLocked() {
        saveScheduled = false
        pruneLocked()
        guard let url else {
            return
        }
        writes += 1
        let stored = Stored(tasks: tasks, outbox: outbox, nextId: nextId)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(stored).write(to: url, options: .atomic)
    }

    public var hasPendingDeliveries: Bool {
        condition.lock()
        defer { condition.unlock() }
        return !outbox.isEmpty
    }

    public var hasInterrupted: Bool {
        condition.lock()
        defer { condition.unlock() }
        return !interrupted.isEmpty
    }

    public func resumeInterrupted() {
        guard let link = link(), link.isReady else {
            return
        }
        condition.lock()
        var resumed: [BackgroundTask] = []
        var gaveUp: [BackgroundTask] = []
        for id in interrupted.sorted() {
            guard let index = tasks.firstIndex(where: { $0.id == id && $0.status == .running }) else {
                continue
            }
            if tasks[index].attempts >= BackgroundTasks.maxAttempts {
                tasks[index].status = .failed
                tasks[index].finishedAt = Date()
                tasks[index].result = "Interrupted by restarts \(tasks[index].attempts) times; start it again if it is still needed."
                outbox.append(Stored.Delivery(chat: tasks[index].chat, text: CoreL10n.diagnostic("**Background task failed:** \(tasks[index].title)\n\n\(tasks[index].result ?? "")")))
                gaveUp.append(tasks[index])
            } else {
                tasks[index].attempts += 1
                resumed.append(tasks[index])
            }
        }
        interrupted.removeAll()
        for task in gaveUp {
            report(BackgroundTasks.progress(task))
            onGaveUp?(task)
        }
        let shouldSpawn = !outbox.isEmpty && !delivering
        if shouldSpawn {
            delivering = true
        }
        saveLocked()
        condition.unlock()
        for task in resumed {
            journal.log("tasks", "#\(task.id) resumed after a restart (attempt \(task.attempts))")
            Thread.detachNewThread { [weak self] in
                self?.run(task, link: link)
            }
        }
        for task in gaveUp where task.isDelegated {
            onDelegationEnded?(task)
        }
        if !resumed.isEmpty || !gaveUp.isEmpty {
            onChange?()
        }
        if shouldSpawn {
            Thread.detachNewThread { [weak self] in
                self?.drainOutbox()
            }
        }
    }

    public func retry(id: Int) -> Result<BackgroundTask, HarnessFailure> {
        condition.lock()
        guard let previous = tasks.first(where: { $0.id == id }) else {
            condition.unlock()
            return .failure(HarnessFailure("no background task #\(id)"))
        }
        condition.unlock()
        guard previous.status != .running else {
            return .failure(HarnessFailure("background task #\(id) is still running"))
        }
        guard !previous.isExternal else {
            return .failure(HarnessFailure(BackgroundTasks.externalRetry))
        }
        let original = previous.originalPrompt
        let prompt = "This retries background task #\(id). Its last run ended \(previous.status.rawValue): \(previous.result.map { String($0.prefix(500)) } ?? "with no report"). Reuse what that run already made in the VM (files under ~/work) and do only what is still missing, such as sending a finished file.\n\nOriginal task:\n\(original)"
        var delegation: Delegation?
        if let delegated = previous.agent {
            guard let agent = agent?(delegated) else {
                return .failure(HarnessFailure("\(previous.agentName ?? "the agent") this job was delegated to no longer exists; start it again with another agent"))
            }
            delegation = Delegation(agent: agent, caller: previous.delegatedBy ?? BackgroundTasks.mainAssistant, wake: previous.wake ?? true, relay: previous.relay)
        }
        return start(title: previous.title, prompt: prompt, chat: previous.callerSession, delegation: delegation)
    }

    public static let mainAssistant = "The user's main assistant"
    public var agent: ((Int) -> CustomAgent?)?

    public struct Delegation {
        public let agent: CustomAgent
        public let caller: String
        public let wake: Bool
        public let relay: String?

        public init(agent: CustomAgent, caller: String, wake: Bool, relay: String? = nil) {
            self.agent = agent
            self.caller = caller
            self.wake = wake
            self.relay = relay
        }
    }

    public func start(title rawTitle: String, prompt rawPrompt: String, chat requestedChat: String? = nil, delegation: Delegation? = nil) -> Result<BackgroundTask, HarnessFailure> {
        let title = String(rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !prompt.isEmpty else {
            return .failure(HarnessFailure("title and prompt are required"))
        }
        guard let link = link(), link.isReady else {
            return .failure(HarnessFailure("the agent isn't running"))
        }
        let tool = delegation == nil ? "start_background_task" : "delegate_to_agent"
        if requestedChat == nil, link.onlyStoppedRuns.contains(where: BackgroundTasks.isRunKey) {
            return .failure(HarnessFailure(BackgroundTasks.endedParent))
        }
        let raw = requestedChat ?? link.activeChat(tool: tool, origin: { [weak self] key in
            self?.originSession(key)
        }, deliver: { [weak self] key in
            self?.deliveryChat(forSession: key) ?? key
        }, kin: { [weak self] key in
            self?.kin(key) ?? key
        }) { $0 }
        if requestedChat == nil, let raw, BackgroundTasks.isRunKey(raw) {
            condition.lock()
            let alive = tasks.contains { $0.status == .running && BackgroundTasks.runKey($0) == raw }
            condition.unlock()
            guard alive else {
                return .failure(HarnessFailure(BackgroundTasks.endedParent))
            }
        }
        let found = requestedChat == nil ? caller(link, tool: tool) : ActiveCaller()
        guard let named = requestedChat ?? found.session else {
            return .failure(HarnessFailure(raw.map(BackgroundTasks.isRunKey) == true ? BackgroundTasks.endedParent : found.ambiguous ? BackgroundTasks.ambiguousCaller : "there is no chat to report back to yet"))
        }
        if let delegation, delegation.agent.owns(session: named) {
            return .failure(HarnessFailure("an agent can't delegate to itself; do the work yourself"))
        }
        condition.lock()
        let parent = tasks.first { BackgroundTasks.runKey($0) == named }
        condition.unlock()
        guard parent != nil || !BackgroundTasks.isRunKey(named) else {
            return .failure(HarnessFailure(BackgroundTasks.endedParent))
        }
        if let parent, parent.status != .running {
            return .failure(HarnessFailure(BackgroundTasks.endedParent))
        }
        let session = parent?.callerSession ?? named
        if let delegation, parent != nil, delegation.agent.owns(session: session) {
            return .failure(HarnessFailure("\(delegation.agent.name) is the one waiting for this job's result; finish and report instead of handing work back to it"))
        }
        let chat = deliveryChat(forSession: session)
        guard !EvalChats.contains(chat) || delegation?.agent.isScratch == true else {
            return .failure(HarnessFailure(EvalChats.refusal))
        }
        condition.lock()
        let running = tasks.filter { $0.status == .running }
        if delegation == nil, running.filter({ !$0.isDelegated }).count >= BackgroundTasks.maxRunning {
            condition.unlock()
            return .failure(HarnessFailure("\(BackgroundTasks.maxRunning) background tasks are already running; wait for one to finish"))
        }
        if delegation != nil, running.filter(\.isDelegated).count >= BackgroundTasks.maxDelegations {
            condition.unlock()
            return .failure(HarnessFailure("\(BackgroundTasks.maxDelegations) delegated jobs are already running; wait for one to finish or do this yourself"))
        }
        let depth = running.first { BackgroundTasks.runKey($0) == raw }.map { ($0.depth ?? 0) + 1 } ?? wakeDepth[session]?.max() ?? 0
        if delegation != nil, depth >= BackgroundTasks.maxDelegationDepth {
            condition.unlock()
            return .failure(HarnessFailure("this chain of delegated jobs is already \(depth) levels deep; finish with what you have instead of delegating again"))
        }
        var task = BackgroundTask(id: nextId, title: title, prompt: prompt, chat: chat, startedAt: Date())
        task.session = session == chat ? nil : session
        if let delegation {
            task.agent = delegation.agent.id
            task.agentName = delegation.agent.name
            task.agentSession = delegation.agent.chatKey
            task.lane = delegation.agent.lane?.rawValue
            task.wake = delegation.wake
            task.depth = depth
            task.briefing = delegation.agent.prompt(prompt, from: delegation.caller)
            task.delegatedBy = delegation.caller
            task.relay = delegation.relay ?? parent?.agentName
        }
        nextId += 1
        let handedOff = tasks.filter { $0.isExternal && $0.status == .running && $0.session == session }.map(\.id)
        tasks.removeAll { handedOff.contains($0.id) }
        handedOff.forEach { stoppers.removeValue(forKey: $0) }
        tasks.append(task)
        saveLocked()
        condition.unlock()
        journal.log("tasks", "#\(task.id) started: \(title)" + (task.agentName.map { " (delegated to \($0), depth \(depth))" } ?? "") + (handedOff.isEmpty ? "" : "; it takes the place of #\(handedOff.map(String.init).joined(separator: ", #"))"))
        onChange?()
        Thread.detachNewThread { [weak self] in
            self?.run(task, link: link)
        }
        return .success(task)
    }

    public func stop(id: Int) -> Result<BackgroundTask, HarnessFailure> {
        condition.lock()
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            condition.unlock()
            return .failure(HarnessFailure("no background task #\(id)"))
        }
        guard tasks[index].status == .running else {
            let task = tasks[index]
            condition.unlock()
            return .failure(HarnessFailure("background task #\(id) is already \(task.status.rawValue)"))
        }
        tasks[index].status = .stopped
        tasks[index].finishedAt = Date()
        tasks[index].result = "Stopped by the user."
        var transcript = tasks[index].transcript ?? []
        BackgroundTask.settle(&transcript, result: nil)
        tasks[index].transcript = transcript
        let task = tasks[index]
        let stopper = stoppers.removeValue(forKey: id)
        saveLocked()
        condition.unlock()
        journal.log("tasks", "#\(id) stopped by the user")
        if task.isExternal {
            stopper?()
            report(BackgroundTasks.progress(task))
            onChange?()
            return .success(task)
        }
        _ = link()?.cancel(chat: BackgroundTasks.runKey(task), upcoming: true)
        onRunStopped?(BackgroundTasks.runKey(task))
        report(BackgroundTasks.progress(task))
        if task.isDelegated {
            onDelegationEnded?(task)
        }
        link()?.addNote("Background task #\(id) \"\(task.title)\" was stopped by the user; its result will be discarded.", for: task.callerSession)
        onChange?()
        return .success(task)
    }

    public static let externalRestarted = "Dictator restarted while this ran, so it ended."
    public static let externalRetry = "This one came from a mention of the bot in a chat; mention it there again to run it again."

    public func track(title rawTitle: String, prompt: String, chat: String, source: String, session: String, stop: @escaping () -> Void) -> BackgroundTask {
        let title = String(rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        condition.lock()
        var task = BackgroundTask(id: nextId, title: title, prompt: prompt, chat: chat, startedAt: Date())
        task.session = session
        task.source = source.isEmpty ? nil : source
        task.external = true
        nextId += 1
        tasks.append(task)
        stoppers[task.id] = stop
        saveLocked()
        condition.unlock()
        journal.log("tasks", "#\(task.id) is a command from a mention of the bot in a chat")
        report(BackgroundTasks.progress(task))
        onChange?()
        return task
    }

    public func noteTracked(_ id: Int, step: [String: Any]) {
        transcribe(id, save: true) { BackgroundTask.record(step, into: &$0) }
    }

    public func finishTracked(_ id: Int, result: String?, failed: Bool) {
        condition.lock()
        stoppers.removeValue(forKey: id)
        guard let index = tasks.firstIndex(where: { $0.id == id && $0.isExternal && $0.status == .running }) else {
            condition.unlock()
            return
        }
        tasks[index].status = failed ? .failed : .finished
        tasks[index].finishedAt = Date()
        tasks[index].result = result
        var transcript = tasks[index].transcript ?? []
        BackgroundTask.settle(&transcript, result: result)
        tasks[index].transcript = transcript
        let task = tasks[index]
        saveLocked()
        condition.unlock()
        journal.log("tasks", "#\(id) \(failed ? "failed" : "finished")")
        report(BackgroundTasks.progress(task))
        onChange?()
    }

    public static let ambiguousCaller = "Several chats are answering at once and Dictator couldn't tell which one asked for this, so it didn't run. Try again in a moment."

    public func caller(_ link: AgentLink, tool: String? = nil) -> ActiveCaller {
        return link.activeCaller(tool: tool, resolve: { [weak self] key in
            guard let self else { return nil }
            self.condition.lock()
            defer { self.condition.unlock() }
            return self.tasks.first { $0.status == .running && BackgroundTasks.runKey($0) == key }?.callerSession
        }, deliver: { [weak self] key in
            self?.deliveryChat(forSession: key) ?? key
        }, origin: { [weak self] key in
            self?.originSession(key)
        }, kin: { [weak self] key in
            self?.kin(key) ?? key
        })
    }

    func kin(_ session: String) -> String {
        return (AppHooks.capsWrites(session) ? "capped " : "") + deliveryChat(forSession: session)
    }

    public func actionCaller(_ link: AgentLink, tool: String, agents: CustomAgents?) -> ActionCaller {
        let found = caller(link, tool: tool)
        guard !found.ambiguous else {
            return ActionCaller(failure: BackgroundTasks.ambiguousCaller)
        }
        var result = ActionCaller(account: found.chat, hook: BackgroundTasks.capsWrites(attributed: found.session, exact: found.exact, running: runningSessions(link), abandoned: abandonedSessions()))
        if let session = found.session, let chat = CustomAgents.groupChat(forSession: session), chat == found.chat, let agent = agents?.member(forSession: session, running: link.runningKeys) {
            result.agent = agent
            result.agentChat = chat
        }
        return result
    }

    func guardSession(forRunKey key: String) -> String {
        condition.lock()
        defer { condition.unlock() }
        return tasks.first { BackgroundTasks.runKey($0) == key }?.callerSession ?? key
    }

    func runningSessions(_ link: AgentLink) -> [String] {
        let keys = link.runningKeys
        condition.lock()
        defer { condition.unlock() }
        return keys.map { key in tasks.first { $0.status == .running && BackgroundTasks.runKey($0) == key }?.callerSession ?? key }
    }

    public static let abandonedGrace: TimeInterval = 15 * 60

    public func noteAbandoned(_ session: String, now: Date = Date()) {
        guard AppHooks.capsWrites(session) else { return }
        condition.lock()
        abandoned = abandoned.filter { now.timeIntervalSince($0.value) < BackgroundTasks.abandonedGrace }
        abandoned[session] = now
        condition.unlock()
    }

    func abandonedSessions(now: Date = Date()) -> [String] {
        condition.lock()
        defer { condition.unlock() }
        let recent = tasks.filter { task in
            guard task.status == .failed || task.status == .stopped, let finished = task.finishedAt else { return false }
            return now.timeIntervalSince(finished) < BackgroundTasks.abandonedGrace
        }.map(\.callerSession).filter(AppHooks.capsWrites)
        return recent + abandoned.filter { now.timeIntervalSince($0.value) < BackgroundTasks.abandonedGrace }.map(\.key)
    }

    static func capsWrites(attributed session: String?, exact: Bool = false, running: [String], abandoned: [String] = []) -> Bool {
        if let session, AppHooks.capsWrites(session) {
            return true
        }
        if !abandoned.isEmpty {
            return true
        }
        if exact, session != nil {
            return false
        }
        return Set(running).count > 1 && running.contains(where: AppHooks.capsWrites)
    }

    func callerSession(_ link: AgentLink, tool: String? = nil) -> String? {
        return caller(link, tool: tool).session
    }

    public func reportChat(tool: String) -> String? {
        return link().flatMap { callerChat($0, tool: tool) }.flatMap { BackgroundTasks.isDeliverable($0) || EvalChats.contains($0) ? $0 : nil }
    }

    public func callingSession(tool: String) -> String? {
        return callingCaller(tool: tool).session
    }

    public func callingCaller(tool: String) -> ActiveCaller {
        guard let link = link() else {
            return ActiveCaller()
        }
        if link.onlyStoppedRuns.contains(where: BackgroundTasks.isRunKey) {
            return ActiveCaller(ambiguous: true)
        }
        let found = link.activeCaller(tool: tool, wait: 0.5, resolve: { $0 }, deliver: { [weak self] key in
            self?.deliveryChat(forSession: key) ?? key
        }, origin: { [weak self] key in
            self?.originSession(key)
        }, kin: { [weak self] key in
            self?.kin(key) ?? key
        })
        if found.session == nil, found.chat != nil, BackgroundTasks.capsWrites(attributed: nil, running: runningSessions(link)) {
            return ActiveCaller(ambiguous: true)
        }
        return found
    }

    public func originSession(_ key: String) -> String {
        guard BackgroundTasks.isRunKey(key) else {
            return key
        }
        condition.lock()
        defer { condition.unlock() }
        return tasks.first { BackgroundTasks.runKey($0) == key }?.callerSession ?? key
    }

    public func delegatedAgent(runKey key: String) -> Int? {
        condition.lock()
        defer { condition.unlock() }
        return tasks.first { $0.status == .running && BackgroundTasks.runKey($0) == key }?.agent
    }

    public func deliveryChat(forSession key: String) -> String {
        return conversation?(key) ?? key
    }

    func callerChat(_ link: AgentLink, tool: String? = nil) -> String? {
        return caller(link, tool: tool).chat
    }

    public func task(id: Int) -> BackgroundTask? {
        condition.lock()
        defer { condition.unlock() }
        return tasks.first(where: { $0.id == id })
    }

    private func transcribe(_ id: Int, save: Bool = false, _ update: (inout [BackgroundTask.Entry]) -> Void) {
        condition.lock()
        defer { condition.unlock() }
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].status == .running else {
            return
        }
        var transcript = tasks[index].transcript ?? []
        update(&transcript)
        tasks[index].transcript = transcript
        if save {
            scheduleSaveLocked()
        }
    }

    static let saveDelay: TimeInterval = 2

    private func scheduleSaveLocked() {
        guard url != nil, !saveScheduled else {
            return
        }
        saveScheduled = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + BackgroundTasks.saveDelay) { [weak self] in
            self?.flushSave()
        }
    }

    func flushSave() {
        condition.lock()
        defer { condition.unlock() }
        if saveScheduled {
            saveLocked()
        }
    }

    public func remove(id: Int) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard let index = tasks.firstIndex(where: { $0.id == id && $0.status != .running }) else {
            return false
        }
        tasks.remove(at: index)
        saveLocked()
        return true
    }

    public func sendWidget(html: String, name: String = "", width: Int, height: Int, caption: String, engine: GuestWidgets.Engine = .sandbox) -> Result<Void, HarnessFailure> {
        if let problem = engine == .web ? GuestWidgets.webProblem(html: html) : GuestWidgets.problem(html: html) {
            return .failure(HarnessFailure(problem))
        }
        guard name.isEmpty || GuestWidgets.isValidName(name) else {
            return .failure(HarnessFailure("name must be the widget's directory in ~/widgets: a-z, 0-9, - and _"))
        }
        let found = link().map { caller($0, tool: "send_widget") }
        if found?.ambiguous == true {
            return .failure(HarnessFailure(BackgroundTasks.ambiguousCaller))
        }
        guard let chat = found?.chat else {
            return .failure(HarnessFailure("there is no chat to send the widget to yet"))
        }
        if EvalChats.contains(chat) {
            return .failure(HarnessFailure(EvalChats.refusal))
        }
        var widget: [String: Any] = ["html": html.trimmingCharacters(in: .whitespacesAndNewlines), "width": min(max(width, 0), 600), "height": min(max(height, 0), GuestWidgets.maxHeight)]
        if engine == .web {
            widget["web"] = widget["html"]
            widget["html"] = GuestWidgets.webFallbackHTML
            widget["height"] = height > 0 ? min(height, 1600) : GuestWidgets.webDefaultHeight
        } else if !name.isEmpty {
            widget["name"] = name
        }
        let params: [String: Any] = ["chat": chat, "text": caption.trimmingCharacters(in: .whitespacesAndNewlines), "widget": widget]
        if let divertDelivery, divertDelivery(params) {
            journal.log("widgets", "a widget for chat \(chat) went to its own channel")
            return .success(())
        }
        guard waitForApp() else {
            return .failure(HarnessFailure(BackgroundTasks.notConnected))
        }
        guard deliver(params) else {
            return .failure(HarnessFailure("Telegram didn't show the widget; try again"))
        }
        journal.log("widgets", "sent a \(engine == .web ? "web " : "")widget (\(html.utf8.count) bytes) to chat \(chat)")
        return .success(())
    }

    public static let notConnected = "Telegram for macOS isn't connected to the harness (it may be closed or restarting). Nothing was lost: wait a minute and call this tool again with the same arguments before telling the user it failed."

    public static let maxFileBytes = 40 * 1024 * 1024

    public func sendFile(name: String, data: Data, caption: String, voice: VoiceNote? = nil) -> Result<String?, HarnessFailure> {
        guard data.count <= BackgroundTasks.maxFileBytes else {
            return .failure(HarnessFailure("files are at most 40 MB"))
        }
        let found = link().map { caller($0, tool: "send_file") }
        if found?.ambiguous == true {
            return .failure(HarnessFailure(BackgroundTasks.ambiguousCaller))
        }
        guard let chat = found?.chat else {
            return .failure(HarnessFailure("there is no chat to send the file to yet"))
        }
        if EvalChats.contains(chat) {
            return .failure(HarnessFailure(EvalChats.refusal))
        }
        let digest = SentFiles.digest(data)
        if let earlier = sentFiles?.earlier(chat: chat, digest: digest, target: nil) {
            journal.log("widgets", "\(name) is already in chat \(chat) (\(Int(Date().timeIntervalSince(earlier.at)))s ago); not sending it again")
            return .success(earlier.note)
        }
        var file: [String: Any] = ["name": name, "mime": voice == nil ? MacFileGate.mimeType(URL(fileURLWithPath: name)) : "audio/ogg", "data": data.base64EncodedString()]
        if let voice {
            var note: [String: Any] = ["duration": max(1, voice.duration)]
            if let waveform = voice.waveform, !waveform.isEmpty {
                note["waveform"] = waveform.base64EncodedString()
            }
            file["voice"] = note
        }
        let params: [String: Any] = ["chat": chat, "text": caption.trimmingCharacters(in: .whitespacesAndNewlines), "file": file]
        if let divertDelivery, divertDelivery(params) {
            journal.log("widgets", "\(voice == nil ? "" : "voice ")\(name) (\(data.count) bytes) for chat \(chat) went to its own channel")
            return .success(nil)
        }
        guard waitForApp() else {
            return .failure(HarnessFailure(BackgroundTasks.notConnected))
        }
        guard deliver(params) else {
            return .failure(HarnessFailure("Telegram didn't take the file; try again"))
        }
        journal.log("widgets", "sent \(voice == nil ? "" : "voice ")\(name) (\(data.count) bytes) to chat \(chat)")
        sentFiles?.note(chat: chat, digest: digest, target: nil, text: SentFiles.inChat)
        return .success(nil)
    }

    static func instructions(_ task: BackgroundTask) -> String {
        let resumed = task.attempts > 1 ? "\n\nThis task was interrupted by a restart and is starting again. Check what earlier attempts already did (files in ~/work, deploys, messages) before redoing anything." : ""
        if let briefing = task.briefing {
            return """
            This job was delegated to you and runs in the background. Nobody is watching this session, so don't ask questions: make reasonable choices and note them. You may ask other agents (ask_agent) but don't delegate this job onward unless a part clearly belongs to another agent. Your final message goes back to whoever delegated it\(task.wake == true ? ", who continues the work with it" : " and to the user's chat"), so make it a complete, self-contained report: results, decisions, open questions, and file paths in the VM.

            Job "\(task.title)":
            \(briefing)\(resumed)
            """
        }
        return """
        You are working on a background task the user started from their Telegram chat with you. They are not watching this session, so don't ask questions: make reasonable choices and note them. Do not start other background tasks. When you are done, your final message is delivered to the user's chat as the result, so make it a short report with what you did, the outcome, and links or file paths they need.

        Task "\(task.title)":
        \(task.prompt)\(resumed)
        """
    }

    static let endedParent = "the job this call came from has ended, so nothing new is started for it"

    static func isRunKey(_ session: String) -> Bool {
        return session.hasPrefix("background-task-")
    }

    static func delegatedNote(_ task: BackgroundTask, _ verb: String) -> String? {
        guard let name = task.agentName else {
            return nil
        }
        if let relay = task.relay, relay != name {
            return "\(name) \(verb) job #\(task.id) \"\(task.title)\", which \(relay) passed on while working on the job you delegated"
        }
        return "\(name) \(verb) the job you delegated, #\(task.id) \"\(task.title)\""
    }

    static func runKey(_ task: BackgroundTask) -> String {
        return "background-task-\(task.id)-\(Int(task.startedAt.timeIntervalSince1970))\(task.attempts > 1 ? "-\(task.attempts)" : "")"
    }

    static func progress(_ task: BackgroundTask, step: [String: Any]? = nil) -> [String: Any] {
        var params: [String: Any] = ["chat": task.chat, "task": task.id, "title": task.title, "state": task.status == .finished ? "done" : task.status.rawValue, "started": Int(task.startedAt.timeIntervalSince1970)]
        if let finishedAt = task.finishedAt {
            params["ended"] = Int(finishedAt.timeIntervalSince1970)
        }
        if let step {
            params["progress"] = step
        }
        return params
    }

    static func restartNote(_ task: BackgroundTask) -> [String: Any] {
        return ["type": "status", "text": CoreL10n.tr("backgroundTasks.agent.restarted.resuming"), "reset": true] //TODOLANG
    }

    static func resumedNote(_ task: BackgroundTask) -> [String: Any] {
        return ["type": "status", "text": CoreL10n.tr("backgroundTasks.resumed.after.a.restart.attempt", CoreL10n.argument(task.attempts)), "reset": true] //TODOLANG
    }

    private func work(_ task: BackgroundTask, link: AgentLink, text: String) -> Result<String, Error> {
        let report = self.report
        return Result {
            try link.runDetached(key: BackgroundTasks.runKey(task), text: text, timeout: BackgroundTasks.timeout, cancelKey: BackgroundTasks.runKey(task), lane: task.lane.flatMap(AgentLane.init), onText: { [weak self] chunk in
                self?.transcribe(task.id) { BackgroundTask.record(text: chunk, into: &$0) }
            }) { [weak self] step in
                self?.transcribe(task.id, save: true) { BackgroundTask.record(step, into: &$0) }
                report(BackgroundTasks.progress(task, step: step))
            }
        }
    }

    private func isRunning(_ id: Int) -> BackgroundTask? {
        condition.lock()
        defer { condition.unlock() }
        return tasks.first { $0.id == id && $0.status == .running }
    }

    private func reviewed(_ task: BackgroundTask, report text: String, link: AgentLink) -> (text: String, verdict: ReportReview.Verdict?) {
        guard let review, !text.isEmpty, task.wake != true, let current = isRunning(task.id) else {
            return (text, nil)
        }
        record(task, step: ReportReview.checking)
        guard let verdict = review(current, text) else {
            journal.log("tasks", "#\(task.id) review skipped: the reviewer didn't answer")
            return (text, nil)
        }
        guard case let .revise(feedback) = verdict else {
            journal.log("tasks", "#\(task.id) report approved by the reviewer")
            return (text, verdict)
        }
        journal.log("tasks", "#\(task.id) reviewer asked for changes: \(feedback.replacingOccurrences(of: "\n", with: " ").prefix(300))")
        guard isRunning(task.id) != nil, self.link() === link else {
            return (text, nil)
        }
        record(task, step: ReportReview.improving)
        switch work(task, link: link, text: ReportReview.revisionPrompt(feedback)) {
        case let .success(revised) where !BackgroundTasks.isBlank(revised):
            return (revised, verdict)
        case .success:
            journal.log("tasks", "#\(task.id) revision came back empty; keeping the first report")
            return (text, nil)
        case let .failure(error):
            journal.log("tasks", "#\(task.id) revision failed (\(error)); keeping the first report")
            return (text, nil)
        }
    }

    private func record(_ task: BackgroundTask, step: [String: Any]) {
        transcribe(task.id, save: true) { BackgroundTask.record(step, into: &$0) }
        report(BackgroundTasks.progress(task, step: step))
    }

    private func run(_ task: BackgroundTask, link: AgentLink) {
        report(BackgroundTasks.progress(task, step: task.attempts > 1 ? BackgroundTasks.resumedNote(task) : nil))
        var outcome = work(task, link: link, text: BackgroundTasks.instructions(task))
        var verdict: ReportReview.Verdict?
        if case let .success(text) = outcome {
            let checked = reviewed(task, report: text, link: link)
            outcome = .success(checked.text)
            verdict = checked.verdict
        }
        if case let .failure(error) = outcome {
            let crashed = self.link() === link && Harness.agentWasDown(error, link: link, updatesReadiness: false)
            condition.lock()
            if (self.link() !== link || crashed || interrupted.contains(task.id)), tasks.contains(where: { $0.id == task.id && $0.status == .running && $0.attempts == task.attempts }) {
                interrupted.insert(task.id)
                let current = self.link()
                condition.unlock()
                report(BackgroundTasks.progress(task, step: BackgroundTasks.restartNote(task)))
                journal.log("tasks", "#\(task.id) was cut off by an agent restart; it resumes when the agent is back")
                if let current, current !== link, current.isReady {
                    resumeInterrupted()
                }
                return
            }
            condition.unlock()
        }
        let finished = Date()
        let message: String
        let note: String
        condition.lock()
        guard let index = tasks.firstIndex(where: { $0.id == task.id }), tasks[index].status == .running else {
            condition.unlock()
            journal.log("tasks", "#\(task.id) ended after being stopped; result discarded")
            return
        }
        guard tasks[index].attempts == task.attempts else {
            condition.unlock()
            journal.log("tasks", "#\(task.id) attempt \(task.attempts) ended after attempt \(tasks[index].attempts) began; its result is discarded")
            return
        }
        tasks[index].finishedAt = finished
        switch outcome {
        case let .success(text):
            let result = text.isEmpty ? "Done, with no report." : text
            tasks[index].status = .finished
            tasks[index].result = result
            message = (task.agentName.map { CoreL10n.tr("background.notice.agentFinished", $0, task.title) } ?? CoreL10n.tr("diagnostic.backgroundTasks.background.task.done", task.title)) + "\n\n\(CoreL10n.diagnostic(result))" + (verdict.map { "\n\n" + ReportReview.footer($0) } ?? "")
            note = (BackgroundTasks.delegatedNote(task, "finished") ?? "Background task #\(task.id) \"\(task.title)\" finished") + ". Its report:\n\(result)"
        case let .failure(error):
            let reason = (error as? AgentLinkError)?.description ?? "\(error)"
            tasks[index].status = .failed
            tasks[index].result = reason
            message = (task.agentName.map { CoreL10n.tr("diagnostic.backgroundTasks.couldn.t.finish", $0, task.title) } ?? CoreL10n.tr("diagnostic.backgroundTasks.background.task.failed.detail", task.title)) + "\n\n\(HarnessMessage.text(error))"
            note = (BackgroundTasks.delegatedNote(task, "couldn't finish") ?? "Background task #\(task.id) \"\(task.title)\" failed") + ": \(reason)"
        }
        var transcript = tasks[index].transcript ?? []
        BackgroundTask.settle(&transcript, result: tasks[index].result, now: finished)
        tasks[index].transcript = transcript
        let wakes = task.wake == true
        if wakes {
            tasks[index].unreported = CoreL10n.diagnostic(message)
        } else {
            outbox.append(Stored.Delivery(chat: task.chat, text: CoreL10n.diagnostic(message)))
        }
        let ended = tasks[index]
        let shouldSpawn = !delivering && !wakes
        delivering = delivering || !wakes
        saveLocked()
        condition.unlock()
        report(BackgroundTasks.progress(ended))
        journal.log("tasks", "#\(task.id) \(outcome.isSuccess ? "finished" : "failed") after \(Int(finished.timeIntervalSince(task.startedAt)))s")
        if let agentSession = task.agentSession {
            link.addNote("You worked on a job delegated to you in the background, #\(task.id) \"\(task.title)\". Your report:\n\(ended.result ?? "")", for: agentSession)
        }
        if ended.isDelegated {
            onDelegationEnded?(ended)
        }
        if wakes {
            Thread.detachNewThread { [weak self] in
                self?.wakeCaller(ended, note: note, report: message, link: link)
            }
        } else {
            link.addNote(note, for: task.callerSession)
        }
        onChange?()
        if shouldSpawn {
            Thread.detachNewThread { [weak self] in
                self?.drainOutbox()
            }
        }
    }

    public static let wakeTimeout = 900

    static func wakePrompt(_ task: BackgroundTask, note: String, pending: [BackgroundTask]) -> String {
        let waiting = pending.isEmpty ? "" : "\n\nStill running for you: " + pending.map { "#\($0.id) \"\($0.title)\" (\($0.agentName ?? "background"))" }.joined(separator: ", ") + ". If you need those results before going on, reply exactly NO_REPLY now; you are woken again as each one finishes."
        return "[\(note)]\(waiting)\n\nContinue the request this was for, using this result: do the next step, or give the user the answer. The user sees your reply in the chat. If nothing is left to do or say, reply exactly NO_REPLY."
    }

    private func wakeCaller(_ task: BackgroundTask, note: String, report: String, link: AgentLink) {
        let session = task.callerSession
        condition.lock()
        let pending = tasks.filter { $0.status == .running && $0.callerSession == session && $0.wake == true && $0.id != task.id }
        let wakeLevel = (task.depth ?? 0) + 1
        wakeDepth[session, default: []].append(wakeLevel)
        condition.unlock()
        defer {
            condition.lock()
            if let index = wakeDepth[session]?.firstIndex(of: wakeLevel) {
                wakeDepth[session]?.remove(at: index)
            }
            if wakeDepth[session]?.isEmpty == true {
                wakeDepth[session] = nil
            }
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index].unreported = nil
                saveLocked()
            }
            condition.unlock()
        }
        journal.log("tasks", "#\(task.id) waking \(session) with the result")
        do {
            let reply = try link.message(chat: session, text: BackgroundTasks.wakePrompt(task, note: note, pending: pending), remember: false)
            if !SilentReplyFilter.isSilent(reply.text) {
                post(chat: task.chat, text: memberName?(session).map { "**\($0):** \(reply.text)" } ?? reply.text)
            } else if pending.isEmpty {
                post(chat: task.chat, text: report)
            }
        } catch {
            journal.log("tasks", "#\(task.id) couldn't wake \(session): \(error)")
            post(chat: task.chat, text: report)
            link.addNote(note, for: session)
        }
    }

    public static func isDeliverable(_ chat: String) -> Bool {
        guard let first = chat.split(separator: "-", omittingEmptySubsequences: false).first, let account = Int64(first) else {
            return false
        }
        return account > 0
    }

    static func isBlank(_ text: String) -> Bool {
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static let exchangeTextLimit = 12_000
    public static let exchangeBacklogLimit = 40

    public func post(exchange: AgentExchange) {
        if let caller = exchange.callerChat, EvalChats.contains(caller) {
            return
        }
        let bound = exchange.agent.conversation.flatMap { BackgroundTasks.isDeliverable($0) ? $0 : nil }
        let account = exchange.callerChat.map(Automations.account).flatMap { BackgroundTasks.isDeliverable($0) ? $0 : nil }
        guard let chat = bound ?? account else {
            return
        }
        func clipped(_ text: String) -> String {
            return text.count > BackgroundTasks.exchangeTextLimit ? String(text.prefix(BackgroundTasks.exchangeTextLimit)) + "…" : text
        }
        let agent = AgentAddressee(id: exchange.agent.id, name: exchange.agent.name)
        switch exchange.stage {
        case .asked:
            post(chat: chat, text: clipped(exchange.message), from: AgentSender(exchange.sender), agent: agent)
        case let .answered(reply):
            post(chat: chat, text: clipped(reply), agent: agent)
        case let .failed(reason):
            post(chat: chat, text: CoreL10n.tr("backgroundTasks.couldn.t.answer", CoreL10n.argument(String(reason.prefix(300)))), agent: agent) //TODOLANG
        }
    }

    static func deliveryParams(chat: String, text: String, from: AgentSender?, agent: AgentAddressee?, features: Set<String>) -> [String: Any]? {
        guard let agent else {
            return ["chat": chat, "text": CoreL10n.diagnostic(text)]
        }
        guard features.contains(ActionBroker.agentMessagesFeature) else {
            return nil
        }
        var params: [String: Any] = ["chat": chat, "text": CoreL10n.diagnostic(text), "agent": agent.id, "agent_name": agent.name]
        if let from {
            params["from"] = from.json
        }
        return params
    }

    public func post(chat: String, text: String, from: AgentSender? = nil, agent: AgentAddressee? = nil) {
        if let divert, divert(chat, text) {
            return
        }
        guard !EvalChats.contains(chat) else {
            journal.log("eval", "dropped a message for evaluation chat \(chat)")
            return
        }
        guard !BackgroundTasks.isBlank(text) else {
            if agent == nil {
                journal.log("tasks", "dropped an empty message for \(chat)")
            }
            return
        }
        condition.lock()
        if agent != nil, outbox.filter({ $0.agent != nil }).count >= BackgroundTasks.exchangeBacklogLimit {
            condition.unlock()
            journal.log("tasks", "dropped an agent's message for \(chat): \(BackgroundTasks.exchangeBacklogLimit) are already waiting for Telegram")
            return
        }
        outbox.append(Stored.Delivery(chat: chat, text: text, from: agent == nil ? nil : from, agent: agent?.id, agentName: agent?.name))
        let shouldSpawn = !delivering
        delivering = true
        saveLocked()
        condition.unlock()
        if shouldSpawn {
            Thread.detachNewThread { [weak self] in
                self?.drainOutbox()
            }
        }
    }

    public func prepareForRestart() {
        condition.lock()
        let runningTasks = tasks.filter { $0.status == .running }
        let running = runningTasks.map(\.id)
        interrupted.formUnion(running)
        condition.unlock()
        if !runningTasks.isEmpty {
            DispatchQueue.global(qos: .utility).async { [weak self, report] in
                for task in runningTasks {
                    guard let self else { return }
                    self.condition.lock()
                    let waiting = self.interrupted.contains(task.id) && self.tasks.contains { $0.id == task.id && $0.status == .running && $0.attempts == task.attempts }
                    self.condition.unlock()
                    if waiting {
                        report(BackgroundTasks.progress(task, step: BackgroundTasks.restartNote(task)))
                    }
                }
            }
        }
        if !running.isEmpty {
            journal.log("tasks", "the agent is restarting; \(running.map { "#\($0)" }.joined(separator: ", ")) will resume when it is back")
        }
    }

    static let maxDeliveryAttempts = 12

    private func drainOutbox() {
        var refusals = 0
        while true {
            condition.lock()
            guard let item = outbox.first else {
                delivering = false
                condition.unlock()
                return
            }
            condition.unlock()
            let chat = BackgroundTasks.isDeliverable(item.chat) ? item.chat : deliveryChat(forSession: item.chat)
            if !BackgroundTasks.isDeliverable(chat) {
                journal.log("tasks", "dropped a message for \(item.chat): no Telegram chat to show it in")
            }
            var done = BackgroundTasks.isBlank(item.text) || !BackgroundTasks.isDeliverable(chat)
            var offered = false
            if !done, isAppConnected() {
                if let params = BackgroundTasks.deliveryParams(chat: chat, text: item.text, from: item.from, agent: item.agent.map { AgentAddressee(id: $0, name: item.agentName ?? "Agent") }, features: appFeatures()) {
                    offered = true
                    done = deliver(params)
                } else if isAppConnected() {
                    journal.log("tasks", "dropped an agent's message for \(chat): this Telegram is too old to show it")
                    done = true
                }
            }
            var pause = deliveryPause
            let unanswered = deliveryAnswer?.takeUnanswered() ?? false
            if !done, offered, !unanswered, isAppConnected() {
                refusals += 1
                if item.agent != nil {
                    journal.log("tasks", "dropped an agent's message for \(chat): Telegram refused it")
                    done = true
                } else if refusals >= BackgroundTasks.maxDeliveryAttempts {
                    journal.log("tasks", "dropped a message for \(chat): Telegram didn't take it \(refusals) times")
                    done = true
                } else {
                    pause = min(deliveryPause * 6, deliveryPause * Double(refusals))
                }
            }
            if done {
                refusals = 0
                condition.lock()
                outbox.removeFirst()
                saveLocked()
                condition.unlock()
            } else {
                Thread.sleep(forTimeInterval: pause)
            }
        }
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self {
            return true
        }
        return false
    }
}
