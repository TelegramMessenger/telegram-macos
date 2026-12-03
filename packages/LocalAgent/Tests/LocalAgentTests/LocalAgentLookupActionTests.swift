import XCTest
import TelegramCore
@testable import LocalAgent

extension EngineEnvironment {
    func giveawayStatus(_ messageId: Int32, in chat: LocalAgentChat) -> Result<LocalAgentPeopleFacts, LocalAgentActionError> {
        calls.append("giveaway \(chat.id) \(messageId)")
        return .success(giveawayFacts)
    }

    func giftCodeInfo(_ slug: String) -> Result<LocalAgentPeopleFacts, LocalAgentActionError> {
        calls.append("gift \(slug)")
        return .success(giftFacts)
    }

    func collectibleInfo(username: String?, phone: String?) -> Result<LocalAgentCollectible?, LocalAgentActionError> {
        calls.append("collectible \(username ?? "-") \(phone ?? "-")")
        return .success(collectible)
    }

    func postAuthor(_ messageId: Int32, in chat: LocalAgentChat) -> Result<LocalAgentPeopleFacts, LocalAgentActionError> {
        calls.append("author \(chat.id) \(messageId)")
        return .success(authorFacts)
    }

    func twoStepStatus() -> LocalAgentTwoStepStatus? {
        calls.append("two-step")
        return twoStep
    }
}

final class LocalAgentLookupActionTests: LocalAgentTestCase {
    private var environment: EngineEnvironment!
    private var dispatcher: LocalAgentActionDispatcher!

