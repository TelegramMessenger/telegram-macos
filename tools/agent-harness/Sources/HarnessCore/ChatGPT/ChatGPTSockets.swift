import Foundation

public final class ChatGPTSockets {
    public static let maximumAge: TimeInterval = 50 * 60
    public static let idleLimit: TimeInterval = 10 * 60
    public static let connectTimeout: TimeInterval = 6
    public static let pauseAfterFailure: TimeInterval = 10 * 60
    public static let maximumOpen = 4
    public static let firstEventTimeout: TimeInterval = 20
    public static let warmInterval: TimeInterval = 25
    public static let warmOnMessage = 3
    public static let warmWhileIdle = 2
    public static let rejectionsBeforePause = 3
    public static let warmAfterActivity: TimeInterval = 4 * 3600
    public static let backgroundFailuresBeforeRest = 3

    private let lock = NSLock()
    private var idle: [(socket: ResponsesSocket, used: Date)] = []
    private var busy = 0
    private var connecting = 0
    private var pausedUntil: Date?
    private var rejections = 0
    private var stopped = false
    private var lastActivity = Date()
    private var backgroundFailures = 0
    private var lastBackgroundFailure = Date.distantPast
    public static let restAfterFailures: TimeInterval = 5 * 60
    private var warmTimer: DispatchSourceTimer?
    private let journal: Journal?

    public init(journal: Journal?) {
        self.journal = journal
    }

