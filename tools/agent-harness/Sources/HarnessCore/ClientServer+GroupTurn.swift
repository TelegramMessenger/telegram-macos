import Foundation

final class GroupLines {
    private let lock = NSLock()
    private let writer: SocketWriter

    init(_ writer: SocketWriter) {
        self.writer = writer
    }

    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return writer.failed
    }

    @discardableResult
    func send(_ line: [String: Any]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !writer.failed else {
            return false
        }
        writer.writeLine(line)
        return !writer.failed
    }
}

final class GroupTurns {
    private struct Turn {
        let chat: String
        var queued: Set<Int> = []
        var stopped: Set<Int> = []
        var halted = false
    }

    private let lock = NSLock()
    private var turns: [Int: Turn] = [:]
    private var nextToken = 1

    func open(chat: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let token = nextToken
        nextToken += 1
        turns[token] = Turn(chat: chat)
        return token
    }

    func queue(_ ids: [Int], turn token: Int) {
        lock.lock()
        turns[token]?.queued.formUnion(ids)
        lock.unlock()
    }

    func begin(_ id: Int, turn token: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let turn = turns[token], !turn.halted, !turn.stopped.contains(id) else {
            return false
        }
        return turns[token]?.queued.remove(id) != nil
    }

    func isStopped(_ id: Int, turn token: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return turns[token].map { $0.halted || $0.stopped.contains(id) } ?? false
    }

    func isHalted(_ token: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return turns[token]?.halted ?? false
    }

    var openCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return turns.count
    }

    func stop(chat: String, agents: [Int], all: Bool) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var removed = 0
        for token in Array(turns.keys) where turns[token]?.chat == chat {
            if all {
                turns[token]?.halted = true
            }
            turns[token]?.stopped.formUnion(agents)
            let before = turns[token]?.queued.count ?? 0
            turns[token]?.queued.subtract(agents)
            removed += before - (turns[token]?.queued.count ?? 0)
        }
        return removed
    }

    func close(_ token: Int) {
        lock.lock()
        turns[token] = nil
        lock.unlock()
    }
}

final class GroupTurn {
    let chat: String
    let link: AgentLink
    let lines: GroupLines
    let members: [CustomAgent]
    let history: Any?
    let turns: GroupTurns
    let lane: (CustomAgent) -> AgentLane?
    let explain: (String) -> String
    let token: Int
    private let lock = NSLock()
    private var notes: [(recipient: Int, round: Int?, text: String)] = []
    private(set) var answered: [Int] = []
    private(set) var silent: [Int] = []
    private(set) var undelivered: [(name: String, text: String)] = []

    init(chat: String, link: AgentLink, lines: GroupLines, members: [CustomAgent], history: Any?, turns: GroupTurns, lane: @escaping (CustomAgent) -> AgentLane?, explain: @escaping (String) -> String) {
        self.chat = chat
        self.link = link
        self.lines = lines
        self.members = members
        self.history = history
        self.turns = turns
        self.lane = lane
        self.explain = explain
        self.token = turns.open(chat: chat)
    }

    var isHalted: Bool {
        return turns.isHalted(token)
    }

    func finish() {
        turns.close(token)
    }

    func consumeNotes(for agent: CustomAgent, from rounds: [Int?]) {
        lock.lock()
        let mine = notes.filter { $0.recipient == agent.id && rounds.contains($0.round) }.map(\.text)
        notes.removeAll { $0.recipient == agent.id && rounds.contains($0.round) }
        lock.unlock()
        link.dropNotes(mine, for: agent.memberKey(in: chat))
    }

