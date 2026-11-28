import Foundation

public struct PhoneCallRecord: Codable, Equatable {
    public var id: String
    public var provider: String
    public var to: String
    public var goal: String
    public var started: Date
    public var ended: Date?
    public var status: String
    public var minutes: Double?
    public var price: Double?
}

public struct PhoneCallSettings: Codable, Equatable {
    public var from: String?
    public var dailyLimit: Int?
    public var concurrentLimit: Int?
    public var askFirst: Bool?
    public var calls: [PhoneCallRecord] = []
}

public final class PhoneCalls {
    public static let defaultDailyLimit = 10
    public static let concurrentLimit = 2
    public static let maximumConcurrent = 5
    public static let maximumDaily = 100
    public static let defaultMinutes = 5
    public static let maximumMinutes = 30
    public static let keptRecords = 200
    public static let maximumGoal = 4000

    public let provider: PhoneCallProvider
    private let readKey: () -> String?
    private let writeKey: (String?) throws -> Void
    private let url: URL?
    private let journal: Journal?
    private let now: () -> Date
    private let lock = NSLock()
    private var settings: PhoneCallSettings
    private var active: Set<String> = []
    private var placing = 0

    public init(provider: PhoneCallProvider, readKey: @escaping () -> String?, writeKey: @escaping (String?) throws -> Void, url: URL?, journal: Journal?, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.readKey = readKey
        self.writeKey = writeKey
        self.url = url
        self.journal = journal
        self.now = now
        settings = StateFile.load(PhoneCallSettings.self, from: url, dates: true, journal: journal) ?? PhoneCallSettings()
    }

    public convenience init(provider: PhoneCallProvider, secrets: SecretStore, url: URL?, journal: Journal?) {
        let account = "phone-" + provider.id
        self.init(provider: provider, readKey: { (try? secrets.get(account: account)) ?? nil }, writeKey: { value in
            if let value {
                try secrets.set(account: account, value: value)
            } else {
                try secrets.remove(account: account)
            }
        }, url: url, journal: journal)
    }

    public var isConnected: Bool {
        return !(readKey() ?? "").isEmpty
    }

    public var from: String? {
        lock.lock()
        defer { lock.unlock() }
        return settings.from
    }

    public var dailyLimit: Int {
        lock.lock()
        defer { lock.unlock() }
        return PhoneCalls.daily(settings)
    }

    public var concurrentLimit: Int {
        lock.lock()
        defer { lock.unlock() }
        return PhoneCalls.concurrent(settings)
    }

    public var askFirst: Bool {
        lock.lock()
        defer { lock.unlock() }
        return settings.askFirst ?? true
    }

    static func daily(_ settings: PhoneCallSettings) -> Int {
        guard let value = settings.dailyLimit else {
            return PhoneCalls.defaultDailyLimit
        }
        return value <= 0 ? 0 : min(PhoneCalls.maximumDaily, value)
    }

    static func concurrent(_ settings: PhoneCallSettings) -> Int {
        return max(1, min(PhoneCalls.maximumConcurrent, settings.concurrentLimit ?? PhoneCalls.concurrentLimit))
    }

    public func setOptions(askFirst: Bool? = nil, dailyLimit: Int? = nil, concurrentLimit: Int? = nil) {
        lock.lock()
        if let askFirst {
            settings.askFirst = askFirst
        }
        if let dailyLimit {
            settings.dailyLimit = dailyLimit <= 0 ? 0 : min(PhoneCalls.maximumDaily, dailyLimit)
        }
        if let concurrentLimit {
            settings.concurrentLimit = max(1, min(PhoneCalls.maximumConcurrent, concurrentLimit))
        }
        let ask = settings.askFirst ?? true
        let daily = PhoneCalls.daily(settings)
        let concurrent = PhoneCalls.concurrent(settings)
        saveLocked()
        lock.unlock()
        journal?.log("phone", "settings: \(ask ? "asks before each call" : "calls without asking"), \(daily == 0 ? "no daily limit" : "\(daily) a day"), \(concurrent) at once")
    }

    public var history: [PhoneCallRecord] {
        lock.lock()
        defer { lock.unlock() }
        return settings.calls
    }

