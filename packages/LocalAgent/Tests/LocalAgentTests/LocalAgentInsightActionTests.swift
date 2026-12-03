import XCTest
@testable import LocalAgent

extension EngineEnvironment {
    func messageCount(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, timeout: TimeInterval) -> Result<Int, LocalAgentActionError> {
        countFilters.append(filter)
        countTimeouts.append(timeout)
        calls.append("count \(chat?.id ?? "all") \(filter.type?.rawValue ?? "any") \(query)")
        if let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        countCalls += 1
        if countCalls == failCountAt {
            return .failure(.failed("Telegram didn't answer"))
        }
        if let countOverride {
            return .success(countOverride(filter))
        }
        if let type = filter.type {
            return .success(LocalAgentMessageType.allCases.firstIndex(of: type).map { $0 + 1 } ?? 0)
        }
        return .success(filter.since == nil ? 120 : 10)
    }

    func messageSenders(_ query: String, in chat: LocalAgentChat, filter: LocalAgentSearchFilter, cap: Int, timeout: TimeInterval) -> Result<LocalAgentSenderScan, LocalAgentActionError> {
        countFilters.append(filter)
        countTimeouts.append(timeout)
        calls.append("senders \(chat.id) \(filter.type?.rawValue ?? "any") cap \(cap)")
        if let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        return .success(senderScan)
    }

    func emptySearchProblem(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter) -> LocalAgentActionError? {
        let senderOnly = chat == nil && filter.from != nil && LocalAgentActionDispatcher.searchesSenderOnly(query: query, type: filter.type, counting: true)
        guard query.isEmpty && filter.type == nil && (filter.from == nil || (chat == nil && !senderOnly)) else {
            return nil
        }
        let wholeChannel = chat.map { ($0.kind == .channel || $0.kind == .group) && !basicGroups.contains($0.id) } ?? false
        if !wholeChannel || filter.since != nil || filter.until != nil {
            return .invalid("Telegram's search needs query, type or from here")
        }
        return nil
    }

    func searchAnswers(_ query: String, in chat: LocalAgentChat?, from: LocalAgentChat?, timeout: TimeInterval) -> Bool {
        probes += 1
        return searchWorks
    }

    func memberInfo(_ user: LocalAgentChat, in chat: LocalAgentChat) -> Result<LocalAgentPeopleFacts, LocalAgentActionError> {
        calls.append("member \(user.id) in \(chat.id)")
        return .success(memberFacts)
    }

    func trustInfo(_ peer: LocalAgentChat) -> Result<LocalAgentPeopleFacts, LocalAgentActionError> {
        calls.append("trust \(peer.id)")
        return .success(trustFacts)
    }

    func audience(of chat: LocalAgentChat, graphs: [String], timeout: TimeInterval) -> Result<LocalAgentAudience, LocalAgentActionError> {
        audienceRequests.append(graphs)
        countTimeouts.append(timeout)
        return .success(audienceResult)
    }

    func publicShares(of chat: LocalAgentChat, messageId: Int32?, storyId: Int32?, limit: Int, timeout: TimeInterval) -> Result<(shares: [LocalAgentPublicShare], total: Int), LocalAgentActionError> {
        calls.append("shares \(chat.id) \(messageId.map(String.init) ?? "-") \(storyId.map(String.init) ?? "-") \(limit)")
        return .success((shares, shares.count + 3))
    }
}

final class LocalAgentInsightActionTests: LocalAgentTestCase {
    private var environment: EngineEnvironment!
    private var dispatcher: LocalAgentActionDispatcher!