    private let news = LocalAgentChat(id: "-1009", title: "News", kind: .channel, username: "news", unread: nil)
    private let quiet = LocalAgentChat(id: "-1010", title: "Quiet", kind: .channel, username: "quiet", unread: nil)
    private let alice = LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: nil)
    private let me = LocalAgentChat(id: "9", title: "Saved Messages", kind: .saved, username: nil, unread: nil)

    override func setUp() {
        environment = EngineEnvironment()
        dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
    }

    private func perform(_ action: String, _ params: [String: Any], on dispatcher: LocalAgentActionDispatcher? = nil) throws -> [String: Any] {
        return try XCTUnwrap((dispatcher ?? self.dispatcher).perform(action: action, params: params).get() as? [String: Any])
    }

    private func refused(_ action: String, _ params: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard case .invalid = dispatcher.perform(action: action, params: params).failureValue else {
            return XCTFail("\(action) \(params) should be refused as invalid", file: file, line: line)
        }
    }

    func testGiveawayStatusListsChannelsTheAgentMaySeeAndNoGiftLink() throws {
        let won = LocalAgentActionDispatcher.giveawayPart(.finished(status: .wonPremium(slug: "SECRET-SLUG-42"), startDate: 1_790_000_000, finishDate: 1_790_600_000, winnersCount: 10, activatedCount: 7))
        XCTAssertEqual(won.fields["your_status"] as? String, "won Telegram Premium")
        XCTAssertEqual(won.fields["prizes_activated"] as? Int, 7)
        XCTAssertFalse(String(describing: won.fields).contains("SECRET-SLUG-42"), "the won gift link is never passed on")
        var fields = won.fields
        fields["prize"] = "Telegram Premium for 3 months each"
        environment.giveawayFacts = LocalAgentPeopleFacts(fields: fields, people: ["admin_of": quiet], lists: ["channels": [news, quiet]])
        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["@quiet"]) })
        let status = try perform("giveaway_status", ["chat": "-1001234", "message_id": 42], on: guarded)
        XCTAssertEqual(environment.calls.last, "giveaway -1001234 42")
        XCTAssertEqual(status["your_status"] as? String, "won Telegram Premium")
        let channels = try XCTUnwrap(status["channels"] as? [[String: Any]])
        XCTAssertEqual(channels.map { $0["id"] as? String }, ["-1009"])
        XCTAssertNil(channels[0]["unread"])
        XCTAssertEqual(status["channels_hidden"] as? Int, 1, "only the agent's blocklist is counted")
        XCTAssertEqual(status["admin_of"] as? String, "hidden")
        XCTAssertEqual(status["message_id"] as? Int, 42)
        XCTAssertFalse(String(describing: status).contains("SECRET-SLUG-42"))

        var scoped = LocalAgentPermissions(fullAccess: false)
        scoped.allowedChats = ["-1001234"]
        let folder = LocalAgentActionDispatcher(environment: environment, permissions: { scoped })
        let open = try perform("giveaway_status", ["chat": "-1001234", "message_id": 42], on: folder)
        XCTAssertEqual((open["channels"] as? [[String: Any]])?.count, 2, "a folder-scoped agent still sees the channels a giveaway names")
        XCTAssertNil(open["channels_hidden"])

        let admin = LocalAgentActionDispatcher.giveawayPart(.ongoing(startDate: 1_790_000_000, status: .notAllowed(.channelAdmin(EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1234))))))
        XCTAssertNotNil(admin.adminOf)
        XCTAssertEqual(admin.fields["state"] as? String, "running")

        refused("giveaway_status", ["chat": "-1001234", "message_id": NSNumber(value: 9_999_999_999)])
        refused("giveaway_status", ["chat": "-1001234"])
        refused("giveaway_status", ["chat": "@alice", "message_id": 1])
        environment.titleFallback["@quiet"] = quiet
        XCTAssertEqual(environment.resolveChat("@quiet"), quiet)
        guard case .blocked = guarded.perform(action: "giveaway_status", params: ["chat": "@quiet", "message_id": 1]).failureValue else {
            return XCTFail("a giveaway in a blocked channel isn't read")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testGiftCodeInfoTakesCodesAndLinksAndRedactsPeople() throws {
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("https://t.me/giftcode/abc_DEF-1"), "abc_DEF-1")
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("t.me/giftcode/abc?x=1"), "abc")
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("tg://giftcode?slug=xyz"), "xyz")
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug(" Code123 "), "Code123")
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("https://evil.example/giftcode/abc"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("https://t.me.evil.example/giftcode/abc"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("https://evilt.me/giftcode/abc"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("https://t.me/giftcode/abc/extra"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("https://t.me/nft/abc"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("tg://resolve?slug=abc"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("ftp://t.me/giftcode/abc"))
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("https://telegram.dog/giftcode/abc"), "abc")
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("HTTP://Telegram.ME/giftcode/abc"), "abc")
        XCTAssertEqual(LocalAgentActionDispatcher.giftCodeSlug("TG://giftcode?slug=xyz"), "xyz")
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug("two words"))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug(String(repeating: "a", count: 65)))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug(42))
        XCTAssertNil(LocalAgentActionDispatcher.giftCodeSlug(""))

        environment.giftFacts = LocalAgentPeopleFacts(fields: ["prize": "Telegram Premium for 6 months", "used": false], people: ["from": alice, "for": me])
        let open = try perform("gift_code_info", ["code": "https://t.me/giftcode/abc"])
        XCTAssertEqual(environment.calls.last, "gift abc")
        XCTAssertEqual((open["from"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(open["for"] as? String, "me")
        XCTAssertEqual(open["used"] as? Bool, false)

        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["5"]) })
        XCTAssertEqual(try perform("gift_code_info", ["code": "abc"], on: guarded)["from"] as? String, "hidden")
        refused("gift_code_info", ["code": "bad code!"])
        refused("gift_code_info", [:])
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testCollectibleInfoChecksInputAndSaysWhenTelegramReturnedNothing() throws {
        XCTAssertEqual(LocalAgentActionDispatcher.collectibleUsername("@durov"), "durov")
        XCTAssertEqual(LocalAgentActionDispatcher.collectibleUsername("https://t.me/durov"), "durov")
        XCTAssertEqual(LocalAgentActionDispatcher.collectibleUsername("https://fragment.com/username/durov"), "durov")
        XCTAssertNil(LocalAgentActionDispatcher.collectibleUsername("@du rov"))
        XCTAssertNil(LocalAgentActionDispatcher.collectibleUsername("@" + String(repeating: "a", count: 40)))
        XCTAssertEqual(LocalAgentActionDispatcher.collectiblePhone("+888 0123 4567"), "88801234567")
        XCTAssertNil(LocalAgentActionDispatcher.collectiblePhone("+1 555 0100"), "only anonymous +888 numbers are sold on Fragment")
        XCTAssertNil(LocalAgentActionDispatcher.collectiblePhone("888 0123 4567"))
        XCTAssertNil(LocalAgentActionDispatcher.collectiblePhone("+888٠١٢٣٤٥٦٧"))

        let unknown = try perform("collectible_info", ["username": "@durov"])
        XCTAssertEqual(environment.calls.last, "collectible durov -")
        XCTAssertEqual(unknown["collectible"] as? String, "unknown")

        environment.collectible = LocalAgentCollectible(purchaseDate: 1_700_000_000, currency: "USD", amount: 12_345, cryptoCurrency: "TON", cryptoAmount: 2_500_000_000, url: "https://fragment.com/username/durov")
        let sold = try perform("collectible_info", ["phone": "+888 0123 4567"])
        XCTAssertEqual(environment.calls.last, "collectible - 88801234567")
        XCTAssertEqual(sold["collectible"] as? Bool, true)
        XCTAssertEqual((sold["price"] as? [String: Any])?["amount"] as? Double, 123.45)
        XCTAssertEqual((sold["crypto_price"] as? [String: Any])?["amount"] as? Double, 2.5)
        XCTAssertEqual(sold["fragment_url"] as? String, "https://fragment.com/username/durov")
        environment.collectible?.url = "javascript:alert(1)"
        XCTAssertNil(try perform("collectible_info", ["phone": "+88801234567"])["fragment_url"])
        XCTAssertEqual(LocalAgentActionDispatcher.moneyJSON(500, currency: "jpy")["amount"] as? Double, 500)

        refused("collectible_info", [:])
        refused("collectible_info", ["username": "@durov", "phone": "+88801234567"])
        refused("collectible_info", ["phone": "+15550100"])
        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["@Durov"]) })
        guard case .blocked = guarded.perform(action: "collectible_info", params: ["username": "durov"]).failureValue else {
            return XCTFail("a username on the blocklist isn't looked up")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testPostAuthorSaysWhenAPostIsUnsigned() throws {
        environment.authorFacts = LocalAgentPeopleFacts(fields: ["signature": "Anna"], people: ["author": alice])
        let signed = try perform("post_author", ["chat": "-1001234", "message_id": 7])
        XCTAssertEqual(environment.calls.last, "author -1001234 7")
        XCTAssertEqual(signed["signed"] as? Bool, true)
        XCTAssertEqual(signed["signature"] as? String, "Anna")
        XCTAssertEqual((signed["author"] as? [String: Any])?["id"] as? String, "5")

        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["@alice"]) })
        let redacted = try perform("post_author", ["chat": "-1001234", "message_id": 7], on: guarded)
        XCTAssertEqual(redacted["author"] as? String, "hidden")
        XCTAssertNil(redacted["signature"], "a signature next to a hidden author would name them")

        environment.authorFacts = LocalAgentPeopleFacts(fields: ["forwarded_signature": "Anna"], people: ["forwarded_from": alice])
        XCTAssertNil(try perform("post_author", ["chat": "-1001234", "message_id": 7], on: guarded)["forwarded_signature"])
        XCTAssertEqual(try perform("post_author", ["chat": "-1001234", "message_id": 7])["forwarded_signature"] as? String, "Anna")

        environment.authorFacts = LocalAgentPeopleFacts()
        let unsigned = try perform("post_author", ["chat": "-1001234", "message_id": 7])
        XCTAssertEqual(unsigned["signed"] as? Bool, false)
        refused("post_author", ["chat": "-1001234", "message_id": -1])
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testAccountCheckupShowsFlagsNeverSecrets() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = ISO8601DateFormatter()
        let sessions: [[String: Any]] = [
            ["device": "Mac", "current": true, "created": formatter.string(from: now.addingTimeInterval(-90 * 86_400))],
            ["device": "Phone", "current": false, "created": formatter.string(from: now.addingTimeInterval(-2 * 86_400))],
            ["device": "Tablet", "current": false, "created": formatter.string(from: now.addingTimeInterval(-30 * 86_400))],
        ]
        let privacy = ["phone_number": "everybody", "last_seen": "my contacts", "group_invites": "everybody except 2", "calls": "nobody"]
        let report = LocalAgentActionDispatcher.checkup(twoStep: LocalAgentTwoStepStatus(passwordSet: true, recoveryEmailSet: false, loginEmailSet: true, resetPending: true), sessions: sessions, privacy: privacy, now: now)
        XCTAssertEqual(report["two_step_verification"] as? String, "on")
        XCTAssertEqual(report["recovery_email"] as? String, "not set")
        XCTAssertEqual(report["login_email"] as? String, "set")
        XCTAssertEqual(report["password_reset_pending"] as? Bool, true)
        XCTAssertEqual(report["active_sessions"] as? Int, 3)
        XCTAssertEqual(report["other_devices"] as? Int, 2)
        XCTAssertEqual(report["new_devices_last_7_days"] as? Int, 1)
        XCTAssertEqual(report["open_to_everybody"] as? [String], ["phone_number", "group_invites"])
        XCTAssertEqual((report["attention"] as? [String])?.count, 5)
        XCTAssertNil(report["unknown"])

        let off = LocalAgentActionDispatcher.checkup(twoStep: LocalAgentTwoStepStatus(passwordSet: false, recoveryEmailSet: false, loginEmailSet: false), sessions: nil, privacy: nil, now: now)
        XCTAssertEqual(off["two_step_verification"] as? String, "off")
        XCTAssertNil(off["recovery_email"])
        XCTAssertEqual(off["unknown"] as? [String], ["active_sessions", "privacy"])

        environment.twoStep = nil
        let unanswered = try perform("account_checkup", [:])
        XCTAssertEqual(environment.calls.last, "two-step")
        XCTAssertEqual(unanswered["unknown"] as? [String], ["two_step_verification", "active_sessions", "privacy"])
        XCTAssertNil(unanswered["two_step_verification"], "an unanswered check is never reported as off")
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testCatalogReadsAllowWithoutAsking() {
        for name in ["giveaway_status", "gift_code_info", "collectible_info", "post_author", "account_checkup"] {
            XCTAssertEqual(LocalAgentPermissions.defaultActions[name], .allow, name)
            XCTAssertFalse(LocalAgentPermissions.isWrite(name), name)
        }
    }
}