    public func connect(key rawKey: String) -> Result<String, HarnessFailure> {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("phone.pasteKey", provider.title))) //TODOLANG
        }
        return provider.validate(key: key).flatMap { summary in
            do {
                try writeKey(key)
            } catch {
                return .failure(HarnessFailure(CoreL10n.message("phone.saveKey", error.localizedDescription))) //TODOLANG
            }
            journal?.log("phone", "\(provider.title) connected (\(summary))")
            return .success(summary)
        }
    }

    public func disconnect() {
        try? writeKey(nil)
        journal?.log("phone", "\(provider.title) disconnected; its key was removed from the Keychain")
    }

    public func setFrom(_ raw: String?) -> Result<String?, HarnessFailure> {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var value: String?
        if !trimmed.isEmpty {
            switch PhoneNumbers.normalize(trimmed) {
            case let .failure(problem):
                return .failure(HarnessFailure(PhoneNumbers.localizedMessage(problem)))
            case let .success(number):
                value = number
            }
        }
        lock.lock()
        settings.from = value
        saveLocked()
        lock.unlock()
        return .success(value)
    }

    public static func disclosure(caller: String) -> String {
        return "Hi, this is an AI assistant calling on behalf of \(caller)." //TODOLANG
    }

    static func mentionsAI(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.contains("ai") || text.lowercased().contains("artificial intelligence") || text.lowercased().contains("virtual assistant")
    }

    public static func firstSentence(custom: String?, caller: String) -> String {
        let text = (custom ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return disclosure(caller: caller)
        }
        return mentionsAI(text) ? text : disclosure(caller: caller) + " " + text
    }

    public static func task(goal: String, caller: String) -> String {
        return """
        You are an AI voice assistant making a phone call on behalf of \(caller). Say that you are an AI assistant calling on behalf of \(caller) at the start of the call, and say it again truthfully whenever someone asks whether they are talking to a person or a machine.

        Your goal for this call:
        \(goal)

        Rules:
        - Be brief, polite and natural. Speak the language the other person uses.
        - Only do what the goal asks. Don't agree to payments, contracts, purchases or anything legally binding, and don't give out card numbers, passwords, codes or other private details beyond what the goal names.
        - If the person asks not to be called, or wants to stop, apologise and end the call.
        - If you reach voicemail or an answering machine, leave one short message only when the goal asks for it; otherwise hang up.
        - Never threaten, pressure, impersonate a real person or claim to be human.
        - When the goal is reached or clearly can't be reached, thank them and end the call.
        """ //TODOLANG
    }

    static func callsToday(_ records: [PhoneCallRecord], now: Date) -> Int {
        let calendar = Calendar.current
        return records.filter { calendar.isDate($0.started, inSameDayAs: now) }.count
    }

    public func place(to raw: String, goal rawGoal: String, caller rawCaller: String?, firstSentence: String?, language: String?, voice: String?, maxMinutes: Int?, confirm: (MacConfirmation) -> Bool) -> Result<PhoneCallRecord, HarnessFailure> {
        guard let key = readKey(), !key.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("phone.setupKey", provider.title))) //TODOLANG
        }
        let to: String
        switch PhoneNumbers.normalize(raw) {
        case let .failure(problem):
            journal?.log("phone", "refused to call \(raw.filter(\.isNumber).count)-digit number: \(problem)")
            return .failure(HarnessFailure(PhoneNumbers.localizedMessage(problem)))
        case let .success(number):
            to = number
        }
        let goal = rawGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("phone.goal")))
        }
        guard goal.count <= PhoneCalls.maximumGoal else {
            return .failure(HarnessFailure(CoreL10n.message("phone.goalLong", PhoneCalls.maximumGoal)))
        }
        let named = (rawCaller ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let caller = named.isEmpty ? "the person I assist" : named //TODOLANG
        let minutes = max(1, min(PhoneCalls.maximumMinutes, maxMinutes ?? PhoneCalls.defaultMinutes))
        lock.lock()
        let stale = now().addingTimeInterval(-TimeInterval((PhoneCalls.maximumMinutes + 10) * 60))
        active = active.filter { id in settings.calls.first(where: { $0.id == id }).map { $0.started > stale } ?? false }
        let today = PhoneCalls.callsToday(settings.calls, now: now()) + placing
        let running = active.count + placing
        let limit = PhoneCalls.daily(settings)
        let concurrent = PhoneCalls.concurrent(settings)
        let ask = settings.askFirst ?? true
        let from = settings.from
        guard limit == 0 || today < limit else {
            lock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("phone.dailyLimit", limit))) //TODOLANG
        }
        guard running < concurrent else {
            lock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("phone.concurrent", running))) //TODOLANG
        }
        placing += 1
        lock.unlock()
        var reserved = true
        defer {
            if reserved {
                lock.lock()
                placing -= 1
                lock.unlock()
            }
        }
        let opening = PhoneCalls.firstSentence(custom: firstSentence, caller: caller)
        let preview = [
            CoreL10n.tr("phone.preview.number", to),
            CoreL10n.tr("phone.preview.goal", goal.count > 500 ? String(goal.prefix(500)) + "…" : goal),
            CoreL10n.tr("phone.preview.opening", opening),
            CoreL10n.tr("phone.preview.duration", CoreL10n.argument(minutes), provider.title, provider.priceNote)
        ].joined(separator: "\n")
        if ask {
            guard confirm(MacConfirmation(script: "phone-call", title: CoreL10n.tr("phoneCalls.let.the.agent.call", CoreL10n.argument(to)), text: preview)) else { //TODOLANG
                journal?.log("phone", "the user didn't allow a call to \(PhoneNumbers.masked(to))")
                return .failure(HarnessFailure(CoreL10n.message("phone.declined"))) //TODOLANG
            }
        } else {
            journal?.log("phone", "calling \(PhoneNumbers.masked(to)) without asking: Ask before each call is off")
        }
        let request = PhoneCallRequest(to: to, task: PhoneCalls.task(goal: goal, caller: caller), firstSentence: opening, language: language, voice: voice, maxMinutes: minutes, from: from)
        return provider.start(request, key: key).map { id in
            let record = PhoneCallRecord(id: id, provider: provider.id, to: to, goal: goal, started: now(), ended: nil, status: "queued", minutes: nil, price: nil)
            lock.lock()
            placing -= 1
            reserved = false
            active.insert(id)
            settings.calls.append(record)
            if settings.calls.count > PhoneCalls.keptRecords {
                settings.calls.removeFirst(settings.calls.count - PhoneCalls.keptRecords)
            }
            saveLocked()
            lock.unlock()
            journal?.log("phone", "calling \(PhoneNumbers.masked(to)) through \(provider.title), up to \(minutes) min (call \(id))")
            return record
        }
    }

    public func state(id: String) -> Result<PhoneCallState, HarnessFailure> {
        guard let key = readKey(), !key.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("phone.notSetup")))
        }
        guard history.contains(where: { $0.id == id }) else {
            return .failure(HarnessFailure(CoreL10n.message("phone.noCall", id)))
        }
        return provider.state(id: id, key: key).map { state in
            record(state)
            return state
        }
    }

    private func record(_ state: PhoneCallState) {
        lock.lock()
        defer { lock.unlock() }
        guard let index = settings.calls.firstIndex(where: { $0.id == state.id }) else {
            return
        }
        let wasFinal = settings.calls[index].ended != nil
        settings.calls[index].status = state.status
        settings.calls[index].minutes = state.minutes ?? settings.calls[index].minutes
        settings.calls[index].price = state.price ?? settings.calls[index].price
        if state.isFinal {
            active.remove(state.id)
            if !wasFinal {
                settings.calls[index].ended = now()
                let record = settings.calls[index]
                journal?.log("phone", "call \(record.id) to \(PhoneNumbers.masked(record.to)) ended: \(state.status)\(state.minutes.map { String(format: ", %.1f min", $0) } ?? "")\(state.price.map { String(format: ", $%.2f", $0) } ?? "")")
            }
        }
        saveLocked()
    }

    public func wait(id: String, timeout: TimeInterval, interval: TimeInterval = 5, sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Result<PhoneCallState, HarnessFailure> {
        let deadline = now().addingTimeInterval(timeout)
        var failures = 0
        var last: PhoneCallState?
        while true {
            switch state(id: id) {
            case let .success(value):
                failures = 0
                last = value
                if value.isFinal {
                    return .success(value)
                }
            case let .failure(error):
                failures += 1
                if failures >= 3 {
                    return last.map { .success($0) } ?? .failure(error)
                }
            }
            guard now() < deadline else {
                return last.map { .success($0) } ?? .failure(HarnessFailure(CoreL10n.message("phone.noReport")))
            }
            sleep(interval)
        }
    }

    public func hangUp(id: String) -> Result<Void, HarnessFailure> {
        guard let key = readKey(), !key.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("phone.notSetup")))
        }
        guard history.contains(where: { $0.id == id }) else {
            return .failure(HarnessFailure(CoreL10n.message("phone.noCall", id)))
        }
        return provider.stop(id: id, key: key).map { _ in
            journal?.log("phone", "hung up call \(id)")
        }
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(settings).write(to: url, options: .atomic)
    }
}
