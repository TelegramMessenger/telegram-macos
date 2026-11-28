import Foundation

public final class LiveTurn {
    public enum State: String {
        case queued
        case running
        case done
        case failed
        case stopped
        case saved
    }

    public enum Delivery: String {
        case stream
        case attach
        case message
        case none
    }

    public static let maxEvents = 2000
    public static let maxText = 400_000
    public static let hangupCheck: TimeInterval = 5

    public let id: String
    public let chat: String
    public let key: String
    public let clientTurn: String?
    public let started: Date
    private let lock = NSCondition()
    private let writeLock = NSLock()
    private var stateValue: State = .running
    private var position: Int?
    private var events: [[String: Any]] = []
    private var eventSeqs: [Int] = []
    private var emittedEvents = 0
    private var text = ""
    private var final: [String: Any]?
    private var finishedAt: Date?
    private var deliveryValue: Delivery?
    private var stream: SocketWriter?
    private var listeners: [SocketWriter] = []
    private let now: () -> Date

    init(id: String, chat: String, key: String, clientTurn: String?, started: Date, stream: SocketWriter?, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.id = id
        self.chat = chat
        self.key = key
        self.clientTurn = clientTurn
        self.started = started
        self.stream = stream
    }

    public var state: State {
        lock.lock()
        defer { lock.unlock() }
        return stateValue
    }

    public var delivery: Delivery? {
        lock.lock()
        defer { lock.unlock() }
        return deliveryValue
    }

    var finished: Date? {
        lock.lock()
        defer { lock.unlock() }
        return finishedAt
    }

    public var header: [String: Any] {
        var line: [String: Any] = ["turn": id]
        if let clientTurn {
            line["client_turn"] = clientTurn
        }
        return line
    }

    public var json: [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        var object: [String: Any] = ["turn": id, "chat": chat, "state": stateValue.rawValue, "started": Int(started.timeIntervalSince1970)]
        if let clientTurn {
            object["client_turn"] = clientTurn
        }
        if let position, stateValue == .queued {
            object["position"] = position
        }
        if let finishedAt {
            object["ended"] = Int(finishedAt.timeIntervalSince1970)
        }
        if let deliveryValue {
            object["delivered"] = deliveryValue.rawValue
        }
        return object
    }

    var storedEvents: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    public func emit(_ line: [String: Any]) {
        writeLock.lock()
        defer { writeLock.unlock() }
        lock.lock()
        guard final == nil else {
            lock.unlock()
            return
        }
        if let delta = line["delta"] as? String {
            if text.utf8.count < LiveTurn.maxText {
                text += delta
            }
        } else if line["queued"] as? Bool == true {
            stateValue = .queued
            position = (line["position"] as? NSNumber)?.intValue
        } else if line["started"] as? Bool == true {
            stateValue = .running
            position = nil
        } else if line["turn"] == nil {
            emittedEvents += 1
            if let progress = line["progress"] as? [String: Any], progress["type"] as? String == "tool_progress", let id = progress["id"] as? String, let last = events.last?["progress"] as? [String: Any], last["type"] as? String == "tool_progress", last["id"] as? String == id {
                events[events.count - 1] = line
                eventSeqs[eventSeqs.count - 1] = emittedEvents
            } else {
                events.append(line)
                eventSeqs.append(emittedEvents)
            }
            if events.count > LiveTurn.maxEvents {
                let extra = events.count - LiveTurn.maxEvents
                events.removeFirst(extra)
                eventSeqs.removeFirst(extra)
            }
        }
        var targets = listeners
        if let stream, !stream.failed {
            targets.insert(stream, at: 0)
        }
        lock.unlock()
        guard !targets.isEmpty else {
            return
        }
        var data = (try? JSONSerialization.data(withJSONObject: line)) ?? Data("{}".utf8)
        data.append(10)
        for target in targets {
            target.write(data)
        }
        let failed = targets.filter(\.failed)
        guard !failed.isEmpty else {
            return
        }
        lock.lock()
        listeners.removeAll { listener in failed.contains { $0 === listener } }
        lock.unlock()
    }

