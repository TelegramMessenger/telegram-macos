import Foundation
import Security

public struct TelegramBotOwner: Codable, Equatable {
    public var userId: Int64
    public var chatId: Int64
    public var name: String
    public var username: String?
    public var paired: Date

    public init(userId: Int64, chatId: Int64, name: String, username: String? = nil, paired: Date) {
        self.userId = userId
        self.chatId = chatId
        self.name = name
        self.username = username
        self.paired = paired
    }

    public var title: String {
        return username.map { "\(name) (@\($0))" } ?? name
    }
}

public struct TelegramBotPairing {
    public static let lifetime: TimeInterval = 600
    public static let length = 8
    public static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    public static let attemptsPerSender = 5
    public static let attemptsPerCode = 20
    public static let window: TimeInterval = 600

    public struct Code: Equatable {
        public let value: String
        public let expires: Date
        public internal(set) var failures = 0

        public var display: String {
            let half = value.index(value.startIndex, offsetBy: value.count / 2)
            return "\(value[..<half])-\(value[half...])"
        }
    }

    public enum Outcome: Equatable {
        case paired
        case wrong
        case malformed
        case expired
        case noCode
        case limited
    }

    public private(set) var code: Code?
    public private(set) var burned = false
    private var failures: [Int64: [Date]] = [:]

    public init() {}

    public func active(now: Date) -> Code? {
        guard let code, now < code.expires else {
            return nil
        }
        return code
    }

    public mutating func begin(now: Date, random: (Int) -> Int = TelegramBotPairing.secureRandom) -> Code {
        let value = String((0 ..< TelegramBotPairing.length).map { _ in TelegramBotPairing.alphabet[random(TelegramBotPairing.alphabet.count)] })
        let fresh = Code(value: value, expires: now.addingTimeInterval(TelegramBotPairing.lifetime))
        code = fresh
        burned = false
        return fresh
    }

    public mutating func cancel() {
        code = nil
        burned = false
    }