final class LocalAgentSearchPagingTests: LocalAgentTestCase {
    private func ids(_ result: [String: Any]) -> [String] {
        return (result["results"] as? [[String: Any]] ?? []).compactMap { ($0["chat"] as? [String: Any])?["id"] as? String }
    }

    func testSearchPagesOverWhatTheAgentMaySee() throws {
        let fake = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: fake, permissions: { LocalAgentPermissions(fullAccess: false) })
        let first = try XCTUnwrap(dispatcher.perform(action: "search_messages", params: ["query": "invoice", "limit": 2]).get() as? [String: Any])
        XCTAssertEqual(ids(first), ["1", "-100"])
        XCTAssertEqual(first["more"] as? Bool, true)
        XCTAssertEqual(first["next_offset"] as? Int, 2)
        let second = try XCTUnwrap(dispatcher.perform(action: "search_messages", params: ["query": "invoice", "limit": 2, "offset": 2]).get() as? [String: Any])
        XCTAssertEqual(ids(second), ["-200", "9"])
        XCTAssertNil(second["more"])
        XCTAssertNil(second["next_offset"])

        let guarded = LocalAgentActionDispatcher(environment: fake, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-100"]) })
        let page = try XCTUnwrap(guarded.perform(action: "search_messages", params: ["query": "invoice", "limit": 2]).get() as? [String: Any])
        XCTAssertEqual(ids(page), ["1", "-200"], "a blocked chat doesn't leave a gap in the page")
        XCTAssertEqual(page["next_offset"] as? Int, 2)
        let rest = try XCTUnwrap(guarded.perform(action: "search_messages", params: ["query": "invoice", "limit": 2, "offset": 2]).get() as? [String: Any])
        XCTAssertEqual(ids(rest), ["9"])
        XCTAssertNil(rest["more"])

        for offset: Any in [-1, 1001, NSNumber(value: Int.max), "x"] {
            guard case .invalid = dispatcher.perform(action: "search_messages", params: ["query": "invoice", "offset": offset]).failureValue else {
                return XCTFail("offset \(offset) should be refused")
            }
        }
        fake.searchProblem = .failed(TelegramAgentEnvironment.searchNotAnswered)
        XCTAssertNotNil(dispatcher.perform(action: "search_messages", params: ["query": "invoice", "offset": 2]).failureValue)
    }

