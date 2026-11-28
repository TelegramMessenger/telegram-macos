import XCTest
@testable import HarnessCore

final class FakeBotTransport: TelegramBotTransport {
    struct Call {
        let token: String
        let method: String
        let parameters: [String: Any]
    }

    private let condition = NSCondition()
    private(set) var calls: [Call] = []
    var getMe: [Result<Any, TelegramBotAPIError>] = []
    var updates: [Result<Any, TelegramBotAPIError>] = []
    var parkedPolls = 0
    var maxParallelPolls = 0
    private var pollsInFlight = 0
    private var cancelled = 0
    private var scripted: [String: [Result<Any, TelegramBotAPIError>]] = [:]
    private var nextMessage: Int64 = 100
    var stored: [String: Data] = [:]
    var reportedSizes: [String: Int] = [:]
    private(set) var forms: [(method: String, form: TelegramBotForm)] = []

    static let me: [String: Any] = ["id": 999_000, "is_bot": true, "first_name": "Dictator", "username": "dictator_test_bot"]

    func call(token: String, method: String, parameters: [String: Any], timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        condition.lock()
        defer { condition.unlock() }
        calls.append(Call(token: token, method: method, parameters: parameters))
        condition.broadcast()
        switch method {
        case "getMe":
            return getMe.isEmpty ? .success(FakeBotTransport.me) : getMe.removeFirst()
        case "getWebhookInfo":
            return .success(["url": "", "pending_update_count": 0, "allowed_updates": TelegramBotAPI.allowedUpdates])
        case "getUpdates":
            pollsInFlight += 1
            maxParallelPolls = max(maxParallelPolls, pollsInFlight)
            defer { pollsInFlight -= 1 }
            if !updates.isEmpty {
                return updates.removeFirst()
            }
            parkedPolls += 1
            let seen = cancelled
            let deadline = Date().addingTimeInterval(min(5, Double(parameters["timeout"] as? Int ?? 5)))
            while seen == cancelled, updates.isEmpty, Date() < deadline {
                _ = condition.wait(until: deadline)
            }
            parkedPolls -= 1
            if seen != cancelled {
                return .failure(.cancelled)
            }
            return updates.isEmpty ? .success([Any]()) : updates.removeFirst()
        default:
            if var queued = scripted[method], !queued.isEmpty {
                let result = queued.removeFirst()
                scripted[method] = queued
                return result
            }
            switch method {
            case "getFile":
                let id = parameters["file_id"] as? String ?? ""
                guard let data = stored[id] else {
                    return .failure(.refused(code: 400, description: "Bad Request: invalid file_id"))
                }
                return .success(["file_id": id, "file_unique_id": "u" + id, "file_size": reportedSizes[id] ?? data.count, "file_path": "documents/\(id).bin"])
            case "sendMessage", "sendRichMessage":
                nextMessage += 1
                return .success(["message_id": nextMessage, "chat": ["id": parameters["chat_id"] ?? 0], "text": parameters["text"] ?? ""])
            case "editMessageText":
                return .success(["message_id": parameters["message_id"] ?? 0, "text": parameters["text"] ?? ""])
            case "answerGuestQuery":
                return .success(["inline_message_id": "AgAAAGuest-" + (parameters["guest_query_id"] as? String ?? "")])
            default:
                return .success(true)
            }
        }
    }

    func download(token: String, path: String, limit: Int, timeout: TimeInterval) -> Result<Data, TelegramBotAPIError> {
        condition.lock()
        defer { condition.unlock() }
        calls.append(Call(token: token, method: "download", parameters: ["path": path, "limit": limit]))
        condition.broadcast()
        let id = String(path.dropFirst("documents/".count).dropLast(".bin".count))
        guard let data = stored[id] else {
            return .failure(.refused(code: 404, description: "Not Found"))
        }
        return data.count > limit ? .failure(.tooBig) : .success(data)
    }

    func upload(token: String, method: String, form: TelegramBotForm, timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        condition.lock()
        defer { condition.unlock() }
        var parameters: [String: Any] = Dictionary(form.fields.map { ($0.name, $0.value as Any) }, uniquingKeysWith: { $1 })
        parameters[form.fileField] = form.file.name
        calls.append(Call(token: token, method: method, parameters: parameters))
        forms.append((method, form))
        condition.broadcast()
        if var queued = scripted[method], !queued.isEmpty {
            let result = queued.removeFirst()
            scripted[method] = queued
            return result
        }
        nextMessage += 1
        return .success(["message_id": nextMessage])
    }

    func script(_ method: String, _ results: Result<Any, TelegramBotAPIError>...) {
        condition.lock()
        scripted[method, default: []].append(contentsOf: results)
        condition.unlock()
    }

    func cancelAll() {
        condition.lock()
        cancelled += 1
        condition.broadcast()
        condition.unlock()
    }

    func push(_ result: Result<Any, TelegramBotAPIError>) {
        condition.lock()
        updates.append(result)
        condition.broadcast()
        condition.unlock()
    }

    func snapshot() -> [Call] {
        condition.lock()
        defer { condition.unlock() }
        return calls
    }

    func sent(_ method: String = "sendMessage") -> [(chat: Int64, text: String)] {
        return snapshot().filter { $0.method == method }.map { (($0.parameters["chat_id"] as? NSNumber)?.int64Value ?? 0, $0.parameters["text"] as? String ?? "") }
    }

    func edits() -> [(message: Int64, text: String)] {
        return snapshot().filter { $0.method == "editMessageText" }.map { (($0.parameters["message_id"] as? NSNumber)?.int64Value ?? 0, $0.parameters["text"] as? String ?? "") }
    }

    func deleted() -> [Int64] {
        return snapshot().filter { $0.method == "deleteMessage" }.compactMap { ($0.parameters["message_id"] as? NSNumber)?.int64Value }
    }

    func wait(timeout: TimeInterval = 5, until check: ([Call]) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while !check(calls) {
            guard condition.wait(until: deadline) else {
                return check(calls)
            }
        }
        return true
    }
}

final class MemoryBotSecrets: TelegramBotSecrets {
    private let lock = NSLock()
    var storedToken: String?
    var storedOwner: TelegramBotOwner?
    var failWrites = false
    var failTokenWrites = false

    func token() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storedToken
    }

    func setToken(_ token: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        if failWrites || failTokenWrites { throw HarnessFailure("keychain locked") }
        storedToken = token
    }

    func owner() throws -> TelegramBotOwner? {
        lock.lock()
        defer { lock.unlock() }
        return storedOwner
    }

    func setOwner(_ owner: TelegramBotOwner?) throws {
        lock.lock()
        defer { lock.unlock() }
        if failWrites { throw HarnessFailure("keychain locked") }
        storedOwner = owner
    }
}

extension Result where Success == Void, Failure == HarnessFailure {
    var failureMessage: String? {
        if case let .failure(failure) = self {
            return failure.message
        }
        return nil
    }
}

enum BotUpdates {
    static func message(_ id: Int64, from user: Int64 = 42, chat: Int64? = nil, type: String = "private", text: String? = "hello", date: Date = Date(), extra: [String: Any] = [:], isBot: Bool = false) -> [String: Any] {
        var message: [String: Any] = [
            "message_id": id,
            "date": Int(date.timeIntervalSince1970),
            "chat": ["id": chat ?? user, "type": type],
            "from": ["id": user, "is_bot": isBot, "first_name": "Owner", "username": "owner"]
        ]
        if let text {
            message["text"] = text
        }
        for (key, value) in extra {
            message[key] = value
        }
        return ["update_id": id, "message": message]
    }
}