    private let alice = LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: nil)
    private let bob = LocalAgentChat(id: "8", title: "Bob", kind: .user, username: nil, unread: nil)
    private let me = LocalAgentChat(id: "9", title: "Saved Messages", kind: .saved, username: nil, unread: nil)

    override func setUp() {
        LocalAgentActionDispatcher.countSpacing = 0
        environment = EngineEnvironment()
        dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
    }

    private func perform(_ action: String, _ params: [String: Any], on dispatcher: LocalAgentActionDispatcher? = nil) throws -> [String: Any] {
        return try XCTUnwrap((dispatcher ?? self.dispatcher).perform(action: action, params: params).get() as? [String: Any])
    }

    func testMessageCountsUseSearchFiltersAndSplitByType() throws {
        let links = try perform("message_counts", ["chat": "-100", "type": "link", "from": "@alice", "since": "2026-11-10"])
        XCTAssertEqual(links["count"] as? Int, 4)
        XCTAssertEqual(links["type"] as? String, "link")
        XCTAssertEqual((links["from"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(environment.countFilters.last?.from?.id, "5")
        XCTAssertNotNil(environment.countFilters.last?.since)

        let withAlice = try perform("message_counts", ["from": "@alice", "type": "voice"])
        XCTAssertNil(withAlice["chat"])
        XCTAssertEqual((withAlice["from"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(environment.calls.last, "count all voice ")

        let channelTotal = try perform("message_counts", ["chat": "-1001234"])
        XCTAssertEqual(channelTotal["count"] as? Int, 120, "a whole channel's count needs no search words")

        let byType = try perform("message_counts", ["chat": "-100", "by": "type", "query": "invoice"])
        XCTAssertEqual(byType["count"] as? Int, 120)
        let types = try XCTUnwrap(byType["by_type"] as? [String: Int])
        XCTAssertEqual(types.count, LocalAgentMessageType.allCases.count)
        XCTAssertEqual(types["photo"], 1)
        XCTAssertEqual(types["pinned"], 9)
        XCTAssertNil(byType["incomplete"])
        XCTAssertTrue(environment.calls.contains("count -100 file invoice"))

        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "by": "type", "type": "photo"]).failureValue, "by type already counts each type")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "@alice"]).failureValue, "a person's chat can't be searched without words, type or from")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-1001234", "since": "2026-11-01"]).failureValue, "dates need words, type or from")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "by": "month", "since": "2026-11-01"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["by": "sender"]).failureValue, "ranking senders needs one chat")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["by": "month"]).failureValue, "periods start at since")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["by": "hour"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "type": "photo", "since": "2026-11-10", "until": "2026-11-01"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "type": "photo", "since": "last week"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "type": "photo", "by": "day", "since": "2026-01-01", "until": "2026-03-01"]).failureValue, "more than 31 days")
        XCTAssertEqual(environment.probes, 0, "real counts aren't double-checked")
        XCTAssertTrue(environment.confirmations.isEmpty, "counting the user's messages never asks")
        XCTAssertTrue(environment.countTimeouts.allSatisfy { $0 <= LocalAgentActionDispatcher.countsBudget })
    }

    func testMessageCountsByMonthCoverEachPeriodOnce() throws {
        let monthly = try perform("message_counts", ["chat": "-100", "type": "photo", "by": "month", "since": "2026-01-15T12:00:00Z", "until": "2026-03-15T12:00:00Z"])
        let rows = try XCTUnwrap(monthly["periods"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(monthly["count"] as? Int, 3)
        let ranges = environment.countFilters.suffix(3).map { ($0.since ?? 0, $0.until ?? 0) }
        XCTAssertEqual(ranges.first?.0, Int32(1_768_478_400) - 1, "the first period starts at since")
        XCTAssertEqual(ranges.last?.1, 1_773_576_000, "the last period stops at until")
        for (left, right) in zip(ranges, ranges.dropFirst()) {
            XCTAssertEqual(left.1, right.0 + 1, "periods meet without a gap or overlap")
        }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let days = LocalAgentActionDispatcher.countPeriods("day", since: 1_767_225_600 + 3600, until: 1_767_225_600 + 3 * 86_400, calendar: utc)
        XCTAssertEqual(days.map(\.label), ["2026-01-01", "2026-01-02", "2026-01-03"])
        XCTAssertEqual(days.first?.start, 1_767_225_600 + 3600)
        let months = LocalAgentActionDispatcher.countPeriods("month", since: 1_767_225_600, until: 1_772_323_200, calendar: utc)
        XCTAssertEqual(months.map(\.label), ["2026-01", "2026-02"])
    }

    func testMessageCountsNeverCountEverywhere() throws {
        for params: [String: Any] in [["type": "voice"], ["query": "invoice", "by": "type"], ["type": "link", "by": "day", "since": "2026-11-01"]] {
            guard case .invalid = dispatcher.perform(action: "message_counts", params: params).failureValue else {
                return XCTFail("a count across all chats would include chats hidden from the agent: \(params)")
            }
        }
        XCTAssertTrue(environment.calls.isEmpty, "nothing is searched")
        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["5"]) })
        XCTAssertNotNil(guarded.perform(action: "message_counts", params: ["from": "@alice", "type": "voice"]).failureValue, "a blocked person's chat isn't counted")
        let limited = LocalAgentActionDispatcher(environment: environment, permissions: {
            var permissions = LocalAgentPermissions(fullAccess: false)
            permissions.allowedChats = ["-100"]
            return permissions
        })
        XCTAssertNotNil(limited.perform(action: "message_counts", params: ["chat": "-1001234", "type": "photo"]).failureValue, "a limited agent can't probe other chats")
        XCTAssertTrue(environment.calls.isEmpty)
    }

    func testMessageCountsReportFailedSearchesAsUnknownNotZero() throws {
        environment.countOverride = { _ in 0 }
        environment.searchWorks = false
        XCTAssertEqual(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "type": "photo"]).failureValue, .failed(LocalAgentActionDispatcher.searchFailed))
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "by": "type"]).failureValue, "every type failing is an error")
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "type": "link", "by": "month", "since": "2026-01-15T12:00:00Z", "until": "2026-03-15T12:00:00Z"]).failureValue)
        environment.senderScan = LocalAgentSenderScan(senders: [], total: 0)
        XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: ["chat": "-100", "by": "sender", "type": "link"]).failureValue)

        environment.countOverride = { $0.type == .photo || ($0.type == .link && $0.since ?? 0 > 1_770_000_000) ? 5 : 0 }
        let probesBefore = environment.probes
        let byType = try perform("message_counts", ["chat": "-100", "by": "type"])
        XCTAssertEqual(environment.probes, probesBefore + 1, "one check per call")
        XCTAssertEqual(byType["by_type"] as? [String: Int], ["photo": 5])
        XCTAssertNil(byType["count"], "no all-message total without words or from outside a whole channel")
        XCTAssertTrue((byType["incomplete"] as? String ?? "").contains("video"))
        let monthly = try perform("message_counts", ["chat": "-100", "type": "link", "by": "month", "since": "2026-01-15T12:00:00Z", "until": "2026-03-15T12:00:00Z"])
        let rows = try XCTUnwrap(monthly["periods"] as? [[String: Any]])
        XCTAssertTrue(rows[0]["count"] is NSNull, "a failed month is unknown, not 0")
        XCTAssertEqual(rows[0]["unknown"] as? Bool, true)
        XCTAssertEqual(rows[2]["count"] as? Int, 5)
        XCTAssertNotNil(monthly["incomplete"])

        environment.searchWorks = true
        let real = try perform("message_counts", ["chat": "-100", "by": "type"])
        XCTAssertEqual((real["by_type"] as? [String: Int])?["video"], 0, "a working search's 0 is a real 0")
        XCTAssertNil(real["incomplete"])
    }

    func testDateOnlyBoundsAreTheUsersLocalDays() throws {
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Asia/Dubai")!
        defer {
            NSTimeZone.default = saved
        }
        let daily = try perform("message_counts", ["chat": "-100", "type": "photo", "by": "day", "since": "2026-03-01", "until": "2026-04-01"])
        let rows = try XCTUnwrap(daily["periods"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 31, "March has 31 local days, not 32 UTC-shifted ones")
        XCTAssertEqual(rows.first?["day"] as? String, "2026-03-01")
        XCTAssertEqual(rows.last?["day"] as? String, "2026-03-31")
        let ranges = environment.countFilters.suffix(31)
        XCTAssertEqual(ranges.first?.since, Int32(1_772_308_800) - 1, "2026-03-01 starts at midnight in Dubai")
        XCTAssertEqual(ranges.last?.until, 1_774_987_200)
        _ = try perform("message_counts", ["chat": "-100", "type": "photo", "since": "2026-03-01"])
        XCTAssertEqual(environment.countFilters.last?.since, Int32(1_772_308_800) - 1)
    }

    func testFromOnlyCountsTheirMessagesInTheChatWithThem() throws {
        XCTAssertTrue(LocalAgentActionDispatcher.searchesSenderOnly(query: "", type: nil, counting: true), "a count never sends an empty search")
        XCTAssertTrue(LocalAgentActionDispatcher.searchesSenderOnly(query: "rent", type: .voice, counting: true), "a count of what they sent stays theirs")
        XCTAssertTrue(LocalAgentActionDispatcher.searchesSenderOnly(query: "", type: nil, counting: false), "search_messages with only from finds their messages instead of nothing")
        XCTAssertFalse(LocalAgentActionDispatcher.searchesSenderOnly(query: "rent", type: nil, counting: false), "search_messages with words looks at both sides")
        let plain = try perform("message_counts", ["from": "@alice"])
        XCTAssertEqual(plain["count"] as? Int, 120)
        XCTAssertEqual(environment.countFilters.last?.from?.id, "5")
        let byType = try perform("message_counts", ["from": "@alice", "by": "type"])
        XCTAssertEqual(byType["count"] as? Int, 120)
        XCTAssertEqual((byType["by_type"] as? [String: Int])?["voice"], 5)
        let monthly = try perform("message_counts", ["from": "@alice", "by": "month", "since": "2026-01-15T12:00:00Z", "until": "2026-03-15T12:00:00Z"])
        XCTAssertEqual((monthly["periods"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual(monthly["count"] as? Int, 30)
        XCTAssertEqual(environment.probes, 0)
    }

    func testSenderRankingRefusesAnEmptySearchInABasicGroup() throws {
        environment.senderScan = LocalAgentSenderScan(senders: [bob], total: 1)
        environment.basicGroups = ["-100"]
        guard case .invalid = dispatcher.perform(action: "message_counts", params: ["chat": "-100", "by": "sender"]).failureValue else {
            return XCTFail("a basic group can't be searched without words, type or from; that's not 0 senders")
        }
        guard case .invalid = dispatcher.perform(action: "message_counts", params: ["chat": "-100"]).failureValue else {
            return XCTFail("nor counted")
        }
        let ranked = try perform("message_counts", ["chat": "-100", "by": "sender", "type": "voice"])
        XCTAssertEqual(ranked["scanned"] as? Int, 1)
        environment.basicGroups = []
        XCTAssertEqual(try perform("message_counts", ["chat": "-100", "by": "sender"])["scanned"] as? Int, 1, "a supergroup's whole history can be ranked")
    }

    func testCountByPeriodKeepsEveryIncompleteNote() throws {
        let fake = environment!
        fake.countOverride = { _ in fake.countCalls == 1 ? 0 : 5 }
        fake.failCountAt = 3
        fake.searchWorks = false
        let daily = try perform("message_counts", ["chat": "-100", "type": "link", "by": "day", "since": "2026-02-20T12:00:00Z", "until": "2026-02-28T12:00:00Z"])
        let note = daily["incomplete"] as? String ?? ""
        XCTAssertTrue(note.contains("didn't answer for"), note)
        XCTAssertTrue(note.contains("count null"), note)
        XCTAssertEqual((daily["periods"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(daily["count"] as? Int, 5)
    }

    func testTimeBoundsOutsideTheWindowAreRefusedWithoutTrapping() throws {
        for params: [String: Any] in [["since": "1900-01-01"], ["until": "2100-12-31"], ["since": -3_000_000_000], ["since": "0001-01-01T00:00:00Z"], ["until": 9_223_372_036_854_775_807], ["since": "2037-12-31"]] {
            var call = params
            call["chat"] = "-100"
            call["type"] = "photo"
            guard case .invalid = dispatcher.perform(action: "message_counts", params: call).failureValue else {
                return XCTFail("refused before any arithmetic: \(params)")
            }
            call["by"] = "month"
            XCTAssertNotNil(dispatcher.perform(action: "message_counts", params: call).failureValue)
        }
        let late = try perform("message_counts", ["chat": "-100", "type": "photo", "by": "month", "since": "2037-10-01", "until": "2037-12-01"])
        XCTAssertEqual((late["periods"] as? [[String: Any]])?.count, 2)
        let edge = LocalAgentActionDispatcher.countPeriods("month", since: Int32.max - 60 * 86_400, until: Int32.max - 1)
        XCTAssertFalse(edge.isEmpty)
        XCTAssertTrue(edge.allSatisfy { $0.start <= $0.end })
        XCTAssertEqual(LocalAgentActionDispatcher.endOfDay("2100-12-31"), Int32.max)
        XCTAssertEqual(LocalAgentActionDispatcher.endOfDay("0001-01-01"), Int32.min)
        XCTAssertEqual(LocalAgentActionDispatcher.unixTime(Date(timeIntervalSince1970: 1e30)), Int32.max)
        _ = dispatcher.perform(action: "read_messages", params: ["chat": "-100", "date": "2100-12-31"])
        _ = dispatcher.perform(action: "read_messages", params: ["chat": "-100", "date": "0001-01-01"])
        _ = dispatcher.perform(action: "stars_history", params: ["until_date": "2100-12-31"])
        _ = dispatcher.perform(action: "stars_history", params: ["from_date": "0001-01-01", "until_date": "0001-01-02"])
        _ = dispatcher.perform(action: "search_messages", params: ["chat": "-100", "type": "photo", "since": 9_223_372_036_854_775_807])
    }

    func testAGroupOrChannelAsFromIsSearchedAsTheChat() throws {
        let channel = try perform("message_counts", ["from": "-1001234", "type": "photo"])
        XCTAssertEqual(environment.calls.last, "count -1001234 photo ")
        XCTAssertNil(environment.countFilters.last?.from, "messages in the channel, not ones sent as it")
        XCTAssertEqual((channel["chat"] as? [String: Any])?["id"] as? String, "-1001234")
        XCTAssertNil(channel["from"])
        XCTAssertEqual(try perform("message_counts", ["from": "-100"])["count"] as? Int, 120, "a whole group's count")
        XCTAssertEqual(try perform("message_counts", ["from": "-100", "by": "sender", "type": "link"])["scanned"] as? Int, 0)
        let person = try perform("message_counts", ["from": "@alice", "type": "voice"])
        XCTAssertEqual((person["from"] as? [String: Any])?["id"] as? String, "5", "a person stays the sender")
        XCTAssertNil(person["chat"])

        _ = try dispatcher.perform(action: "search_messages", params: ["from": "-1001234"]).get()
        XCTAssertEqual(environment.searchScopes.last, "-1001234")
        XCTAssertNil(environment.searchFilters.last?.from)
        _ = try dispatcher.perform(action: "search_messages", params: ["from": "@alice", "query": "rent"]).get()
        XCTAssertEqual(environment.searchScopes.last, "all")
        XCTAssertEqual(environment.searchFilters.last?.from?.id, "5")
    }

    func testApproximateCommonGroupsUnderAnAllowlistAreAMinimum() throws {
        let allowed = LocalAgentChat(id: "-300", title: "Book club", kind: .group, username: nil, unread: nil)
        let other = LocalAgentChat(id: "-301", title: "Chess", kind: .group, username: nil, unread: nil)
        environment.trustFacts = LocalAgentPeopleFacts(fields: ["common_groups_approximate": true], commonGroupCount: 40, commonGroups: [allowed, other])
        let limited = LocalAgentActionDispatcher(environment: environment, permissions: {
            var permissions = LocalAgentPermissions(fullAccess: false)
            permissions.allowedChats = ["7", "-300"]
            return permissions
        })
        let trust = try perform("peer_trust_info", ["user": "@gif"], on: limited)
        XCTAssertEqual(trust["common_groups"] as? Int, 1)
        XCTAssertEqual(trust["common_groups_at_least"] as? Bool, true)
        XCTAssertNil(trust["common_groups_approximate"])
        let open = try perform("peer_trust_info", ["user": "@gif"])
        XCTAssertEqual(open["common_groups"] as? Int, 40)
        XCTAssertEqual(open["common_groups_approximate"] as? Bool, true)
    }

    func testMessageCountsRankSendersAndHideBlockedPeople() throws {
        environment.senderScan = LocalAgentSenderScan(senders: [bob, alice, bob, nil, me, bob, alice], total: 40)
        let ranked = try perform("message_counts", ["chat": "-100", "by": "sender", "type": "link", "since": "2026-11-10", "limit": 2])
        XCTAssertEqual(environment.calls.last, "senders -100 link cap \(LocalAgentActionDispatcher.senderScanCap)")
        let senders = try XCTUnwrap(ranked["senders"] as? [[String: Any]])
        XCTAssertEqual(senders.count, 2)
        XCTAssertEqual((senders[0]["sender"] as? [String: Any])?["id"] as? String, "8")
        XCTAssertEqual(senders[0]["count"] as? Int, 3)
        XCTAssertEqual((senders[1]["sender"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(ranked["distinct_senders"] as? Int, 3)
        XCTAssertEqual(ranked["hidden"] as? Int, 1)
        XCTAssertEqual(ranked["scanned"] as? Int, 7)
        XCTAssertEqual(ranked["count"] as? Int, 40)
        XCTAssertNotNil(ranked["incomplete"], "7 of 40 matches is a partial ranking")

        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["5"]) })
        let redacted = try perform("message_counts", ["chat": "-100", "by": "sender"], on: guarded)
        let rows = try XCTUnwrap(redacted["senders"] as? [[String: Any]])
        XCTAssertFalse(rows.contains { ($0["sender"] as? [String: Any])?["id"] as? String == "5" }, "a person hidden from the agent isn't named")
        XCTAssertEqual(redacted["hidden"] as? Int, 3)
        XCTAssertTrue(rows.contains { $0["sender"] as? String == "me" })
    }

    func testMemberAndTrustInfoRedactPeopleTheAgentCantSee() throws {
        environment.memberFacts = LocalAgentPeopleFacts(fields: ["status": "admin", "joined": "2026-01-02T00:00:00Z", "admin_rights": ["ban_users"]], people: ["promoted_by": alice], hidden: ["added_by"])
        let member = try perform("member_info", ["chat": "-100", "user": "@gif"])
        XCTAssertEqual(environment.calls.last, "member 7 in -100")
        XCTAssertEqual(member["status"] as? String, "admin")
        XCTAssertEqual((member["promoted_by"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(member["added_by"] as? String, "hidden")
        XCTAssertNotNil(dispatcher.perform(action: "member_info", params: ["chat": "@alice", "user": "@gif"]).failureValue, "people have no members")
        XCTAssertNotNil(dispatcher.perform(action: "member_info", params: ["chat": "-100", "user": "-1001234"]).failureValue)

        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["5"]) })
        let redacted = try perform("member_info", ["chat": "-100", "user": "@gif"], on: guarded)
        XCTAssertEqual(redacted["promoted_by"] as? String, "hidden")
        XCTAssertNotNil(guarded.perform(action: "member_info", params: ["chat": "-100", "user": "@alice"]).failureValue, "a blocked person can't be looked up")

        environment.trustFacts = LocalAgentPeopleFacts(fields: ["registered": "2026-10", "phone_country": "Narnia (NA)", "scam": false], people: ["verified_by": alice])
        let trust = try perform("peer_trust_info", ["user": "@gif"])
        XCTAssertEqual(environment.calls.last, "trust 7")
        XCTAssertEqual(trust["registered"] as? String, "2026-10")
        XCTAssertEqual((trust["account"] as? [String: Any])?["id"] as? String, "7")
        environment.trustFacts.commonGroupCount = 3
        environment.trustFacts.commonGroups = [LocalAgentChat(id: "-300", title: "Secret club", kind: .group, username: nil, unread: nil), LocalAgentChat(id: "-301", title: "Book club", kind: .group, username: nil, unread: nil)]
        XCTAssertEqual(try perform("peer_trust_info", ["user": "@gif"])["common_groups"] as? Int, 3)
        let unlisted = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-300"]) })
        XCTAssertEqual(try perform("peer_trust_info", ["user": "@gif"], on: unlisted)["common_groups"] as? Int, 2, "groups hidden from the agent aren't counted")
        let channel = try perform("peer_trust_info", ["chat": "-1001234"])
        XCTAssertEqual((channel["account"] as? [String: Any])?["id"] as? String, "-1001234")
        XCTAssertEqual(try perform("peer_trust_info", ["user": "@gif"], on: guarded)["verified_by"] as? String, "hidden")
        XCTAssertNotNil(dispatcher.perform(action: "peer_trust_info", params: ["user": "me"]).failureValue)
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testMemberInfoShowsModerationOnlyToAdmins() throws {
        environment.memberFacts = LocalAgentPeopleFacts(fields: ["status": "restricted", "joined": "2026-01-02T00:00:00Z", "rank": "DJ", "denied": ["send_media"], "restricted_at": "2026-02-02T00:00:00Z", "until": "forever", "admin_rights": ["ban_users"]], people: ["restricted_by": alice], hidden: ["added_by"], viewerIsAdmin: false)
        let member = try perform("member_info", ["chat": "-100", "user": "@gif"])
        XCTAssertEqual(member["status"] as? String, "restricted")
        XCTAssertEqual(member["rank"] as? String, "DJ")
        XCTAssertEqual(member["joined"] as? String, "2026-01-02T00:00:00Z")
        for key in ["denied", "restricted_at", "until", "admin_rights", "restricted_by", "added_by"] {
            XCTAssertNil(member[key], "\(key) is for admins, as in the app")
        }
        environment.memberFacts.viewerIsAdmin = true
        XCTAssertNotNil(try perform("member_info", ["chat": "-100", "user": "@gif"])["restricted_by"])
    }

    func testBadGraphDataDoesNotTrap() {
        let huge = "{\"columns\": [[\"x\", 1e30, 2], [\"y0\", 1, 2]], \"types\": {\"x\": \"x\", \"y0\": \"line\"}}"
        XCTAssertNil(LocalAgentActionDispatcher.statsGraph(huge))
        let odd = graph([("Views", [1, 2, 3, 4])], x: [-5, 3, 30, -100])
        let summary = LocalAgentActionDispatcher.graphSummary("top_hours", LocalAgentActionDispatcher.statsGraph(odd)!, since: nil, until: nil)
        let hours = ((summary["series"] as? [[String: Any]])?.first?["busiest_hours_utc"] as? [[String: Any]]) ?? []
        XCTAssertTrue(hours.allSatisfy { (0 ..< 24).contains($0["hour"] as? Int ?? -1) })
        XCTAssertEqual(hours.first?["hour"] as? Int, 6)
    }

    private let days: [Int64] = [1_793_318_400_000, 1_793_404_800_000, 1_793_491_200_000, 1_793_577_600_000]

    private func graph(_ series: [(String, [Double])], x: [Int64]? = nil) -> String {
        var columns: [[Any]] = [["x"] + (x ?? days).map { NSNumber(value: $0) }]
        var names: [String: String] = [:]
        var types: [String: String] = ["x": "x"]
        for (index, item) in series.enumerated() {
            columns.append(["y\(index)"] + item.1.map { NSNumber(value: $0) })
            names["y\(index)"] = item.0
            types["y\(index)"] = "line"
        }
        let data = try! JSONSerialization.data(withJSONObject: ["columns": columns, "names": names, "types": types])
        return String(decoding: data, as: UTF8.self)
    }

    func testAudienceStatsSummarizeGraphsByMonthShareAndHour() throws {
        environment.audienceResult = LocalAgentAudience(kind: "channel", periodStart: 1_793_318_400, periodEnd: 1_793_577_600, graphs: [
            "followers": graph([("Joined", [10, 20, 5, 7]), ("Left", [1, 2, 3, 4])]),
            "languages": graph([("English", [100, 110, 120, 150]), ("Spanish", [50, 50, 50, 50])]),
            "top_hours": graph([("Views", (0 ..< 24).map { Double($0 == 18 ? 500 : $0) })], x: (0 ..< 24).map { Int64($0) })
        ], unavailable: ["muted"])
        let stats = try perform("audience_stats", ["chat": "-1001234", "graphs": ["followers", "languages", "top_hours", "views"]])
        XCTAssertEqual(environment.audienceRequests.last, ["followers", "languages", "top_hours", "views"])
        let graphs = try XCTUnwrap(stats["graphs"] as? [String: Any])
        let followers = try XCTUnwrap((graphs["followers"] as? [String: Any])?["series"] as? [[String: Any]])
        XCTAssertEqual(followers[0]["name"] as? String, "Joined")
        XCTAssertEqual(followers[0]["total"] as? Int, 42)
        XCTAssertEqual(followers[0]["by_month"] as? [String: Int], ["2026-10": 30, "2026-11": 12])
        XCTAssertEqual((followers[0]["peak"] as? [String: Any])?["at"] as? String, "2026-10-31")
        XCTAssertEqual(followers[1]["total"] as? Int, 10)
        XCTAssertEqual(followers[0]["share_percent"] as? Double, 80.8)
        let languages = try XCTUnwrap((graphs["languages"] as? [String: Any])?["series"] as? [[String: Any]])
        XCTAssertEqual(languages[0]["latest"] as? Int, 150)
        XCTAssertEqual(languages[0]["change"] as? Int, 50)
        XCTAssertEqual(languages[0]["share_percent"] as? Int, 75)
        let hours = try XCTUnwrap(((graphs["top_hours"] as? [String: Any])?["series"] as? [[String: Any]])?.first)
        XCTAssertEqual(((hours["busiest_hours_utc"] as? [[String: Any]])?.first)?["hour"] as? Int, 18)
        XCTAssertEqual(hours["quietest_hour_utc"] as? Int, 0)
        XCTAssertEqual(Set(stats["unavailable"] as? [String] ?? []), ["muted", "views"])

        let november = try perform("audience_stats", ["chat": "-1001234", "graphs": ["followers"], "from_date": "2026-11-01", "until_date": "2026-11-30"])
        let ranged = try XCTUnwrap((((november["graphs"] as? [String: Any])?["followers"] as? [String: Any])?["series"] as? [[String: Any]])?.first)
        XCTAssertEqual(ranged["total"] as? Int, 12, "from_date drops October")
        XCTAssertNil(ranged["by_month"])

        _ = try perform("audience_stats", ["chat": "-1001234"])
        XCTAssertEqual(environment.audienceRequests.last, LocalAgentActionDispatcher.defaultChannelGraphs)
        XCTAssertNotNil(dispatcher.perform(action: "audience_stats", params: ["chat": "-1001234", "graphs": ["top_weekdays"]]).failureValue, "a channel has no weekday graph")
        XCTAssertNotNil(dispatcher.perform(action: "audience_stats", params: ["chat": "@alice"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "audience_stats", params: ["chat": "-1001234", "from_date": "2026-11-05", "until_date": "2026-11-01"]).failureValue)
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertTrue(environment.countTimeouts.allSatisfy { $0 <= LocalAgentActionDispatcher.audienceBudget })
    }

    func testGroupAudienceListsModeratorsWithoutHiddenPeople() throws {
        environment.audienceResult = LocalAgentAudience(kind: "group", periodStart: 0, periodEnd: 0, graphs: [:], topAdmins: [LocalAgentAudienceRanking(person: alice, numbers: ["deleted": 4, "kicked": 1, "banned": 0]), LocalAgentAudienceRanking(person: nil, numbers: ["deleted": 2, "kicked": 0, "banned": 0])], topInviters: [LocalAgentAudienceRanking(person: bob, numbers: ["invited": 9])])
        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["8"]) })
        let stats = try perform("audience_stats", ["chat": "-100", "graphs": "messages, top_weekdays"], on: guarded)
        XCTAssertEqual(environment.audienceRequests.last, ["messages", "top_weekdays"])
        let admins = try XCTUnwrap(stats["top_admins"] as? [[String: Any]])
        XCTAssertEqual((admins[0]["person"] as? [String: Any])?["id"] as? String, "5")
        XCTAssertEqual(admins[0]["deleted"] as? Int, 4)
        XCTAssertEqual(admins[1]["person"] as? String, "hidden")
        XCTAssertEqual((stats["top_inviters"] as? [[String: Any]])?.first?["person"] as? String, "hidden")
        XCTAssertNotNil(guarded.perform(action: "audience_stats", params: ["chat": "-100", "graphs": ["views"]]).failureValue, "views is a channel graph")
    }

    func testPublicSharesOfAPostHideBlockedChannels() throws {
        let news = LocalAgentChat(id: "-1009", title: "News", kind: .channel, username: "news", unread: nil)
        let secret = LocalAgentChat(id: "-1010", title: "Quiet", kind: .channel, username: "quiet", unread: nil)
        environment.shares = [LocalAgentPublicShare(chat: news, messageId: 44, date: 1_793_318_400, views: 1200), LocalAgentPublicShare(chat: secret, messageId: 3, date: 1_793_318_500), LocalAgentPublicShare(chat: nil, storyId: 2, date: 1_793_318_600)]
        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["@quiet"]) })
        let shares = try perform("public_shares", ["chat": "-1001234", "message_id": 12, "limit": 5], on: guarded)
        XCTAssertEqual(environment.calls.last, "shares -1001234 12 - 5")
        let rows = try XCTUnwrap(shares["shares"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["link"] as? String, "https://t.me/news/44")
        XCTAssertEqual(rows[0]["views"] as? Int, 1200)
        XCTAssertEqual(shares["hidden"] as? Int, 2)
        XCTAssertEqual(shares["total"] as? Int, 6)
        XCTAssertEqual(shares["more"] as? Bool, true)
        XCTAssertNotNil(dispatcher.perform(action: "public_shares", params: ["chat": "-1001234"]).failureValue, "needs a post or a story")
        XCTAssertNotNil(dispatcher.perform(action: "public_shares", params: ["chat": "-1001234", "message_id": 1, "story_id": 2]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "public_shares", params: ["chat": "-100", "message_id": 1]).failureValue, "groups have no public shares")
        XCTAssertTrue(environment.confirmations.isEmpty)
    }
}

final class LocalAgentHostileNumberTests: LocalAgentTestCase {
    private let huge = NSNumber(value: 9_999_999_999)

    private func refused(_ dispatcher: LocalAgentActionDispatcher, _ action: String, _ params: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard case .invalid = dispatcher.perform(action: action, params: params).failureValue else {
            return XCTFail("\(action) \(params) should be refused as invalid", file: file, line: line)
        }
    }

    func testOutOfRangeNumbersAreRefusedBeforeAnythingRuns() {
        let fake = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: fake, permissions: { LocalAgentPermissions(fullAccess: false) })
        refused(dispatcher, "delete_story", ["story_id": huge])
        refused(dispatcher, "edit_story", ["story_id": huge, "caption": "hi"])
        refused(dispatcher, "message_stats", ["chat": "-100", "message_id": huge])
        refused(dispatcher, "news_feedback", ["chat": "-100", "message_id": huge, "like": true])
        refused(dispatcher, "select_messages", ["chat": "1", "message_ids": [huge]])
        refused(dispatcher, "show_story_on_profile", ["story_ids": [huge], "on_profile": true])
        refused(dispatcher, "arrange_profile_gift", ["index": 5000, "pinned": true])
        refused(dispatcher, "player_control", ["command": "seek", "seconds": 1e300])
        _ = dispatcher.perform(action: "search_messages", params: ["chat": "-100", "type": "photo", "since": "1900-01-01"])
        _ = dispatcher.perform(action: "search_messages", params: ["chat": "-100", "type": "photo", "until": "2100-12-31"])
        refused(dispatcher, "search_messages", ["chat": "-100", "type": "photo", "until": "1960-01-01"])
        _ = dispatcher.perform(action: "my_profile_photos", params: ["action": "delete", "number": NSNumber(value: Int.min)])
        _ = dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 5, "remove": NSNumber(value: Int.min)])
        _ = dispatcher.perform(action: "mini_app_click", params: ["x": 1e19, "y": 1])
        _ = dispatcher.perform(action: "widget_click", params: ["chat": "-100", "message_id": huge, "x": 1e19, "y": 1])
        _ = dispatcher.perform(action: "story_albums", params: ["action": "add", "story_ids": [huge], "album": "1"])
        XCTAssertTrue(fake.confirmations.isEmpty, "nothing reached a confirmation")

        let muted = FakeEnvironment()
        let muting = LocalAgentActionDispatcher(environment: muted, permissions: { LocalAgentPermissions(fullAccess: true) })
        _ = muting.perform(action: "mute_chat", params: ["chat": "1", "minutes": 10_512_000])
        _ = muting.perform(action: "mute_chat", params: ["chat": "1", "minutes": 1e20])
        XCTAssertNil(LocalAgentBusinessHours.minutes(":"))
        XCTAssertNil(LocalAgentBusinessHours.minutes(""))
        XCTAssertNil(LocalAgentBusinessHours.minutes("9:00:00"))
        XCTAssertEqual(LocalAgentBusinessHours.minutes("09:30"), 570)

        let engine = EngineEnvironment()
        let channel = LocalAgentActionDispatcher(environment: engine, permissions: { LocalAgentPermissions(fullAccess: false) })
        refused(channel, "review_suggested_post", ["chat": "-1001234", "id": huge, "decision": "approve"])
        refused(channel, "review_suggested_post", ["chat": "-1001234", "id": 42, "decision": "approve", "publish_at": 4_102_444_800])
        refused(channel, "review_suggested_post", ["chat": "-1001234", "id": 42, "decision": "approve", "publish_at": -5])
        refused(channel, "review_suggested_post", ["chat": "-1001234", "id": 42, "decision": "approve", "publish_at": NSNumber(value: Int.max)])
        XCTAssertTrue(engine.confirmations.isEmpty)
    }

    func testPointsMustBeFiniteAndNearTheScreen() {
        XCTAssertNil(LocalAgentActionDispatcher.pointProblem(10, 20))
        XCTAssertNil(LocalAgentActionDispatcher.pointProblem(nil, nil))
        XCTAssertNotNil(LocalAgentActionDispatcher.pointProblem(1e19, 0))
        XCTAssertNotNil(LocalAgentActionDispatcher.pointProblem(0, -200_000))
        XCTAssertNotNil(LocalAgentActionDispatcher.pointProblem(.nan, 0))
        XCTAssertNotNil(LocalAgentActionDispatcher.pointProblem(0, .infinity))
    }
}
