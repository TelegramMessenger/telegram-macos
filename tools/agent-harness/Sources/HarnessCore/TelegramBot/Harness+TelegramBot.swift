import Foundation

extension ClientServer {
    public func localRequest(method: String, path: String, json: [String: Any], timeout: Int, onBody: @escaping (Data) -> Void) throws -> HTTPResponse {
        return try localRequest(method: method, path: path, json: json, timeout: timeout, finished: nil, onBody: onBody)
    }

    public func localRequest(method: String, path: String, json: [String: Any], timeout: Int, finished: (() -> Void)?, onBody: @escaping (Data) -> Void) throws -> HTTPResponse {
        var fds: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else {
            finished?()
            throw AgentLinkError.transport("socketpair() failed")
        }
        let server = fds[0]
        let client = fds[1]
        var on: Int32 = 1
        for fd in [server, client] {
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: json)
        } catch {
            close(server)
            close(client)
            finished?()
            throw error
        }
        let request = HTTPRequest(method: method, target: path, headers: [("Content-Type", "application/json"), ("Content-Length", String(body.count))], body: body)
        queue.async { [weak self] in
            defer { finished?() }
            ClientServer.limitWaits(server)
            self?.handle(request, writer: SocketWriter(fd: server))
            close(server)
        }
        defer { close(client) }
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        return try HTTPRequestReader(source: FileDescriptorSource(fd: client)).readResponse(streaming: onBody)
    }
}

public enum TelegramBotTurnEvent: Equatable {
    case delta(String)
    case activity(String)
    case tool(String)
}

public enum TelegramBotTurn {
    public static let replyWait = 900
    public static let lateReply = CoreL10n.tr("harness.TelegramBot.this.is.taking.a.while.the.answer.will") //TODOLANG
    public static let stopped = CoreL10n.tr("harness.TelegramBot.stopped") //TODOLANG

    public final class Reader {
        public private(set) var body = Data()
        private var parsed = 0
        private var tools: [String] = []

        public func takeTools() -> [String] {
            defer { tools = [] }
            return tools
        }

        public init() {}

        public func feed(_ chunk: Data) -> [String] {
            return read(chunk).compactMap { event in
                if case let .delta(text) = event {
                    return text
                }
                return nil
            }
        }

        public func read(_ chunk: Data) -> [TelegramBotTurnEvent] {
            body.append(chunk)
            var events: [TelegramBotTurnEvent] = []
            while let newline = body[parsed...].firstIndex(of: UInt8(ascii: "\n")) {
                let line = body.subdata(in: parsed ..< newline)
                parsed = newline + 1
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if let delta = object["delta"] as? String {
                    events.append(.delta(delta))
                } else if let progress = object["progress"] as? [String: Any] {
                    if progress["type"] as? String == "tool", let tool = progress["tool"] as? String, !tool.isEmpty {
                        tools.append(tool)
                    }
                    if let step = AgentAskProgress.line(progress) {
                        events.append(.activity(step))
                    }
                }
            }
            return events
        }
    }

    public static func request(_ text: String) -> [String: Any] {
        return request(TelegramBotRequest(text: text))
    }

    public static func request(_ request: TelegramBotRequest) -> [String: Any] {
        var json: [String: Any] = ["chat": request.chat ?? TelegramBotRunner.chat, "text": request.text, "stream": true, "title": TelegramBotRunner.title]
        if request.temporary {
            json["temporary"] = true
        }
        if let own = request.own {
            json["own"] = own
        }
        if !request.files.isEmpty {
            json["files"] = request.files.map { ["name": $0.name, "mime_type": $0.mimeType, "data": $0.data.base64EncodedString()] }
            if request.publicScope != nil || request.filesFromOthers {
                json["files_from"] = UploadStore.fromOthers
            }
        }
        if let audio = request.audio {
            json["audio"] = audio.base64EncodedString()
            json["languages"] = request.languages
        }
        return json
    }

    public static let outsideReason = "the message replied to in a guest mention"

    public static func prepare(_ guardian: InjectionGuard, for request: TelegramBotRequest) {
        let key = request.chat ?? TelegramBotRunner.chat
        if request.fresh {
            guardian.reset(key)
        }
        if let outside = request.outside {
            guardian.noteOutside(key, privateData: request.outsidePrivate, text: outside, because: outsideReason)
        }
        if request.restricted {
            guardian.restrict(key)
        }
        if request.command {
            guardian.beginCommand(key)
        }
        if let scope = request.publicScope {
            guardian.beginScope(key, chat: scope.chat, digests: Set(scope.digests))
        }
    }