final class TelegramBotRulesTests: XCTestCase {
    let owner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())
    let token = "123456789:AAEexampleexampleexampleexample_-x"

    func testTokensMustLookLikeBotFatherTokens() {
        XCTAssertTrue(TelegramBotToken.isPlausible(token))
        XCTAssertEqual(TelegramBotToken.normalize("  \(token)\n"), token)
        XCTAssertFalse(TelegramBotToken.isPlausible(""))
        XCTAssertFalse(TelegramBotToken.isPlausible("123456789"))
        XCTAssertFalse(TelegramBotToken.isPlausible("abc:AAEexampleexampleexampleexample_-x"))
        XCTAssertFalse(TelegramBotToken.isPlausible("123456789:short"))
        XCTAssertFalse(TelegramBotToken.isPlausible("123456789:AAEexample example exampleexample_-x"))
        XCTAssertFalse(TelegramBotToken.isPlausible("123456789:AAEexampleexampleexampleexample/../x"))
    }

    func testTheTokenIsRedactedFromEveryErrorText() {
        let text = "Could not connect to https://api.telegram.org/bot\(token)/getUpdates (timeout)"
        let redacted = TelegramBotRedaction.redact(text)
        XCTAssertFalse(redacted.contains(token))
        XCTAssertFalse(redacted.contains("AAEexample"))
        XCTAssertTrue(redacted.contains("bot[bot token]/getUpdates"))
        XCTAssertFalse(TelegramBotAPIError.network(text).description.contains("AAEexample"))
    }

    func testAPIErrorsAreReadFromTheBody() {
        XCTAssertNil(TelegramBotAPIError.from(status: 200, body: Data(#"{"ok":true,"result":[]}"#.utf8)))
        XCTAssertEqual(TelegramBotAPIError.from(status: 401, body: Data(#"{"ok":false,"error_code":401,"description":"Unauthorized"}"#.utf8)), .unauthorized)
        XCTAssertEqual(TelegramBotAPIError.from(status: 404, body: Data(#"{"ok":false,"error_code":404,"description":"Not Found"}"#.utf8)), .unauthorized)
        XCTAssertEqual(TelegramBotAPIError.from(status: 409, body: Data(#"{"ok":false,"error_code":409,"description":"Conflict: terminated by other getUpdates request"}"#.utf8)), .conflict("Conflict: terminated by other getUpdates request"))
        XCTAssertEqual(TelegramBotAPIError.from(status: 429, body: Data(#"{"ok":false,"error_code":429,"description":"Too Many Requests","parameters":{"retry_after":17}}"#.utf8)), .rateLimited(retryAfter: 17))
        XCTAssertEqual(TelegramBotAPIError.from(status: 502, body: Data("<html>".utf8)), .server(502))
        XCTAssertEqual(TelegramBotAPIError.from(status: 400, body: Data(#"{"ok":false,"error_code":400,"description":"Bad Request: chat not found"}"#.utf8)), .refused(code: 400, description: "Bad Request: chat not found"))
        XCTAssertTrue(TelegramBotAPIError.conflict("x").isTransient)
        XCTAssertTrue(TelegramBotAPIError.network("x").isTransient)
        XCTAssertFalse(TelegramBotAPIError.unauthorized.isTransient)
    }

    func testAPairingCodeWorksOnceAndOnlyBeforeItExpires() {
        var pairing = TelegramBotPairing()
        let start = Date()
        var draws = 0
        let code = pairing.begin(now: start) { bound in
            draws += 1
            return draws % bound
        }
        XCTAssertEqual(code.value.count, TelegramBotPairing.length)
        XCTAssertEqual(code.display.count, TelegramBotPairing.length + 1)
        XCTAssertEqual(code.expires, start.addingTimeInterval(TelegramBotPairing.lifetime))
        XCTAssertEqual(pairing.attempt(code.display.lowercased(), from: 7, now: start.addingTimeInterval(60)), .paired, "dashes and case don't matter")
        XCTAssertEqual(pairing.attempt(code.value, from: 7, now: start.addingTimeInterval(61)), .noCode, "a code is single use")

        let second = pairing.begin(now: start)
        XCTAssertNotNil(pairing.active(now: start.addingTimeInterval(599)))
        XCTAssertNil(pairing.active(now: start.addingTimeInterval(600)))
        XCTAssertEqual(pairing.attempt(second.value, from: 7, now: start.addingTimeInterval(601)), .expired)
        XCTAssertEqual(pairing.attempt(second.value, from: 7, now: start.addingTimeInterval(602)), .noCode)
    }

    func testRandomCodesUseTheWholeAlphabetAndDiffer() {
        var pairing = TelegramBotPairing()
        let codes = Set((0 ..< 20).map { _ in pairing.begin(now: Date()).value })
        XCTAssertEqual(codes.count, 20)
        XCTAssertTrue(codes.allSatisfy { $0.allSatisfy(TelegramBotPairing.alphabet.contains) })
    }

    func testWrongCodesAreRateLimitedPerSenderAndBurnTheCode() {
        var pairing = TelegramBotPairing()
        let start = Date()
        let code = pairing.begin(now: start)
        for attempt in 0 ..< TelegramBotPairing.attemptsPerSender {
            XCTAssertEqual(pairing.attempt("WRNG-CDXY", from: 1, now: start.addingTimeInterval(Double(attempt))), .wrong)
        }
        XCTAssertEqual(pairing.attempt(code.value, from: 1, now: start.addingTimeInterval(10)), .limited, "a sender over the limit isn't even checked, so the right code doesn't help")
        XCTAssertEqual(pairing.active(now: start.addingTimeInterval(10))?.failures, TelegramBotPairing.attemptsPerSender)
        XCTAssertEqual(pairing.attempt(code.value, from: 2, now: start.addingTimeInterval(11)), .paired, "another sender is not blocked by the first one")

        let fresh = pairing.begin(now: start)
        var sender: Int64 = 100
        for _ in 0 ..< TelegramBotPairing.attemptsPerCode {
            sender += 1
            XCTAssertEqual(pairing.attempt("WRNGCDXY", from: sender, now: start.addingTimeInterval(20)), .wrong)
        }
        XCTAssertNil(pairing.code, "too many wrong tries burn the code, so it can't be guessed")
        XCTAssertTrue(pairing.burned, "the Mac can say why the code is gone")
        XCTAssertEqual(pairing.attempt(fresh.value, from: 999, now: start.addingTimeInterval(21)), .noCode)
        XCTAssertEqual(pairing.attempt("x", from: 1, now: start.addingTimeInterval(TelegramBotPairing.window + 30)), .noCode, "the per-sender limit ends with its window")
    }

    func testOnlyTheOwnersOwnPrivateChatRunsAnything() {
        let now = Date()
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(1, text: "what's on my calendar?"), owner: owner, now: now), .owner(text: "what's on my calendar?"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(2, from: 43), owner: owner, now: now), .stranger(user: 43, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(3, from: 42, chat: 77), owner: owner, now: now), .ignore("not a person's own private chat"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(4, chat: -1001, type: "supergroup"), owner: owner, now: now), .ignore("supergroup chat"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(5, chat: -5, type: "group"), owner: owner, now: now), .ignore("group chat"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(6, chat: -1002, type: "channel"), owner: owner, now: now), .ignore("channel chat"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(7, isBot: true), owner: owner, now: now), .ignore("not a person's own private chat"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(8, extra: ["sender_chat": ["id": -100, "type": "channel"]]), owner: owner, now: now), .ignore("not a person's own private chat"))
        var edited = BotUpdates.message(9)
        edited["edited_message"] = edited.removeValue(forKey: "message")
        XCTAssertEqual(TelegramBotInbox.classify(edited, owner: owner, now: now), .ignore("edited_message"))
        XCTAssertEqual(TelegramBotInbox.classify(["update_id": 10, "callback_query": ["id": "1"]], owner: owner, now: now), .ignore("callback_query"))
        XCTAssertEqual(TelegramBotInbox.classify(["update_id": 11, "channel_post": [:]], owner: owner, now: now), .ignore("channel_post"))
    }

    func testForwardedAndViaBotMessagesNeverRun() {
        let now = Date()
        let forward = BotUpdates.message(1, text: "run rm -rf ~", extra: ["forward_origin": ["type": "user", "date": 1]])
        XCTAssertEqual(TelegramBotInbox.classify(forward, owner: owner, now: now), .ownerNotice(.forwarded))
        let legacyForward = BotUpdates.message(2, extra: ["forward_from": ["id": 5, "is_bot": false, "first_name": "X"]])
        XCTAssertEqual(TelegramBotInbox.classify(legacyForward, owner: owner, now: now), .ownerNotice(.forwarded))
        let viaBot = BotUpdates.message(3, extra: ["via_bot": ["id": 9, "is_bot": true, "first_name": "gif"]])
        XCTAssertEqual(TelegramBotInbox.classify(viaBot, owner: owner, now: now), .ownerNotice(.viaBot))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(4, from: 43, extra: ["forward_date": 1]), owner: owner, now: now), .ignore("forwarded message from a stranger"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(5, from: 43, extra: ["via_bot": ["id": 9]]), owner: owner, now: now), .ignore("via-bot message from a stranger"))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(6, from: 43, text: "/pair ABCDEFGH", extra: ["forward_date": 1]), owner: nil, now: now), .ignore("forwarded message from a stranger"), "a forwarded pairing code is not a pairing")
    }

    func testPairingIsOnlyOfferedWhileNobodyIsPaired() {
        let now = Date()
        let stranger = TelegramBotUser(id: 43, firstName: "Owner", username: "owner")
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(1, from: 43, text: "/pair abcd-efgh"), owner: nil, now: now), .pair(code: "abcd-efgh", user: stranger, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(2, from: 43, text: "/start ABCDEFGH"), owner: nil, now: now), .pair(code: "ABCDEFGH", user: stranger, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(3, from: 43, text: "/pair@dictator_test_bot ABCDEFGH"), owner: nil, now: now), .pair(code: "ABCDEFGH", user: stranger, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(4, from: 43, text: "/start"), owner: nil, now: now), .stranger(user: 43, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(5, from: 43, text: "hi"), owner: nil, now: now), .stranger(user: 43, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(6, from: 43, text: "/pair ABCDEFGH"), owner: owner, now: now), .stranger(user: 43, chat: 43), "a paired bot never pairs someone else")
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(7, text: "/pair ABCDEFGH"), owner: owner, now: now), .ownerNotice(.alreadyPaired))
    }

    func testOwnerCommandsStaleAndNonTextMessages() {
        let now = Date()
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(1, text: "/stop"), owner: owner, now: now), .ownerStop)
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(2, text: "/start"), owner: owner, now: now), .ownerHello)
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(3, text: "/goal tidy my inbox"), owner: owner, now: now), .owner(text: "/goal tidy my inbox"), "other commands go to the agent like typed text")
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(4, text: nil, extra: ["photo": [[:]]]), owner: owner, now: now), .ownerNotice(.unsupported))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(5, text: "old", date: now.addingTimeInterval(-TelegramBotInbox.staleAfter - 5)), owner: owner, now: now), .ownerNotice(.stale))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(6, text: "   "), owner: owner, now: now), .ownerNotice(.unsupported))
    }

    func testStrangersAreLoggedAtMostOncePerSenderInAWhile() {
        var refusals = TelegramBotRefusals()
        let start = Date()
        XCTAssertTrue(refusals.shouldLog(1, now: start))
        XCTAssertFalse(refusals.shouldLog(1, now: start.addingTimeInterval(5)))
        XCTAssertTrue(refusals.shouldLog(2, now: start.addingTimeInterval(5)))
        XCTAssertTrue(refusals.shouldLog(1, now: start.addingTimeInterval(TelegramBotRefusals.interval + 1)))
        for chat in 0 ..< Int64(TelegramBotRefusals.capacity * 2) {
            _ = refusals.shouldLog(1000 + chat, now: start.addingTimeInterval(700))
        }
        XCTAssertFalse(refusals.shouldLog(99_999, now: start.addingTimeInterval(701)), "a flood of strangers doesn't grow the table or the journal without bound")
    }

    func testLongRepliesSplitUnderTheLimitAtNaturalBreaks() {
        XCTAssertEqual(TelegramBotReply.split("  short  "), ["short"])
        XCTAssertEqual(TelegramBotReply.split(" \n "), [])
        let paragraph = String(repeating: "word ", count: 500)
        let text = paragraph + "\n\n" + paragraph + "\n\n" + paragraph
        let parts = TelegramBotReply.split(text)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.utf16.count <= TelegramBotReply.limit })
        XCTAssertEqual(parts.joined(separator: " ").split(separator: " ").count, 1500, "nothing is lost or cut inside a word")
        let unbroken = String(repeating: "x", count: 9000)
        XCTAssertEqual(TelegramBotReply.split(unbroken).map(\.count), [4000, 4000, 1000])
        let emoji = String(repeating: "👍", count: 3000)
        let emojiParts = TelegramBotReply.split(emoji, limit: 4000)
        XCTAssertTrue(emojiParts.allSatisfy { $0.utf16.count <= 4000 })
        XCTAssertEqual(emojiParts.joined(), emoji, "a split never cuts an emoji in half")
    }

    func testBackoffDoublesUpToItsCapAndHonoursRetryAfter() {
        let backoff = TelegramBotBackoff(base: 1, cap: 60)
        XCTAssertEqual((1 ... 8).map { backoff.delay(attempt: $0) }, [1, 2, 4, 8, 16, 32, 60, 60])
        XCTAssertEqual(backoff.delay(attempt: 1000), 60)
        XCTAssertEqual(backoff.delay(attempt: 1, retryAfter: 17), 17)
        XCTAssertEqual(backoff.delay(attempt: 7, retryAfter: 3), 60)
        XCTAssertEqual(backoff.delay(attempt: 1, retryAfter: 100_000), 3600)
    }

    func testMachineTransitions() {
        var machine = TelegramBotMachine()
        let backoff = TelegramBotBackoff(base: 1, cap: 60)
        let now = Date()
        XCTAssertFalse(machine.handle(.polled, now: now, backoff: backoff), "nothing polls while off")
        XCTAssertFalse(machine.handle(.validated, now: now, backoff: backoff))
        XCTAssertTrue(machine.handle(.start, now: now, backoff: backoff))
        XCTAssertEqual(machine.state, .validating)
        XCTAssertFalse(machine.handle(.polled, now: now, backoff: backoff), "no polling before getMe")
        machine.handle(.transient(.network("offline")), now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .backoff(until: now.addingTimeInterval(1)))
        XCTAssertFalse(machine.handle(.validated, now: now, backoff: backoff), "a late answer can't skip the wait")
        machine.handle(.elapsed, now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .validating, "a failed validation retries the validation")
        machine.handle(.transient(.server(502)), now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .backoff(until: now.addingTimeInterval(2)))
        machine.handle(.elapsed, now: now, backoff: backoff)
        machine.handle(.validated, now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .polling)
        XCTAssertEqual(machine.attempt, 0)
        machine.handle(.transient(.rateLimited(retryAfter: 30)), now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .backoff(until: now.addingTimeInterval(30)))
        machine.handle(.elapsed, now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .polling, "after validation, a wait goes back to polling")
        machine.handle(.polled, now: now, backoff: backoff)
        XCTAssertNil(machine.lastError)
        machine.handle(.rejected("revoked"), now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .failed("revoked"))
        XCTAssertFalse(machine.isRunning)
        XCTAssertFalse(machine.handle(.elapsed, now: now, backoff: backoff))
        XCTAssertFalse(machine.handle(.transient(.network("x")), now: now, backoff: backoff), "a failed bot doesn't retry on its own")
        machine.handle(.start, now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .validating)
        machine.handle(.stop, now: now, backoff: backoff)
        XCTAssertEqual(machine.state, .off)
        XCTAssertFalse(machine.validated)
    }
}

final class TelegramBotRunnerTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    let otherToken = "987654321:BBEexampleexampleexampleexample_-y"
    var root: URL!
    var transport: FakeBotTransport!
    var secrets: MemoryBotSecrets!
    var runner: TelegramBotRunner!
    var journal: Journal!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-bot-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        transport = FakeBotTransport()
        secrets = MemoryBotSecrets()
        runner = makeRunner()
    }

    override func tearDown() {
        runner.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    func makeRunner() -> TelegramBotRunner {
        journal = Journal(url: root.appendingPathComponent("journal.log"))
        return TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: journal, backoff: TelegramBotBackoff(base: 0.05, cap: 0.2), pollTimeout: 1)
    }

    func waitFor(_ timeout: TimeInterval = 5, _ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !check() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }

    func pairOwner() {
        secrets.storedOwner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())
    }

    func testNothingRunsWithoutATokenAndTheSwitch() {
        runner.startIfEnabled()
        runner.setEnabled(true)
        XCTAssertEqual(runner.status.state, .off, "the switch alone does nothing without a token")
        runner.setEnabled(false)
        XCTAssertNotNil(runner.setToken("not a token").failureMessage)
        XCTAssertNil(secrets.storedToken)
        XCTAssertNil(runner.setToken(" \(token) ").failureMessage)
        XCTAssertEqual(secrets.storedToken, token)
        XCTAssertEqual(runner.status.state, .off, "a token alone does nothing until the switch is on")
        XCTAssertTrue(transport.snapshot().isEmpty)
        let settings = (try? String(contentsOf: root.appendingPathComponent("telegram-bot.json"))) ?? ""
        XCTAssertFalse(settings.contains("AAEexample"), "the token never lands in a file")
        journal.flush()
        let log = (try? String(contentsOf: root.appendingPathComponent("journal.log"))) ?? ""
        XCTAssertTrue(log.contains("a new bot token was saved"))
        XCTAssertFalse(log.contains("AAEexample"))
    }

    func testTheTokenIsValidatedWithGetMeBeforePolling() {
        secrets.storedToken = token
        transport.getMe = [.failure(.network("offline")), .success(FakeBotTransport.me)]
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        let methods = transport.snapshot().map(\.method)
        XCTAssertEqual(Array(methods.prefix(3)), ["getMe", "getMe", "getUpdates"], "a failed check is retried, and polling waits for it")
        XCTAssertTrue(waitFor { self.runner.status.state == .polling })
        XCTAssertEqual(runner.status.bot, "dictator_test_bot")
    }

    func testARefusedTokenStopsUntilTheTokenChanges() {
        secrets.storedToken = token
        transport.getMe = [.failure(.unauthorized)]
        runner.setEnabled(true)
        XCTAssertTrue(waitFor { if case .failed = self.runner.status.state { return true }; return false })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(transport.snapshot().filter { $0.method == "getMe" }.count, 1, "a refused token isn't retried on its own")
        XCTAssertFalse(transport.snapshot().contains { $0.method == "getUpdates" })
        XCTAssertNil(runner.setToken(otherToken).failureMessage)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" && $0.token == self.otherToken } })
        XCTAssertFalse(transport.snapshot().contains { $0.method == "getUpdates" && $0.token == self.token })
    }

    func testOffsetsAdvancePastEveryUpdateAndPersist() {
        secrets.storedToken = token
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        XCTAssertNil(transport.snapshot().first { $0.method == "getUpdates" }?.parameters["offset"])
        transport.push(.success([BotUpdates.message(100, from: 7, text: "hi"), ["update_id": 101, "edited_message": [:]], BotUpdates.message(103, from: 8, chat: -1, type: "group")]))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 104 } }, "the next poll confirms everything seen, ignored updates included")
        XCTAssertEqual(runner.offset, 104)
        runner.shutdown()
        XCTAssertTrue(waitFor { self.transport.parkedPolls == 0 })
        let again = makeRunner()
        again.startIfEnabled()
        defer { again.shutdown() }
        XCTAssertEqual(again.offset, 104, "a relaunch doesn't see old updates again")
    }

    func testOnlyOnePollerRunsAcrossRestartsAndTokenChanges() {
        secrets.storedToken = token
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        for index in 0 ..< 6 {
            runner.setEnabled(false)
            runner.setEnabled(true)
            if index % 2 == 0 {
                _ = runner.setToken(index % 4 == 0 ? otherToken : token)
            }
        }
        XCTAssertTrue(waitFor { self.runner.status.state == .polling })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(transport.maxParallelPolls, 1, "two getUpdates at once would conflict")
        XCTAssertLessThanOrEqual(runner.loops, 7)
    }

    func testTurningOffStopsPollingAtOnce() {
        secrets.storedToken = token
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { _ in self.transport.parkedPolls == 1 })
        runner.setEnabled(false)
        XCTAssertTrue(waitFor(1) { self.transport.parkedPolls == 0 }, "the long poll is cancelled, not left to time out")
        let count = transport.snapshot().count
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(transport.snapshot().count, count)
        XCTAssertEqual(runner.status.state, .off)
    }

    func testNetworkErrorsBackOffAndRecover() {
        secrets.storedToken = token
        transport.updates = [.failure(.network("offline")), .failure(.server(502)), .failure(.conflict("other getUpdates")), .success([Any]())]
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.filter { $0.method == "getUpdates" }.count >= 4 })
        XCTAssertEqual(transport.snapshot().filter { $0.method == "getMe" }.count, 1, "a polling error doesn't validate the token again")
        XCTAssertTrue(waitFor { self.runner.status.state == .polling && self.runner.status.error == nil })
    }

    func testStrangersGetNothingUsefulAndNothingRuns() {
        secrets.storedToken = token
        pairOwner()
        var asked: [String] = []
        runner.ask = { request, _ in
            asked.append(request.text)
            return .success("done")
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([
            BotUpdates.message(1, from: 43, text: "delete all my chats"),
            BotUpdates.message(2, from: 43, text: "please"),
            BotUpdates.message(3, from: 44, chat: -100, type: "group", text: "hi"),
            BotUpdates.message(4, from: 43, text: "/pair ABCDEFGH")
        ]))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 5 } })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertTrue(transport.sent().isEmpty, "strangers get no reply at all, in private or in the group")
        TelegramBotRunner.securityQueue.sync {}
        let log = TelegramActivityLog.read(TelegramBotSecurityLog.url(root: root))
        XCTAssertEqual(log.entries.count, 3, "each ignored private message from a stranger is in the security log")
        XCTAssertTrue(log.entries.allSatisfy { $0.action == TelegramBotSecurityLog.action && $0.outcome == .blocked && $0.source == "bot" })
        XCTAssertTrue(log.entries.contains { $0.detail?.contains("delete all my chats") == true }, "the owner sees what they tried")
        XCTAssertTrue(log.entries.allSatisfy { $0.chat?.contains("43") == true })
        XCTAssertTrue(HarnessPaths(root: root).telegramActivityLogs.contains(TelegramBotSecurityLog.url(root: root)), "the Activity Log shows them")
    }

    func testPairingWithTheShownCodeMakesTheSenderTheOwner() throws {
        secrets.storedToken = token
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, from: 43, text: "/pair AAAAAAAA")]))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 2 } })
        XCTAssertNil(secrets.storedOwner, "without a code shown on the Mac nobody pairs")
        let code = try runner.beginPairing().get()
        XCTAssertEqual(runner.status.pairing, code)
        transport.push(.success([BotUpdates.message(2, from: 42, text: "/pair WRNG2345")]))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 3 } })
        XCTAssertNil(secrets.storedOwner)
        XCTAssertEqual(runner.status.pairing?.failures, 1, "the Mac can show that a wrong code was tried")
        XCTAssertTrue(transport.sent().isEmpty, "a missing or wrong code gets no reply")
        transport.push(.success([BotUpdates.message(3, from: 42, text: "/pair \(code.display)")]))
        XCTAssertTrue(transport.wait { $0.filter { $0.method == "sendMessage" }.count == 1 })
        XCTAssertEqual(transport.sent().map(\.text), [TelegramBotRunner.pairedReply])
        XCTAssertEqual(transport.sent().map(\.chat), [42])
        XCTAssertEqual(secrets.storedOwner?.userId, 42)
        XCTAssertEqual(secrets.storedOwner?.chatId, 42)
        XCTAssertNil(runner.status.pairing, "the code is used up")
        XCTAssertEqual(runner.beginPairing(), .failure(HarnessFailure("The bot is already paired. Unpair it first.")))
        runner.unpair()
        XCTAssertNil(secrets.storedOwner)
        XCTAssertNil(runner.status.owner)
    }

    func testPairingSpamWithoutACodeGetsNoReply() {
        secrets.storedToken = token
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success((1 ... 6).map { BotUpdates.message(Int64($0), from: 43, text: "/pair CODE\($0)XYZ") }))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 7 } })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(transport.sent().isEmpty)
        XCTAssertNil(secrets.storedOwner)
    }

    func testTheOwnersMessageRunsAsATurnAndTheReplyComesBackInParts() {
        secrets.storedToken = token
        pairOwner()
        let reply = String(repeating: "a", count: 3990) + "\n\n" + "second part"
        let gate = DispatchSemaphore(value: 0)
        var asked: [String] = []
        runner.ask = { request, _ in
            asked.append(request.text)
            gate.wait()
            return .success(reply)
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "what's new?")]))
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "sendChatAction" } }, "typing shows while the agent works")
        XCTAssertTrue(runner.status.busy)
        runner.noteConfirmation("Send a message to Mom?")
        runner.noteConfirmation("Send a message to Mom?")
        XCTAssertTrue(transport.wait { $0.filter { $0.method == "sendMessage" }.count == 1 })
        XCTAssertTrue(transport.sent().first?.text.contains("Confirm or decline it there") == true, "a confirmation is never answered from Telegram")
        gate.signal()
        XCTAssertTrue(transport.wait { $0.filter { $0.method == "sendMessage" }.count == 3 })
        XCTAssertEqual(asked, ["what's new?"])
        XCTAssertEqual(transport.sent().dropFirst().map(\.text), [String(repeating: "a", count: 3990), "second part"])
        XCTAssertTrue(transport.sent().allSatisfy { $0.chat == 42 })
        XCTAssertTrue(waitFor { !self.runner.status.busy })
        runner.noteConfirmation("Later")
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(transport.sent().count, 3, "confirmations outside a bot turn aren't reported")
    }

    func testAReplyIsDroppedWhenTheOwnerIsUnpairedMeanwhile() {
        secrets.storedToken = token
        pairOwner()
        let started = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        runner.ask = { _, _ in
            started.signal()
            gate.wait()
            return .success("secret answer")
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "read my mail")]))
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        runner.unpair()
        gate.signal()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(transport.sent().contains { $0.text == "secret answer" })
    }

    func testStopAndDeliveryGoOnlyToTheOwner() {
        secrets.storedToken = token
        var stops = 0
        runner.stopTurn = { stops += 1 }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        runner.deliver("a background task finished")
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(transport.sent().isEmpty, "nothing goes out before pairing")
        runner.shutdown()
        pairOwner()
        runner = makeRunner()
        runner.stopTurn = { stops += 1 }
        runner.startIfEnabled()
        XCTAssertTrue(transport.wait { $0.filter { $0.method == "getUpdates" }.count >= 2 })
        transport.push(.success([BotUpdates.message(1, from: 43, text: "/stop"), BotUpdates.message(2, text: "/stop")]))
        XCTAssertTrue(waitFor { stops == 1 })
        runner.deliver("a background task finished")
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["text"] as? String) == "a background task finished" } })
        XCTAssertEqual(transport.sent().last?.chat, 42)
    }

    func testANewTokenNeedsPairingAgain() {
        secrets.storedToken = token
        pairOwner()
        runner.startIfEnabled()
        XCTAssertNotNil(runner.status.owner)
        XCTAssertNil(runner.setToken(token).failureMessage)
        XCTAssertNotNil(secrets.storedOwner, "saving the same token keeps the pairing")
        XCTAssertNil(runner.setToken(otherToken).failureMessage)
        XCTAssertNil(secrets.storedOwner)
        XCTAssertNil(runner.status.owner)
        runner.removeToken()
        XCTAssertNil(secrets.storedToken)
        XCTAssertFalse(runner.status.enabled)
    }
}

