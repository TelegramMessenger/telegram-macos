import Foundation

public final class PendingRequests {
    public struct Entry: Codable, Equatable {
        public let id: String
        public let chat: String
        public let key: String
        public let text: String
        public let remember: Bool
        public let received: Date
        public var attempts: Int
        public var history: [ChatTurn]?
        public var turn: String?
        public var retryAt: Date?
        public var interruptedLink: String? = nil
        public var memoryText: String? = nil
        public var words: String? = nil
    }

    static let maxAttempts = 3
    static let maxAge: TimeInterval = 6 * 60 * 60
    static let retryDelay: TimeInterval = 10
    static let resumedNote = "[You were restarted while answering the message below. Answer it now as if nothing happened; if you already did part of it (files, messages, deploys), check before redoing anything.]"
    static let reconnectedNote = "[The connection to you dropped while you answered the message below. You may already have finished it or may still be working on it: look at your recent messages and tool results first, don't repeat anything that already went through, and only do or say what is still missing.]"

    private let url: URL?
    private let journal: Journal
    private let lock = NSLock()
    private var entries: [Entry] = []
    private var replaying: Set<String> = []
    private var live: Set<String> = []
    public var onAnswered: ((_ chat: String, _ reply: String) -> Void)?
    public var onDropped: ((_ chat: String) -> Void)?
    public var onStopped: ((_ chat: String) -> Void)?

    public init(url: URL?, journal: Journal) {
        self.url = url
        self.journal = journal
        if let stored = StateFile.load([Entry].self, from: url, journal: journal) {
            entries = stored
        }
    }

    public var all: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func add(chat: String, key: String, text: String, memoryText: String? = nil, words: String? = nil, remember: Bool, history: [ChatTurn] = [], turn: String? = nil, answering: Bool = false) -> String {
        let kept = PendingRequests.kept(history)
        let entry = Entry(id: UUID().uuidString, chat: chat, key: key, text: text, remember: remember, received: Date(), attempts: 0, history: kept.isEmpty ? nil : kept, turn: turn, retryAt: nil, memoryText: memoryText == text ? nil : memoryText, words: words)
        lock.lock()
        entries.append(entry)
        if answering {
            live.insert(entry.id)
        }
        saveLocked()
        lock.unlock()
        return entry.id
    }