    public static func normalize(_ text: String) -> String {
        return String(text.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    public static func isWellFormed(_ normalized: String) -> Bool {
        return normalized.count == length && normalized.allSatisfy(alphabet.contains)
    }

    public mutating func attempt(_ text: String, from sender: Int64, now: Date) -> Outcome {
        failures = failures.compactMapValues { dates in
            let recent = dates.filter { now.timeIntervalSince($0) < TelegramBotPairing.window }
            return recent.isEmpty ? nil : recent
        }
        if (failures[sender]?.count ?? 0) >= TelegramBotPairing.attemptsPerSender {
            return .limited
        }
        guard let current = code else {
            return .noCode
        }
        guard now < current.expires else {
            code = nil
            return .expired
        }
        let given = TelegramBotPairing.normalize(text)
        guard TelegramBotPairing.isWellFormed(given) else {
            return .malformed
        }
        if TelegramBotPairing.matches(given, current.value) {
            code = nil
            failures.removeValue(forKey: sender)
            return .paired
        }
        failures[sender, default: []].append(now)
        code?.failures += 1
        if (code?.failures ?? 0) >= TelegramBotPairing.attemptsPerCode {
            code = nil
            burned = true
        }
        return .wrong
    }

    static func matches(_ given: String, _ expected: String) -> Bool {
        let lhs = Array(given.utf8)
        let rhs = Array(expected.utf8)
        var difference = UInt8(lhs.count == rhs.count ? 0 : 1)
        for index in 0 ..< rhs.count {
            difference |= (index < lhs.count ? lhs[index] : 0) ^ rhs[index]
        }
        return difference == 0
    }

    public static func secureRandom(_ upperBound: Int) -> Int {
        return secureRandom(upperBound) { SecRandomCopyBytes(kSecRandomDefault, 4, $0) }
    }

    static func secureRandom(_ upperBound: Int, fill: (UnsafeMutableRawPointer) -> OSStatus) -> Int {
        var value: UInt32 = 0
        let limit = UInt32.max - UInt32.max % UInt32(upperBound)
        repeat {
            guard withUnsafeMutableBytes(of: &value, { fill($0.baseAddress!) }) == errSecSuccess else {
                var system = SystemRandomNumberGenerator()
                return Int.random(in: 0 ..< upperBound, using: &system)
            }
        } while value >= limit
        return Int(value % UInt32(upperBound))
    }
}

public enum TelegramBotNotice: String, Equatable {
    case forwarded
    case viaBot
    case unsupported
    case stale
    case alreadyPaired
}

public enum TelegramBotInbound: Equatable {
    case ignore(String)
    case stranger(user: Int64, chat: Int64)
    case pair(code: String, user: TelegramBotUser, chat: Int64)
    case owner(text: String)
    case ownerMedia(TelegramBotIncoming)
    case ownerStop
    case ownerHello
    case ownerNotice(TelegramBotNotice)
    case ownerCommand(TelegramBotGroupCommand)
}

public enum TelegramBotInbox {
    public static let staleAfter: TimeInterval = 600
    public static let ephemeralStale: TimeInterval = 60
    static let forwardKeys = ["forward_origin", "forward_from", "forward_from_chat", "forward_sender_name", "forward_date", "forward_signature", "is_automatic_forward"]

    public static func updateId(_ update: [String: Any]) -> Int64? {
        return (update["update_id"] as? NSNumber)?.int64Value
    }

    public static func isAutomated(_ message: [String: Any]) -> Bool {
        return message["sender_business_bot"] != nil || message["is_from_offline"].map { $0 as? Bool ?? true } ?? false
    }

    public static func classify(_ update: [String: Any], owner: TelegramBotOwner?, now: Date) -> TelegramBotInbound {
        guard let message = update["message"] as? [String: Any] else {
            let kind = update.keys.filter { $0 != "update_id" }.sorted().first ?? "empty"
            return .ignore(kind)
        }
        guard let chat = message["chat"] as? [String: Any], let chatId = (chat["id"] as? NSNumber)?.int64Value else {
            return .ignore("no chat")
        }
        guard chat["type"] as? String == "private" else {
            return classifyGroup(message, chat: chat, chatId: chatId, owner: owner, now: now)
        }
        guard let sender = TelegramBotUser(json: message["from"]), !sender.isBot, sender.id == chatId, message["sender_chat"] == nil else {
            return .ignore("not a person's own private chat")
        }
        guard !isAutomated(message) else {
            return .ignore("a business bot's or away message")
        }
        let isOwner = owner.map { $0.userId == sender.id && $0.chatId == chatId } ?? false
        let forwarded = forwardKeys.contains { message[$0] != nil }
        let viaBot = message["via_bot"] != nil
        if !isOwner, forwarded || viaBot {
            return .ignore(forwarded ? "forwarded message from a stranger" : "via-bot message from a stranger")
        }
        let text = (message["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = text.flatMap(TelegramBotInbox.command)
        guard isOwner else {
            if owner == nil, let command, ["/pair", "/start"].contains(command.name), !command.argument.isEmpty {
                return .pair(code: command.argument, user: sender, chat: chatId)
            }
            return .stranger(user: sender.id, chat: chatId)
        }
        if forwarded {
            return .ownerNotice(.forwarded)
        }
        if viaBot {
            return .ownerNotice(.viaBot)
        }
        if let sent = (message["date"] as? NSNumber)?.doubleValue, now.timeIntervalSince1970 - sent > staleAfter {
            return .ownerNotice(.stale)
        }
        if message["text"] == nil, let incoming = TelegramBotMedia.parse(message, caption: (message["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") {
            return .ownerMedia(incoming)
        }
        guard let text, !text.isEmpty else {
            return .ownerNotice(.unsupported)
        }
        switch command?.name {
        case "/stop"?:
            return .ownerStop
        case "/start"?, "/help"?:
            return .ownerHello
        case "/pair"?:
            return .ownerNotice(.alreadyPaired)
        default:
            return .owner(text: text)
        }
    }

    static func classifyGroup(_ message: [String: Any], chat: [String: Any], chatId: Int64, owner: TelegramBotOwner?, now: Date) -> TelegramBotInbound {
        let type = chat["type"] as? String ?? "unknown"
        guard type == "group" || type == "supergroup", let ephemeral = (message["ephemeral_message_id"] as? NSNumber)?.int64Value, ephemeral != 0 else {
            return .ignore("\(type) chat")
        }
        guard let sender = TelegramBotUser(json: message["from"]), !sender.isBot, message["sender_chat"] == nil, !isAutomated(message) else {
            return .ignore("an ephemeral message that isn't from a person")
        }
        guard let owner, owner.userId == sender.id else {
            return .stranger(user: sender.id, chat: chatId)
        }
        let thread = chat["is_forum"] as? Bool == true ? (message["message_thread_id"] as? NSNumber)?.int64Value : nil
        if let sent = (message["date"] as? NSNumber)?.doubleValue, now.timeIntervalSince1970 - sent > ephemeralStale {
            return .ignore("a group command that arrived too late to answer")
        }
        if forwardKeys.contains(where: { message[$0] != nil }) || message["via_bot"] != nil {
            return .ignore("a forwarded or via-bot group message")
        }
        guard let text = (message["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return .ignore("an ephemeral message without text")
        }
        var kind = TelegramBotGroupCommand.Kind.ask
        var argument = text
        if let command = command(text) {
            guard let known = TelegramBotGroupCommand.Kind(rawValue: String(command.name.dropFirst())) else {
                return .ignore("an unknown group command")
            }
            kind = known
            argument = command.argument
        }
        return .ownerCommand(TelegramBotGroupCommand(kind: kind, argument: argument, chat: chatId, title: chat["title"] as? String ?? "", thread: thread, ephemeral: ephemeral, user: sender.id))
    }

    static func command(_ text: String) -> (name: String, argument: String)? {
        guard text.hasPrefix("/") else {
            return nil
        }
        let parts = text.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\n" })
        guard let head = parts.first else {
            return nil
        }
        let name = head.split(separator: "@", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (name, argument)
    }
}

public struct TelegramBotRefusals {
    public static let interval: TimeInterval = 600
    public static let capacity = 500
    private var last: [Int64: Date] = [:]

    public init() {}

    public mutating func shouldLog(_ key: Int64, now: Date) -> Bool {
        if let previous = last[key], now.timeIntervalSince(previous) < TelegramBotRefusals.interval {
            return false
        }
        if last.count >= TelegramBotRefusals.capacity {
            last = last.filter { now.timeIntervalSince($0.value) < TelegramBotRefusals.interval }
            if last.count >= TelegramBotRefusals.capacity {
                return false
            }
        }
        last[key] = now
        return true
    }
}

public enum TelegramBotReply {
    public static let limit = 4000

    public static func split(_ text: String, limit: Int = TelegramBotReply.limit) -> [String] {
        var parts: [String] = []
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while let piece = cut(rest, limit: limit) {
            if !piece.head.isEmpty {
                parts.append(piece.head)
            }
            rest = piece.rest
        }
        let last = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty {
            parts.append(last)
        }
        return parts
    }

    static func cut(_ text: Substring, limit: Int) -> (head: String, rest: Substring)? {
        guard text.utf16.count > limit else {
            return nil
        }
        var end = text.startIndex
        var used = 0
        for index in text.indices {
            let size = text[index].utf16.count
            if used + size > limit {
                break
            }
            used += size
            end = text.index(after: index)
        }
        if end == text.startIndex {
            end = text.index(after: text.startIndex)
        }
        let window = text[text.startIndex ..< end]
        let breaks = [window.range(of: "\n\n", options: .backwards), window.range(of: "\n", options: .backwards), window.range(of: " ", options: .backwards)]
        let point = breaks.compactMap { $0 }.first { window.distance(from: window.startIndex, to: $0.lowerBound) >= window.count / 2 }
        let head = point.map { text[text.startIndex ..< $0.lowerBound] } ?? window
        let rest = point.map { text[$0.upperBound...] } ?? text[end...]
        return (head.trimmingCharacters(in: .whitespacesAndNewlines), rest.drop { $0.isWhitespace })
    }
}

public struct TelegramBotBackoff: Equatable {
    public var base: TimeInterval
    public var cap: TimeInterval

    public init(base: TimeInterval = 1, cap: TimeInterval = 60) {
        self.base = base
        self.cap = cap
    }

    public func delay(attempt: Int, retryAfter: TimeInterval? = nil) -> TimeInterval {
        let exponent = Double(max(0, min(attempt, 30) - 1))
        let computed = min(cap, base * pow(2, exponent))
        return max(computed, min(retryAfter ?? 0, 3600))
    }
}

public struct TelegramBotMachine: Equatable {
    public enum State: Equatable {
        case off
        case validating
        case polling
        case backoff(until: Date)
        case failed(String)

        public var name: String {
            switch self {
            case .off: return "off"
            case .validating: return "validating"
            case .polling: return "polling"
            case .backoff: return "backoff"
            case .failed: return "failed"
            }
        }
    }

    public enum Event: Equatable {
        case start
        case stop
        case validated
        case polled
        case rejected(String)
        case transient(TelegramBotAPIError)
        case elapsed
    }

    public private(set) var state: State = .off
    public private(set) var attempt = 0
    public private(set) var validated = false
    public private(set) var lastError: String?

    public init() {}

    public var isRunning: Bool {
        switch state {
        case .off, .failed: return false
        case .validating, .polling, .backoff: return true
        }
    }

    @discardableResult
    public mutating func handle(_ event: Event, now: Date, backoff: TelegramBotBackoff) -> Bool {
        switch (state, event) {
        case (_, .stop):
            state = .off
            attempt = 0
            validated = false
            lastError = nil
        case (.off, .start), (.failed, .start):
            state = .validating
            attempt = 0
            validated = false
            lastError = nil
        case (.validating, .validated):
            state = .polling
            attempt = 0
            validated = true
            lastError = nil
        case (.polling, .polled):
            attempt = 0
            lastError = nil
        case (.validating, let .rejected(reason)), (.polling, let .rejected(reason)):
            state = .failed(reason)
            lastError = reason
        case (.validating, let .transient(error)), (.polling, let .transient(error)):
            attempt += 1
            lastError = error.description
            state = .backoff(until: now.addingTimeInterval(backoff.delay(attempt: attempt, retryAfter: error.retryAfter)))
        case (.backoff, .elapsed):
            state = validated ? .polling : .validating
        default:
            return false
        }
        return true
    }
}