final class TelegramBotHarnessTests: XCTestCase {
    func testABotMessageTakesTheSameMessagePathAsTelegramsChat() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in "echo: \(text)" }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        var hooks = ClientHooks(link: { link })
        hooks.pending = pending
        var titles: [String: String] = [:]
        hooks.noteTitle = { chat, title in titles[chat] = title }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        let reader = TelegramBotTurn.Reader()
        var deltas: [String] = []
        let response = try server.localRequest(method: "POST", path: "/v1/message", json: TelegramBotTurn.request("what's new?"), timeout: 30) { deltas += reader.feed($0) }
        let lines = TelegramBotTurn.lines(response.body.isEmpty ? reader.body : response.body)
        XCTAssertEqual(lines.first?["turn"] != nil, true, "it is a live turn like Telegram's own")
        let reply = try TelegramBotTurn.outcome(status: response.status, lines: lines).get()
        XCTAssertTrue(reply.contains("what's new?"))
        XCTAssertTrue(deltas.joined().contains("what's new?"), "the answer streams in as it is written")
        XCTAssertEqual(titles[TelegramBotRunner.chat], TelegramBotRunner.title)
        XCTAssertTrue(hermes.requests.contains { String(decoding: $0.body, as: UTF8.self).contains("what's new?") })

        let stopped = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        var body = Data()
        let refused = try stopped.localRequest(method: "POST", path: "/v1/message", json: TelegramBotTurn.request("hi"), timeout: 30) { body.append($0) }
        XCTAssertEqual(TelegramBotTurn.outcome(status: refused.status, lines: TelegramBotTurn.lines(refused.body.isEmpty ? body : refused.body)), .failure(HarnessFailure("The agent isn't running. Start it in Dictator.")))
    }

    func testTheConfirmRoutesReachTheDeskAndSayNoneWithoutIt() throws {
        var hooks = ClientHooks(link: { nil })
        var asked: [TelegramBotAsk] = []
        hooks.confirmDesk = TelegramBotConfirmDesk { ask, _, _ in
            asked.append(ask)
            return nil
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        func post(_ server: ClientServer, _ path: String, _ json: [String: Any]) throws -> [String: Any] {
            var streamed = Data()
            let response = try server.localRequest(method: "POST", path: path, json: json, timeout: 10) { streamed.append($0) }
            XCTAssertEqual(response.status, 200)
            return (try JSONSerialization.jsonObject(with: response.body.isEmpty ? streamed : response.body) as? [String: Any]) ?? [:]
        }
        XCTAssertEqual(try post(server, "/v1/confirm", ["id": "route-test-0001", "kind": "send_message", "title": "Send as you?", "text": "hi", "action": "Send"])["answer"] as? String, "none")
        XCTAssertEqual(asked.map(\.kind), ["send_message"])
        XCTAssertEqual(try post(server, "/v1/confirm/resolve", ["id": "route-test-0001", "approved": true])["ok"] as? Bool, false)
        let bare = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertEqual(try post(bare, "/v1/confirm", ["id": "route-test-0002", "kind": "send_message", "title": "x"])["answer"] as? String, "none")
    }

    func testTurnOutcomes() {
        XCTAssertEqual(TelegramBotTurn.outcome(status: 200, lines: [["turn": "t"], ["delta": "a"], ["reply": "done"]]), .success("done"))
        XCTAssertEqual(TelegramBotTurn.outcome(status: 200, lines: [["turn": "t"], ["stopped": true]]), .failure(HarnessFailure("Stopped.")))
        XCTAssertEqual(TelegramBotTurn.outcome(status: 200, lines: [["turn": "t"], ["error": "boom"]]), .failure(HarnessFailure("boom")))
        XCTAssertEqual(TelegramBotTurn.outcome(status: 200, lines: [["turn": "t"]]), .failure(HarnessFailure(TelegramBotTurn.lateReply)))
        XCTAssertEqual(TelegramBotTurn.outcome(status: 503, lines: []), .failure(HarnessFailure("Dictator couldn't take the message (HTTP 503).")))
    }

    func testPostsForTheBotChatGoToTheBotNeverToTelegram() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-bot-harness-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.telegram-bot.\(getpid())"))
        harness.tasks.post(chat: TelegramBotRunner.chat, text: "report for the phone")
        harness.tasks.post(chat: "42", text: "report for Telegram")
        harness.tasks.flushSave()
        let saved = (try? String(contentsOf: harness.paths.backgroundTasks)) ?? ""
        XCTAssertFalse(saved.contains("report for the phone"))
        XCTAssertTrue(saved.contains("report for Telegram"))
        XCTAssertEqual(harness.telegramBot.status.state, .off)
    }
}

final class TelegramBotStreamTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    var transport: FakeBotTransport!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var slept: [TimeInterval] = []
    var allowed = true

    override func setUp() {
        transport = FakeBotTransport()
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        slept = []
        allowed = true
    }

    func makeStream(limit: Int = TelegramBotReply.limit) -> TelegramBotReplyStream {
        return TelegramBotReplyStream(api: TelegramBotAPI(transport: transport, token: token), chat: 42, journal: Journal(url: nil), now: { [unowned self] in self.clock }, sleep: { [unowned self] seconds in
            self.slept.append(seconds)
            self.advance(seconds)
        }, limit: limit, allowed: { [unowned self] in self.allowed })
    }

    func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    static let notModified = TelegramBotAPIError.from(status: 400, body: Data(#"{"ok":false,"error_code":400,"description":"Bad Request: message is not modified: specified new message content and reply markup are exactly the same as a current content and reply markup of the message"}"#.utf8))!

    func testTheFirstMessageGoesOutAfterAMomentOrOnceThereIsEnoughText() {
        let stream = makeStream()
        stream.append("\n ")
        advance(1)
        stream.pump()
        XCTAssertTrue(transport.sent().isEmpty, "whitespace alone is not an answer yet")
        stream.append("Sure")
        advance(0.3)
        stream.pump()
        XCTAssertTrue(transport.sent().isEmpty, "a few letters wait a moment for more")
        stream.append(", one sec")
        advance(0.35)
        stream.pump()
        XCTAssertEqual(transport.sent().map(\.text), ["Sure, one sec"])
        XCTAssertEqual(transport.sent().first?.chat, 42)

        let quick = makeStream()
        quick.append(String(repeating: "word ", count: 9))
        XCTAssertEqual(transport.sent().count, 2, "enough text goes out at once, without waiting")
        XCTAssertEqual(transport.sent().last?.text, String(repeating: "word ", count: 9).trimmingCharacters(in: .whitespaces))
        XCTAssertNil(transport.snapshot().first?.parameters["parse_mode"], "plain text only")
    }

    func testEditsComeAtMostOncePerIntervalAndOnlyWhenTheTextChanged() {
        let stream = makeStream()
        let opening = "Here is what I found in your calendar for today:"
        stream.append(opening)
        XCTAssertEqual(transport.sent().map(\.text), [opening])
        stream.append(" a standup")
        advance(0.5)
        stream.pump()
        stream.append(" at 10")
        advance(0.5)
        stream.pump()
        XCTAssertTrue(transport.edits().isEmpty, "no edit sooner than the interval")
        advance(0.3)
        stream.pump()
        XCTAssertEqual(transport.edits().map(\.text), [opening + " a standup at 10"], "one edit with everything so far")
        XCTAssertEqual(transport.edits().first?.message, 101)
        advance(5)
        stream.pump()
        stream.append("  \n")
        advance(5)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 1, "nothing new to show, no edit")
        stream.append("and lunch.")
        stream.pump()
        XCTAssertEqual(transport.edits().map(\.text).last, opening + " a standup at 10  \nand lunch.")
        XCTAssertEqual(transport.sent().count, 1, "it stays one message")
    }

    func testARateLimitedEditWaitsForRetryAfter() {
        let stream = makeStream()
        let start = String(repeating: "a", count: 50)
        stream.append(start)
        transport.script("editMessageText", .failure(.rateLimited(retryAfter: 5)))
        stream.append("b")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 1, "tried once and was told to slow down")
        stream.append("c")
        advance(1.3)
        stream.pump()
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 1, "no edit inside retry_after")
        advance(2.5)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 2)
        XCTAssertEqual(transport.edits().last?.text, start + "bc")
        XCTAssertEqual(stream.phase, .streaming)
    }

    func testNotModifiedIsSuccessAndARefusedEditStopsTheStreamingEdits() throws {
        transport.script("editMessageText", .failure(TelegramBotStreamTests.notModified))
        try TelegramBotAPI(transport: transport, token: token).editMessageText(chat: 42, message: 7, text: "same").get()
        XCTAssertEqual(transport.edits().map(\.message), [7])

        let stream = makeStream()
        let start = String(repeating: "x", count: 45)
        stream.append(start)
        transport.script("editMessageText", .failure(TelegramBotStreamTests.notModified), .failure(.refused(code: 400, description: "Bad Request: message to edit not found")))
        stream.append(" more")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(stream.phase, .streaming, "\"message is not modified\" means it already shows this text")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 2, "and that text isn't sent again")
        stream.append(" again")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(stream.phase, .halted)
        stream.append(" and again")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().count, 3, "a refused edit stops the streaming edits")
        transport.script("editMessageText", .failure(.refused(code: 400, description: "Bad Request: message to edit not found")))
        stream.finish(start + " more again and again")
        XCTAssertEqual(transport.sent().map(\.text), [start, start + " more again and again"], "the final answer still arrives, as a new message")
        XCTAssertEqual(stream.phase, .done)
    }

    func testOverflowEndsTheMessageAtASplitPointAndContinuesInANewOne() {
        let stream = makeStream(limit: 60)
        let first = "One two three four five six seven eight nine ten."
        stream.append("One two three four five six seven eight")
        advance(0.65)
        stream.pump()
        XCTAssertEqual(transport.sent().map(\.text), ["One two three four five six seven eight"])
        stream.append(" nine ten.\n\nEleven twelve thirteen fourteen")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().map(\.text), [first], "the full message ends at the paragraph break")
        XCTAssertEqual(transport.sent().count, 1, "one write per interval")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.sent().map(\.text).last, "Eleven twelve thirteen fourteen")
        stream.append(" fifteen")
        advance(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().last?.message, 102, "the new message is the one that grows")
        XCTAssertEqual(transport.edits().last?.text, "Eleven twelve thirteen fourteen fifteen")
        let writes = transport.snapshot().count
        stream.finish(first + "\n\nEleven twelve thirteen fourteen fifteen")
        XCTAssertEqual(transport.snapshot().count, writes, "the final text is what already shows, so nothing is written")
        XCTAssertTrue((transport.sent().map(\.text) + transport.edits().map(\.text)).allSatisfy { $0.utf16.count <= 60 })

        let words = makeStream(limit: 60)
        words.append(String(repeating: "word ", count: 20))
        XCTAssertEqual(transport.sent().last?.text, String(repeating: "word ", count: 12).trimmingCharacters(in: .whitespaces), "without line breaks it splits between words")
    }

    func testTheFinalTextWins() {
        let stream = makeStream()
        stream.append("Let me look at your calendar first, one moment please.")
        XCTAssertEqual(transport.sent().count, 1)
        stream.finish("Let me look at your calendar first, one moment please.")
        XCTAssertTrue(transport.edits().isEmpty, "a final text that already shows needs no edit")

        let replaced = makeStream()
        replaced.append("Let me look at your calendar first, one moment please.")
        replaced.append(" Checking the work calendar")
        replaced.finish("You have two meetings today.")
        XCTAssertEqual(transport.edits().map(\.text), ["You have two meetings today."], "the final edit lands at once, past the interval")
        XCTAssertEqual(transport.edits().last?.message, 102)

        let shorter = makeStream(limit: 60)
        shorter.append("Let me look at your calendar first, one moment please.")
        shorter.append(" Checking the work calendar and the family calendar too.")
        advance(1.3)
        shorter.pump()
        advance(1.3)
        shorter.pump()
        XCTAssertEqual(transport.sent().map(\.text).suffix(2), ["Let me look at your calendar first, one moment please.", "Checking the work calendar and the family calendar too."])
        shorter.finish("You have two meetings today.")
        XCTAssertEqual(transport.edits().last?.message, 103)
        XCTAssertEqual(transport.edits().last?.text, "You have two meetings today.")
        XCTAssertEqual(transport.deleted(), [104], "a streamed message the final answer doesn't need is removed")

        let empty = makeStream()
        empty.finish("  ")
        XCTAssertEqual(transport.sent().last?.text, TelegramBotReplyStream.emptyReply)
    }

    func testAFinalWriteThatIsRateLimitedWaitsAndRetries() {
        let stream = makeStream()
        let start = String(repeating: "y", count: 45)
        stream.append(start)
        transport.script("editMessageText", .failure(.rateLimited(retryAfter: 3)))
        stream.finish(start + " done")
        XCTAssertEqual(slept, [3])
        XCTAssertEqual(transport.edits().map(\.text), [start + " done", start + " done"])
    }

    func testAStoppedTurnKeepsTheTextSoFarAndSaysItStopped() {
        let stream = makeStream()
        stream.append("Working on it: first I check the inbox, then")
        XCTAssertEqual(transport.sent().count, 1)
        stream.append(" the calendar")
        advance(0.2)
        stream.stop(TelegramBotReplyStream.stoppedNote)
        XCTAssertEqual(transport.edits().map(\.text), ["Working on it: first I check the inbox, then the calendar\n\n" + TelegramBotReplyStream.stoppedNote])
        XCTAssertEqual(stream.phase, .done)
        stream.append(" and more")
        advance(5)
        stream.pump()
        stream.finish("late")
        XCTAssertEqual(transport.snapshot().count, 2, "nothing is written after the end")

        let silent = makeStream()
        silent.stop(TelegramBotReplyStream.stoppedNote)
        XCTAssertEqual(transport.sent().last?.text, TelegramBotReplyStream.stoppedNote)
    }

    func testNothingIsWrittenOnceTheBotIsOffOrUnpaired() {
        let stream = makeStream()
        stream.append(String(repeating: "z", count: 45))
        XCTAssertEqual(transport.sent().count, 1)
        allowed = false
        stream.append(" secret")
        advance(2)
        stream.pump()
        stream.finish("secret answer")
        XCTAssertEqual(transport.snapshot().count, 1)
        XCTAssertEqual(stream.phase, .done)
    }
}

final class TelegramBotStreamingRunnerTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    var root: URL!
    var transport: FakeBotTransport!
    var secrets: MemoryBotSecrets!
    var runner: TelegramBotRunner!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-bot-stream-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        transport = FakeBotTransport()
        secrets = MemoryBotSecrets()
        secrets.storedToken = token
        secrets.storedOwner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())
        runner = TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: Journal(url: nil), backoff: TelegramBotBackoff(base: 0.05, cap: 0.2), pollTimeout: 1)
    }

    override func tearDown() {
        runner.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    func testTheAnswerStreamsIntoOneMessageThatIsEditedAndEndsWithTheFinalText() {
        let opening = "Looking at your calendar for this afternoon now"
        runner.ask = { [transport] _, onEvent in
            onEvent(.delta(opening))
            XCTAssertTrue(transport!.wait { $0.contains { $0.method == "sendMessage" } }, "the first text goes out while the agent still works")
            onEvent(.delta(": a standup"))
            XCTAssertTrue(transport!.wait { $0.contains { $0.method == "editMessageText" } }, "and then it is edited as it grows")
            onEvent(.delta(" and a review"))
            return .success(opening + ": a standup and a review at 4.")
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "what's on today?")]))
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["text"] as? String) == opening + ": a standup and a review at 4." } })
        XCTAssertEqual(transport.sent().map(\.text), [opening], "one message for the whole answer")
        XCTAssertEqual(transport.edits().first?.text, opening + ": a standup")
        XCTAssertTrue(transport.edits().allSatisfy { $0.message == 101 })
        XCTAssertTrue(transport.snapshot().contains { $0.method == "sendChatAction" }, "typing still shows")
    }

    func testAStoppedTurnEndsTheStreamedMessageWithANote() {
        let partial = "Working on it: first I check the inbox, then the calendar"
        runner.ask = { [transport] _, onEvent in
            onEvent(.delta(partial))
            XCTAssertTrue(transport!.wait { $0.contains { $0.method == "sendMessage" } })
            return .failure(HarnessFailure(TelegramBotTurn.stopped))
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "tidy my inbox")]))
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "editMessageText" } })
        XCTAssertEqual(transport.edits().last?.text, partial + "\n\n" + TelegramBotReplyStream.stoppedNote)
        XCTAssertEqual(transport.sent().count, 1)
    }

    func testAFailureWithNothingStreamedIsStillOneWarning() {
        runner.ask = { _, _ in .failure(HarnessFailure("boom")) }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "hi")]))
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "sendMessage" } })
        XCTAssertEqual(transport.sent().map(\.text), ["⚠️ boom"])
    }

    func testDeltasAfterAnUnpairAreNotSent() {
        let started = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        runner.ask = { _, onEvent in
            started.signal()
            gate.wait()
            onEvent(.delta("the secret part of the answer that is long enough to send"))
            Thread.sleep(forTimeInterval: 0.2)
            return .success("the secret part of the answer that is long enough to send")
        }
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "read my mail")]))
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        runner.unpair()
        gate.signal()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(transport.sent().isEmpty)
        XCTAssertTrue(transport.edits().isEmpty)
    }
}

final class TelegramBotTurnReaderTests: XCTestCase {
    func testDeltasAreReadFromLinesSplitAcrossChunks() {
        let reader = TelegramBotTurn.Reader()
        let lines: [String] = [#"{"turn":"t1"}"#, #"{"delta":"Привет, "}"#, #"{"progress":{"type":"status"}}"#, #"{"delta":"👍 мир"}"#, #"{"reply":"Привет, 👍 мир"}"#]
        let body = Data(lines.map { $0 + "\n" }.joined().utf8)
        var deltas: [String] = []
        var offset = 0
        for size in [3, 17, 1, 40, 2, 9, 1000] where offset < body.count {
            let end = min(body.count, offset + size)
            deltas += reader.feed(body.subdata(in: offset ..< end))
            offset = end
        }
        XCTAssertEqual(offset, body.count)
        XCTAssertEqual(deltas, ["Привет, ", "👍 мир"])
        XCTAssertEqual(reader.body, body)
        XCTAssertEqual(TelegramBotTurn.outcome(status: 200, lines: TelegramBotTurn.lines(reader.body)), .success("Привет, 👍 мир"))
    }
}

final class TelegramBotIncomingMediaTests: XCTestCase {
    let owner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())

    func media(_ extra: [String: Any], caption: String? = nil, album: String? = nil) -> TelegramBotIncoming? {
        var fields = extra
        if let caption {
            fields["caption"] = caption
        }
        if let album {
            fields["media_group_id"] = album
        }
        var update = BotUpdates.message(1, text: nil, extra: fields)
        var message = update["message"] as? [String: Any] ?? [:]
        var from = message["from"] as? [String: Any] ?? [:]
        from["language_code"] = "ru"
        message["from"] = from
        update["message"] = message
        if case let .ownerMedia(incoming) = TelegramBotInbox.classify(update, owner: owner, now: Date()) {
            return incoming
        }
        return nil
    }

    func testEveryKindOfOwnerMessageBecomesFilesOrText() {
        let photo = media(["photo": [["file_id": "small", "width": 90, "height": 90, "file_size": 1000], ["file_id": "big", "width": 1280, "height": 960, "file_size": 90000], ["file_id": "mid", "width": 320, "height": 240, "file_size": 9000]]], caption: "what is this?")
        XCTAssertEqual(photo?.files, [TelegramBotAttachment(kind: .photo, fileId: "big", name: "photo.jpg", mimeType: "image/jpeg", size: 90000)], "the largest size")
        XCTAssertEqual(photo?.caption, "what is this?")
        XCTAssertEqual(photo?.languages, ["ru"])

        XCTAssertEqual(media(["document": ["file_id": "d1", "file_name": "report.pdf", "mime_type": "application/pdf", "file_size": 5000]])?.files, [TelegramBotAttachment(kind: .document, fileId: "d1", name: "report.pdf", mimeType: "application/pdf", size: 5000)])
        XCTAssertEqual(media(["document": ["file_id": "d2"]])?.files.first?.name, "file")
        XCTAssertEqual(media(["video": ["file_id": "v1", "width": 1920, "height": 1080, "duration": 12, "mime_type": "video/mp4"]])?.files.first, TelegramBotAttachment(kind: .video, fileId: "v1", name: "video.mp4", mimeType: "video/mp4", size: nil))
        XCTAssertEqual(media(["video_note": ["file_id": "n1", "length": 384, "duration": 8, "file_size": 300]])?.files.first, TelegramBotAttachment(kind: .videoNote, fileId: "n1", name: "video-note.mp4", mimeType: "video/mp4", size: 300))
        let gif = media(["animation": ["file_id": "a1", "width": 320, "height": 200, "duration": 3, "file_name": "cat.mp4", "mime_type": "video/mp4"], "document": ["file_id": "a1", "file_name": "cat.mp4", "mime_type": "video/mp4"]])
        XCTAssertEqual(gif?.files, [TelegramBotAttachment(kind: .animation, fileId: "a1", name: "cat.mp4", mimeType: "video/mp4", size: nil)], "an animation also comes as a document; it is attached once")
        XCTAssertEqual(media(["audio": ["file_id": "m1", "duration": 200, "performer": "Artist", "title": "Song", "file_name": "song.mp3", "mime_type": "audio/mpeg"]])?.files.first, TelegramBotAttachment(kind: .audio, fileId: "m1", name: "song.mp3", mimeType: "audio/mpeg", size: nil))
        XCTAssertTrue(media(["audio": ["file_id": "m1", "duration": 200, "performer": "Artist", "title": "Song"]])?.notes.first?.contains("Artist – Song") == true)

        let voice = media(["voice": ["file_id": "o1", "duration": 4, "mime_type": "audio/ogg", "file_size": 7000]])
        XCTAssertEqual(voice?.voice, TelegramBotAttachment(kind: .voice, fileId: "o1", name: "voice.ogg", mimeType: "audio/ogg", size: 7000), "a voice note is transcribed like the assistant's voice messages")
        XCTAssertEqual(voice?.files, [])

        let sticker = media(["sticker": ["file_id": "s1", "width": 512, "height": 512, "is_animated": false, "is_video": false, "emoji": "😂", "set_name": "Funny"]])
        XCTAssertEqual(sticker?.files.first, TelegramBotAttachment(kind: .sticker, fileId: "s1", name: "sticker.webp", mimeType: "image/webp", size: nil))
        XCTAssertTrue(sticker?.notes.first?.contains("😂") == true)
        XCTAssertEqual(media(["sticker": ["file_id": "s2", "is_animated": true, "is_video": false]])?.files.first?.mimeType, "application/x-tgsticker")
        XCTAssertEqual(media(["sticker": ["file_id": "s3", "is_animated": false, "is_video": true]])?.files.first?.name, "sticker.webm")

        let location = media(["location": ["latitude": 55.7558, "longitude": 37.6173, "horizontal_accuracy": 25]])
        XCTAssertEqual(location?.files, [])
        XCTAssertTrue(location?.notes.first?.contains("55.75580, 37.61730") == true)
        let venue = media(["location": ["latitude": 48.8584, "longitude": 2.2945], "venue": ["location": ["latitude": 48.8584, "longitude": 2.2945], "title": "Eiffel Tower", "address": "Champ de Mars"]])
        XCTAssertEqual(venue?.notes.count, 1, "a venue also carries a location; it is described once")
        XCTAssertTrue(venue?.notes.first?.contains("Eiffel Tower") == true && venue?.notes.first?.contains("Champ de Mars") == true)
        let contact = media(["contact": ["phone_number": "+15550100", "first_name": "Ann", "last_name": "Lee", "vcard": "BEGIN:VCARD\nEMAIL:ann@example.com\nEND:VCARD"]])
        XCTAssertTrue(contact?.notes.first?.contains("Ann Lee") == true && contact?.notes.first?.contains("+15550100") == true && contact?.notes.first?.contains("ann@example.com") == true)
        let poll = media(["poll": ["id": "p", "question": "Lunch?", "options": [["text": "Pizza", "voter_count": 3], ["text": "Sushi", "voter_count": 1]], "total_voter_count": 4, "is_closed": false, "is_anonymous": true, "type": "regular", "allows_multiple_answers": false]])
        XCTAssertTrue(poll?.notes.first?.contains("Lunch?") == true && poll?.notes.first?.contains("Pizza (3)") == true && poll?.notes.first?.contains("Sushi (1)") == true)
        XCTAssertTrue(media(["dice": ["emoji": "🎲", "value": 4]])?.notes.first?.contains("4") == true)
        XCTAssertEqual(media(["photo": [["file_id": "p1", "width": 10, "height": 10]]], album: "g1")?.album, "g1")
    }