    public var hasWaiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries.contains(where: isFree)
    }

    public func entry(turn: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries.first { $0.turn == turn }
    }

    public func release(_ id: String, link: String? = nil) {
        lock.lock()
        live.remove(id)
        if let link, let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].interruptedLink = link
            saveLocked()
        }
        lock.unlock()
    }

    public func remove(_ id: String) {
        lock.lock()
        live.remove(id)
        entries.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
    }

    static func kept(_ history: [ChatTurn]) -> [ChatTurn] {
        var total = 0
        var tail: [ChatTurn] = []
        for turn in history.reversed() where turn.role != "summary" {
            total += turn.text.count
            guard total <= AgentLink.historyLimit else {
                break
            }
            tail.append(turn)
        }
        let summary = history.last(where: { $0.role == "summary" }).map { ChatTurn(role: $0.role, text: String($0.text.prefix(AgentLink.summaryLimit)), name: $0.name) }
        return [summary].compactMap { $0 } + tail.reversed()
    }

    static func isInterruption(_ error: Error) -> Bool {
        guard let error = error as? AgentLinkError else {
            return false
        }
        switch error {
        case .notConnected, .agentNotReady, .transport:
            return true
        case let .agent(status, message):
            return message != "permission_denied" && !message.hasPrefix("HTTP 4") && (status == 502 || status == 503)
        case .cancelled:
            return false
        }
    }

    public func replay(link: AgentLink, after delay: TimeInterval = 0, deliver: @escaping (_ chat: String, _ text: String) -> Void) {
        let work = { [weak self] in
            guard let self else { return }
            for stale in self.takeStale() {
                self.journal.log("client", "chat \(stale.chat): gave up on a cut-off message after \(stale.attempts) attempts")
                deliver(stale.chat, PendingRequests.staleNote(stale))
                self.onDropped?(stale.chat)
            }
            while link.isReady, let entry = self.claim() {
                if let wait = self.run(entry, link: link, deliver: deliver) {
                    self.replay(link: link, after: wait, deliver: deliver)
                    return
                }
            }
        }
        if delay > 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            DispatchQueue.global(qos: .utility).async(execute: work)
        }
    }

    static func staleNote(_ entry: Entry) -> String {
        let when = entry.received.formatted(date: Calendar.current.isDateInToday(entry.received) ? .omitted : .abbreviated, time: .shortened)
        return CoreL10n.tr("notice.i.couldn.t.get.back.to.your.message.from.please", CoreL10n.argument(when)) //TODOLANG
    }

    private func isFree(_ entry: Entry) -> Bool {
        return !live.contains(entry.id) && !replaying.contains(entry.id)
    }

    static func isSpent(_ entry: Entry, now: Date) -> Bool {
        let tooOld = now.timeIntervalSince(entry.received) >= PendingRequests.maxAge
        return tooOld || entry.attempts >= PendingRequests.maxAttempts
    }

    static func isDue(_ entry: Entry, now: Date) -> Bool {
        guard !isSpent(entry, now: now) else {
            return false
        }
        guard let retryAt = entry.retryAt else {
            return true
        }
        return retryAt <= now
    }

    func takeStale(now: Date = Date()) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        let stale = entries.filter { isFree($0) && PendingRequests.isSpent($0, now: now) }
        guard !stale.isEmpty else {
            return []
        }
        entries.removeAll { entry in stale.contains { $0.id == entry.id } }
        saveLocked()
        return stale
    }

    func claim(now: Date = Date()) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = entries.firstIndex(where: { isFree($0) && PendingRequests.isDue($0, now: now) }) else {
            return nil
        }
        entries[index].attempts += 1
        replaying.insert(entries[index].id)
        saveLocked()
        return entries[index]
    }

    func postpone(_ id: String, by delay: TimeInterval, refund: Bool, now: Date = Date()) {
        lock.lock()
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].retryAt = now.addingTimeInterval(delay)
            if refund {
                entries[index].attempts = max(0, entries[index].attempts - 1)
            }
            saveLocked()
        }
        lock.unlock()
    }

    static func countsAsAttempt(_ error: Error) -> Bool {
        switch error as? AgentLinkError {
        case .notConnected?, .agentNotReady?:
            return false
        default:
            return true
        }
    }

    private func run(_ entry: Entry, link: AgentLink, deliver: (_ chat: String, _ text: String) -> Void) -> TimeInterval? {
        journal.log("client", "chat \(entry.chat): answering a message that a restart cut off (attempt \(entry.attempts))")
        defer {
            lock.lock()
            replaying.remove(entry.id)
            lock.unlock()
        }
        do {
            let note = entry.interruptedLink == link.identity ? PendingRequests.reconnectedNote : PendingRequests.resumedNote
            link.noteUserWords(chat: entry.key, entry.words ?? InjectionGuard.ownWords(entry.memoryText ?? entry.text))
            let reply = try link.message(chat: entry.key, text: note + "\n\n" + entry.text, memoryText: entry.memoryText ?? entry.text, remember: entry.remember, history: entry.history ?? [])
            remove(entry.id)
            deliver(entry.chat, reply.text)
            onAnswered?(entry.chat, reply.text)
            return nil
        } catch AgentLinkError.cancelled {
            remove(entry.id)
            journal.log("client", "chat \(entry.chat): the user stopped a cut-off message being answered again")
            onStopped?(entry.chat)
            return nil
        } catch {
            let counts = PendingRequests.isInterruption(error) && PendingRequests.countsAsAttempt(error) && link.probe(timeout: 5)
            if !PendingRequests.isInterruption(error) || (counts && entry.attempts >= PendingRequests.maxAttempts) {
                remove(entry.id)
                journal.log("client", "chat \(entry.chat): gave up on a cut-off message: \(error)")
                deliver(entry.chat, CoreL10n.tr("notice.i.couldn.t.finish.answering.your.message.after.a.restart", CoreL10n.argument(HarnessMessage.text(error)))) //TODOLANG
                onDropped?(entry.chat)
                return nil
            }
            let wait = PendingRequests.retryDelay * Double(max(entry.attempts, 1))
            postpone(entry.id, by: wait, refund: !counts)
            journal.log("client", "chat \(entry.chat): the cut-off message couldn't be answered yet (\(error)); trying again in \(Int(wait)) s")
            return wait
        }
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}