    func testPagingNotesNeverAskToRepeatAScanThatHitItsLimit() {
        XCTAssertFalse(LocalAgentActionDispatcher.searchPagingNote(.scanLimit).contains("call again"))
        XCTAssertFalse(LocalAgentActionDispatcher.searchPagingNote(.time).contains("call again"))
        XCTAssertTrue(LocalAgentActionDispatcher.searchPagingNote(.failed).contains("call again"))
        XCTAssertEqual(LocalAgentActionDispatcher.searchPagingNote(.time), LocalAgentActionDispatcher.searchPagingNote(.scanLimit), "the two stops read the same, so the scan limit doesn't hint at skipped matches")
        let step = AIShortcutSuggester.replayStep(action: "search_messages", params: ["query": "invoice", "offset": 40])
        XCTAssertEqual(step?.params.contains("offset"), false)
        XCTAssertEqual(step?.params.contains("invoice"), true)
    }

    func testChatMembersLeaveOutBlockedPeopleWithoutAMarker() throws {
        let fake = FakeEnvironment()
        let open = LocalAgentActionDispatcher(environment: fake, permissions: { LocalAgentPermissions(fullAccess: false) })
        let shown = try XCTUnwrap(open.perform(action: "chat_members", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual((shown["members"] as? [[String: Any]])?.count, 1)
        let guarded = LocalAgentActionDispatcher(environment: fake, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["1"]) })
        let members = try XCTUnwrap(guarded.perform(action: "chat_members", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual((members["members"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(Set(members.keys), ["chat", "members"], "nothing says someone was left out")
        XCTAssertFalse(String(describing: members).contains("hidden"))
        XCTAssertFalse(String(describing: members).contains("blocked"))

        var scoped = LocalAgentPermissions(fullAccess: false)
        scoped.allowedChats = ["-100"]
        let folder = LocalAgentActionDispatcher(environment: fake, permissions: { scoped })
        let listed = try XCTUnwrap(folder.perform(action: "chat_members", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual((listed["members"] as? [[String: Any]])?.count, 1, "people outside an agent's folder are still members")
    }

    func testChatStatsNameOnlyPostersTheAgentMaySee() throws {
        let alice = LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: 3)
        let bob = LocalAgentChat(id: "8", title: "Bob", kind: .user, username: nil, unread: nil)
        let stats: [String: Any] = ["kind": "group", "top_posters": [["person": alice, "messages": 10], ["person": bob, "messages": 4], ["messages": 2]]]
        let shown = try XCTUnwrap(LocalAgentActionDispatcher.statsJSON(stats, permissions: LocalAgentPermissions(fullAccess: false, blockedChats: ["8"])) as? [String: Any])
        let posters = try XCTUnwrap(shown["top_posters"] as? [[String: Any]])
        XCTAssertEqual(posters.count, 2, "a row without a person the agent may see leaves no trace")
        XCTAssertEqual((posters[0]["person"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertNil((posters[0]["person"] as? [String: Any])?["unread"])
        XCTAssertEqual(posters[1]["person"] as? String, "hidden")
        XCTAssertEqual(posters[1]["messages"] as? Int, 4)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(shown))

        var scoped = LocalAgentPermissions(fullAccess: false)
        scoped.allowedChats = ["-100"]
        let folder = try XCTUnwrap(LocalAgentActionDispatcher.statsJSON(stats, permissions: scoped) as? [String: Any])
        XCTAssertEqual(((folder["top_posters"] as? [[String: Any]])?[1]["person"] as? [String: Any])?["id"] as? String, "8", "an agent's folder doesn't hide posters")
    }
}


final class LocalAgentSearchCursorTests: LocalAgentTestCase {
    private func batch(_ items: [Int], completed: Bool = false, next: String) -> LocalAgentSearchBatch<Int, String> {
        return LocalAgentSearchBatch(items: items, completed: completed, next: next)
    }

    func testPagesAreDedupedAndCountOnlyKeptItems() {
        let cursor = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        var pages = [batch([1, 2, 3, 4], next: "s1"), batch([3, 4, 5, 6, 7, 8], next: "s2"), batch([9, 10], completed: true, next: "s3")]
        var states: [String?] = []
        var sizes: [Int] = []
        let stop = cursor.advance(wanted: 4, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { $0 % 2 == 1 }) { state, size, _ in
            states.append(state)
            sizes.append(size)
            return pages.isEmpty ? nil : pages.removeFirst()
        }
        XCTAssertNil(stop)
        XCTAssertEqual(cursor.items, [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(states, [nil, "s1"])
        XCTAssertTrue(sizes.allSatisfy { (20 ... 100).contains($0) })
        XCTAssertEqual(cursor.state, "s2")
        XCTAssertFalse(cursor.exhausted)

        let more = cursor.advance(wanted: 6, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { $0 % 2 == 1 }) { state, _, _ in
            states.append(state)
            return pages.isEmpty ? nil : pages.removeFirst()
        }
        XCTAssertNil(more)
        XCTAssertEqual(states.last, "s2", "a later page continues from the saved state instead of rescanning")
        XCTAssertTrue(cursor.exhausted)
        XCTAssertEqual(cursor.items.filter { $0 % 2 == 1 }, [1, 3, 5, 7, 9])
        var asked = false
        XCTAssertNil(cursor.advance(wanted: 50, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { _ in true }) { _, _, _ in
            asked = true
            return nil
        })
        XCTAssertFalse(asked, "an exhausted search asks Telegram nothing more")
    }

    func testALaterPageThatFailsIsReportedNotTakenAsTheEnd() {
        let cursor = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        var pages = [batch([1, 2, 3], next: "s1"), batch([1, 2, 3], next: "s1")]
        let stop = cursor.advance(wanted: 10, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { _ in true }) { _, _, _ in
            pages.removeFirst()
        }
        XCTAssertEqual(stop, .failed)
        XCTAssertFalse(cursor.exhausted)
        XCTAssertEqual(cursor.items, [1, 2, 3])
        XCTAssertEqual(cursor.state, "s1")

        let silent = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        XCTAssertEqual(silent.advance(wanted: 3, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { _ in true }) { _, _, _ in nil }, .failed)
        XCTAssertFalse(silent.fetched)

        let empty = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        XCTAssertNil(empty.advance(wanted: 3, deadline: Date().addingTimeInterval(60), scanLimit: 100, keep: { _ in true }) { _, _, _ in LocalAgentSearchBatch(items: [], completed: true, next: "done") })
        XCTAssertTrue(empty.fetched)
        XCTAssertTrue(empty.exhausted)
    }

    func testTheScanStopsAtItsDeadlineAndItsScanLimit() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let start = clock
        let slow = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        var waits: [TimeInterval] = []
        var next = 0
        let late = slow.advance(wanted: 1000, deadline: start.addingTimeInterval(20), scanLimit: 10_000, keep: { _ in true }, now: { clock }) { _, _, wait in
            waits.append(wait)
            clock = clock.addingTimeInterval(15)
            next += 3
            return LocalAgentSearchBatch(items: [next, next + 1, next + 2], completed: false, next: "s\(next)")
        }
        XCTAssertEqual(late, .time)
        XCTAssertEqual(waits.count, 2)
        XCTAssertEqual(waits.first, 20)
        XCTAssertEqual(waits.last, 5, "no request waits past the deadline")

        let picky = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        var base = 0
        let capped = picky.advance(wanted: 5, deadline: Date().addingTimeInterval(60), scanLimit: 50, keep: { _ in false }) { _, _, _ in
            defer { base += 30 }
            return LocalAgentSearchBatch(items: Array(base ..< base + 30), completed: false, next: "p\(base)")
        }
        XCTAssertEqual(capped, .scanLimit)
        XCTAssertEqual(picky.items.count, 60)
    }

    func testCursorCacheKeepsOneRecentSearch() {
        let cache = LocalAgentSearchCursorCache<LocalAgentSearchCursor<Int, Int, String>>(lifetime: 180)
        let now = Date(timeIntervalSince1970: 5_000)
        let cursor = LocalAgentSearchCursor<Int, Int, String>(key: { $0 })
        cache.put(cursor, for: "a", now: now)
        XCTAssertNil(cache.take("b", now: now))
        XCTAssertTrue(cache.take("a", now: now.addingTimeInterval(10)) === cursor)
        XCTAssertNil(cache.take("a", now: now.addingTimeInterval(10)), "a taken cursor isn't shared")
        cache.put(cursor, for: "a", now: now)
        XCTAssertNil(cache.take("a", now: now.addingTimeInterval(181)))

        let filter = LocalAgentSearchFilter(type: .link, since: 10)
        XCTAssertNotEqual(LocalAgentActionDispatcher.searchCursorKey("ab", in: nil, filter: filter), LocalAgentActionDispatcher.searchCursorKey("a", in: nil, filter: LocalAgentSearchFilter(type: .link, since: 10)))
        XCTAssertNotEqual(LocalAgentActionDispatcher.searchCursorKey("a", in: nil, filter: filter), LocalAgentActionDispatcher.searchCursorKey("a", in: nil, filter: LocalAgentSearchFilter(type: .link, since: 11)))
        XCTAssertEqual(LocalAgentActionDispatcher.searchCursorKey("a", in: nil, filter: filter), LocalAgentActionDispatcher.searchCursorKey("a", in: nil, filter: LocalAgentSearchFilter(type: .link, since: 10)))
    }
}