    public var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pausedLocked
    }

    private var pausedLocked: Bool {
        return pausedUntil.map { Date() < $0 } ?? false
    }

    private func evictLocked(token: String) -> [ResponsesSocket] {
        let now = Date()
        var stale: [ResponsesSocket] = []
        idle.removeAll { entry in
            let old = now.timeIntervalSince(entry.socket.opened) > ChatGPTSockets.maximumAge || now.timeIntervalSince(entry.used) > ChatGPTSockets.idleLimit || entry.socket.token != token || !entry.socket.isOpen
            if old {
                stale.append(entry.socket)
            }
            return old
        }
        return stale
    }

    public static let reusedFirstEventTimeout: TimeInterval = 8

    public func noteActivity() {
        lock.lock()
        lastActivity = Date()
        backgroundFailures = 0
        lock.unlock()
    }

    var isResting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return Date().timeIntervalSince(lastActivity) > ChatGPTSockets.warmAfterActivity || (backgroundFailures >= ChatGPTSockets.backgroundFailuresBeforeRest && Date().timeIntervalSince(lastBackgroundFailure) < ChatGPTSockets.restAfterFailures)
    }

    public func checkout(base: String, token: String, fresh: Bool = false) -> ResponsesSocket? {
        noteActivity()
        lock.lock()
        if pausedLocked || stopped {
            lock.unlock()
            return nil
        }
        let stale = evictLocked(token: token)
        if !fresh, let reused = idle.popLast() {
            busy += 1
            lock.unlock()
            stale.forEach { $0.close() }
            return reused.socket
        }
        guard busy + connecting + idle.count < ChatGPTSockets.maximumOpen else {
            lock.unlock()
            stale.forEach { $0.close() }
            return nil
        }
        connecting += 1
        lock.unlock()
        stale.forEach { $0.close() }
        let socket = open(base: base, token: token, pausesOnFailure: true)
        lock.lock()
        connecting -= 1
        if socket != nil {
            busy += 1
        }
        lock.unlock()
        return socket
    }

    public func checkin(_ socket: ResponsesSocket, reusable: Bool) {
        lock.lock()
        busy = max(0, busy - 1)
        if reusable, !stopped, !socket.broken, idle.count < ChatGPTSockets.maximumOpen {
            socket.served += 1
            idle.append((socket, Date()))
            lock.unlock()
            return
        }
        lock.unlock()
        socket.close()
    }

    public func prewarm(base: String, token: String, count: Int = 1) {
        lock.lock()
        if pausedLocked || stopped {
            lock.unlock()
            return
        }
        let stale = evictLocked(token: token)
        let needed = max(0, min(count - idle.count - connecting, ChatGPTSockets.maximumOpen - busy - connecting - idle.count))
        connecting += needed
        lock.unlock()
        stale.forEach { $0.close() }
        for _ in 0 ..< needed {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                let socket = self.open(base: base, token: token, pausesOnFailure: false)
                self.lock.lock()
                self.connecting -= 1
                self.backgroundFailures = socket == nil ? self.backgroundFailures + 1 : 0
                if socket == nil {
                    self.lastBackgroundFailure = Date()
                }
                let keep = socket != nil && !self.stopped
                if keep, let socket {
                    self.idle.append((socket, Date()))
                }
                self.lock.unlock()
                if !keep {
                    socket?.close()
                }
            }
        }
    }

    public func noteRejection(_ reason: String) {
        lock.lock()
        rejections += 1
        let pausing = rejections >= ChatGPTSockets.rejectionsBeforePause
        if pausing {
            rejections = 0
        }
        lock.unlock()
        if pausing {
            pause("ChatGPT refused \(ChatGPTSockets.rejectionsBeforePause) requests in a row before any answer (\(reason.prefix(160)))")
        }
    }

    public func noteSuccess() {
        lock.lock()
        rejections = 0
        lock.unlock()
    }

    public func pause(_ reason: String, for duration: TimeInterval = ChatGPTSockets.pauseAfterFailure) {
        lock.lock()
        let already = pausedLocked
        let closing = holdLocked(duration)
        lock.unlock()
        closing.forEach { $0.close() }
        if !already {
            announce(reason, duration)
        }
    }

    private func holdLocked(_ duration: TimeInterval) -> [ResponsesSocket] {
        let until = Date().addingTimeInterval(duration)
        pausedUntil = max(pausedUntil ?? until, until)
        let closing = idle.map(\.socket)
        idle.removeAll()
        return closing
    }

    private func announce(_ reason: String, _ duration: TimeInterval) {
        journal?.log("llm", "ChatGPT WebSocket: \(reason); using HTTP for \(duration < 120 ? "\(Int(duration)) seconds" : "\(Int(duration / 60)) minutes")")
    }

    public static let connectPauses: [TimeInterval] = [30, 120]
    public static let connectFailureMemory: TimeInterval = 1800
    private var connectFailures = 0
    private var lastConnectFailure: Date?
    var connectFailureMemory = ChatGPTSockets.connectFailureMemory

    private func pauseAfterFailedConnect(_ failure: String) {
        lock.lock()
        guard !pausedLocked else {
            lock.unlock()
            return
        }
        let now = Date()
        if let last = lastConnectFailure, now.timeIntervalSince(last) > connectFailureMemory {
            connectFailures = 0
        }
        lastConnectFailure = now
        connectFailures += 1
        let duration = connectFailures <= ChatGPTSockets.connectPauses.count ? ChatGPTSockets.connectPauses[connectFailures - 1] : ChatGPTSockets.pauseAfterFailure
        let closing = holdLocked(duration)
        lock.unlock()
        closing.forEach { $0.close() }
        announce("couldn't connect (\(failure))", duration)
    }

    var pauseLeft: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return max(0, pausedUntil?.timeIntervalSinceNow ?? 0)
    }

    func endPause() {
        lock.lock()
        pausedUntil = nil
        lock.unlock()
    }

    public func closeAll() {
        lock.lock()
        stopped = true
        let closing = idle.map(\.socket)
        idle.removeAll()
        warmTimer?.cancel()
        warmTimer = nil
        lock.unlock()
        closing.forEach { $0.close() }
    }

    public func keepWarm(interval: TimeInterval = ChatGPTSockets.warmInterval, active: @escaping () -> (base: String, token: String, model: String)?) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            guard let self, !self.isResting, let target = active() else { return }
            self.warm(base: target.base, token: target.token, model: target.model)
        }
        lock.lock()
        warmTimer?.cancel()
        warmTimer = stopped ? nil : timer
        lock.unlock()
        if !stopped {
            timer.resume()
        }
    }

    func warm(base: String, token: String, model: String) {
        lock.lock()
        if pausedLocked || stopped {
            lock.unlock()
            return
        }
        let stale = evictLocked(token: token)
        let oldest = idle.indices.min { idle[$0].used < idle[$1].used }
        let socket = oldest.map { idle.remove(at: $0).socket }
        if socket != nil {
            busy += 1
        }
        lock.unlock()
        stale.forEach { $0.close() }
        if let socket {
            let request: [String: Any] = ["model": model, "instructions": "Reply OK.", "input": [["type": "message", "role": "user", "content": [["type": "input_text", "text": "ok"]]]], "store": false, "stream": true, "generate": false]
            var unexpected: String?
            let result = socket.stream(request, firstEventTimeout: 10, idleTimeout: 10, shouldStop: { false }) { _, type in
                if type.hasPrefix("response.output") || type == "error" || type == "response.failed" {
                    unexpected = unexpected ?? type
                }
            }
            if let unexpected {
                checkin(socket, reusable: false)
                pause("the request that keeps a connection warm got \(unexpected) back")
                return
            }
            checkin(socket, reusable: result.end == .completed)
        }
        prewarm(base: base, token: token, count: ChatGPTSockets.warmWhileIdle)
    }

    private func open(base: String, token: String, pausesOnFailure: Bool) -> ResponsesSocket? {
        guard let socket = ResponsesSocket(base: base, token: token, conversation: nil) else {
            return nil
        }
        socket.token = token
        if let failure = socket.connect(timeout: ChatGPTSockets.connectTimeout) {
            socket.close()
            if pausesOnFailure {
                pauseAfterFailedConnect(failure)
            }
            return nil
        }
        lock.lock()
        connectFailures = 0
        lock.unlock()
        return socket
    }
}