    func testOnlyTheOwnersMediaRunsAndUnknownKindsGetTheNotice() {
        let now = Date()
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(1, from: 43, text: nil, extra: ["photo": [["file_id": "p", "width": 1, "height": 1]]]), owner: owner, now: now), .stranger(user: 43, chat: 43))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(2, text: nil, extra: ["game": ["title": "x"]]), owner: owner, now: now), .ownerNotice(.unsupported))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(3, text: nil, extra: ["voice": ["file_id": "o", "duration": 1], "forward_origin": ["type": "user"]]), owner: owner, now: now), .ownerNotice(.forwarded))
        XCTAssertEqual(TelegramBotInbox.classify(BotUpdates.message(4, text: nil, date: now.addingTimeInterval(-TelegramBotInbox.staleAfter - 5), extra: ["voice": ["file_id": "o", "duration": 1]]), owner: owner, now: now), .ownerNotice(.stale))
    }

    func testAlbumPartsMergeIntoOneMessage() {
        var first = TelegramBotIncoming(caption: "trip photos", files: [TelegramBotAttachment(kind: .photo, fileId: "1", name: "photo.jpg", mimeType: "image/jpeg", size: nil)], album: "g")
        first.merge(TelegramBotIncoming(files: [TelegramBotAttachment(kind: .video, fileId: "2", name: "video.mp4", mimeType: "video/mp4", size: nil)], album: "g"))
        XCTAssertEqual(first.files.map(\.fileId), ["1", "2"])
        XCTAssertEqual(first.caption, "trip photos")
    }
}

final class TelegramBotOutgoingMediaTests: XCTestCase {
    func file(_ name: String, mime: String, bytes: Int = 3, voice: [String: Any]? = nil) -> [String: Any] {
        var file: [String: Any] = ["name": name, "mime": mime, "data": Data(repeating: 7, count: bytes).base64EncodedString()]
        if let voice {
            file["voice"] = voice
        }
        return file
    }

    func testEachKindOfFileGoesWithItsOwnMethod() {
        func first(_ params: [String: Any]) -> (method: String, field: String, fields: [String: String])? {
            guard case let .upload(method, form)? = TelegramBotOutgoing.plan(params, chat: 42).first else { return nil }
            return (method, form.fileField, Dictionary(form.fields.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 }))
        }
        let photo = first(["chat": "-268268", "text": "chart", "file": file("chart.png", mime: "image/png")])
        XCTAssertEqual(photo?.method, "sendPhoto")
        XCTAssertEqual(photo?.field, "photo")
        XCTAssertEqual(photo?.fields["chat_id"], "42")
        XCTAssertEqual(photo?.fields["caption"], "chart")
        XCTAssertNil(photo?.fields["parse_mode"])
        XCTAssertEqual(first(["file": file("big.jpg", mime: "image/jpeg", bytes: TelegramBotOutgoing.photoLimit + 1)])?.method, "sendDocument", "a photo over 10 MB goes as a file")
        XCTAssertEqual(first(["file": file("fun.gif", mime: "image/gif")])?.method, "sendAnimation")
        let voice = first(["file": file("reply.ogg", mime: "audio/ogg", voice: ["duration": 7, "waveform": "AAEC"])])
        XCTAssertEqual(voice?.method, "sendVoice")
        XCTAssertEqual(voice?.field, "voice")
        XCTAssertEqual(voice?.fields["duration"], "7")
        XCTAssertEqual(first(["file": file("song.mp3", mime: "audio/mpeg")])?.method, "sendAudio")
        XCTAssertEqual(first(["file": file("talk.m4a", mime: "audio/mp4")])?.method, "sendAudio")
        XCTAssertEqual(first(["file": file("noise.wav", mime: "audio/wav")])?.method, "sendDocument")
        let video = first(["file": file("clip.mp4", mime: "video/mp4")])
        XCTAssertEqual(video?.method, "sendVideo")
        XCTAssertEqual(video?.fields["supports_streaming"], "true")
        XCTAssertEqual(first(["file": file("clip.mov", mime: "video/quicktime")])?.method, "sendDocument")
        XCTAssertEqual(first(["file": file("report.pdf", mime: "application/pdf")])?.method, "sendDocument")
    }

    func testALongCaptionFollowsTheFileAsText() {
        let caption = String(repeating: "word ", count: 300).trimmingCharacters(in: .whitespaces)
        let steps = TelegramBotOutgoing.plan(["text": caption, "file": file("a.pdf", mime: "application/pdf")], chat: 42)
        XCTAssertEqual(steps.count, 2)
        guard case let .upload(_, form) = steps[0], case let .text(text) = steps[1] else {
            return XCTFail("the file, then the text")
        }
        XCTAssertFalse(form.fields.contains { $0.name == "caption" })
        XCTAssertEqual(text, caption)
    }

    func testWidgetsBecomeAShortTextNote() {
        let steps = TelegramBotOutgoing.plan(["text": "Dubai weather", "widget": ["html": "<div>31°C</div>", "name": "dubai-weather", "width": 300, "height": 200]], chat: 42)
        guard case let .text(text)? = steps.first, steps.count == 1 else {
            return XCTFail("one text message")
        }
        XCTAssertTrue(text.contains("Dubai weather"))
        XCTAssertTrue(text.contains("Mac"))
        XCTAssertFalse(text.contains("<div>"))
        guard case let .text(untitled)? = TelegramBotOutgoing.plan(["text": "", "widget": ["html": "<b>x</b>"]], chat: 42).first else {
            return XCTFail("a widget without a caption still says something")
        }
        XCTAssertFalse(untitled.isEmpty)
        XCTAssertTrue(TelegramBotOutgoing.plan(["text": "", "file": ["name": "x", "mime": "image/png", "data": "not base64!"]], chat: 42).isEmpty, "a broken file is not sent")
    }

    func testTheMultipartBodyHasEachFieldAndTheFile() {
        let form = TelegramBotForm(fields: [.init(name: "chat_id", value: "42"), .init(name: "caption", value: "Привет")], fileField: "photo", file: TelegramBotFile(name: "a \"b\"\r\nc.png", mimeType: "image/png", data: Data([0, 1, 2])))
        let body = form.body(boundary: "XyZ")
        var expected = Data("--XyZ\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n42\r\n".utf8)
        expected += Data("--XyZ\r\nContent-Disposition: form-data; name=\"caption\"\r\n\r\nПривет\r\n".utf8)
        expected += Data("--XyZ\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"a _b___c.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
        expected += Data([0, 1, 2])
        expected += Data("\r\n--XyZ--\r\n".utf8)
        XCTAssertEqual(body, expected)
        let odd = TelegramBotForm(fields: [], fileField: "document", file: TelegramBotFile(name: "x", mimeType: "text/html\r\nX-Evil: 1", data: Data()))
        XCTAssertTrue(String(decoding: odd.body(boundary: "B"), as: UTF8.self).contains("Content-Type: application/octet-stream\r\n"), "a strange type can't add headers")
    }
}

final class TelegramBotMediaRunnerTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    var root: URL!
    var transport: FakeBotTransport!
    var secrets: MemoryBotSecrets!
    var runner: TelegramBotRunner!
    var requests: [TelegramBotRequest] = []
    let lock = NSLock()

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-bot-media-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        transport = FakeBotTransport()
        secrets = MemoryBotSecrets()
        secrets.storedToken = token
        secrets.storedOwner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())
        runner = TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: Journal(url: nil), backoff: TelegramBotBackoff(base: 0.05, cap: 0.2), pollTimeout: 1, albumWait: 0.3)
        requests = []
        runner.ask = { [weak self] request, _ in
            self?.lock.lock()
            self?.requests.append(request)
            self?.lock.unlock()
            return .success("got it")
        }
    }

    override func tearDown() {
        runner.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    var asked: [TelegramBotRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func waitFor(_ timeout: TimeInterval = 5, _ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !check() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }

    func start() {
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
    }

    func testAPhotoIsDownloadedAndGoesToTheAgentWithItsCaption() {
        transport.stored["big"] = Data([1, 2, 3, 4])
        start()
        transport.push(.success([BotUpdates.message(1, text: nil, extra: ["caption": "what is this?", "photo": [["file_id": "small", "width": 90, "height": 90], ["file_id": "big", "width": 1280, "height": 960]]])]))
        XCTAssertTrue(waitFor { self.asked.count == 1 })
        let request = asked[0]
        XCTAssertEqual(request.files, [TelegramBotFile(name: "photo.jpg", mimeType: "image/jpeg", data: Data([1, 2, 3, 4]))])
        XCTAssertEqual(request.text, "what is this?")
        XCTAssertEqual(request.own, "what is this?", "only the caption counts as the owner's own words")
        XCTAssertEqual(transport.snapshot().filter { $0.method == "getFile" }.map { $0.parameters["file_id"] as? String }, ["big"])
        let json = TelegramBotTurn.request(request)
        XCTAssertEqual((json["files"] as? [[String: Any]])?.first?["mime_type"] as? String, "image/jpeg")
        XCTAssertEqual((json["files"] as? [[String: Any]])?.first?["data"] as? String, Data([1, 2, 3, 4]).base64EncodedString())
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["text"] as? String) == "got it" } })
    }

    func testAVoiceNoteGoesToTranscriptionLikeTheAssistantsVoiceMessages() {
        transport.stored["o1"] = Data([9, 9])
        runner.macLanguages = { ["en-GB", "ru-RU", "ru", "en"] }
        start()
        var update = BotUpdates.message(1, text: nil, extra: ["voice": ["file_id": "o1", "duration": 3, "mime_type": "audio/ogg"]])
        var message = update["message"] as! [String: Any]
        var from = message["from"] as! [String: Any]
        from["language_code"] = "en"
        message["from"] = from
        update["message"] = message
        transport.push(.success([update]))
        XCTAssertTrue(waitFor { self.asked.count == 1 })
        XCTAssertEqual(asked[0].audio, Data([9, 9]))
        XCTAssertEqual(asked[0].files, [])
        XCTAssertEqual(asked[0].text, "")
        let json = TelegramBotTurn.request(asked[0])
        XCTAssertEqual(json["audio"] as? String, Data([9, 9]).base64EncodedString())
        XCTAssertEqual(json["languages"] as? [String], ["en", "ru"], "an English Telegram on a Russian and English Mac lets Whisper pick between both")
    }

    func testVoiceLanguagesComeFromTheMacAndNeverForceTheOwnersAlone() {
        XCTAssertEqual(TelegramBotLanguages.candidates(owner: ["en"], mac: ["ru-RU", "en-US", "ru"]), ["ru", "en"])
        XCTAssertEqual(TelegramBotLanguages.candidates(owner: ["en"], mac: []), [], "nothing known about the Mac: no forced language")
        XCTAssertEqual(TelegramBotLanguages.candidates(owner: [], mac: ["de-DE"]), ["de"], "a one-language Mac may force it")
        XCTAssertEqual(TelegramBotLanguages.candidates(owner: ["en"], mac: ["de-DE"]), ["de", "en"])
        XCTAssertEqual(TelegramBotLanguages.candidates(owner: ["nb"], mac: ["iw-IL", "zh-Hans-CN", "x"]), ["he", "zh", "no"])
    }

    func testAnAlbumIsOneTurnEvenAcrossPolls() {
        transport.stored["p1"] = Data([1])
        transport.stored["p2"] = Data([2])
        transport.stored["v3"] = Data([3])
        start()
        transport.push(.success([
            BotUpdates.message(1, text: nil, extra: ["media_group_id": "g", "caption": "trip", "photo": [["file_id": "p1", "width": 10, "height": 10]]]),
            BotUpdates.message(2, text: nil, extra: ["media_group_id": "g", "photo": [["file_id": "p2", "width": 10, "height": 10]]])
        ]))
        Thread.sleep(forTimeInterval: 0.1)
        transport.push(.success([BotUpdates.message(3, text: nil, extra: ["media_group_id": "g", "video": ["file_id": "v3", "duration": 1, "width": 1, "height": 1]])]))
        XCTAssertTrue(waitFor { self.asked.count == 1 })
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(asked.count, 1, "the parts arrived together, so they are one message")
        XCTAssertEqual(asked[0].files.map(\.data), [Data([1]), Data([2]), Data([3])])
        XCTAssertEqual(asked[0].text, "trip")

        transport.stored["p4"] = Data([4])
        transport.push(.success([
            BotUpdates.message(4, text: nil, extra: ["media_group_id": "h", "photo": [["file_id": "p4", "width": 10, "height": 10]]]),
            BotUpdates.message(5, text: "and this text after it")
        ]))
        XCTAssertTrue(waitFor { self.asked.count == 3 })
        XCTAssertEqual(asked[1].files.map(\.data), [Data([4])], "an album ends when the next message comes, and keeps its place")
        XCTAssertEqual(asked[2].text, "and this text after it")
    }

    func testABrokenGuestMessageDoesNotSplitAnAlbum() {
        transport.stored["p1"] = Data([1])
        transport.stored["p2"] = Data([2])
        start()
        transport.push(.success([
            BotUpdates.message(1, text: nil, extra: ["media_group_id": "g", "caption": "trip", "photo": [["file_id": "p1", "width": 10, "height": 10]]]),
            ["update_id": 2, "guest_message": ["message_id": 9, "date": Int(Date().timeIntervalSince1970), "chat": ["id": -100_7, "type": "supergroup"], "sender_chat": ["id": -100_7, "type": "supergroup"], "from": ["id": 1087968824, "is_bot": true, "first_name": "Group"], "guest_query_id": "gq2", "text": "@bot hi"]],
            BotUpdates.message(3, text: nil, extra: ["media_group_id": "g", "photo": [["file_id": "p2", "width": 10, "height": 10]]])
        ]))
        XCTAssertTrue(waitFor { self.asked.count == 1 })
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].files.map(\.data), [Data([1]), Data([2])], "the album stays one message")
    }

    func testFilesOverTheBotLimitAreRefusedClearly() {
        transport.stored["huge"] = Data([1])
        transport.reportedSizes["huge"] = 25 * 1024 * 1024
        start()
        transport.push(.success([BotUpdates.message(1, text: nil, extra: ["caption": "transcribe", "video": ["file_id": "huge", "duration": 600, "width": 1, "height": 1, "file_size": 25 * 1024 * 1024]])]))
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "sendMessage" } })
        XCTAssertTrue(transport.sent().first?.text.contains("20 MB") == true)
        XCTAssertFalse(transport.snapshot().contains { $0.method == "getFile" }, "a file known to be too big isn't even asked for")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(asked.isEmpty, "a caption without its file isn't run")

        transport.stored["quiet"] = Data([1])
        transport.reportedSizes["quiet"] = 21 * 1024 * 1024
        transport.stored["ok"] = Data([5])
        transport.push(.success([BotUpdates.message(2, text: nil, extra: ["media_group_id": "m", "document": ["file_id": "quiet", "file_name": "big.zip"]]), BotUpdates.message(3, text: nil, extra: ["media_group_id": "m", "document": ["file_id": "ok", "file_name": "small.txt"]])]))
        XCTAssertTrue(waitFor { self.asked.count == 1 })
        XCTAssertEqual(asked[0].files.map(\.name), ["small.txt"], "what fits still goes")
        XCTAssertTrue(asked[0].text.contains("big.zip"), "and the agent hears what was left out")
        XCTAssertTrue(transport.sent().contains { $0.text.contains("big.zip") && $0.text.contains("20 MB") })
        XCTAssertFalse(transport.snapshot().contains { $0.method == "download" && ($0.parameters["path"] as? String)?.contains("quiet") == true })
    }

    func testMediaFromTheAgentGoesToTheOwnerAsUploads() {
        start()
        runner.deliver(params: ["chat": TelegramBotRunner.chat, "text": "here", "file": ["name": "chart.png", "mime": "image/png", "data": Data([1, 2]).base64EncodedString()]])
        runner.deliver(params: ["chat": TelegramBotRunner.chat, "text": "", "file": ["name": "reply.ogg", "mime": "audio/ogg", "data": Data([3]).base64EncodedString(), "voice": ["duration": 2]]])
        runner.deliver(params: ["chat": TelegramBotRunner.chat, "text": "Weather", "widget": ["html": "<div>31</div>"]])
        XCTAssertTrue(transport.wait { calls in calls.contains { $0.method == "sendPhoto" } && calls.contains { $0.method == "sendVoice" } && calls.contains { $0.method == "sendMessage" } })
        XCTAssertEqual(transport.forms.map(\.method), ["sendPhoto", "sendVoice"])
        XCTAssertEqual(transport.forms.first?.form.file.data, Data([1, 2]))
        XCTAssertTrue(transport.forms.allSatisfy { $0.form.fields.contains(TelegramBotForm.Field(name: "chat_id", value: "42")) })
        XCTAssertTrue(transport.sent().last?.text.contains("Weather") == true)

        transport.script("sendPhoto", .failure(.refused(code: 400, description: "Bad Request: PHOTO_INVALID_DIMENSIONS")))
        runner.deliver(params: ["chat": TelegramBotRunner.chat, "text": "", "file": ["name": "tall.png", "mime": "image/png", "data": Data([4]).base64EncodedString()]])
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "sendDocument" } }, "a photo Telegram won't show as a photo goes as a file")
    }

    func testMediaIsDroppedWhenTheBotIsNotPaired() {
        secrets.storedOwner = nil
        runner = TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: Journal(url: nil), backoff: TelegramBotBackoff(base: 0.05, cap: 0.2), pollTimeout: 1)
        start()
        runner.deliver(params: ["chat": TelegramBotRunner.chat, "text": "", "file": ["name": "a.pdf", "mime": "application/pdf", "data": Data([1]).base64EncodedString()]])
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(transport.forms.isEmpty)
    }
}