    public static func outcome(status: Int, lines: [[String: Any]]) -> Result<String, HarnessFailure> {
        guard status == 200 else {
            return .failure(HarnessFailure(lines.last?["error"] as? String ?? CoreL10n.tr("harness.TelegramBot.dictator.couldn.t.take.the.message.http", CoreL10n.argument(status)))) //TODOLANG
        }
        for line in lines.reversed() {
            if let reply = line["reply"] as? String {
                return .success(reply)
            }
            if let error = line["error"] as? String {
                return .failure(HarnessFailure(error))
            }
            if line["stopped"] as? Bool == true {
                return .failure(HarnessFailure(stopped))
            }
        }
        return .failure(HarnessFailure(lateReply))
    }

    public static func lines(_ data: Data) -> [[String: Any]] {
        return data.split(separator: UInt8(ascii: "\n")).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
    }
}

extension Harness {
    func makeTelegramBot() -> TelegramBotRunner {
        let bot = TelegramBotRunner(secrets: KeychainTelegramBotSecrets(store: secrets), transport: URLSessionTelegramBotTransport(), url: paths.root.appendingPathComponent("telegram-bot.json"), journal: journal)
        bot.serverlessConsent = TelegramBotServerlessConsent(url: paths.root.appendingPathComponent(TelegramBotServerlessConsent.fileName), journal: journal)
        TelegramBotLanguages.refreshKeyboards()
        bot.ask = { [weak self] request, onEvent in
            self?.askFromTelegramBot(request, onEvent: onEvent) ?? .failure(HarnessFailure(CoreL10n.message("harness.TelegramBot.dictator.is.shutting.down"))) //TODOLANG
        }
        bot.stopTurn = { [weak self, weak bot] in
            guard let self else { return }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            let upcoming = bot?.upcomingChat
            var keys = TelegramBotRunner.chats.union(bot?.turnChat.map { [$0] } ?? [])
            if let upcoming {
                keys.insert(upcoming)
            }
            for key in keys {
                _ = link?.cancel(chat: key, dropQueued: true, upcoming: key == upcoming)
            }
        }
        bot.exposed = { [weak self] key in
            guard let exposure = self?.injectionGuard.exposure(key) else { return false }
            return exposure.readPrivate || exposure.tainted
        }
        bot.scopeHeld = { [weak self] key in
            self?.injectionGuard.scopeHeld(key) ?? false
        }
        bot.complete = { [weak self] system, user in
            guard let proxy = self?.currentProxy else {
                return .failure(HarnessFailure("the agent isn't running", retryable: true))
            }
            return proxy.quickCompletion(system: system, user: user, maxTokens: TelegramBotGuestHost.maxTokens, timeout: TelegramBotGuestHost.timeout, effort: "low")
        }
        bot.readChat = { [weak self] chat in
            guard let self else {
                return .failure(HarnessFailure(CoreL10n.message("harness.TelegramBot.dictator.is.shutting.down"))) //TODOLANG
            }
            if self.isLockdown, !LockdownPolicy.allows(service: "telegram", tool: "read_messages") {
                return .failure(HarnessFailure(LockdownPolicy.refusal(service: "telegram", tool: "read_messages")))
            }
            guard let params = try? JSONSerialization.data(withJSONObject: ["chat": chat, "audience": "public", "limit": TelegramBotGuestHost.historyLimit]) else {
                return .failure(HarnessFailure("could not encode the request"))
            }
            switch self.broker.call(action: "read_messages", paramsJSON: params, account: TelegramBotRunner.chat) {
            case let .success(data):
                return .success(data)
            case let .failure(message):
                return .failure(HarnessFailure(message))
            }
        }
        bot.guestWeb = { [weak self] session, links, open, search, fallback in
            guard let self, let web = self.currentProxy?.tools.handler("web") else {
                return TelegramBotGuestWebResult()
            }
            let gatherer = TelegramBotGuestWeb(guardian: self.injectionGuard) { [weak self] tool, arguments in
                guard let self else {
                    return .fail("Dictator is shutting down")
                }
                if self.isLockdown, !LockdownPolicy.allows(service: "web", tool: tool) {
                    return .fail(LockdownPolicy.refusal(service: "web", tool: tool))
                }
                guard let body = try? JSONSerialization.data(withJSONObject: arguments) else {
                    return .fail("could not encode the request")
                }
                return web.call(tool, body: body)
            }
            return gatherer.gather(session: session, links: links, open: open, search: search, fallback: fallback)
        }
        bot.trackCommand = { [weak self] title, request, source, chat, session, stop in
            self?.tasks?.track(title: title, prompt: request, chat: chat, source: source, session: session, stop: stop).id
        }
        bot.commandProgress = { [weak self] task, step in
            self?.tasks?.noteTracked(task, step: step)
        }
        bot.finishCommand = { [weak self] task, result, failed in
            self?.tasks?.finishTracked(task, result: result, failed: failed)
        }
        bot.stopChat = { [weak self] key in
            guard let self else { return }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            _ = link?.cancel(chat: key, dropQueued: true, upcoming: false)
        }
        bot.sendToChat = { [weak self] chat, text in
            self?.sendFromTelegramBot(chat: chat, text: text) ?? .failure(HarnessFailure(CoreL10n.message("harness.TelegramBot.dictator.is.shutting.down"))) //TODOLANG
        }
        tasks.divert = { [weak bot] chat, text in
            guard TelegramBotRunner.isBotChat(chat) else { return false }
            bot?.deliver(text)
            return true
        }
        tasks.divertDelivery = { [weak bot] params in
            guard let chat = params["chat"] as? String, TelegramBotRunner.isBotChat(chat) else { return false }
            bot?.deliver(params: params)
            return true
        }
        return bot
    }