    func run(_ jobs: [(agent: CustomAgent, prompt: String)], round: Int?, summary: Bool = false) -> [(agent: CustomAgent, reply: String)] {
        guard !jobs.isEmpty, !isHalted else {
            return []
        }
        turns.queue(jobs.map(\.agent.id), turn: token)
        let slots = DispatchSemaphore(value: ClientServer.groupConcurrency)
        let group = DispatchGroup()
        var replies: [Int: String] = [:]
        for (index, job) in jobs.enumerated() {
            if index > 0 {
                Thread.sleep(forTimeInterval: ClientServer.groupStagger)
            }
            slots.wait()
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                defer { slots.signal() }
                if let reply = self.answer(job.agent, prompt: job.prompt, round: round, summary: summary) {
                    self.lock.lock()
                    replies[job.agent.id] = reply
                    self.lock.unlock()
                }
            }
        }
        group.wait()
        lock.lock()
        defer { lock.unlock() }
        return jobs.compactMap { job in replies[job.agent.id].map { (job.agent, $0) } }
    }

    private func tagged(_ line: [String: Any], round: Int?, summary: Bool) -> [String: Any] {
        var line = line
        if let round {
            line["round"] = round
        }
        if summary {
            line["summary"] = true
        }
        return line
    }

    private func answer(_ agent: CustomAgent, prompt: String, round: Int?, summary: Bool) -> String? {
        guard turns.begin(agent.id, turn: token) else {
            lines.send(["agent": agent.id, "stopped": true])
            return nil
        }
        lines.send(tagged(["agent": agent.id, "start": true], round: round, summary: summary))
        let key = agent.memberKey(in: chat)
        var cancelling = false
        let stopping: () -> Bool = { [turns, token, link] in
            guard turns.isStopped(agent.id, turn: token) else {
                return false
            }
            if !cancelling {
                cancelling = true
                link.cancel(chat: key, dropQueued: true)
            }
            return true
        }
        do {
            let reply = try link.message(chat: key, text: prompt, remember: false, record: false, history: AgentGroups.history(history, for: agent.id), lane: lane(agent), onDelta: { [lines] delta in
                guard !stopping() else {
                    return
                }
                lines.send(["agent": agent.id, "delta": delta])
            }, onProgress: { [lines] progress in
                guard !stopping() else {
                    return
                }
                lines.send(["agent": agent.id, "progress": progress])
            })
            guard !turns.isStopped(agent.id, turn: token) else {
                lines.send(["agent": agent.id, "stopped": true])
                return nil
            }
            let text = reply.text.isEmpty ? "" : explain(reply.text)
            guard !SilentReplyFilter.isSilent(text) else {
                lines.send(tagged(["agent": agent.id, "silent": true], round: round, summary: summary))
                lock.lock()
                if !silent.contains(agent.id) {
                    silent.append(agent.id)
                }
                lock.unlock()
                return nil
            }
            let delivered = lines.send(tagged(["agent": agent.id, "reply": CoreL10n.diagnostic(text)], round: round, summary: summary))
            lock.lock()
            if !answered.contains(agent.id) {
                answered.append(agent.id)
            }
            if !delivered {
                undelivered.append((agent.name, text))
            }
            lock.unlock()
            let note = agent.name + GroupTurn.notePhrase + String(text.prefix(GroupTurn.answerLimit))
            for other in members where other.id != agent.id {
                lock.lock()
                notes.append((other.id, round, note))
                lock.unlock()
                link.addNote(note, for: other.memberKey(in: chat))
            }
            return text
        } catch AgentLinkError.cancelled {
            lines.send(["agent": agent.id, "stopped": true])
        } catch {
            if turns.isStopped(agent.id, turn: token) {
                lines.send(["agent": agent.id, "stopped": true])
            } else {
                lines.send(["agent": agent.id, "error": (error as? AgentLinkError)?.description ?? "\(error)"])
            }
        }
        return nil
    }

    static let notePhrase = " answered in the group: "
    static let answerLimit = 1_500
    static let listingLimit = 8_000
    static let textLimit = 2_000

    static func isGroupNote(_ note: String) -> Bool {
        return note.contains(notePhrase)
    }

    static func capped(_ text: String, _ limit: Int) -> String {
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    static func listing(_ answers: [(agent: CustomAgent, reply: String)]) -> String {
        var lines: [String] = []
        var total = 0
        for answer in answers {
            let line = "\(answer.agent.name): \(capped(answer.reply, answerLimit))"
            guard total + line.count <= listingLimit else {
                lines.append("…")
                break
            }
            total += line.count
            lines.append(line)
        }
        return lines.joined(separator: "\n\n")
    }

    static func discussPrompt(_ answers: [(agent: CustomAgent, reply: String)], for agent: CustomAgent) -> String {
        return "Here is what the others answered:\n\(listing(answers.filter { $0.agent.id != agent.id }))\n\nIf you disagree or have something important to add, answer briefly, otherwise reply \(SilentReplyFilter.token)."
    }

    static func summaryPrompt(_ answers: [(agent: CustomAgent, reply: String)], text: String) -> String {
        return "The user wrote: \(capped(text, textLimit))\n\nCombine these answers for the user in one short reply:\n\(listing(answers))"
    }
}

