import Foundation

public struct TelegramBotAsk: Equatable {
    public var kind: String
    public var title: String
    public var text: String
    public var action: String

    public init(kind: String, title: String, text: String, action: String) {
        self.kind = kind
        self.title = title
        self.text = text
        self.action = action
    }
}

public struct TelegramBotCallback: Equatable {
    public var id: String
    public var from: Int64
    public var chat: Int64?
    public var message: Int64?
    public var ephemeral: Int64?
    public var inlineMessage: String?
    public var data: String

    init?(_ update: [String: Any]) {
        guard let query = update["callback_query"] as? [String: Any], let id = query["id"] as? String, let from = ((query["from"] as? [String: Any])?["id"] as? NSNumber)?.int64Value else {
            return nil
        }
        let message = query["message"] as? [String: Any]
        self.id = id
        self.from = from
        chat = ((message?["chat"] as? [String: Any])?["id"] as? NSNumber)?.int64Value
        self.message = (message?["message_id"] as? NSNumber)?.int64Value
        ephemeral = (message?["ephemeral_message_id"] as? NSNumber)?.int64Value
        inlineMessage = (query["inline_message_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        data = query["data"] as? String ?? ""
    }
}

public enum TelegramBotConfirm {
    public static let timeout: TimeInterval = 170
    public static let keep: TimeInterval = 600
    public static let earlyLimit = 256
    public static let remoteKinds: Set<String> = ["send_message", "edit_message", "send_file", "gmail-send", "macfile"]
    public static let footer = CoreL10n.tr("telegramBotConfirm.answer.here.or.on.the.mac.the.first") //TODOLANG
    public static let cancel = CoreL10n.tr("telegramBotConfirm.cancel") //TODOLANG
    public static let expiredAnswer = CoreL10n.tr("telegramBotConfirm.this.request.isn.t.waiting.any.more") //TODOLANG

    public enum Outcome: Equatable {
        case approvedHere
        case declinedHere
        case approvedOnMac
        case declinedOnMac
        case expired

        var line: String {
            switch self {
            case .approvedHere: return CoreL10n.tr("telegramBotConfirm.approved.here") //TODOLANG
            case .declinedHere: return CoreL10n.tr("telegramBotConfirm.declined.here") //TODOLANG
            case .approvedOnMac: return CoreL10n.tr("telegramBotConfirm.approved.on.the.mac") //TODOLANG
            case .declinedOnMac: return CoreL10n.tr("telegramBotConfirm.declined.on.the.mac") //TODOLANG
            case .expired: return CoreL10n.tr("telegramBotConfirm.no.answer.in.time.nothing.was.done") //TODOLANG
            }
        }

        var isOnMac: Bool {
            return self == .approvedOnMac || self == .declinedOnMac
        }

        func yields(to report: Outcome) -> Bool {
            return !isOnMac && self != report
        }
    }

    public static func allowsRemote(_ kind: String) -> Bool {
        return remoteKinds.contains(kind)
    }

    public static func token() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0 ... 255)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func parse(_ data: String) -> (token: String, approve: Bool)? {
        let parts = data.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "y" || parts[0] == "n", parts[1].count == 32, parts[1].allSatisfy(\.isHexDigit) else {
            return nil
        }
        return (String(parts[1]), parts[0] == "y")
    }

    static func body(_ ask: TelegramBotAsk, last: String) -> TelegramBotFormatted {
        var out = TelegramBotTextBuilder()
        out.append("🔐 ")
        let start = out.length
        out.append(String(ask.title.prefix(200)))
        out.mark("bold", from: start)
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            out.append("\n")
            let quote = out.length
            out.append(String(text.prefix(3000)))
            out.mark(text.count > 600 ? "expandable_blockquote" : "blockquote", from: quote)
        }
        out.append("\n\n" + last)
        return out.formatted
    }

    static func keyboard(_ ask: TelegramBotAsk, token: String) -> [String: Any] {
        let action = ask.action.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["inline_keyboard": [[
            ["text": "✅ " + String((action.isEmpty ? CoreL10n.tr("telegramBotConfirm.allow") : action).prefix(40)), "callback_data": "y:" + token, "style": "success"], //TODOLANG
            ["text": cancel, "callback_data": "n:" + token, "style": "danger"],
        ]]]
    }
}

public final class TelegramBotFirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var settled = false

    public init() {}

    public func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !settled else { return false }
        settled = true
        return true
    }

    public var isSettled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return settled
    }
}

public final class TelegramBotRemoteAsk {
    let token: String
    private weak var runner: TelegramBotRunner?

    init(token: String, runner: TelegramBotRunner) {
        self.token = token
        self.runner = runner
    }

    public func answeredOnMac(_ approved: Bool) {
        report(approved ? .approvedOnMac : .declinedOnMac)
    }

    public func expired() {
        report(.expired)
    }

    func report(_ outcome: TelegramBotConfirm.Outcome) {
        runner?.settleAsk(token, outcome: outcome)
    }
}