    func sendFromTelegramBot(chat: String, text: String) -> Result<Void, HarnessFailure> {
        if isLockdown, !LockdownPolicy.allows(service: "telegram", tool: "send_message") {
            return .failure(HarnessFailure(LockdownPolicy.refusal(service: "telegram", tool: "send_message")))
        }
        guard let params = try? JSONSerialization.data(withJSONObject: TelegramBotRunner.sendParameters(chat: chat, text: text)) else {
            return .failure(HarnessFailure(CoreL10n.message("harness.TelegramBot.dictator.is.shutting.down"))) //TODOLANG
        }
        switch broker.call(action: "send_message", paramsJSON: params, account: TelegramBotRunner.chat) {
        case .success:
            journal.log("telegram-bot", "sent an answer to a group chat as the owner")
            return .success(())
        case let .failure(message):
            journal.log("telegram-bot", "couldn't send an answer to a group chat: \(message)")
            return .failure(HarnessFailure(message))
        }
    }

    func botDelivery(_ telegram: @escaping ([String: Any]) -> Bool) -> ([String: Any]) -> Bool {
        return { [weak self] params in
            guard let chat = params["chat"] as? String, TelegramBotRunner.isBotChat(chat) else {
                return telegram(params)
            }
            self?.telegramBot?.deliver(params: params)
            return true
        }
    }

    func askFromTelegramBot(_ request: TelegramBotRequest, onEvent: @escaping (TelegramBotTurnEvent) -> Void) -> Result<String, HarnessFailure> {
        guard let server = primaryClientServer else {
            return .failure(HarnessFailure(CoreL10n.message("harness.TelegramBot.dictator.isn.t.ready.to.take.messages.yet"))) //TODOLANG
        }
        if request.fresh {
            let key = request.chat ?? TelegramBotRunner.chat
            stateLock.lock()
            let link = currentLink
            stateLock.unlock()
            link?.reset(chat: key)
        }
        TelegramBotTurn.prepare(injectionGuard, for: request)
        let key = request.chat ?? TelegramBotRunner.chat
        let finished: (() -> Void)? = request.publicScope == nil && !TelegramBotRunner.isSingleUse(key) ? nil : { [weak self] in
            guard let self else { return }
            if request.publicScope != nil {
                self.injectionGuard.endScope(key)
            }
            if TelegramBotRunner.isSingleUse(key) {
                self.stateLock.lock()
                let link = self.currentLink
                self.stateLock.unlock()
                link?.discard(chat: key)
            }
        }
        let reader = TelegramBotTurn.Reader()
        do {
            let response = try server.localRequest(method: "POST", path: "/v1/message", json: TelegramBotTurn.request(request), timeout: TelegramBotTurn.replyWait, finished: finished) { chunk in
                reader.read(chunk).forEach(onEvent)
                reader.takeTools().forEach { onEvent(.tool($0)) }
            }
            let body = response.body.isEmpty ? reader.body : response.body
            return TelegramBotTurn.outcome(status: response.status, lines: TelegramBotTurn.lines(body))
        } catch {
            journal.log("telegram-bot", "the answer is late or the request broke (\(error)); it is posted here when it comes")
            return .failure(HarnessFailure(TelegramBotTurn.lateReply))
        }
    }
}