    @discardableResult
    public func finish(_ line: [String: Any], state: State) -> Delivery {
        writeLock.lock()
        defer { writeLock.unlock() }
        lock.lock()
        defer {
            lock.broadcast()
            lock.unlock()
        }
        if let deliveryValue, final != nil {
            return deliveryValue
        }
        final = line
        stateValue = state
        finishedAt = now()
        position = nil
        var delivery = Delivery.none
        if let stream, !stream.failed {
            stream.writeLine(line)
            if !stream.failed {
                delivery = .stream
            }
        }
        for listener in listeners {
            if delivery == .stream {
                listener.writeLine(["delivered": Delivery.stream.rawValue])
            } else {
                listener.writeLine(line)
                if !listener.failed {
                    delivery = .attach
                }
            }
        }
        listeners = []
        stream = nil
        deliveryValue = delivery
        return delivery
    }

    func compact() {
        lock.lock()
        defer { lock.unlock() }
        events = []
        text = ""
    }

    public func markPosted() {
        lock.lock()
        defer { lock.unlock() }
        deliveryValue = .message
    }

    static func skip(_ text: String, bytes: Int) -> String {
        guard bytes > 0 else {
            return text
        }
        let utf8 = Array(text.utf8)
        guard bytes < utf8.count else {
            return ""
        }
        return String(decoding: utf8[bytes...], as: UTF8.self)
    }

    public func attach(_ writer: SocketWriter, afterText: Int = 0, afterEvents: Int = 0, timeout: TimeInterval = TimeInterval(BackgroundTasks.timeout), hangupCheck: TimeInterval = LiveTurn.hangupCheck) {
        lock.lock()
        var meta = header
        meta["state"] = stateValue.rawValue
        if let position, stateValue == .queued {
            meta["position"] = position
        }
        writer.writeLine(meta)
        for (event, seq) in zip(events, eventSeqs) where seq > afterEvents {
            writer.writeLine(event)
        }
        let rest = LiveTurn.skip(text, bytes: afterText)
        if !rest.isEmpty {
            writer.writeLine(["delta": rest])
        }
        if stateValue == .queued {
            writer.writeLine(["queued": true, "position": position ?? 1])
        }
        if let final {
            if deliveryValue == .message {
                writer.writeLine(["delivered": Delivery.message.rawValue])
            } else {
                writer.writeLine(final)
            }
            lock.unlock()
            return
        }
        guard !writer.failed else {
            lock.unlock()
            return
        }
        listeners.append(writer)
        let deadline = Date().addingTimeInterval(timeout)
        while final == nil, !writer.failed, listeners.contains(where: { $0 === writer }), Date() < deadline {
            if !lock.wait(until: min(deadline, Date().addingTimeInterval(hangupCheck))), writer.peerClosed {
                break
            }
        }
        listeners.removeAll { $0 === writer }
        lock.unlock()
    }
}

public final class LiveTurns {
    public static let kept: TimeInterval = 15 * 60
    public static let remembered: TimeInterval = 24 * 60 * 60

    private let lock = NSLock()
    private var turns: [String: LiveTurn] = [:]
    private var order: [String] = []
    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public func begin(chat: String, key: String, clientTurn: String?, stream: SocketWriter?) -> LiveTurn {
        let turn = LiveTurn(id: UUID().uuidString.lowercased(), chat: chat, key: key, clientTurn: clientTurn.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }, started: now(), stream: stream, now: now)
        lock.lock()
        pruneLocked()
        turns[turn.id] = turn
        order.append(turn.id)
        lock.unlock()
        return turn
    }

    public func turn(_ id: String) -> LiveTurn? {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked()
        return turns[id]
    }

    public func turns(chat: String?) -> [LiveTurn] {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked()
        return order.compactMap { turns[$0] }.filter { chat == nil || $0.chat == chat }
    }

    private func pruneLocked() {
        let compacted = now().addingTimeInterval(-LiveTurns.kept)
        let cutoff = now().addingTimeInterval(-LiveTurns.remembered)
        for id in order {
            if let turn = turns[id], let ended = turn.finished, ended < compacted {
                turn.compact()
            }
        }
        let expired = order.filter { id in
            guard let ended = turns[id]?.finished else {
                return false
            }
            return ended < cutoff
        }
        guard !expired.isEmpty else {
            return
        }
        for id in expired {
            turns[id] = nil
        }
        order.removeAll { turns[$0] == nil }
    }
}