public final class TelegramBotConfirmDesk {
    final class Waiting {
        let first = TelegramBotFirstAnswer()
        let done = DispatchSemaphore(value: 0)
        var handle: TelegramBotRemoteAsk?
        var mac: TelegramBotConfirm.Outcome?
        var answer = "expired"
    }

    private let ask: (TelegramBotAsk, @escaping (Bool) -> Bool, @escaping () -> Void) -> TelegramBotRemoteAsk?
    private let now: () -> Date
    private let lock = NSLock()
    private var waiting: [String: Waiting] = [:]
    private var finished: [String: (handle: TelegramBotRemoteAsk?, at: Date)] = [:]
    private var early: [String: (report: TelegramBotConfirm.Outcome, at: Date)] = [:]

    public init(now: @escaping () -> Date = Date.init, ask: @escaping (TelegramBotAsk, @escaping (Bool) -> Bool, @escaping () -> Void) -> TelegramBotRemoteAsk?) {
        self.now = now
        self.ask = ask
    }

    static func validId(_ value: Any?) -> String? {
        guard let id = value as? String, (8 ... 64).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            return nil
        }
        return id
    }

    private func pruneLocked() {
        let moment = now()
        finished = finished.filter { moment.timeIntervalSince($0.value.at) < TelegramBotConfirm.timeout + TelegramBotConfirm.keep }
        early = early.filter { moment.timeIntervalSince($0.value.at) < TelegramBotConfirm.timeout }
    }

    public func confirm(_ object: [String: Any], timeout: TimeInterval = TelegramBotConfirm.timeout) -> (Int, [String: Any]) {
        guard let id = TelegramBotConfirmDesk.validId(object["id"]), let kind = object["kind"] as? String, let title = object["title"] as? String, !title.isEmpty else {
            return (400, ["error": "expected {\"id\", \"kind\", \"title\", \"text\"?, \"action\"?}"])
        }
        guard object["lockdown"] as? Bool != true else {
            return (200, ["answer": "none"])
        }
        let entry = Waiting()
        lock.lock()
        pruneLocked()
        if early.removeValue(forKey: id) != nil {
            finished[id] = (nil, now())
            lock.unlock()
            return (200, ["answer": "mac"])
        }
        guard waiting[id] == nil, finished[id] == nil else {
            lock.unlock()
            return (409, ["error": "this id is already waiting"])
        }
        waiting[id] = entry
        lock.unlock()
        defer {
            lock.lock()
            waiting.removeValue(forKey: id)
            finished[id] = (entry.handle, now())
            lock.unlock()
        }
        let request = TelegramBotAsk(kind: kind, title: title, text: object["text"] as? String ?? "", action: object["action"] as? String ?? "")
        let wait = min(max(timeout, 1), TelegramBotConfirm.timeout)
        lock.lock()
        let answered = entry.mac != nil
        lock.unlock()
        if answered {
            return (200, ["answer": "mac"])
        }
        let handle = ask(request, { approved in
            guard entry.first.claim() else { return false }
            entry.answer = approved ? "approved" : "declined"
            entry.done.signal()
            return true
        }, {
            guard entry.first.claim() else { return }
            entry.answer = "none"
            entry.done.signal()
        })
        lock.lock()
        entry.handle = handle
        let mac = entry.mac
        lock.unlock()
        guard let handle else {
            return (200, ["answer": mac == nil ? "none" : "mac"])
        }
        if let mac {
            handle.report(mac)
        }
        if entry.done.wait(timeout: .now() + wait) == .timedOut, entry.first.claim() {
            handle.expired()
            return (200, ["answer": "expired"])
        }
        return (200, ["answer": entry.answer])
    }

    public func resolve(_ object: [String: Any]) -> (Int, [String: Any]) {
        guard let id = TelegramBotConfirmDesk.validId(object["id"]), let approved = object["approved"] as? Bool else {
            return (400, ["error": "expected {\"id\", \"approved\": true|false, \"outcome\"?}"])
        }
        let report: TelegramBotConfirm.Outcome = object["outcome"] as? String == "expired" ? .expired : (approved ? .approvedOnMac : .declinedOnMac)
        lock.lock()
        pruneLocked()
        if let entry = waiting[id] {
            entry.mac = entry.mac ?? report
            let handle = entry.handle
            lock.unlock()
            handle?.report(report)
            if entry.first.claim() {
                entry.answer = "mac"
                entry.done.signal()
            }
            return (200, ["ok": true])
        }
        if let done = finished[id] {
            lock.unlock()
            guard let handle = done.handle else {
                return (200, ["ok": false])
            }
            handle.report(report)
            return (200, ["ok": true])
        }
        if early.count >= TelegramBotConfirm.earlyLimit, let oldest = early.min(by: { $0.value.at < $1.value.at })?.key {
            early.removeValue(forKey: oldest)
        }
        early[id] = (report, now())
        lock.unlock()
        return (200, ["ok": true])
    }
}