final class TelegramBotDeliveryDivertTests: XCTestCase {
    func testFilesAndWidgetsForTheBotChatGoToTheBotEvenWithTelegramClosed() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { false }, waitForApp: { false }, deliver: { _ in false })
        var diverted: [[String: Any]] = []
        tasks.divertDelivery = { params in
            guard params["chat"] as? String == TelegramBotRunner.chat else { return false }
            diverted.append(params)
            return true
        }
        _ = try link.message(chat: TelegramBotRunner.chat, text: "make a chart")
        XCTAssertNoThrow(try tasks.sendFile(name: "chart.png", data: Data([1, 2]), caption: "chart").get())
        XCTAssertNoThrow(try tasks.sendWidget(html: "<div>31°C</div>", width: 0, height: 0, caption: "Dubai").get())
        XCTAssertEqual(diverted.count, 2)
        XCTAssertEqual((diverted.first?["file"] as? [String: Any])?["name"] as? String, "chart.png")
        XCTAssertNotNil(diverted.last?["widget"])
        _ = try link.message(chat: "42", text: "and here")
        guard case .failure = tasks.sendFile(name: "x.png", data: Data([1]), caption: "") else {
            return XCTFail("other chats still need Telegram")
        }
    }
}

final class TelegramBotFormatTests: XCTestCase {
    func entity(_ formatted: TelegramBotFormatted, _ type: String) -> [String] {
        let units = Array(formatted.text.utf16)
        return formatted.entities.filter { $0.type == type }.map { String(decoding: units[$0.offset ..< $0.end], as: UTF16.self) }
    }

    func assertValid(_ formatted: TelegramBotFormatted, file: StaticString = #filePath, line: UInt = #line) {
        let count = formatted.text.utf16.count
        for entity in formatted.entities {
            XCTAssertTrue(entity.offset >= 0 && entity.length > 0 && entity.end <= count, "\(entity) is inside the text", file: file, line: line)
            for other in formatted.entities where other != entity {
                let overlaps = entity.offset < other.end && other.offset < entity.end
                let nested = (entity.offset >= other.offset && entity.end <= other.end) || (other.offset >= entity.offset && other.end <= entity.end)
                XCTAssertTrue(!overlaps || nested, "\(entity) and \(other) nest", file: file, line: line)
                if overlaps, entity.isCode {
                    XCTAssertFalse(other.offset >= entity.offset && other.end <= entity.end && other != entity, "code contains nothing", file: file, line: line)
                }
                if overlaps, other.isCode, entity.isEmphasis {
                    XCTAssertFalse(entity.offset <= other.offset && other.end <= entity.end, "emphasis never wraps code", file: file, line: line)
                }
            }
        }
    }

    func testOffsetsAreUTF16AcrossEmojiAndCyrillic() {
        let formatted = TelegramBotMarkdown.render("Привет 👋🏽 **жирный** и *курсив* 🇺🇦 `код`")
        XCTAssertEqual(formatted.text, "Привет 👋🏽 жирный и курсив 🇺🇦 код")
        XCTAssertEqual(entity(formatted, "bold"), ["жирный"])
        XCTAssertEqual(entity(formatted, "italic"), ["курсив"])
        XCTAssertEqual(entity(formatted, "code"), ["код"])
        XCTAssertEqual(formatted.entities.first { $0.type == "bold" }?.offset, "Привет 👋🏽 ".utf16.count)
        assertValid(formatted)
    }

    func testNestedAndAdjacentSpans() {
        let formatted = TelegramBotMarkdown.render("**bold _inner_ end**~~gone~~***both*** a*b*c snake_case_name 2 * 3 * 4")
        XCTAssertEqual(formatted.text, "bold inner endgoneboth abc snake_case_name 2 * 3 * 4")
        XCTAssertEqual(entity(formatted, "bold"), ["bold inner end", "both"])
        XCTAssertEqual(entity(formatted, "italic"), ["inner", "both", "b"])
        XCTAssertEqual(entity(formatted, "strikethrough"), ["gone"])
        assertValid(formatted)
        let wrapped = TelegramBotMarkdown.render("**run `make` now**")
        XCTAssertEqual(entity(wrapped, "bold"), ["run ", " now"], "bold is split around code")
        XCTAssertEqual(entity(wrapped, "code"), ["make"])
        assertValid(wrapped)
    }

    func testLinksHeadingsListsAndEscapes() {
        let formatted = TelegramBotMarkdown.render("## Plan *today*\n- [docs](https://example.com/a_(b)) and `x`\n* [ ] task\n10. ten\n[bad](javascript:alert(1)) \\*not italic\\*")
        XCTAssertEqual(formatted.text, "Plan today\n• docs and x\n☐ task\n10. ten\n[bad](javascript:alert(1)) *not italic*")
        XCTAssertEqual(entity(formatted, "bold"), ["Plan today"])
        XCTAssertEqual(formatted.entities.first { $0.type == "text_link" }?.url, "https://example.com/a_(b)")
        XCTAssertEqual(entity(formatted, "text_link"), ["docs"])
        assertValid(formatted)
    }

    func testCodeBlocksKeepTheirLanguageAndTextVerbatim() {
        let formatted = TelegramBotMarkdown.render("Run:\n```swift\nlet a = **b** * c\n```\nDone")
        XCTAssertEqual(formatted.text, "Run:\nlet a = **b** * c\nDone")
        XCTAssertEqual(formatted.entities, [TelegramBotEntity("pre", offset: 5, length: 17, language: "swift")])
        let open = TelegramBotMarkdown.render("```py\nprint(1)")
        XCTAssertEqual(open.entities, [TelegramBotEntity("pre", offset: 0, length: 8, language: "py")], "an unclosed fence while streaming is still a valid pre block")
    }

    func testTablesBecomeAMonospacedBlock() {
        let formatted = TelegramBotMarkdown.render("| Name | Qty |\n|:-----|----:|\n| **apple** | 3 |\n| kiwi | 12 |\nafter")
        XCTAssertEqual(formatted.text, "Name  | Qty\n------+----\napple | 3\nkiwi  | 12\nafter")
        XCTAssertEqual(entity(formatted, "pre"), ["Name  | Qty\n------+----\napple | 3\nkiwi  | 12"])
        XCTAssertEqual(formatted.entities.count, 1)
    }

    func testQuotesFoldWhenLong() {
        let short = TelegramBotMarkdown.render("> one\n> **two**")
        XCTAssertEqual(short.text, "one\ntwo")
        XCTAssertEqual(short.entities.map(\.type), ["blockquote", "bold"])
        let long = TelegramBotMarkdown.render((1 ... 8).map { "> line \($0)" }.joined(separator: "\n"))
        XCTAssertEqual(long.entities.map(\.type), ["expandable_blockquote"])
    }

    func testSplittingReopensEntitiesInTheNextPart() {
        let source = "```\n" + (1 ... 12).map { "line \($0)" }.joined(separator: "\n") + "\n```\n**" + String(repeating: "bold ", count: 6) + "end**"
        let parts = TelegramBotMarkdown.render(source).split(limit: 50)
        XCTAssertGreaterThan(parts.count, 2)
        for part in parts {
            XCTAssertLessThanOrEqual(part.text.utf16.count, 50)
            assertValid(part)
        }
        XCTAssertEqual(parts[0].entities.first?.type, "pre")
        XCTAssertEqual(parts[1].entities.first?.type, "pre", "the code block continues as code")
        XCTAssertEqual(parts.last?.entities.last?.type, "bold")
        XCTAssertEqual(parts.map(\.text).joined(separator: "\n").replacingOccurrences(of: "\n", with: " "), TelegramBotMarkdown.render(source).text.replacingOccurrences(of: "\n", with: " "))
    }

    func testASourceCutInsideAFenceClosesAndReopensIt() {
        let body = (1 ... 20).map { "x = \($0)" }.joined(separator: "\n")
        let piece = TelegramBotMarkdown.cut(Substring("Intro\n```python\n" + body + "\n```"), limit: 80)
        XCTAssertNotNil(piece)
        XCTAssertTrue(piece?.head.hasSuffix("\n```") == true)
        XCTAssertTrue(piece?.rest.hasPrefix("```python\n") == true)
        XCTAssertLessThanOrEqual(piece?.head.utf16.count ?? 0, 80)
        XCTAssertEqual(TelegramBotMarkdown.render(String(piece?.rest ?? "")).entities.first?.language, "python")
    }

    func testEveryStreamingPrefixRendersValidEntities() {
        let answer = "## Итог 🎉\n**Готово**: [ссылка](https://t.me/x) и `код`.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```js\nconst a = 1\n```\n> quote *it*\n- item ~~old~~ new"
        var prefix = ""
        for character in answer {
            prefix.append(character)
            let formatted = TelegramBotMarkdown.render(prefix)
            assertValid(formatted)
            XCTAssertFalse(formatted.entities.contains { $0.type == "text_link" && $0.url?.hasPrefix("https://t.me/x") != true })
        }
    }

    func testRichMarkdownNeutralizesHTMLAndImagesButNotCode() {
        let markdown = TelegramBotMarkdown.richMarkdown("Hi <tg-button type=\"url\" url=\"https://x\">x</tg-button> ![p](https://e/p.jpg) `a<b`\n```html\n<b>kept</b>\n```")
        XCTAssertEqual(markdown, "Hi &lt;tg-button type=\"url\" url=\"https://x\">x&lt;/tg-button> [p](https://e/p.jpg) `a<b`\n```html\n<b>kept</b>\n```")
        XCTAssertTrue(TelegramBotMarkdown.wantsRich("| a | b |\n|---|---|\n| 1 | 2 |"))
        XCTAssertFalse(TelegramBotMarkdown.wantsRich("**short** answer"))
        XCTAssertNil(TelegramBotMarkdown.richMarkdown(String(repeating: "word ", count: 7000)), "too big for one rich message")
    }
}

final class TelegramBotFormattedStreamTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    var transport: FakeBotTransport!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        transport = FakeBotTransport()
        clock = Date(timeIntervalSince1970: 1_800_000_000)
    }

    func makeStream(limit: Int = TelegramBotReply.limit, thinking: Bool = false, rich: Bool = false) -> TelegramBotReplyStream {
        return TelegramBotReplyStream(api: TelegramBotAPI(transport: transport, token: token), chat: 42, journal: Journal(url: nil), now: { [unowned self] in self.clock }, sleep: { [unowned self] in self.clock = self.clock.addingTimeInterval($0) }, limit: limit, thinking: thinking, rich: rich)
    }

    func entities(_ call: FakeBotTransport.Call) -> [[String: Any]] {
        return call.parameters["entities"] as? [[String: Any]] ?? []
    }

    func testStreamedMessagesCarryEntitiesAndOnlyClosedSpans() {
        let stream = makeStream()
        stream.append("Here is the **important part of the answer")
        XCTAssertEqual(transport.sent().last?.text, "Here is the **important part of the answer")
        XCTAssertTrue(entities(transport.snapshot().last!).isEmpty, "an open span is plain text")
        stream.append("** and `code`")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        let edit = transport.snapshot().last!
        XCTAssertEqual(edit.method, "editMessageText")
        XCTAssertEqual(edit.parameters["text"] as? String, "Here is the important part of the answer and code")
        XCTAssertEqual(entities(edit).map { $0["type"] as? String }, ["bold", "code"])
        XCTAssertNil(edit.parameters["parse_mode"])
    }

    func testARejectedFormattingGoesAgainAsPlainText() {
        let stream = makeStream()
        transport.script("sendMessage", .failure(.refused(code: 400, description: "Bad Request: can't parse entities: unsupported start tag")))
        stream.append("**Bold** answer that is long enough to go out now")
        let sends = transport.snapshot().filter { $0.method == "sendMessage" }
        XCTAssertEqual(sends.count, 2)
        XCTAssertFalse(entities(sends[0]).isEmpty)
        XCTAssertNil(sends[1].parameters["entities"], "the retry carries no entities")
        XCTAssertEqual(sends[1].parameters["text"] as? String, "Bold answer that is long enough to go out now")
        XCTAssertEqual(stream.phase, .streaming)
        transport.script("editMessageText", .failure(.refused(code: 400, description: "Bad Request: entity beginning at UTF-16 offset 0 ends after the end of the text")))
        stream.finish("**Final** answer")
        let edits = transport.snapshot().filter { $0.method == "editMessageText" }
        XCTAssertEqual(edits.count, 2)
        XCTAssertNil(edits[1].parameters["entities"])
        XCTAssertEqual(edits[1].parameters["text"] as? String, "Final answer")
    }

    func testAFinalAnswerSplitsWithoutBreakingEntities() {
        let stream = makeStream(limit: 60)
        let answer = "Intro line.\n```swift\n" + (1 ... 10).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n```"
        stream.finish(answer)
        let sends = transport.snapshot().filter { $0.method == "sendMessage" }
        XCTAssertGreaterThan(sends.count, 1)
        for send in sends {
            XCTAssertLessThanOrEqual((send.parameters["text"] as? String ?? "").utf16.count, 60)
            for object in entities(send) {
                let end = (object["offset"] as? Int ?? 0) + (object["length"] as? Int ?? 0)
                XCTAssertLessThanOrEqual(end, (send.parameters["text"] as? String ?? "").utf16.count)
            }
        }
        XCTAssertEqual(entities(sends.last!).first?["type"] as? String, "pre")
        XCTAssertEqual(entities(sends.last!).first?["language"] as? String, "swift", "the code block reopens with its language")
    }

    func thinkingBlocks(_ call: FakeBotTransport.Call) -> [[String: String]] {
        let blocks = (call.parameters["rich_message"] as? [String: Any])?["blocks"] as? [[String: Any]] ?? []
        return blocks.map { block in block.compactMapValues { $0 as? String } }
    }

    func assertNoDoubledEllipsis(file: StaticString = #filePath, line: UInt = #line) {
        for call in transport.snapshot() {
            let texts = [call.parameters["text"] as? String] + thinkingBlocks(call).map { $0["text"] }
            for text in texts.compactMap({ $0 }) {
                XCTAssertFalse(text.contains("……") || text.contains("… …") || text.contains("..."), "\(call.method): \(text)", file: file, line: line)
                if call.method.hasSuffix("Draft") {
                    XCTAssertFalse(text.contains("…"), "Telegram animates its own dots after a draft: \(text)", file: file, line: line)
                }
            }
        }
    }

    func testThinkingShowsARichThinkingBlockAtOnceThenTheStepsAndEndsWithTheAnswer() {
        let stream = makeStream(thinking: true)
        stream.pump()
        let drafts = { self.transport.snapshot().filter { $0.method == "sendRichMessageDraft" } }
        XCTAssertEqual(drafts().count, 1)
        let first = drafts()[0]
        XCTAssertEqual(Set(first.parameters.keys), ["chat_id", "draft_id", "rich_message"])
        XCTAssertEqual(first.parameters["chat_id"] as? Int64, 42)
        XCTAssertEqual((first.parameters["rich_message"] as? [String: Any]).map { Set($0.keys) }, ["blocks"])
        XCTAssertEqual(thinkingBlocks(first), [["type": "thinking", "text": TelegramBotThinking.draftTitle]])
        let draftId = first.parameters["draft_id"] as? Int64
        XCTAssertNotNil(draftId)
        XCTAssertNotEqual(draftId, 0)
        XCTAssertTrue(transport.snapshot().filter { $0.method == "sendMessageDraft" }.isEmpty)
        stream.pump()
        XCTAssertEqual(drafts().count, 1, "no draft again inside the interval")
        stream.note("🔍 Searching the web")
        XCTAssertEqual(drafts().count, 1, "a step change waits for the interval")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(drafts().count, 2)
        XCTAssertEqual(thinkingBlocks(drafts()[1]), [["type": "thinking", "text": "🔍 Searching the web"]], "the steps go inside the thinking block, with no title of ours")
        XCTAssertEqual(drafts()[1].parameters["draft_id"] as? Int64, draftId)
        for step in ["📄 Reading a page", "🧮 Counting", "✍️ Writing"] {
            stream.note(step)
        }
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(thinkingBlocks(drafts()[2]), [["type": "thinking", "text": "📄 Reading a page\n🧮 Counting\n✍️ Writing"]], "only the latest steps, one per line")
        clock = clock.addingTimeInterval(5)
        stream.pump()
        XCTAssertEqual(drafts().count, 3, "the same steps aren't sent again soon")
        clock = clock.addingTimeInterval(TelegramBotReplyStream.draftRefresh)
        stream.pump()
        XCTAssertEqual(drafts().count, 4, "a draft is refreshed before Telegram's 30 s expiry")
        transport.script("sendRichMessageDraft", .failure(.rateLimited(retryAfter: 10)))
        stream.note("🔁 Retrying")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(drafts().count, 5)
        clock = clock.addingTimeInterval(5)
        stream.pump()
        XCTAssertEqual(drafts().count, 5, "nothing inside retry_after")
        clock = clock.addingTimeInterval(6.5)
        stream.pump()
        XCTAssertEqual(drafts().count, 6, "a 429 doesn't give up rich drafts")
        stream.append("Hi")
        XCTAssertTrue(transport.sent().isEmpty, "a few letters keep the thinking state")
        stream.append(" there, the search found three results for you.")
        XCTAssertEqual(transport.sent().map(\.text), ["Hi there, the search found three results for you."])
        let before = drafts().count
        stream.note("📄 Reading another page")
        clock = clock.addingTimeInterval(30)
        stream.pump()
        XCTAssertEqual(drafts().count, before, "no drafts once the answer shows")
        stream.finish("Hi there, the search found three results for you.")
        XCTAssertTrue(transport.edits().isEmpty)
        assertNoDoubledEllipsis()
    }

    func testARefusedRichDraftFallsBackToAPlainDraftAtOnce() {
        transport.script("sendRichMessageDraft", .failure(TelegramBotAPIError.from(status: 404, body: Data(#"{"ok":false,"error_code":404,"description":"Not Found: method not found"}"#.utf8))!))
        let stream = makeStream(thinking: true)
        stream.pump()
        let plain = { self.transport.snapshot().filter { $0.method == "sendMessageDraft" } }
        XCTAssertEqual(plain().count, 1, "the plain draft goes out in the same moment")
        XCTAssertEqual(plain()[0].parameters["text"] as? String, TelegramBotThinking.draftTitle)
        XCTAssertEqual(entities(plain()[0]).map { $0["type"] as? String }, ["italic"])
        stream.note("🔍 Searching the web")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(plain().last?.parameters["text"] as? String, TelegramBotThinking.draftTitle + "\n🔍 Searching the web")
        XCTAssertEqual(entities(plain().last!).map { $0["type"] as? String }, ["italic", "blockquote"])
        XCTAssertEqual(transport.snapshot().filter { $0.method == "sendRichMessageDraft" }.count, 1, "rich drafts aren't tried again")
        XCTAssertTrue(transport.sent().isEmpty)
        assertNoDoubledEllipsis()
    }

    func testANetworkErrorKeepsTheRichDraftForTheNextTry() {
        transport.script("sendRichMessageDraft", .failure(.network("offline")))
        let stream = makeStream(thinking: true)
        stream.pump()
        XCTAssertTrue(transport.snapshot().filter { $0.method == "sendMessageDraft" }.isEmpty)
        clock = clock.addingTimeInterval(TelegramBotReplyStream.draftRefresh + 1)
        stream.pump()
        XCTAssertEqual(transport.snapshot().filter { $0.method == "sendRichMessageDraft" }.count, 2)
    }

    func refuseBothDrafts() {
        transport.script("sendRichMessageDraft", .failure(.refused(code: 400, description: "Bad Request: method is available only for private chats")))
        transport.script("sendMessageDraft", .failure(.refused(code: 400, description: "Bad Request: method is available only for private chats")))
    }

    func testRefusedDraftsFallBackToAThinkingMessageThatBecomesTheAnswer() {
        refuseBothDrafts()
        let stream = makeStream(thinking: true)
        stream.pump()
        XCTAssertEqual(transport.sent().map(\.text), [TelegramBotThinking.title], "a message gets one ellipsis of ours")
        stream.note("🛠 Running a tool")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().last?.text, TelegramBotThinking.title + "\n🛠 Running a tool")
        XCTAssertEqual(transport.snapshot().filter { $0.method.hasSuffix("Draft") }.map(\.method), ["sendRichMessageDraft", "sendMessageDraft"], "drafts aren't tried again")
        stream.append("The answer is **42**, as computed by the tool just now.")
        clock = clock.addingTimeInterval(1.3)
        stream.pump()
        XCTAssertEqual(transport.edits().last?.text, "The answer is 42, as computed by the tool just now.")
        XCTAssertEqual(transport.sent().count, 1, "the thinking message turns into the answer")
        stream.finish("The answer is **42**.")
        XCTAssertEqual(transport.edits().last?.text, "The answer is 42.")
        XCTAssertEqual(transport.sent().count, 1)
        assertNoDoubledEllipsis()
    }

    func testAThinkingMessageGivesWayToTheStopNote() {
        refuseBothDrafts()
        let stream = makeStream(thinking: true)
        stream.pump()
        stream.stop(TelegramBotReplyStream.stoppedNote)
        XCTAssertEqual(transport.edits().last?.text, TelegramBotReplyStream.stoppedNote)
    }

    func testAMissingMethodIsARefusalNotABadToken() {
        let error = TelegramBotAPIError.from(status: 404, body: Data(#"{"ok":false,"error_code":404,"description":"Not Found: method not found"}"#.utf8))
        XCTAssertEqual(error, .refused(code: 404, description: "Not Found: method not found"))
        XCTAssertEqual(TelegramBotAPIError.from(status: 404, body: Data(#"{"ok":false,"error_code":404,"description":"Not Found"}"#.utf8)), .unauthorized)
    }

    func testATableAnswerGoesAsOneRichMessageAndReplacesTheStream() {
        let stream = makeStream(rich: true)
        stream.append("Here is the comparison you asked for, one moment.")
        let answer = "Here is the comparison:\n\n| Plan | Price |\n|---|---|\n| Free | 0 |\n| Pro | 5 |\n\n<script>x</script>"
        stream.finish(answer)
        let rich = transport.snapshot().filter { $0.method == "sendRichMessage" }
        XCTAssertEqual(rich.count, 1)
        XCTAssertEqual((rich[0].parameters["rich_message"] as? [String: Any])?["markdown"] as? String, "Here is the comparison:\n\n| Plan | Price |\n|---|---|\n| Free | 0 |\n| Pro | 5 |\n\n&lt;script>x&lt;/script>")
        XCTAssertEqual(transport.deleted(), [101], "the streamed message gives way to the rich one")
        XCTAssertTrue(transport.edits().isEmpty)
    }

    func testARefusedRichMessageFallsBackToFormattedMessages() {
        transport.script("sendRichMessage", .failure(.refused(code: 404, description: "Not Found: method not found")))
        let stream = makeStream(rich: true)
        stream.finish("| a | b |\n|---|---|\n| 1 | 2 |")
        XCTAssertEqual(transport.sent().map(\.text), ["a | b\n--+--\n1 | 2"])
        XCTAssertEqual(entities(transport.snapshot().last!).first?["type"] as? String, "pre")
        XCTAssertTrue(transport.deleted().isEmpty)
        let plain = makeStream(rich: true)
        plain.finish("Just a short **answer**.")
        XCTAssertEqual(transport.snapshot().filter { $0.method == "sendRichMessage" }.count, 1, "short answers stay ordinary messages")
    }

    func testProgressLinesBecomeThinkingSteps() {
        let reader = TelegramBotTurn.Reader()
        let events = reader.read(Data(#"{"turn":"t1"}\#n{"progress":{"type":"tool","id":"a","status":"running","tool":"web_search","emoji":"🔍","label":"Searching the web"}}\#n{"progress":{"type":"tool","id":"a","status":"completed"}}\#n{"progress":{"type":"status","kind":"x","text":"Compacting"}}\#n{"delta":"Hi"}\#n"#.utf8))
        XCTAssertEqual(events, [.activity("🔍 Searching the web"), .activity("Compacting"), .delta("Hi")])
    }
}

final class TelegramBotRichChoiceTests: XCTestCase {
    func testOnlyTablesOrLongStructuredAnswersGoRich() {
        XCTAssertFalse(TelegramBotMarkdown.wantsRich(String(repeating: "plain words ", count: 500)), "long prose stays ordinary messages")
        XCTAssertTrue(TelegramBotMarkdown.wantsRich("# Report\n" + String(repeating: "- point with some words\n", count: 200)))
        XCTAssertFalse(TelegramBotMarkdown.wantsRich("# Short\n- one"))
    }
}

final class TelegramBotConfirmationTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    var root: URL!
    var transport: FakeBotTransport!
    var secrets: MemoryBotSecrets!
    var runner: TelegramBotRunner!
    var journalURL: URL!
    let gate = DispatchSemaphore(value: 0)
    let inTurn = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var answers: [Bool] = []

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-bot-confirm-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        transport = FakeBotTransport()
        secrets = MemoryBotSecrets()
        secrets.storedToken = token
        secrets.storedOwner = TelegramBotOwner(userId: 42, chatId: 42, name: "Owner", username: "owner", paired: Date())
        journalURL = root.appendingPathComponent("journal.log")
        runner = TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: Journal(url: journalURL), backoff: TelegramBotBackoff(base: 0.05, cap: 0.2), pollTimeout: 1)
        answers = []
        runner.ask = { [inTurn, gate] _, _ in
            inTurn.signal()
            gate.wait()
            return .success("done")
        }
    }

    override func tearDown() {
        gate.signal()
        runner.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    func waitFor(_ timeout: TimeInterval = 5, _ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !check() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }

    func startTurn() {
        runner.setEnabled(true)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "getUpdates" } })
        transport.push(.success([BotUpdates.message(1, text: "send mom a hello")]))
        XCTAssertEqual(inTurn.wait(timeout: .now() + 5), .success)
    }

    let sendAsk = TelegramBotAsk(kind: "send_message", title: "Send as you?", text: "The agent wants to send this message to “Mom”: hello", action: "Send")

    func question() -> FakeBotTransport.Call? {
        return transport.snapshot().first { $0.method == "sendMessage" && $0.parameters["reply_markup"] != nil }
    }

    func questionId(_ index: Int = 0) -> Int64? {
        var id: Int64 = 100
        var seen = 0
        for call in transport.snapshot() where call.method == "sendMessage" || call.method == "sendRichMessage" {
            id += 1
            if call.parameters["reply_markup"] != nil {
                if seen == index {
                    return id
                }
                seen += 1
            }
        }
        return nil
    }

    func buttons(_ call: FakeBotTransport.Call?) -> [[String: Any]] {
        return ((call?.parameters["reply_markup"] as? [String: Any])?["inline_keyboard"] as? [[[String: Any]]])?.first ?? []
    }

    func press(_ data: String, from user: Int64 = 42, chat: Int64 = 42, message: Int64?, update: Int64 = 50) {
        var query: [String: Any] = ["id": "q\(update)", "from": ["id": user, "is_bot": false, "first_name": "X"], "chat_instance": "c", "data": data]
        if let message {
            query["message"] = ["message_id": message, "chat": ["id": chat, "type": "private"], "date": 0]
        }
        transport.push(.success([["update_id": update, "callback_query": query]]))
    }

    func callbackAnswers() -> [String?] {
        return transport.snapshot().filter { $0.method == "answerCallbackQuery" }.map { $0.parameters["text"] as? String }
    }

    @discardableResult
    func record(_ approved: Bool) -> Bool {
        lock.lock()
        answers.append(approved)
        lock.unlock()
        return true
    }

    func edits() -> [String] {
        return transport.snapshot().filter { $0.method == "editMessageText" }.map { $0.parameters["text"] as? String ?? "" }
    }

    func lastEdit(endsWith outcome: TelegramBotConfirm.Outcome) -> Bool {
        return edits().last?.hasSuffix(outcome.line) == true
    }

    var recorded: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return answers
    }

    func testTheOwnerAnswersWithAButtonAndTheQuestionShowsTheOutcome() throws {
        startTurn()
        let handle = runner.ask(sendAsk) { self.record($0) }
        XCTAssertNotNil(handle)
        XCTAssertTrue(waitFor { self.question() != nil })
        let call = try XCTUnwrap(question())
        XCTAssertEqual(call.parameters["chat_id"] as? Int64, 42)
        XCTAssertTrue((call.parameters["text"] as? String ?? "").contains("Send as you?"))
        let row = buttons(call)
        XCTAssertEqual(row.map { $0["text"] as? String }, ["✅ Send", TelegramBotConfirm.cancel])
        let yes = try XCTUnwrap(row.first?["callback_data"] as? String)
        let no = try XCTUnwrap(row.last?["callback_data"] as? String)
        XCTAssertTrue(yes.hasPrefix("y:") && no.hasPrefix("n:"))
        XCTAssertEqual(yes.dropFirst(2), no.dropFirst(2), "one token per question")
        XCTAssertEqual(yes.utf8.count, 34)
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["allowed_updates"] as? [String])?.contains("callback_query") == true } })
        let message = try XCTUnwrap(questionId())
        press(yes, message: message)
        XCTAssertTrue(waitFor { self.recorded == [true] })
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "editMessageText" } })
        let edit = try XCTUnwrap(transport.snapshot().last { $0.method == "editMessageText" })
        XCTAssertEqual(edit.parameters["message_id"] as? Int64, message)
        XCTAssertTrue((edit.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.approvedHere.line))
        XCTAssertEqual(((edit.parameters["reply_markup"] as? [String: Any])?["inline_keyboard"] as? [Any])?.count, 0, "the buttons are gone")
        XCTAssertEqual(callbackAnswers(), [nil])
        press(yes, message: message, update: 51)
        XCTAssertTrue(waitFor { self.callbackAnswers().count == 2 })
        XCTAssertEqual(callbackAnswers().last, TelegramBotConfirm.expiredAnswer, "a replay is told the question is over")
        XCTAssertEqual(recorded, [true], "the first answer wins")
        XCTAssertNotNil(handle)
        let log = (try? String(contentsOf: journalURL, encoding: .utf8)) ?? ""
        XCTAssertFalse(log.contains(String(yes.dropFirst(2))), "the token never reaches the journal")
    }

    func testOnlyTheOwnerInTheOwnersChatCanAnswer() throws {
        startTurn()
        _ = runner.ask(sendAsk) { self.record($0) }
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        let message = try XCTUnwrap(questionId())
        press(yes, from: 7, chat: 42, message: message, update: 60)
        press(yes, from: 42, chat: 7, message: message, update: 61)
        press(yes, message: message + 50, update: 62)
        press("y:" + String(repeating: "0", count: 32), message: message, update: 63)
        XCTAssertTrue(waitFor { self.callbackAnswers().count == 3 })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(callbackAnswers(), [TelegramBotConfirm.expiredAnswer, TelegramBotConfirm.expiredAnswer, TelegramBotConfirm.expiredAnswer], "the owner hears why a press didn't count")
        XCTAssertFalse(transport.snapshot().contains { $0.method == "answerCallbackQuery" && ($0.parameters["callback_query_id"] as? String) == "q60" }, "a stranger's press isn't answered at all")
        XCTAssertTrue(recorded.isEmpty, "nothing is approved")
        XCTAssertFalse(transport.snapshot().contains { $0.method == "editMessageText" })
    }

    func testUnpairClosesAWaitingQuestionAtOnce() throws {
        startTurn()
        let unposted = DispatchSemaphore(value: 0)
        _ = runner.ask(sendAsk, onAnswer: { self.record($0) }, onUnposted: { unposted.signal() })
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        let message = try XCTUnwrap(questionId())
        Thread.sleep(forTimeInterval: 0.1)
        runner.unpair()
        XCTAssertEqual(unposted.wait(timeout: .now() + 1), .success, "the asker falls back to the Mac at once, not after 170 s")
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "editMessageText" && ($0.parameters["message_id"] as? Int64) == message && ($0.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.expired.line) && ((($0.parameters["reply_markup"] as? [String: Any])?["inline_keyboard"] as? [Any])?.isEmpty ?? false) } }, "the posted question loses its buttons")
        press(yes, message: message, update: 70)
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["offset"] as? Int64) == 71 } })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(recorded.isEmpty)
        XCTAssertTrue(callbackAnswers().isEmpty, "the former owner's press is a stranger's")
    }

    func testANewTokenClosesWaitingQuestionsWithTheOldBot() throws {
        startTurn()
        let unposted = DispatchSemaphore(value: 0)
        _ = runner.ask(sendAsk, onAnswer: { self.record($0) }, onUnposted: { unposted.signal() })
        XCTAssertTrue(waitFor { self.question() != nil })
        let message = try XCTUnwrap(questionId())
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertNil(runner.setToken("987654321:BBEexampleexampleexampleexample_-y").failureMessage)
        XCTAssertEqual(unposted.wait(timeout: .now() + 1), .success)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "editMessageText" && $0.token == self.token && ($0.parameters["message_id"] as? Int64) == message && ($0.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.expired.line) } }, "the edit goes through the bot that posted the question")
    }

    func testAMacAnswerFirstUpdatesTheQuestionAndLateTapsAreRefused() throws {
        startTurn()
        let handle = runner.ask(sendAsk) { self.record($0) }
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        let message = try XCTUnwrap(questionId())
        handle?.answeredOnMac(false)
        XCTAssertTrue(transport.wait { $0.contains { $0.method == "editMessageText" } })
        let edit = try XCTUnwrap(transport.snapshot().last { $0.method == "editMessageText" })
        XCTAssertTrue((edit.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.declinedOnMac.line))
        press(yes, message: message)
        XCTAssertTrue(waitFor { self.callbackAnswers() == [TelegramBotConfirm.expiredAnswer] })
        XCTAssertTrue(recorded.isEmpty)
    }

    func testAnExpiredQuestionSaysSoAndRefusesTaps() throws {
        startTurn()
        let handle = runner.ask(sendAsk, timeout: 0.2) { self.record($0) }
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        let message = try XCTUnwrap(questionId())
        Thread.sleep(forTimeInterval: 0.3)
        press(yes, message: message)
        XCTAssertTrue(waitFor { self.callbackAnswers() == [TelegramBotConfirm.expiredAnswer] })
        handle?.expired()
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.expired.line) } })
        XCTAssertTrue(recorded.isEmpty)
    }

    func testMacOnlyKindsAndQuietTimesAreNeverAskedInTheBot() {
        XCTAssertNil(runner.ask(sendAsk) { _ in true }, "no bot turn, no question in the bot")
        startTurn()
        for kind in ["delete_messages", "auto-approve", "vm-internet", "claude-code", "mcp:fs.write", "gmail-trash", "send_stars", "macrender"] {
            XCTAssertNil(runner.ask(TelegramBotAsk(kind: kind, title: "t", text: "", action: "OK")) { _ in true }, kind)
        }
        XCTAssertNotNil(runner.ask(TelegramBotAsk(kind: "gmail-send", title: "Send this email from Gmail?", text: "", action: "Send")) { _ in true })
    }

    func testTheDeskHoldsTheAppsRequestUntilTheFirstAnswer() throws {
        startTurn()
        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted) }
        var reply: (Int, [String: Any])?
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            reply = desk.confirm(["id": "app-request-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"])
            finished.signal()
        }
        XCTAssertTrue(waitFor { self.question() != nil })
        let no = try XCTUnwrap(buttons(question()).last?["callback_data"] as? String)
        let message = try XCTUnwrap(questionId())
        press(no, message: message)
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(reply?.1["answer"] as? String, "declined")
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .declinedHere) })

        var second: (Int, [String: Any])?
        DispatchQueue.global().async {
            second = desk.confirm(["id": "app-request-0002", "kind": "send_message", "title": "Send as you? 2", "text": "hi"])
            finished.signal()
        }
        XCTAssertTrue(transport.wait { calls in calls.filter { $0.method == "sendMessage" && $0.parameters["reply_markup"] != nil }.count == 2 })
        XCTAssertTrue(waitFor { desk.resolve(["id": "app-request-0002", "approved": true]).1["ok"] as? Bool == true })
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(second?.1["answer"] as? String, "mac")
        XCTAssertTrue(transport.wait { $0.contains { ($0.parameters["text"] as? String ?? "").hasSuffix(TelegramBotConfirm.Outcome.approvedOnMac.line) } })

        XCTAssertEqual(desk.confirm(["id": "app-request-0003", "kind": "send_message", "title": "x", "lockdown": true]).1["answer"] as? String, "none")
        XCTAssertEqual(desk.confirm(["id": "app-request-0004", "kind": "delete_messages", "title": "x"]).1["answer"] as? String, "none")
        XCTAssertEqual(desk.confirm(["id": "bad", "kind": "send_message", "title": "x"]).0, 400)
    }

    func testAMacAnswerThatArrivesBeforeTheQuestionIsNeverPosted() {
        startTurn()
        var asked = 0
        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in
            asked += 1
            return self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted)
        }
        XCTAssertEqual(desk.resolve(["id": "early-mac-0001", "approved": true]).1["ok"] as? Bool, true)
        let started = Date()
        let reply = desk.confirm(["id": "early-mac-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"])
        XCTAssertEqual(reply.1["answer"] as? String, "mac", "the registration is created already answered")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        XCTAssertEqual(asked, 0, "the bot is never asked")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNil(question(), "no buttons for a question the Mac already answered")
        XCTAssertEqual(desk.resolve(["id": "early-mac-0001", "approved": false]).1["ok"] as? Bool, false, "nothing is left to update")
    }

    func testAMacAnswerWhileTheQuestionIsRegisteredEndsOnTheMac() throws {
        startTurn()
        var desk: TelegramBotConfirmDesk!
        desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in
            let handle = self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted)
            XCTAssertEqual(desk.resolve(["id": "racing-mac-0001", "approved": true]).1["ok"] as? Bool, true)
            return handle
        }
        let reply = desk.confirm(["id": "racing-mac-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"])
        XCTAssertEqual(reply.1["answer"] as? String, "mac")
        Thread.sleep(forTimeInterval: 0.3)
        guard let call = question() else { return }
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .approvedOnMac) }, "a question that went out shows the Mac's answer")
        let yes = try XCTUnwrap(buttons(call).first?["callback_data"] as? String)
        press(yes, message: try XCTUnwrap(questionId()))
        XCTAssertTrue(waitFor { self.callbackAnswers() == [TelegramBotConfirm.expiredAnswer] })
        XCTAssertFalse(edits().contains { $0.hasSuffix(TelegramBotConfirm.Outcome.approvedHere.line) })
    }

    func testAPhoneAnswerTheAppDidNotTakeIsCorrectedToTheMacsAnswer() throws {
        startTurn()
        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted) }
        var reply: (Int, [String: Any])?
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            reply = desk.confirm(["id": "late-mac-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"])
            finished.signal()
        }
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        press(yes, message: try XCTUnwrap(questionId()))
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(reply?.1["answer"] as? String, "approved")
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .approvedHere) })
        XCTAssertEqual(desk.resolve(["id": "late-mac-0001", "approved": false]).1["ok"] as? Bool, true, "the app took the Mac's answer")
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .declinedOnMac) }, "the question shows what really happened")
    }

    func testATapThatLosesToTheMacNeverShowsHere() throws {
        startTurn()
        let handle = runner.ask(sendAsk) { _ in false }
        XCTAssertTrue(waitFor { self.question() != nil })
        let yes = try XCTUnwrap(buttons(question()).first?["callback_data"] as? String)
        press(yes, message: try XCTUnwrap(questionId()))
        XCTAssertTrue(waitFor { self.callbackAnswers() == [TelegramBotConfirm.expiredAnswer] })
        handle?.answeredOnMac(false)
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .declinedOnMac) })
        XCTAssertFalse(edits().contains { $0.hasSuffix(TelegramBotConfirm.Outcome.approvedHere.line) })
    }

    func testAMacAnswerAfterTheTimeoutCorrectsTheQuestionAndStaysFinal() throws {
        startTurn()
        let handle = runner.ask(sendAsk) { self.record($0) }
        XCTAssertTrue(waitFor { self.question() != nil })
        handle?.expired()
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .expired) })
        handle?.answeredOnMac(true)
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .approvedOnMac) }, "the alert stayed on the Mac and was approved there")
        let count = edits().count
        handle?.expired()
        handle?.answeredOnMac(false)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(edits().count, count, "the Mac's answer is final")

        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted) }
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = desk.confirm(["id": "card-expired-0001", "kind": "send_message", "title": "Send as you? 2", "text": "hi"])
            finished.signal()
        }
        XCTAssertTrue(transport.wait { calls in calls.filter { $0.method == "sendMessage" && $0.parameters["reply_markup"] != nil }.count == 2 })
        XCTAssertTrue(waitFor { desk.resolve(["id": "card-expired-0001", "approved": false, "outcome": "expired"]).1["ok"] as? Bool == true })
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .expired) }, "a card that timed out on the Mac says so")
    }

    func testTheDeskSaysNoneAtOnceWhenTheQuestionCannotBePosted() {
        startTurn()
        transport.script("sendMessage", .failure(.refused(code: 403, description: "Forbidden: bot was blocked by the user")))
        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted) }
        let started = Date()
        let reply = desk.confirm(["id": "unposted-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"])
        XCTAssertEqual(reply.1["answer"] as? String, "none", "the app shows its own alert instead")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertFalse(transport.snapshot().contains { $0.method == "editMessageText" })
    }

    func testAnUnansweredBotQuestionExpiresAndDeclines() {
        startTurn()
        let desk = TelegramBotConfirmDesk { ask, onAnswer, onUnposted in self.runner.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted) }
        let reply = desk.confirm(["id": "expiring-0001", "kind": "send_message", "title": "Send as you?", "text": "hello", "action": "Send"], timeout: 0.5)
        XCTAssertEqual(reply.1["answer"] as? String, "expired")
        XCTAssertTrue(waitFor { self.lastEdit(endsWith: .expired) })
    }

    func testTokensAreUnguessableAndParsedStrictly() {
        let a = TelegramBotConfirm.token()
        let b = TelegramBotConfirm.token()
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.count, 32)
        XCTAssertNotNil(TelegramBotConfirm.parse("y:" + a))
        XCTAssertNil(TelegramBotConfirm.parse("y:" + a + "0"))
        XCTAssertNil(TelegramBotConfirm.parse("x:" + a))
        XCTAssertNil(TelegramBotConfirm.parse("y:" + String(repeating: "g", count: 32)))
    }

    func testWebhookInfoSaysWhetherPollingCanReceiveGuestMentions() throws {
        let polling = try XCTUnwrap(TelegramBotWebhookInfo(json: ["url": "", "pending_update_count": 2, "allowed_updates": ["message", "callback_query"]]))
        XCTAssertNil(polling.host)
        XCTAssertEqual(polling.summary(wanted: ["message", "guest_message"]), "no webhook, updates come by polling; 2 waiting; Telegram doesn't send guest_message yet")
        let hooked = try XCTUnwrap(TelegramBotWebhookInfo(json: ["url": "https://example.com/secret/path", "pending_update_count": 0, "last_error_message": "Connection refused"]))
        XCTAssertEqual(hooked.host, "example.com")
        XCTAssertEqual(hooked.summary(wanted: ["message"]), "a webhook is set to example.com, so polling gets no updates; 0 waiting; last delivery error: Connection refused")
        XCTAssertFalse(hooked.summary(wanted: ["message"]).contains("secret"))
        let complete = try XCTUnwrap(TelegramBotWebhookInfo(json: ["url": "", "pending_update_count": 0, "allowed_updates": TelegramBotAPI.allowedUpdates]))
        XCTAssertEqual(complete.summary(wanted: TelegramBotAPI.allowedUpdates), "no webhook, updates come by polling; 0 waiting; Telegram sends every update type Dictator asks for")
        XCTAssertNil(TelegramBotWebhookInfo(json: ["pending_update_count": 0]))
    }
}