extension ClientServer {
    static let groupConcurrency = 4
    static let groupStagger: TimeInterval = 0.15
    static let groupCompactPrompt = AgentLink.compactPrompt + " This is a group chat: say who said what, naming the user and each agent."

    func handleGroupTurn(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        let paths = ["/v1/groups/message", "/v1/groups/cancel", "/v1/groups/reset", "/v1/groups/compact"]
        guard request.method == "POST", paths.contains(request.path) else {
            return false
        }
        guard let groups, let agents, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]) else {
            writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"group\": <group id>}"])
            return true
        }
        if request.path == "/v1/groups/cancel" {
            writer.respondJSON(status: 200, ["stopped": cancelGroupTurns(chat: chat, agent: object["agent"], agents: agents)])
            return true
        }
        if request.path == "/v1/groups/reset" {
            writer.respondJSON(status: 200, ["ok": true, "reset": hooks.link()?.resetGroupChat(chat) ?? 0])
            return true
        }
        guard let groupId = (object["group"] as? NSNumber)?.intValue else {
            writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"group\": <group id>}"])
            return true
        }
        guard let group = groups.group(groupId) else {
            writer.respondJSON(status: 404, ["error": "This group was removed."])
            return true
        }
        let all = agents.all
        let members = group.members.compactMap { id in all.first { $0.id == id } }
        switch request.path {
        case "/v1/groups/message":
            groupMessage(object, chat: chat, group: group, members: members, writer: writer)
        default:
            guard let link = hooks.link() else {
                writer.respondJSON(status: 503, ["error": "The agent isn't running. Start it in Dictator."])
                return true
            }
            guard let lead = members.first else {
                writer.respondJSON(status: 404, ["error": "This group was removed."])
                return true
            }
            do {
                let reply = try link.message(chat: lead.memberKey(in: chat), text: ClientServer.groupCompactPrompt, remember: false, record: false, history: AgentGroups.history(object["history"], for: lead.id))
                let summary = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !summary.isEmpty else {
                    writer.respondJSON(status: 502, ["error": "the agent returned an empty summary"])
                    return true
                }
                for member in members {
                    link.reset(chat: member.memberKey(in: chat))
                    _ = link.takeNotes(for: member.memberKey(in: chat))
                }
                journal.log("groups", "chat \(chat): compacted into \(summary.count) chars")
                writer.respondJSON(status: 200, ["summary": summary])
            } catch {
                writer.respondJSON(status: 502, ["error": (error as? AgentLinkError)?.description ?? "\(error)"])
            }
        }
        return true
    }

    func cancelGroupTurns(chat: String, agent reference: Any?, agents: CustomAgents) -> Int {
        var id: Int?
        if let reference, !(reference is NSNull) {
            guard let found = agents.find(reference)?.id ?? (reference as? NSNumber)?.intValue else {
                return 0
            }
            id = found
        }
        var stopped = groupTurns.stop(chat: chat, agents: id.map { [$0] } ?? [], all: id == nil)
        let link = hooks.link()
        for key in link?.busyKeys ?? [] where CustomAgents.groupChat(forSession: key) == chat && (id.map { key.hasPrefix("agent-\($0)-") } ?? true) {
            if link?.cancel(chat: key, dropQueued: true) == true {
                stopped += 1
            }
            agents.stopAsks(by: key)
        }
        return stopped
    }

    private func groupMessage(_ object: [String: Any], chat: String, group: AgentGroup, members: [CustomAgent], writer: SocketWriter) {
        if let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            hooks.noteTitle(chat, String(title.prefix(80)))
        }
        var text = (object["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var transcript: String?
        if object["audio"] is String || object["audio"] is [String: Any] {
            guard case let .success(found) = FileTransfer.payload(object["audio"], transfer: transfer), let audio = found else {
                writer.respondJSON(status: 400, ["error": "audio must be base64 or a transferred file"])
                return
            }
            switch hooks.transcribe(audio, object["languages"] as? [String] ?? []) {
            case let .success(value):
                transcript = value.text
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
                return
            }
            let spoken = transcript ?? ""
            guard !spoken.isEmpty else {
                writer.respondJSON(status: 422, ["error": "No speech was recognised in the voice message.", "transcript": ""])
                return
            }
            text = text.isEmpty ? spoken : "\(spoken)\n\n\(text)"
        }
        let words = ClientServer.guardWords(object["own"], typed: text, transcript: transcript)
        switch UploadStore.parse(object["files"], transfer: transfer) {
        case let .success(files) where !files.isEmpty:
            guard let uploads else {
                writer.respondJSON(status: 422, ["error": "This version of Dictator can't receive files."])
                return
            }
            let stored = files.map { uploads.add(name: $0.name, mimeType: $0.mimeType, data: $0.data) }
            let note = UploadStore.note(stored, briefs: MediaAnalyzer.briefs(stored))
            text = text.isEmpty ? note : "\(text)\n\n\(note)"
        case .success:
            break
        case let .failure(error):
            writer.respondJSON(status: 413, ["error": error.message])
            return
        }
        guard !text.isEmpty else {
            writer.respondJSON(status: 422, ["error": "expected a message: text, audio or files"])
            return
        }
        guard let link = hooks.link() else {
            var body: [String: Any] = ["error": "The agent isn't running. Start it in Dictator."]
            if let transcript {
                body["transcript"] = transcript
            }
            writer.respondJSON(status: 503, body)
            return
        }
        let to = (object["to"] as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue }
        let addressees = AgentGroups.addressees(members, text: text, to: to, replyTo: (object["reply_to"] as? NSNumber)?.intValue)
        let targets = members.filter { addressees.ids.contains($0.id) }
        journal.log("groups", "chat \(chat): group #\(group.id) message (\(text.count) chars) to \(targets.count) of \(members.count) agent(s)")
        writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
        let lines = GroupLines(writer)
        if let transcript {
            lines.send(["transcript": transcript])
        }
        let provider = LLMProviders.provider(id: hooks.modelInfo()["provider"] as? String ?? "")
        let message = text
        let turn = GroupTurn(chat: chat, link: link, lines: lines, members: members, history: object["history"], turns: groupTurns, lane: { [hooks] agent in hooks.lane(message, agent) }, explain: { LLMProviders.explain($0, provider: provider) })
        defer { turn.finish() }
        members.forEach { link.noteUserWords(chat: $0.memberKey(in: chat), words) }
        let first = turn.run(targets.map { ($0, $0.groupPrompt(text, members: members, named: addressees.named)) }, round: 1)
        var answers = first
        if group.discuss == true, first.count >= 2, !turn.isHalted {
            lines.send(["round": 2])
            first.forEach { turn.consumeNotes(for: $0.agent, from: [1]) }
            for listener in first {
                for speaker in first where speaker.agent.id != listener.agent.id {
                    link.handOff(from: speaker.agent.memberKey(in: chat), to: listener.agent.memberKey(in: chat))
                }
            }
            answers += turn.run(first.map { ($0.agent, GroupTurn.discussPrompt(first, for: $0.agent)) }, round: 2)
        }
        if group.summary == true, first.count >= 2, let lead = members.first, !turn.isHalted {
            turn.consumeNotes(for: lead, from: [1, 2])
            answers.forEach { link.handOff(from: $0.agent.memberKey(in: chat), to: lead.memberKey(in: chat)) }
            _ = turn.run([(lead, GroupTurn.summaryPrompt(answers, text: text))], round: nil, summary: true)
        }
        let answered = turn.answered
        var done: [String: Any] = ["done": true, "answered": answered, "silent": turn.silent.filter { !answered.contains($0) }]
        if turn.isHalted {
            done["stopped"] = true
        }
        lines.send(done)
        if lines.failed, !EvalChats.contains(chat), !turn.undelivered.isEmpty {
            journal.log("groups", "chat \(chat): Telegram left before \(turn.undelivered.count) repl\(turn.undelivered.count == 1 ? "y" : "ies"); they go to the chat when Telegram is back")
            for item in turn.undelivered {
                hooks.postReply(chat, "**\(item.name):** \(CoreL10n.diagnostic(item.text))")
            }
        }
    }
}