extension ProxyServer {
    enum SocketOutcome {
        case answered
        case retry(String)
        case fallback
    }

    func streamOverChatGPTSocket(base: String, token: String, request: [String: Any], writer: SocketWriter, translator: ResponsesStreamTranslator, started: Date) -> Bool {
        guard let socket = chatGPTSockets.checkout(base: base, token: token) else {
            return false
        }
        switch streamOverSocket(socket, request: request, writer: writer, translator: translator, started: started, firstEventTimeout: socket.served > 0 ? ChatGPTSockets.reusedFirstEventTimeout : ChatGPTSockets.firstEventTimeout) {
        case .answered:
            return true
        case .fallback:
            return false
        case let .retry(reason):
            guard let fresh = chatGPTSockets.checkout(base: base, token: token, fresh: true) else {
                return false
            }
            switch streamOverSocket(fresh, request: request, writer: writer, translator: translator, started: started) {
            case .answered:
                return true
            case .fallback:
                return false
            case let .retry(again):
                chatGPTSockets.pause("a fresh connection failed too (\(again.prefix(120)); before: \(reason.prefix(80)))")
                return false
            }
        }
    }

    func streamOverSocket(_ socket: ResponsesSocket, request: [String: Any], writer: SocketWriter, translator: ResponsesStreamTranslator, started: Date, firstEventTimeout: TimeInterval = ChatGPTSockets.firstEventTimeout) -> SocketOutcome {
        var request = request
        request["stream"] = true
        var startedOutput = false
        var capped = false
        let retriable = firstEventTimeout < ChatGPTSockets.firstEventTimeout
        let streamed = socket.stream(request, firstEventTimeout: firstEventTimeout, idleTimeout: ProxyServer.chatGPTIdleTimeout, reused: retriable, shouldStop: { writer.peerClosed || capped }) { raw, _ in
            if !startedOutput {
                startedOutput = true
                translator.head(status: 200)
            }
            ProxyServer.emit(translator.feed(Data("data: ".utf8) + raw + Data("\n\n".utf8)), writer: writer)
            if translator.capped {
                capped = true
            }
        }
        let conversation = request["prompt_cache_key"] as? String
        switch streamed.end {
        case let .rejected(reason):
            chatGPTSockets.checkin(socket, reusable: false)
            chatGPTSockets.noteRejection(reason)
            return .fallback
        case let .failedBeforeOutput(reason):
            chatGPTSockets.checkin(socket, reusable: false)
            return .retry(reason)
        case let .timedOut(reason):
            chatGPTSockets.checkin(socket, reusable: false)
            if retriable {
                return .retry(reason)
            }
            log("ChatGPT WebSocket: \(reason); asking again over HTTP")
            return .fallback
        case .sendTimedOut:
            chatGPTSockets.checkin(socket, reusable: false)
            if retriable {
                return .retry("sending on a reused connection took too long")
            }
            log("ChatGPT WebSocket: sending the request took too long; asking again over HTTP")
            return .fallback
        case .stopped where capped:
            chatGPTSockets.checkin(socket, reusable: false)
            ProxyServer.emit(translator.finish(), writer: writer)
        case .stopped:
            chatGPTSockets.checkin(socket, reusable: false)
            log("← the agent hung up during a ChatGPT answer over WebSocket")
            return .answered
        case let .broken(reason):
            chatGPTSockets.checkin(socket, reusable: false)
            conversation.map { chatGPTGiveUps.record($0) }
            ProxyServer.emit(translator.finish(transportError: reason), writer: writer)
        case .failed:
            chatGPTSockets.checkin(socket, reusable: false)
            ProxyServer.emit(translator.finish(), writer: writer)
        case .completed:
            chatGPTSockets.checkin(socket, reusable: true)
            chatGPTSockets.noteSuccess()
            ProxyServer.emit(translator.finish(), writer: writer)
        }
        let result = UpstreamFetcher.Result(status: 200, bytes: streamed.bytes, error: nil, firstByte: streamed.firstEvent)
        log("← ChatGPT \(streamed.end == .completed ? "200" : "error") \(streamed.bytes) bytes in \(String(format: "%.1f", Date().timeIntervalSince(started)))s, \(translator.streaming ? "streamed" : "not streamed") over WebSocket\(ProxyServer.timing(result, translator))")
        return .answered
    }

    static func emit(_ emissions: [ResponsesStreamTranslator.Emission], writer: SocketWriter) {
        for emission in emissions {
            switch emission {
            case .start:
                writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache")], contentLength: nil)
            case let .chunk(data):
                writer.write(data)
            case let .respond(status, body):
                writer.writeHead(status: status, headers: [("Content-Type", "application/json")], contentLength: body.count)
                writer.write(body)
            }
        }
    }
}
