import XCTest
@testable import LocalAgent

final class LocalAgentBackgroundAccountTests: LocalAgentTestCase {
    private func allow() -> LocalAgentPermissions {
        return LocalAgentPermissions()
    }

    func testEachConversationActsOnItsOwnAccountWhileAnotherIsOpen() throws {
        let open = FakeEnvironment()
        let other = FakeEnvironment()
        let service = LocalAgentActionService()
        service.start(environment: open, account: "100", permissions: allow)
        service.attach(background: other, account: "200", permissions: allow)
        defer { service.stop() }
        let mine = try service.dispatcher(forChat: "100-3").get()
        let theirs = try service.dispatcher(forChat: "200-5").get()
        XCTAssertTrue(mine.environment === open)
        XCTAssertTrue(theirs.environment === other)
        XCTAssertTrue(try service.dispatcher(forChat: nil).get().environment === open, "requests without an owner go to the open account")
        guard case .failure = service.dispatcher(forChat: "300") else {
            return XCTFail("a logged out account has nowhere to act")
        }
        service.detach(background: "200")
        guard case .failure = service.dispatcher(forChat: "200") else {
            return XCTFail("a detached account can't act")
        }
    }

    func testSwitchAccountAsksFirstAndIsANoOpForTheOpenAccount() throws {
        let environment = FakeEnvironment()
        let open = LocalAgentActionDispatcher(environment: environment, permissions: allow)
        let value = try open.perform(action: "switch_account", params: [:]).get() as? [String: Any]
        XCTAssertEqual(value?["switched"] as? Bool, false)
        XCTAssertTrue(environment.confirmations.isEmpty)
        environment.approve = false
        let background = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions(fullAccess: false) })
        guard case .failure(.declined) = background.perform(action: "switch_account", params: [:]) else {
            return XCTFail("switching shows another account, so the user is asked")
        }
        XCTAssertEqual(environment.confirmations.count, 1)
    }

    func testABackgroundAccountWorksWithDataButNotTheScreen() {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: allow)
        guard case .success = dispatcher.perform(action: "unread_count", params: [:]) else {
            return XCTFail("reading works in the background")
        }
        guard case let .failure(error) = dispatcher.perform(action: "open_chat", params: ["chat": environment.chats[0].title]) else {
            return XCTFail("opening a chat would show the wrong account")
        }
        XCTAssertTrue(error.text.contains("switch_account"))
        XCTAssertTrue(environment.opened.isEmpty)
    }
}

final class LocalAgentPollVotersTests: LocalAgentTestCase {
    func testPollResultsComeBackWithTheChatAndANonPollIsRejected() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let title = environment.chats[3].id
        guard case .failure(.invalid) = dispatcher.perform(action: "poll_voters", params: ["chat": title, "message_id": 5]) else {
            return XCTFail("a message without a poll is rejected")
        }
        environment.poll = ["question": "Lunch?", "options": [["number": 1, "text": "Pizza", "votes": 3]]]
        let value = try dispatcher.perform(action: "poll_voters", params: ["chat": title, "message_id": 5, "limit": 500]).get() as? [String: Any]
        XCTAssertEqual(value?["question"] as? String, "Lunch?")
        XCTAssertEqual(value?["message_id"] as? Int, 5)
        XCTAssertNotNil(value?["chat"])
        XCTAssertEqual(environment.pollLimit, 100, "voter lists are capped")
    }
}

final class LocalAgentBirthdayTests: LocalAgentTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func person(_ name: String) -> LocalAgentChat {
        return LocalAgentChat(id: name, title: name, kind: .user, username: nil, unread: 0)
    }

    func testUpcomingBirthdaysAreSoonestFirstAndRollOverTheYear() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 15))!
        let list = [
            LocalAgentBirthday(chat: person("Jan"), day: 2, month: 1, year: 1990),
            LocalAgentBirthday(chat: person("Today"), day: 30, month: 12, year: nil),
            LocalAgentBirthday(chat: person("Past"), day: 1, month: 12, year: nil),
            LocalAgentBirthday(chat: person("Leap"), day: 29, month: 2, year: nil)
        ]
        let upcoming = LocalAgentBirthday.upcoming(list, from: now, days: 30, calendar: calendar)
        XCTAssertEqual(upcoming.compactMap { ($0["chat"] as? [String: Any])?["title"] as? String }, ["Today", "Jan"])
        XCTAssertEqual(upcoming[0]["today"] as? Bool, true)
        XCTAssertEqual(upcoming[1]["in_days"] as? Int, 3)
        XCTAssertEqual(upcoming[1]["turns"] as? Int, 37)
        XCTAssertEqual(upcoming[1]["date"] as? String, "01-02")
        let leap = LocalAgentBirthday.upcoming(list, from: now, days: 366 * 2, calendar: calendar).first { ($0["chat"] as? [String: Any])?["title"] as? String == "Leap" }
        XCTAssertEqual(leap?["in_days"] as? Int, 426, "a 29 February birthday falls on the next leap year")
        XCTAssertEqual(LocalAgentBirthday.upcoming(list, from: now, days: 0, calendar: calendar).count, 1)
    }
}

final class LocalAgentReadByDateTests: LocalAgentTestCase {
    func testADayEndsAtLocalMidnightAndAnInstantIsKeptAsIs() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let end = LocalAgentActionDispatcher.endOfDay("2026-03-03", calendar: calendar)
        XCTAssertEqual(end, Int32(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4))!.timeIntervalSince1970))
        XCTAssertEqual(LocalAgentActionDispatcher.endOfDay(1_700_000_000), 1_700_000_000)
        XCTAssertNil(LocalAgentActionDispatcher.endOfDay("someday"))
    }

    func testReadingADayStartsAtThatDaysLastMessages() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let day = calendarDay(1_700_000_000)
        let found = try dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": day, "limit": 5]).get() as? [String: Any]
        let ids = (found?["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }
        XCTAssertEqual(ids, [25, 26, 27, 28, 29], "the messages before the first one of the next day")
        XCTAssertEqual(environment.dayAnchors.count, 1)
        let earlier = try dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": calendarDay(1_700_000_000 - 86400), "limit": 5]).get() as? [String: Any]
        XCTAssertEqual((earlier?["messages"] as? [[String: Any]])?.count, 0, "nothing was written by the end of the day before")
        guard case .failure(.invalid) = dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": "soon"]) else {
            return XCTFail("a date that isn't a day is rejected")
        }
    }

    func testADayWhoseEndWasNotFoundIsNotReportedAsEmpty() throws {
        let environment = FakeEnvironment()
        environment.dayAnchor = nil
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        environment.cutChats = ["1"]
        let past = dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": calendarDay(1_700_000_000 - 86400), "limit": 5])
        XCTAssertEqual(past.failureValue, .failed(LocalAgentActionDispatcher.dayNotFound), "the chat has newer messages and its older ones didn't load, so where that day ends was simply not found")
        environment.cutChats = []
        let before = try dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": calendarDay(1_700_000_000 - 86400), "limit": 5]).get() as? [String: Any]
        XCTAssertEqual((before?["messages"] as? [[String: Any]])?.count, 0, "the chat was read back to its first message, which was written after that day")
        let latest = try dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": calendarDay(1_700_000_000), "limit": 5]).get() as? [String: Any]
        XCTAssertEqual((latest?["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }, [36, 37, 38, 39, 40], "nothing was written after that day, so its messages are the latest ones")
        environment.unsent = true
        let unsent = dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": calendarDay(1_700_000_000 - 86400), "limit": 5])
        XCTAssertEqual(unsent.failureValue, .failed(LocalAgentActionDispatcher.dayBehindUnsent), "a page of nothing but messages that were never sent says nothing about the day, and nothing sent was read")
    }

    func testADayBeforeAGroupWasUpgradedIsNotReportedAsEmpty() throws {
        let environment = FakeEnvironment()
        var permissions = LocalAgentPermissions()
        permissions.maxMessages = 100
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        let before = calendarDay(1_700_000_000 - 86400)
        environment.upgradedChats = ["1"]
        environment.dayAnchor = nil
        XCTAssertEqual(dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": before, "limit": 5]).failureValue, .failed(TelegramAgentEnvironment.earlierInOldGroup), "the read back stopped at the first message of the new group; that day's messages are in the old one")
        environment.dayAnchor = 1
        XCTAssertEqual(dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": before, "limit": 5]).failureValue, .failed(TelegramAgentEnvironment.earlierInOldGroup), "the same when Telegram answers with the first message of the new group")
        let page = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((page["messages"] as? [[String: Any]])?.count, 40)
        XCTAssertEqual(page["earlier_history"] as? String, TelegramAgentEnvironment.earlierInOldGroup, "a page that reaches the first message of an upgraded group is not the start of the conversation")
        let full = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 5]).get() as? [String: Any])
        XCTAssertNil(full["earlier_history"], "a full page has more of this chat before it")
        let oldest = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "oldest": true, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((oldest["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }, [1, 2, 3, 4, 5], "the oldest messages are the new group's own first ones")
        XCTAssertEqual(oldest["earlier_history"] as? String, TelegramAgentEnvironment.earlierInOldGroup, "and they are not where the conversation began")
        let onward = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "after": 5, "limit": 5]).get() as? [String: Any])
        XCTAssertNil(onward["earlier_history"])
        environment.dayIsInOldGroup = true
        environment.pagesRead = 0
        XCTAssertEqual(dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": before, "limit": 5]).failureValue, .failed(TelegramAgentEnvironment.earlierInOldGroup), "Telegram answered with a message of the old group, so the day ends there")
        XCTAssertEqual(environment.pagesRead, 0, "and nothing of the new group is read back page by page to find that out")
        environment.dayIsInOldGroup = false
        environment.upgradedChats = []
        environment.dayAnchor = nil
        let empty = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "date": before, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((empty["messages"] as? [[String: Any]])?.count, 0, "a chat that was never another group really has nothing before its first message")
        let whole = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 50]).get() as? [String: Any])
        XCTAssertNil(whole["earlier_history"])
        let start = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "oldest": true, "limit": 5]).get() as? [String: Any])
        XCTAssertNil(start["earlier_history"])
    }

    func testAPageThatIsNotTheWholeChatSaysSo() throws {
        let environment = FakeEnvironment()
        var permissions = LocalAgentPermissions()
        permissions.maxMessages = 100
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        let whole = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((whole["messages"] as? [[String: Any]])?.count, 40)
        XCTAssertNil(whole["older_not_loaded"])
        XCTAssertNil(whole["next_before"], "fewer messages than asked for, and nothing unloaded before them: that is the whole chat")
        environment.cutChats = ["1"]
        let part = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((part["messages"] as? [[String: Any]])?.count, 40)
        XCTAssertEqual(part["older_not_loaded"] as? String, TelegramAgentEnvironment.olderNotLoaded, "offline, or when the rest didn't come in time, a chat with a few stored messages is not a chat of a few messages")
        XCTAssertEqual(part["next_before"] as? Int, 1, "the read can go on from the oldest message it has")
    }

    func testAForwardPageThatStopsBeforeTheNewestMessageSaysSo() throws {
        let environment = FakeEnvironment()
        var permissions = LocalAgentPermissions()
        permissions.maxMessages = 100
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        let whole = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "after": 30, "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((whole["messages"] as? [[String: Any]])?.count, 10)
        XCTAssertNil(whole["newer_not_loaded"])
        XCTAssertNil(whole["next_after"], "fewer messages than asked for, and nothing unloaded after them: that is the end of the chat")
        environment.cutChats = ["1"]
        let part = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "after": 30, "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((part["messages"] as? [[String: Any]])?.count, 10)
        XCTAssertEqual(part["newer_not_loaded"] as? String, TelegramAgentEnvironment.newerNotLoaded, "ten messages after which Telegram loaded nothing are not the last ten of the chat")
        XCTAssertEqual(part["next_after"] as? Int, 40, "the read can go on from the newest message it has")
        let nothing = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "after": 40, "limit": 50]).get() as? [String: Any])
        XCTAssertEqual((nothing["messages"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(nothing["next_after"] as? Int, 40, "with nothing new in hand the read goes on from where it was asked to")
        environment.cutChats = []
        let end = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "after": 40, "limit": 50]).get() as? [String: Any])
        XCTAssertNil(end["next_after"], "nothing after the newest message, and nothing unloaded: that is the end")
        let full = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "oldest": true, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual(full["next_after"] as? Int, 5)
        XCTAssertNil(full["newer_not_loaded"])
    }

    func testAnEnvironmentThatDoesNotSayWhetherAPageIsWholeGivesWholePages() throws {
        let environment = RecordingEnvironment()
        let page = try environment.page(in: XCTUnwrap(environment.resolveChat("1")), limit: 5, before: nil, topic: nil).get()
        XCTAssertEqual(page.messages.count, 3)
        XCTAssertFalse(page.olderNotLoaded)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let read = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 5]).get() as? [String: Any])
        XCTAssertNil(read["older_not_loaded"])
        XCTAssertNil(read["next_before"])
    }

    func testTheNextPageIsNeverAnchoredAtAnUnsentMessage() throws {
        let environment = FakeEnvironment()
        environment.unsentIds = [36]
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let page = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((page["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }, [36, 37, 38, 39, 40])
        XCTAssertEqual(page["next_before"] as? Int, 37, "an unsent message has a number of its own kind, which names another message or none on the server")
        environment.unsentIds = [36, 37, 38, 39, 40]
        let none = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "1", "limit": 5]).get() as? [String: Any])
        XCTAssertNil(none["next_before"])
    }

    private func calendarDay(_ timestamp: TimeInterval) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: timestamp))
        return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }
}

final class LocalAgentStickerSearchTests: LocalAgentTestCase {
    func testStickerSearchNeedsAWordAndCapsTheResults() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        guard case .failure(.invalid) = dispatcher.perform(action: "search_sticker_sets", params: ["query": "  "]) else {
            return XCTFail("an empty search is rejected")
        }
        let value = try dispatcher.perform(action: "search_sticker_sets", params: ["query": "cats", "limit": 99]).get() as? [String: Any]
        XCTAssertEqual((value?["sets"] as? [[String: Any]])?.first?["name"] as? String, "spacecats")
        XCTAssertEqual(environment.stickerSearches.first?.0, "cats")
        XCTAssertEqual(environment.stickerSearches.first?.1, 30)
    }
}

final class LocalAgentQuickReactionTests: LocalAgentTestCase {
    func testQuickReactionReadsAndChangesOnlyToAnAvailableEmoji() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let state = try dispatcher.perform(action: "quick_reaction", params: [:]).get() as? [String: Any]
        XCTAssertEqual(state?["current"] as? String, "👍")
        guard case .failure(.invalid) = dispatcher.perform(action: "quick_reaction", params: ["emoji": "🦄"]) else {
            return XCTFail("an emoji that isn't a reaction is rejected")
        }
        _ = try dispatcher.perform(action: "quick_reaction", params: ["emoji": "❤"]).get()
        XCTAssertEqual(environment.quick, "❤️", "the heart without its variation selector still matches")
    }
}

final class LocalAgentStoryEditTests: LocalAgentTestCase {
    func testStoriesCanBeCaptionedAgainAndHiddenButNotYourOwn() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        guard case .failure(.invalid) = dispatcher.perform(action: "edit_story", params: ["caption": "hi"]) else {
            return XCTFail("a story id is required")
        }
        _ = try dispatcher.perform(action: "edit_story", params: ["story_id": 7, "caption": ""]).get()
        XCTAssertEqual(environment.storyEdits.first?.0, 7)
        XCTAssertEqual(environment.storyEdits.first?.1, "")
        _ = try dispatcher.perform(action: "hide_stories", params: ["chat": "-200"]).get()
        _ = try dispatcher.perform(action: "hide_stories", params: ["chat": "-200", "hidden": false]).get()
        XCTAssertEqual(environment.hiddenStories.map(\.1), [true, false])
        guard case .failure(.invalid) = dispatcher.perform(action: "hide_stories", params: ["chat": "9"]) else {
            return XCTFail("your own stories can't be hidden")
        }
        let image = Data([0xFF, 0xD8, 0xFF]).base64EncodedString()
        _ = try dispatcher.perform(action: "post_story", params: ["chat": "-200", "path": "/tmp/promo.jpg", "data": image]).get()
        XCTAssertEqual(environment.channelStories.first?.0, "-200")
        guard case .failure(.invalid) = dispatcher.perform(action: "post_story", params: ["chat": "1", "path": "/tmp/promo.jpg", "data": image]) else {
            return XCTFail("a person isn't somewhere a story can be posted")
        }
    }
}

final class LocalAgentStoryReplyTests: LocalAgentTestCase {
    func testStoryRepliesGoToPeopleAndAskFirst() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let reply = try XCTUnwrap(dispatcher.perform(action: "reply_story", params: ["user": "1", "story_id": 4, "text": "Love it"]).get() as? [String: Any])
        XCTAssertEqual(reply["sent"] as? Bool, true)
        XCTAssertEqual(environment.storyReplies.first?.0, 4)
        XCTAssertEqual(environment.storyReplies.first?.1, "1")
        XCTAssertEqual(environment.storyReplies.first?.2, "Love it")
        XCTAssertEqual(environment.confirmations.last?.actionTitle, "Send")
        guard case .failure(.invalid) = dispatcher.perform(action: "reply_story", params: ["user": "-100", "story_id": 4, "text": "hi"]) else {
            return XCTFail("only people's stories take replies")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "reply_story", params: ["user": "1", "story_id": 4]) else {
            return XCTFail("a reply needs text")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "reply_story", params: ["user": "1", "text": "hi"]) else {
            return XCTFail("a reply needs a story id")
        }
        guard case .failure(.neverAvailable) = dispatcher.perform(action: "reply_story", params: ["user": "2", "story_id": 4, "text": "hi"]) else {
            return XCTFail("secret chats stay protected")
        }
        environment.approve = false
        guard case .failure(.declined) = dispatcher.perform(action: "reply_story", params: ["user": "1", "story_id": 5, "text": "hi"]) else {
            return XCTFail("the user can decline")
        }
        XCTAssertEqual(environment.storyReplies.count, 1)
        XCTAssertEqual(LocalAgentActionDispatcher.postingActions["reply_story"], "user")
        XCTAssertTrue(LocalAgentPermissions.isWrite("reply_story"))
    }
}

final class LocalAgentStarsSubscriptionsTests: LocalAgentTestCase {
    func testSubscriptionsListPriceRenewalAndStateWithoutAsking() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-300"]) })
        let all = try XCTUnwrap(dispatcher.perform(action: "stars_subscriptions", params: [:], permissions: LocalAgentPermissions(fullAccess: false)).get() as? [String: Any])
        let items = try XCTUnwrap(all["subscriptions"] as? [[String: Any]])
        XCTAssertEqual(items.count, 2, "the secret chat's subscription is hidden")
        XCTAssertEqual(all["hidden"] as? Int, 1)
        XCTAssertEqual((items[0]["chat"] as? [String: Any])?["id"] as? String, "-200")
        XCTAssertEqual(items[0]["stars"] as? Int, 250)
        XCTAssertEqual(items[0]["period"] as? String, "month")
        XCTAssertEqual(items[0]["state"] as? String, "active")
        XCTAssertNotNil(items[0]["renews_at"] as? String)
        XCTAssertEqual(items[1]["title"] as? String, "Gold")
        XCTAssertEqual(items[1]["state"] as? String, "cancelled")
        XCTAssertNotNil(items[1]["ends_at"] as? String)
        XCTAssertNil(items[1]["renews_at"])
        XCTAssertEqual(items[1]["missing_balance"] as? Bool, true)
        XCTAssertTrue(environment.confirmations.isEmpty, "listing doesn't ask")

        let blocked = try XCTUnwrap(dispatcher.perform(action: "stars_subscriptions", params: [:]).get() as? [String: Any])
        XCTAssertEqual((blocked["subscriptions"] as? [[String: Any]])?.count, 1, "a blocked chat's subscription is hidden")
        XCTAssertFalse(LocalAgentPermissions.isWrite("stars_subscriptions"))

        environment.starSubscriptions = nil
        guard case .failure(.failed) = dispatcher.perform(action: "stars_subscriptions", params: [:]) else {
            return XCTFail("a failed load says so")
        }
    }
}

final class LocalAgentDownloadsTests: LocalAgentTestCase {
    func testDownloadsListFinishedFilesAndHideProtectedChats() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let result = try XCTUnwrap(dispatcher.perform(action: "downloads", params: [:]).get() as? [String: Any])
        let items = try XCTUnwrap(result["downloads"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1, "secret, blocked and unknown chats are hidden")
        XCTAssertEqual(result["hidden"] as? Int, 3)
        XCTAssertEqual(items[0]["name"] as? String, "invoice.pdf")
        XCTAssertEqual(items[0]["size"] as? Int, 52_000)
        XCTAssertEqual(items[0]["state"] as? String, "done")
        XCTAssertEqual(items[0]["message_id"] as? Int, 12)
        XCTAssertEqual((items[0]["chat"] as? [String: Any])?["id"] as? String, "1")
        XCTAssertEqual(items[0]["new"] as? Bool, true)
        XCTAssertTrue(environment.confirmations.isEmpty, "listing doesn't ask")
        XCTAssertFalse(LocalAgentPermissions.isWrite("downloads"))

        let open = try XCTUnwrap(dispatcher.perform(action: "downloads", params: ["limit": 1], permissions: LocalAgentPermissions(fullAccess: false)).get() as? [String: Any])
        XCTAssertEqual(open["count"] as? Int, 2)
        XCTAssertEqual((open["downloads"] as? [[String: Any]])?.count, 1)

        environment.downloads = nil
        guard case .failure(.failed) = dispatcher.perform(action: "downloads", params: [:]) else {
            return XCTFail("a failed load says so")
        }
    }

    func testDownloadsInProgressAreListedAndCanBePausedResumedAndCancelled() throws {
        let environment = FakeEnvironment()
        let mom = environment.chats[0]
        environment.inProgress = [
            LocalAgentActiveDownload(chat: mom, messageId: 30, name: "movie.mp4", kind: "video", size: 900_000_000, progress: 0.4166, isPaused: false),
            LocalAgentActiveDownload(chat: environment.chats[1], messageId: 4, name: "secret.mov", kind: "video", size: 10, progress: 0.5, isPaused: false),
            LocalAgentActiveDownload(chat: environment.chats[4], messageId: 41, name: "statement.pdf", kind: "file", size: nil, progress: 0, isPaused: true)
        ]
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let result = try XCTUnwrap(dispatcher.perform(action: "downloads", params: [:]).get() as? [String: Any])
        let active = try XCTUnwrap(result["in_progress"] as? [[String: Any]])
        XCTAssertEqual(active.count, 1, "secret and blocked chats are hidden")
        XCTAssertEqual(result["hidden"] as? Int, 5)
        XCTAssertEqual(active[0]["name"] as? String, "movie.mp4")
        XCTAssertEqual(active[0]["state"] as? String, "downloading")
        XCTAssertEqual(active[0]["progress"] as? Double, 0.42)
        XCTAssertEqual(active[0]["size"] as? Int, 900_000_000)

        let paused = try XCTUnwrap(dispatcher.perform(action: "download_control", params: ["chat": "1", "message_id": 30, "command": "pause"]).get() as? [String: Any])
        XCTAssertEqual(paused["state"] as? String, "paused")
        let listed = try XCTUnwrap(dispatcher.perform(action: "downloads", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["in_progress"] as? [[String: Any]])?.first?["state"] as? String, "paused")
        _ = try dispatcher.perform(action: "download_control", params: ["chat": "1", "message_id": 30, "command": "resume"]).get()
        let cancelled = try XCTUnwrap(dispatcher.perform(action: "download_control", params: ["chat": "1", "message_id": 30, "command": "cancel"]).get() as? [String: Any])
        XCTAssertEqual(cancelled["state"] as? String, "cancelled")
        XCTAssertEqual(environment.downloadCommands.map(\.2), [.pause, .resume, .cancel])

        guard case .failure(.failed) = dispatcher.perform(action: "download_control", params: ["chat": "1", "message_id": 30, "command": "pause"]) else {
            return XCTFail("the cancelled download is gone")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "download_control", params: ["chat": "-200", "message_id": 41, "command": "resume"]) else {
            return XCTFail("a blocked chat's download can't be touched")
        }
        guard case .failure(.neverAvailable) = dispatcher.perform(action: "download_control", params: ["chat": "2", "message_id": 4, "command": "cancel"]) else {
            return XCTFail("a secret chat is never available")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "download_control", params: ["chat": "1", "message_id": 30, "command": "delete"]) else {
            return XCTFail("only pause, resume and cancel")
        }
        XCTAssertEqual(environment.downloadCommands.count, 3)
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["download_control"], .allow)
        XCTAssertTrue(LocalAgentPermissions.isWrite("download_control"))

        environment.inProgress = nil
        let plain = try XCTUnwrap(dispatcher.perform(action: "downloads", params: [:]).get() as? [String: Any])
        XCTAssertNil(plain["in_progress"], "finished downloads still list when the in-progress list isn't available")
    }
}

final class LocalAgentProfilePhotoTests: LocalAgentTestCase {
    func testProfilePhotosListDeleteAndMakeMainAskFirst() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let list = try dispatcher.perform(action: "my_profile_photos", params: [:]).get() as? [String: Any]
        XCTAssertEqual(list?["count"] as? Int, 2)
        XCTAssertEqual(((list?["photos"] as? [[String: Any]])?.last)?["video"] as? Bool, true)
        XCTAssertTrue(environment.confirmations.isEmpty, "listing doesn't ask")
        guard case .failure(.invalid) = dispatcher.perform(action: "my_profile_photos", params: ["action": "delete", "number": 3]) else {
            return XCTFail("a photo that doesn't exist is rejected")
        }
        _ = try dispatcher.perform(action: "my_profile_photos", params: ["action": "make_main", "number": 2]).get()
        _ = try dispatcher.perform(action: "my_profile_photos", params: ["action": "delete", "number": 1]).get()
        XCTAssertEqual(environment.photoChanges, ["main 1", "delete 0"])
        XCTAssertEqual(environment.confirmations.count, 2)
    }
}

final class LocalAgentArchiveSettingsTests: LocalAgentTestCase {
    func testArchiveSettingsChangeOnlyWhatIsPassedAndAskFirst() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let current = try dispatcher.perform(action: "archive_settings", params: [:]).get() as? [String: Any]
        XCTAssertEqual(current?["keep_unmuted"] as? Bool, true)
        XCTAssertTrue(environment.confirmations.isEmpty, "reading doesn't ask")
        _ = try dispatcher.perform(action: "archive_settings", params: ["auto_archive_non_contacts": true]).get()
        XCTAssertEqual(environment.archive, LocalAgentArchiveSettings(autoArchiveNonContacts: true, keepUnmuted: true, keepFolders: true))
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.confirmations[0].text.contains("non-contacts"))
    }
}

final class LocalAgentFolderOrderTests: LocalAgentTestCase {
    func testReorderPutsNamedFoldersFirstAndAsks() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "reorder_folders", params: ["order": ["family"]]).get()
        XCTAssertEqual(environment.folderList.map { $0.id }, [3, 2])
        XCTAssertEqual(environment.confirmations.count, 1)
        _ = try dispatcher.perform(action: "reorder_folders", params: ["order": [3]]).get()
        XCTAssertEqual(environment.confirmations.count, 1, "an unchanged order doesn't ask")
        guard case .failure = dispatcher.perform(action: "reorder_folders", params: ["order": ["Nope"]]) else {
            return XCTFail("an unknown folder fails")
        }
    }
}

final class LocalAgentSavedStickersTests: LocalAgentTestCase {
    func testListSendRemoveAndClear() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let listed = try dispatcher.perform(action: "saved_stickers", params: [:]).get() as? [String: Any]
        XCTAssertEqual(listed?["count"] as? Int, 2)
        XCTAssertTrue(environment.confirmations.isEmpty, "listing doesn't ask")
        _ = try dispatcher.perform(action: "saved_stickers", params: ["index": 2, "chat": "1"]).get()
        XCTAssertEqual(environment.sentStickers.first?.0, "0:2")
        XCTAssertEqual(environment.sentStickers.first?.1, "1")
        _ = try dispatcher.perform(action: "saved_stickers", params: ["index": "1", "remove": true]).get()
        XCTAssertEqual(environment.favoriteStickers.map { $0.id }, ["0:2"])
        guard case .failure = dispatcher.perform(action: "saved_stickers", params: ["index": 5, "remove": true]) else {
            return XCTFail("an index past the list fails")
        }
        guard case .failure = dispatcher.perform(action: "saved_stickers", params: ["list": "gifs", "clear": true]) else {
            return XCTFail("only recent can be cleared")
        }
        _ = try dispatcher.perform(action: "saved_stickers", params: ["list": "recent", "clear": true]).get()
        XCTAssertTrue(environment.recentCleared)
        XCTAssertEqual(environment.confirmations.count, 3)
    }
}

final class LocalAgentFolderLookTests: LocalAgentTestCase {
    func testEditFolderSetsEmojiAndColorTag() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let folder = try dispatcher.perform(action: "edit_folder", params: ["folder": "Work", "emoji": "🚀", "color": "Blue"]).get() as? [String: Any]
        XCTAssertEqual(folder?["color"] as? String, "blue")
        XCTAssertEqual(folder?["emoji"] as? String, "🚀")
        XCTAssertEqual(environment.lastFolderRules?.color, "blue")
        guard case .failure = dispatcher.perform(action: "edit_folder", params: ["folder": "Work", "color": "black"]) else {
            return XCTFail("an unknown color fails")
        }
        _ = try dispatcher.perform(action: "edit_folder", params: ["folder": "Work", "color": "none", "emoji": ""]).get()
        XCTAssertEqual(environment.lastFolderRules?.color, "none")
        XCTAssertEqual(environment.lastFolderRules?.emoji, "")
    }
}

final class LocalAgentFolderTagsTests: LocalAgentTestCase {
    func testFolderTagsNeedPremiumAndAsk() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let current = try dispatcher.perform(action: "folder_tags", params: [:]).get() as? [String: Any]
        XCTAssertEqual(current?["shown"] as? Bool, false)
        XCTAssertTrue(environment.confirmations.isEmpty)
        environment.premium = false
        guard case .failure = dispatcher.perform(action: "folder_tags", params: ["show": true]) else {
            return XCTFail("tags need Premium")
        }
        environment.premium = true
        _ = try dispatcher.perform(action: "folder_tags", params: ["show": true]).get()
        XCTAssertTrue(environment.tagsShown)
        XCTAssertEqual(environment.confirmations.count, 1)
    }
}

final class LocalAgentCloseFriendsTests: LocalAgentTestCase {
    func testAddRemoveOnlyPeopleAndAsk() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let empty = try dispatcher.perform(action: "close_friends", params: [:]).get() as? [String: Any]
        XCTAssertEqual(empty?["count"] as? Int, 0)
        XCTAssertTrue(environment.confirmations.isEmpty)
        _ = try dispatcher.perform(action: "close_friends", params: ["add": ["1"]]).get()
        XCTAssertEqual(environment.closeFriendIds, ["1"])
        XCTAssertTrue(environment.confirmations[0].text.contains("Mom"))
        guard case .failure = dispatcher.perform(action: "close_friends", params: ["add": ["-100"]]) else {
            return XCTFail("a group can't be a close friend")
        }
        _ = try dispatcher.perform(action: "close_friends", params: ["remove": "1"]).get()
        XCTAssertEqual(environment.closeFriendIds, [])
        XCTAssertEqual(environment.confirmations.count, 2)
    }
}

final class LocalAgentPrivacyExceptionsTests: LocalAgentTestCase {
    func testExceptionsMoveBetweenListsAndRespectTheAudience() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen"]).get()
        XCTAssertTrue(environment.confirmations.isEmpty, "reading doesn't ask")
        _ = try dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen", "always_allow": ["1"]]).get()
        XCTAssertEqual(environment.privacy.allow.map { $0.id }, ["1"])
        _ = try dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen", "never_allow": ["1", "-100"]]).get()
        XCTAssertEqual(environment.privacy.allow.map { $0.id }, [], "a person moves from one list to the other")
        XCTAssertEqual(environment.privacy.deny.map { $0.id }, ["1", "-100"])
        _ = try dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen", "remove": "-100"]).get()
        XCTAssertEqual(environment.privacy.deny.map { $0.id }, ["1"])
        XCTAssertEqual(environment.confirmations.count, 3)
        guard case .failure = dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen", "never_allow": ["-200"]]) else {
            return XCTFail("a channel can't be an exception")
        }
        environment.privacy = LocalAgentPrivacyExceptions(audience: "everybody", allow: [], deny: [])
        guard case .failure = dispatcher.perform(action: "privacy_exceptions", params: ["setting": "last_seen", "always_allow": ["1"]]) else {
            return XCTFail("always_allow means nothing when everybody can see it")
        }
        guard case .failure = dispatcher.perform(action: "privacy_exceptions", params: ["setting": "wallet"]) else {
            return XCTFail("an unknown setting fails")
        }
    }
}

final class LocalAgentSendOptionsTests: LocalAgentTestCase {
    func testWhenOnlineAndNoLinkPreview() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let result = try dispatcher.perform(action: "send_message", params: ["chat": "1", "text": "see https://telegram.org", "when_online": true, "link_preview": false]).get() as? [String: Any]
        XCTAssertEqual(result?["scheduled_for"] as? String, "when online")
        XCTAssertEqual(environment.sentOptions.last?.scheduleAt, LocalAgentActionDispatcher.whenOnline)
        XCTAssertEqual(environment.sentOptions.last?.noLinkPreview, true)
        guard case .failure = dispatcher.perform(action: "send_message", params: ["chat": "-100", "text": "hi", "when_online": true]) else {
            return XCTFail("when_online is only for a person")
        }
        _ = try dispatcher.perform(action: "send_message", params: ["chat": "1", "text": "hi"]).get()
        XCTAssertEqual(environment.sentOptions.last?.noLinkPreview, false)
        XCTAssertNil(environment.sentOptions.last?.scheduleAt)
    }
}

final class LocalAgentPeerIdTests: LocalAgentTestCase {
    func testIdsTheAppCanNotDecodeAreRejectedInsteadOfCrashing() {
        XCTAssertNil(TelegramAgentEnvironment.peerId(-100))
        XCTAssertNil(TelegramAgentEnvironment.peerId(Int64.max))
        XCTAssertNil(TelegramAgentEnvironment.peerId(1 << 62))
        XCTAssertEqual(TelegramAgentEnvironment.peerId(777000)?.toInt64(), 777000)
        let channel = Int64(2) << 32 | 1234567890
        XCTAssertEqual(TelegramAgentEnvironment.peerId(channel)?.toInt64(), channel)
    }
}

final class LocalAgentFrequentContactsTests: LocalAgentTestCase {
    func testListRemoveAndTurnOff() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let listed = try dispatcher.perform(action: "frequent_contacts", params: [:]).get() as? [String: Any]
        XCTAssertEqual(listed?["count"] as? Int, 2)
        XCTAssertTrue(environment.confirmations.isEmpty)
        _ = try dispatcher.perform(action: "frequent_contacts", params: ["remove": "1"]).get()
        XCTAssertEqual(environment.frequent, ["-100"])
        guard case .failure = dispatcher.perform(action: "frequent_contacts", params: ["remove": "1"]) else {
            return XCTFail("someone not in the list can't be removed")
        }
        _ = try dispatcher.perform(action: "frequent_contacts", params: ["enabled": false]).get()
        XCTAssertNil(environment.frequent)
        let off = try dispatcher.perform(action: "frequent_contacts", params: [:]).get() as? [String: Any]
        XCTAssertEqual(off?["enabled"] as? Bool, false)
        XCTAssertEqual(environment.confirmations.count, 2)
    }
}

final class LocalAgentCatalogConsistencyTests: LocalAgentTestCase {
    func testEveryCatalogActionHasAHandler() {
        let dispatcher = LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { LocalAgentPermissions() })
        XCTAssertGreaterThan(LocalAgentCatalog.tools.count, 200)
        guard case .failure(.notAllowed("no_such_action")) = dispatcher.perform(action: "no_such_action", params: [:]) else {
            return XCTFail("an action without a handler must be detectable")
        }
        let unhandled = LocalAgentCatalog.tools.map(\.name).filter { name in
            if case .failure(.notAllowed(name)) = dispatcher.perform(action: name, params: [:]) {
                return true
            }
            return false
        }
        XCTAssertEqual(unhandled, [], "catalog actions with no perform… handler: register the area in LocalAgentEngineActions.swift")
    }
}

final class LocalAgentCallHistoryTests: LocalAgentTestCase {
    func testClearingAsksAndSaysWhoLosesIt() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "clear_call_history", params: ["for_everyone": true]).get()
        XCTAssertEqual(environment.callHistoryCleared, true)
        XCTAssertTrue(environment.confirmations[0].text.contains("for the people you called"))
        environment.approve = false
        guard case .failure(.declined) = dispatcher.perform(action: "clear_call_history", params: [:]) else {
            return XCTFail("a declined prompt clears nothing")
        }
    }
}

final class LocalAgentStoryStealthTests: LocalAgentTestCase {
    func testStealthNeedsPremiumAsksOnceAndRespectsTheCooldown() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let off = try dispatcher.perform(action: "story_stealth", params: [:]).get() as? [String: Any]
        XCTAssertEqual(off?["active"] as? Bool, false)
        environment.stealth.premium = false
        guard case .failure = dispatcher.perform(action: "story_stealth", params: ["enable": true]) else {
            return XCTFail("stealth mode needs Premium")
        }
        environment.stealth.premium = true
        let on = try dispatcher.perform(action: "story_stealth", params: ["enable": true]).get() as? [String: Any]
        XCTAssertEqual(on?["active"] as? Bool, true)
        XCTAssertEqual(environment.confirmations.count, 1)
        _ = try dispatcher.perform(action: "story_stealth", params: ["enable": true]).get()
        XCTAssertEqual(environment.confirmations.count, 1, "already on doesn't ask again")
        environment.stealth.activeUntil = nil
        guard case .failure = dispatcher.perform(action: "story_stealth", params: ["enable": true]) else {
            return XCTFail("the cooldown blocks it")
        }
    }
}

final class LocalAgentArrangeGiftTests: LocalAgentTestCase {
    func testHidePinAndRefuseNonsense() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let result = try dispatcher.perform(action: "arrange_profile_gift", params: ["index": 2, "pinned": true]).get() as? [String: Any]
        XCTAssertEqual(result?["pinned"] as? Bool, true)
        XCTAssertNil(result?["hidden"])
        XCTAssertEqual(environment.arrangedGifts.first?.0, 2)
        XCTAssertTrue(environment.confirmations[0].text.contains("pin gift #2"))
        guard case .failure = dispatcher.perform(action: "arrange_profile_gift", params: ["index": 1, "hidden": true, "pinned": true]) else {
            return XCTFail("a hidden gift can't be pinned")
        }
        guard case .failure = dispatcher.perform(action: "arrange_profile_gift", params: ["index": 1]) else {
            return XCTFail("nothing to change")
        }
        XCTAssertEqual(environment.arrangedGifts.count, 1)
    }
}

final class LocalAgentStickerOrderTests: LocalAgentTestCase {
    func testNamedSetsGoFirstByNameTitleOrLink() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "reorder_sticker_sets", params: ["order": ["https://t.me/addstickers/birds", "Dogs"]]).get()
        XCTAssertEqual(environment.stickerOrder, ["Birds", "Dogs", "Cats"])
        XCTAssertEqual(environment.confirmations.count, 1)
        _ = try dispatcher.perform(action: "reorder_sticker_sets", params: ["order": ["birds"]]).get()
        XCTAssertEqual(environment.confirmations.count, 1, "an unchanged order doesn't ask")
        guard case .failure = dispatcher.perform(action: "reorder_sticker_sets", params: ["order": ["Fish"]]) else {
            return XCTFail("an unknown set fails")
        }
    }
}

final class LocalAgentArchivedStickerSetsTests: LocalAgentTestCase {
    func testArchivedSetsAreListedWithAWayBack() throws {
        let dispatcher = LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { LocalAgentPermissions() })
        let result = try dispatcher.perform(action: "sticker_sets", params: ["archived": true]).get() as? [String: Any]
        XCTAssertEqual(result?["count"] as? Int, 1)
        XCTAssertNotNil(result?["note"])
    }
}

final class LocalAgentMentionsTests: LocalAgentTestCase {
    func testMentionsComeWithTheFirstOneAndReactionsWithTheirCount() throws {
        let dispatcher = LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { LocalAgentPermissions() })
        let result = try dispatcher.perform(action: "unread_mentions", params: [:]).get() as? [String: Any]
        let chats = result?["chats"] as? [[String: Any]] ?? []
        XCTAssertEqual(chats.count, 2)
        let group = chats.first { ($0["chat"] as? [String: Any])?["id"] as? String == "-100" }
        XCTAssertEqual(group?["unread_mentions"] as? Int, 3)
        XCTAssertEqual(group?["first_mention_id"] as? Int, 41)
        let mom = chats.first { ($0["chat"] as? [String: Any])?["id"] as? String == "1" }
        XCTAssertEqual(mom?["unread_reactions"] as? Int, 2)
        XCTAssertNil(mom?["unread_mentions"])
    }
}

final class LocalAgentMutedChatsTests: LocalAgentTestCase {
    func testOnlyChatsStillMutedAreListed() throws {
        let dispatcher = LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { LocalAgentPermissions() })
        let result = try dispatcher.perform(action: "muted_chats", params: [:]).get() as? [String: Any]
        let chats = result?["chats"] as? [[String: Any]] ?? []
        XCTAssertEqual(Set(chats.compactMap { ($0["chat"] as? [String: Any])?["id"] as? String }), ["-200", "-100"], "a mute that ended long ago isn't listed")
        let bank = chats.first { ($0["chat"] as? [String: Any])?["id"] as? String == "-200" }
        XCTAssertEqual(bank?["muted_until"] as? String, "forever")
    }
}

final class LocalAgentScreenshotTests: LocalAgentTestCase {
    func testScreenshotReturnsAFileForTheVM() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let shot = try XCTUnwrap(dispatcher.perform(action: "screenshot", params: [:]).get() as? [String: Any])
        XCTAssertEqual(shot["name"] as? String, "telegram-screenshot.png")
        XCTAssertEqual(shot["mime_type"] as? String, "image/png")
        XCTAssertEqual((shot["data"] as? LocalAgentPayload)?.data()?.count, 5)
        _ = try dispatcher.perform(action: "screenshot", params: ["include_assistant": true]).get()
        XCTAssertEqual(environment.calls.suffix(2), ["screenshot false", "screenshot true"], "the assistant is hidden unless asked")
    }
}

final class LocalAgentPlayerTests: LocalAgentTestCase {
    func testPlayerStateAndControlsWorkOnTheLoadedTrack() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let state = try XCTUnwrap(dispatcher.perform(action: "player_state", params: [:]).get() as? [String: Any])
        XCTAssertEqual(state["playing"] as? Bool, true)
        XCTAssertEqual(state["title"] as? String, "Mom")
        XCTAssertEqual((state["chat"] as? [String: Any])?["id"] as? String, "1")
        XCTAssertEqual(state["message_id"] as? Int, 7)
        XCTAssertTrue(environment.playerCommands.isEmpty, "reading the state changes nothing")

        let paused = try XCTUnwrap(dispatcher.perform(action: "player_control", params: ["command": "pause"]).get() as? [String: Any])
        XCTAssertEqual(paused["playing"] as? Bool, false)
        let seeked = try XCTUnwrap(dispatcher.perform(action: "player_control", params: ["command": "seek", "seconds": 30]).get() as? [String: Any])
        XCTAssertEqual(seeked["position"] as? Double, 30)
        _ = try dispatcher.perform(action: "player_control", params: ["command": "speed", "speed": 1.5]).get()
        XCTAssertEqual(environment.playerCommands, [.pause, .seek(30), .speed(1.5)])

        guard case .failure(.invalid) = dispatcher.perform(action: "player_control", params: ["command": "speed", "speed": 3]) else {
            return XCTFail("only the player's speeds are accepted")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "player_control", params: ["command": "seek"]) else {
            return XCTFail("seek needs seconds")
        }
        guard case .failure = dispatcher.perform(action: "player_control", params: ["command": "next"]) else {
            return XCTFail("there is no next track")
        }
        XCTAssertEqual(environment.playerCommands.count, 3, "rejected commands don't reach the player")
        XCTAssertTrue(LocalAgentPermissions.isWrite("player_control"), "a read-only agent can't drive the player")
        XCTAssertFalse(LocalAgentPermissions.isWrite("player_state"))
    }

    func testThePlayerHidesTracksFromProtectedChats() throws {
        let environment = FakeEnvironment()
        environment.playerChat = "2"
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let state = try XCTUnwrap(dispatcher.perform(action: "player_state", params: [:]).get() as? [String: Any])
        XCTAssertEqual(state["protected"] as? Bool, true)
        XCTAssertNil(state["title"])
        XCTAssertNil(state["chat"])
        guard case .failure(.neverAvailable) = dispatcher.perform(action: "player_control", params: ["command": "pause"]) else {
            return XCTFail("a secret chat's voice message can't be controlled")
        }
        environment.playerState = nil
        let empty = try XCTUnwrap(dispatcher.perform(action: "player_state", params: [:]).get() as? [String: Any])
        XCTAssertEqual(empty["playing"] as? Bool, false)
        guard case .failure = dispatcher.perform(action: "player_control", params: ["command": "play"]) else {
            return XCTFail("nothing is loaded")
        }
        XCTAssertTrue(environment.playerCommands.isEmpty)
    }
}

final class LocalAgentShortcutsTests: LocalAgentTestCase {
    func testShortcutsCanBeManagedFromChat() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })

        let empty = try XCTUnwrap(dispatcher.perform(action: "list_shortcuts", params: [:]).get() as? [String: Any])
        XCTAssertEqual((empty["shortcuts"] as? [Any])?.count, 0)
        XCTAssertFalse((empty["starters"] as? [Any] ?? []).isEmpty)
        XCTAssertTrue((empty["note"] as? String ?? "").contains("ask:"), "the script language travels with the list")

        guard case .failure = dispatcher.perform(action: "save_shortcut", params: ["title": "Bad", "script": "run: read_messages {\"chats\": \"{{chat}}\"}"]) else {
            return XCTFail("a wrong parameter is rejected")
        }
        guard case .failure = dispatcher.perform(action: "save_shortcut", params: ["script": "say: hi"]) else {
            return XCTFail("a new shortcut needs a title")
        }
        XCTAssertTrue(environment.shortcutStore.shortcuts.isEmpty)

        let saved = try XCTUnwrap(dispatcher.perform(action: "save_shortcut", params: ["title": "Catch up", "icon": "📬", "script": "ask: What did I miss in {{chat}}?", "show": true]).get() as? [String: Any])
        let shortcut = try XCTUnwrap(saved["saved"] as? [String: Any])
        let id = try XCTUnwrap(shortcut["id"] as? String)
        XCTAssertEqual(shortcut["shown"] as? Bool, true)
        XCTAssertEqual(environment.shortcutStore.pinned.map(\.title), ["Catch up"])
        XCTAssertGreaterThan(environment.shortcutsChanged, 0, "chips refresh after a change")

        _ = try dispatcher.perform(action: "save_shortcut", params: ["id": id, "title": "Catch me up"]).get()
        XCTAssertEqual(environment.shortcutStore.shortcut(id)?.title, "Catch me up")
        XCTAssertEqual(environment.shortcutStore.shortcut(id)?.script, "ask: What did I miss in {{chat}}?", "fields left out stay")

        let listed = try XCTUnwrap(dispatcher.perform(action: "list_shortcuts", params: [:]).get() as? [String: Any])
        XCTAssertEqual(listed["shown"] as? [String], [id])

        _ = try dispatcher.perform(action: "pin_shortcut", params: ["id": id, "remove": true]).get()
        XCTAssertTrue(environment.shortcutStore.pinned.isEmpty)
        _ = try dispatcher.perform(action: "pin_shortcut", params: ["id": "template-summary"]).get()
        XCTAssertEqual(environment.shortcutStore.pinned.map(\.title), ["Summary"], "a starter is saved when shown")

        _ = try dispatcher.perform(action: "delete_shortcut", params: ["id": id]).get()
        XCTAssertNil(environment.shortcutStore.shortcut(id))
        guard case .failure = dispatcher.perform(action: "delete_shortcut", params: ["id": id]) else {
            return XCTFail("an unknown id fails")
        }
        let run = try XCTUnwrap(dispatcher.perform(action: "run_shortcut", params: ["id": "template-summary", "chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual(run["finished"] as? Bool, true)
        XCTAssertEqual(environment.shortcutRuns.last?.0, "template-summary")
        XCTAssertEqual(environment.shortcutRuns.last?.1, -100)
        guard case .failure = dispatcher.perform(action: "run_shortcut", params: ["id": "nope", "chat": "-100"]) else {
            return XCTFail("an unknown shortcut fails")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "run_shortcut", params: ["chat": "-100"]) else {
            return XCTFail("id is required")
        }
        _ = try dispatcher.perform(action: "shortcut_screen", params: ["show": "library"]).get()
        let closed = try XCTUnwrap(dispatcher.perform(action: "shortcut_screen", params: ["show": "none"]).get() as? [String: Any])
        XCTAssertEqual(closed["closed"] as? Int, 1)
        XCTAssertEqual(environment.shortcutScreens, ["library", "none"])
        guard case .failure(.invalid) = dispatcher.perform(action: "shortcut_screen", params: ["show": "settings"]) else {
            return XCTFail("only shortcut screens open")
        }
    }
}

final class LocalAgentCallControlTests: LocalAgentTestCase {
    func testCallStateAndControlsChangeTheCallAndHangingUpAsks() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let state = try XCTUnwrap(dispatcher.perform(action: "call_state", params: [:]).get() as? [String: Any])
        XCTAssertEqual(state["in_call"] as? Bool, true)
        XCTAssertEqual(state["status"] as? String, "active")
        XCTAssertEqual(state["seconds"] as? Int, 65)
        XCTAssertEqual((state["chat"] as? [String: Any])?["id"] as? String, "1")
        XCTAssertTrue(environment.callCommands.isEmpty)

        let muted = try XCTUnwrap(dispatcher.perform(action: "call_control", params: ["command": "mute"]).get() as? [String: Any])
        XCTAssertEqual(muted["muted"] as? Bool, true)
        let camera = try XCTUnwrap(dispatcher.perform(action: "call_control", params: ["command": "camera_on"]).get() as? [String: Any])
        XCTAssertEqual(camera["camera"] as? Bool, true)
        guard case .failure(.invalid) = dispatcher.perform(action: "call_control", params: ["command": "hang_up"]) else {
            return XCTFail("hanging up is its own action")
        }
        XCTAssertEqual(environment.callCommands, [.mute, .cameraOn])

        XCTAssertEqual(LocalAgentPermissions.defaultActions["end_call"], .confirm)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["call_control"], .allow)
        let ended = try XCTUnwrap(dispatcher.perform(action: "end_call", params: [:]).get() as? [String: Any])
        XCTAssertEqual(ended["in_call"] as? Bool, false)
        XCTAssertEqual(environment.callCommands.last, .hangUp)
        guard case .failure = dispatcher.perform(action: "call_control", params: ["command": "unmute"]) else {
            return XCTFail("there is no call any more")
        }
        XCTAssertTrue(LocalAgentPermissions.isWrite("call_control"))
        XCTAssertFalse(LocalAgentPermissions.isWrite("call_state"))
    }

    func testVoiceChatControlsRespectAnAdminMuteAndLeavingAsks() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let state = try XCTUnwrap(dispatcher.perform(action: "voice_chat_state", params: [:]).get() as? [String: Any])
        XCTAssertEqual(state["title"] as? String, "Standup")
        XCTAssertEqual(state["can_unmute"] as? Bool, false)
        guard case .failure = dispatcher.perform(action: "voice_chat_control", params: ["command": "unmute"]) else {
            return XCTFail("an admin muted the user")
        }
        let raised = try XCTUnwrap(dispatcher.perform(action: "voice_chat_control", params: ["command": "raise_hand"]).get() as? [String: Any])
        XCTAssertEqual(raised["raised_hand"] as? Bool, true)
        XCTAssertEqual(environment.voiceChatCommands, [.raiseHand])
        XCTAssertEqual(LocalAgentPermissions.defaultActions["leave_voice_chat"], .confirm)
        let left = try XCTUnwrap(dispatcher.perform(action: "leave_voice_chat", params: [:]).get() as? [String: Any])
        XCTAssertEqual(left["in_voice_chat"] as? Bool, false)
        XCTAssertEqual(environment.voiceChatCommands, [.raiseHand, .leave])
    }
}

final class LocalAgentSettingsSearchTests: LocalAgentTestCase {
    func testSearchFindsSettingsWithTheirPathAndOpensOneById() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let found = try XCTUnwrap(dispatcher.perform(action: "search_settings", params: ["query": " download "]).get() as? [String: Any])
        let settings = try XCTUnwrap(found["settings"] as? [[String: Any]])
        XCTAssertEqual(settings.count, 1)
        XCTAssertEqual(settings.first?["id"] as? String, "9")
        XCTAssertEqual(settings.first?["path"] as? String, "Data and Storage › Automatic Media Download")
        XCTAssertEqual(environment.settingQueries, ["download"])
        guard case .failure(.invalid) = dispatcher.perform(action: "search_settings", params: ["query": "  "]) else {
            return XCTFail("a query is required")
        }

        let opened = try XCTUnwrap(dispatcher.perform(action: "open_setting", params: ["id": "9"]).get() as? [String: Any])
        XCTAssertEqual(opened["opened"] as? Bool, true)
        _ = try dispatcher.perform(action: "open_setting", params: ["id": 7]).get()
        XCTAssertEqual(environment.openedSettings, [9, 7])
        guard case .failure(.failed) = dispatcher.perform(action: "open_setting", params: ["id": "42"]) else {
            return XCTFail("there is no setting 42")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "open_setting", params: ["id": "privacy"]) else {
            return XCTFail("the id is a number")
        }
        XCTAssertEqual(LocalAgentPermissions.defaultActions["search_settings"], .allow)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["open_setting"], .allow)
        XCTAssertFalse(LocalAgentPermissions.isWrite("open_setting"))
    }
}

final class LocalAgentDraftTests: LocalAgentTestCase {
    func testReadDraftReturnsTheTypedTextAndNeverReadsProtectedChats() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let typed = try XCTUnwrap(dispatcher.perform(action: "read_draft", params: ["chat": "1"]).get() as? [String: Any])
        XCTAssertEqual(typed["has_draft"] as? Bool, true)
        XCTAssertEqual(typed["text"] as? String, "see you at")
        XCTAssertEqual(typed["open"] as? Bool, true)
        XCTAssertEqual(typed["reply_to"] as? Int, 77)
        XCTAssertNil(typed["editing_message_id"])

        environment.typedDrafts?["-100"] = LocalAgentDraft(text: "fixed typo", isOpen: false, editingMessageId: 12)
        let editing = try XCTUnwrap(dispatcher.perform(action: "read_draft", params: ["chat": "@workteam"]).get() as? [String: Any])
        XCTAssertEqual(editing["editing_message_id"] as? Int, 12)
        XCTAssertEqual(editing["open"] as? Bool, false)
        XCTAssertTrue((editing["note"] as? String)?.contains("editing message 12") == true)

        let empty = try XCTUnwrap(dispatcher.perform(action: "read_draft", params: ["chat": "9"]).get() as? [String: Any])
        XCTAssertEqual(empty["has_draft"] as? Bool, false)
        XCTAssertNil(empty["text"])

        guard case .failure(.blocked) = dispatcher.perform(action: "read_draft", params: ["chat": "-200"]) else {
            return XCTFail("a blocked chat's draft stays private")
        }
        guard case .failure(.neverAvailable) = dispatcher.perform(action: "read_draft", params: ["chat": "2"]) else {
            return XCTFail("a secret chat is never available")
        }
        environment.typedDrafts = nil
        guard case .failure(.failed) = dispatcher.perform(action: "read_draft", params: ["chat": "1"]) else {
            return XCTFail("an unreadable input field says so")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["read_draft"], .allow)
        XCTAssertFalse(LocalAgentPermissions.isWrite("read_draft"))
    }
}

final class LocalAgentDefaultAutoDeleteTests: LocalAgentTestCase {
    func testReadingNeverAsksAndChangingAsksOnce() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let current = try XCTUnwrap(dispatcher.perform(action: "default_auto_delete", params: [:]).get() as? [String: Any])
        XCTAssertEqual(current["seconds"] as? Int, 0)
        XCTAssertTrue(environment.confirmations.isEmpty, "reading doesn't ask")

        let week = try XCTUnwrap(dispatcher.perform(action: "default_auto_delete", params: ["seconds": 604800]).get() as? [String: Any])
        XCTAssertEqual(week["changed"] as? Bool, true)
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.confirmations[0].text.contains("1 week") || environment.confirmations[0].text.contains("7 days"), environment.confirmations[0].text)

        let same = try XCTUnwrap(dispatcher.perform(action: "default_auto_delete", params: ["seconds": 604800]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        XCTAssertEqual(environment.confirmations.count, 1, "no change, no question")

        guard case .failure(.invalid) = dispatcher.perform(action: "default_auto_delete", params: ["seconds": 40_000_000]) else {
            return XCTFail("more than a year is refused")
        }
        environment.approve = false
        guard case .failure = dispatcher.perform(action: "default_auto_delete", params: ["seconds": 0]) else {
            return XCTFail("a declined change fails")
        }
        XCTAssertEqual(environment.defaultAutoDeleteChanges, [604800])
        XCTAssertEqual(LocalAgentPermissions.defaultActions["default_auto_delete"], .confirm)

        environment.defaultAutoDeleteSeconds = nil
        guard case .failure(.failed) = dispatcher.perform(action: "default_auto_delete", params: [:]) else {
            return XCTFail("an unloaded timer says so")
        }
    }
}

final class LocalAgentWebSessionsTests: LocalAgentTestCase {
    func testWebSessionsListMostRecentFirstWithoutAsking() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let result = try XCTUnwrap(dispatcher.perform(action: "web_sessions", params: [:]).get() as? [String: Any])
        let websites = try XCTUnwrap(result["websites"] as? [[String: Any]])
        XCTAssertEqual(websites.map { $0["domain"] as? String }, ["shop.example", "old.example"])
        XCTAssertNil(websites[0]["bot"])
        XCTAssertEqual(websites[1]["bot"] as? String, "@oldbot")
        XCTAssertEqual(websites[1]["last_active"] as? String, "2023-11-14T22:15:00Z")
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertFalse(LocalAgentPermissions.isWrite("web_sessions"))

        environment.websites = nil
        guard case .failure(.failed) = dispatcher.perform(action: "web_sessions", params: [:]) else {
            return XCTFail("a failed load says so")
        }
    }
}

final class LocalAgentChatFocusTests: LocalAgentTestCase {
    func testOpenChatScrollsToAMessageOrToTheFirstMessageOfADay() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let atMessage = try XCTUnwrap(dispatcher.perform(action: "open_chat", params: ["chat": "1", "message_id": 42]).get() as? [String: Any])
        XCTAssertEqual(atMessage["message_id"] as? Int, 42)

        let atDay = try XCTUnwrap(dispatcher.perform(action: "open_chat", params: ["chat": "1", "date": "2026-10-27"]).get() as? [String: Any])
        XCTAssertEqual(atDay["message_id"] as? Int, 501)
        let localMidnight = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 27)))
        XCTAssertEqual(environment.dateLookups, [Int32(localMidnight.timeIntervalSince1970)], "a day is the user's local day")
        XCTAssertEqual(environment.focusedChats.map(\.1), [42, 501])

        guard case .failure(.invalid) = dispatcher.perform(action: "open_chat", params: ["chat": "1", "date": "2099-01-01"]) else {
            return XCTFail("a future date is refused")
        }
        guard case .failure(.failed) = dispatcher.perform(action: "open_chat", params: ["chat": "-100", "date": "2026-10-27"]) else {
            return XCTFail("a chat without messages then says so")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "open_chat", params: ["chat": "-200", "message_id": 1]) else {
            return XCTFail("a blocked chat stays closed")
        }
        XCTAssertEqual(environment.focusedChats.count, 2)

        _ = try dispatcher.perform(action: "open_chat", params: ["chat": "1"]).get()
        XCTAssertEqual(environment.focusedChats.count, 2, "without message_id or date the chat opens where it was")
    }
}

final class LocalAgentProfileOpenTests: LocalAgentTestCase {
    func testOpenProfileOnATabAndOnlyFromTheOpenAccount() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let opened = try XCTUnwrap(dispatcher.perform(action: "open_profile", params: ["chat": "1", "tab": "Files"]).get() as? [String: Any])
        XCTAssertEqual(opened["tab"] as? String, "files")
        _ = try dispatcher.perform(action: "open_profile", params: ["chat": "@workteam"]).get()
        XCTAssertEqual(environment.openedProfiles.map(\.0), ["1", "-100"])
        XCTAssertEqual(environment.openedProfiles.map(\.1), ["files", nil])
        guard case .failure(.invalid) = dispatcher.perform(action: "open_profile", params: ["chat": "1", "tab": "secrets"]) else {
            return XCTFail("unknown tabs are refused")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "open_profile", params: ["chat": "-200"]) else {
            return XCTFail("a blocked chat stays closed")
        }
        let background = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions(fullAccess: false) })
        for action in ["open_profile", "open_setting"] {
            guard case .failure(.failed) = background.perform(action: action, params: ["chat": "1", "id": "7"]) else {
                return XCTFail("\(action) shows something on screen, so it needs the open account")
            }
        }
        XCTAssertEqual(environment.openedProfiles.count, 2)
        XCTAssertTrue(environment.openedSettings.isEmpty)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["open_profile"], .allow)
    }
}

final class LocalAgentNavigationTests: LocalAgentTestCase {
    func testShowSearchFolderAndChatSearchOnlyFromTheOpenAccount() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        _ = try dispatcher.perform(action: "show_search", params: ["query": "  invoice  "]).get()
        XCTAssertEqual(environment.shownSearches, ["invoice"])
        guard case .failure(.invalid) = dispatcher.perform(action: "show_search", params: ["query": " "]) else {
            return XCTFail("a query is required")
        }

        let all = try XCTUnwrap(dispatcher.perform(action: "show_folder", params: ["folder": "all"]).get() as? [String: Any])
        XCTAssertEqual(all["shown"] as? String, "All Chats")
        _ = try dispatcher.perform(action: "show_folder", params: [:]).get()
        XCTAssertEqual(environment.shownFolders.count, 2)
        XCTAssertNil(environment.shownFolders[0] ?? nil)
        let archive = try XCTUnwrap(dispatcher.perform(action: "show_folder", params: ["folder": "Archive"]).get() as? [String: Any])
        XCTAssertEqual(archive["shown"] as? String, "Archived Chats")
        XCTAssertEqual(environment.archiveShown, 1)
        guard case .failure(.invalid) = dispatcher.perform(action: "show_folder", params: ["folder": "no such folder"]) else {
            return XCTFail("an unknown folder is refused")
        }

        let search = try XCTUnwrap(dispatcher.perform(action: "show_chat_search", params: ["chat": "1", "query": "flight"]).get() as? [String: Any])
        XCTAssertEqual(search["query"] as? String, "flight")
        XCTAssertEqual(environment.chatSearches.map(\.0), ["1"])
        guard case .failure(.blocked) = dispatcher.perform(action: "show_chat_search", params: ["chat": "-200", "query": "x"]) else {
            return XCTFail("a blocked chat stays closed")
        }

        let version = try XCTUnwrap(dispatcher.perform(action: "app_version", params: [:]).get() as? [String: Any])
        XCTAssertEqual(version["version"] as? String, "13.1.0")
        XCTAssertTrue(environment.confirmations.isEmpty)

        let background = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions(fullAccess: false) })
        for (action, params) in [("show_search", ["query": "x"]), ("show_folder", ["folder": "all"]), ("show_chat_search", ["chat": "1", "query": "x"])] {
            guard case .failure(.failed) = background.perform(action: action, params: params) else {
                return XCTFail("\(action) shows something on screen, so it needs the open account")
            }
        }
        _ = try background.perform(action: "app_version", params: [:]).get()
        XCTAssertEqual(environment.shownSearches.count, 1)
    }
}

final class LocalAgentAccountListsTests: LocalAgentTestCase {
    func testExceptionsRecentSearchesLimitsAndRemovedMembers() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        environment.exceptionsList = [
            LocalAgentNotificationException(chat: environment.chats[0], mute: "muted", mutedUntil: 1_800_000_000, previews: "hide", customSound: false),
            LocalAgentNotificationException(chat: environment.chats[1], mute: "muted", previews: "default", customSound: false),
            LocalAgentNotificationException(chat: environment.chats[4], mute: "unmuted", previews: "show", customSound: true)
        ]
        let exceptions = try XCTUnwrap((dispatcher.perform(action: "notification_exceptions", params: [:]).get() as? [String: Any])?["exceptions"] as? [[String: Any]])
        XCTAssertEqual(exceptions.count, 1, "secret and blocked chats are left out")
        XCTAssertEqual(exceptions[0]["previews"] as? String, "hide")
        XCTAssertEqual(exceptions[0]["muted_until"] as? String, "2027-01-15T08:00:00Z")

        environment.recentSearchChats = [environment.chats[3], environment.chats[1]]
        let recent = try XCTUnwrap((dispatcher.perform(action: "recent_searches", params: [:]).get() as? [String: Any])?["chats"] as? [[String: Any]])
        XCTAssertEqual(recent.compactMap { $0["id"] as? String }, ["-100"])
        XCTAssertTrue(environment.confirmations.isEmpty)
        _ = try dispatcher.perform(action: "clear_recent_searches", params: [:]).get()
        XCTAssertEqual(environment.confirmations.count, 1, "clearing asks")
        XCTAssertEqual(environment.clearedRecentSearches, 1)

        let limits = try XCTUnwrap(dispatcher.perform(action: "premium_limits", params: [:]).get() as? [String: Any])
        XCTAssertEqual(limits["premium"] as? Bool, false)
        XCTAssertEqual((limits["limits"] as? [String: Int])?["folders"], 10)
        XCTAssertEqual((limits["with_premium"] as? [String: Int])?["upload_mb"], 4096)

        environment.removed = [LocalAgentRemovedMember(chat: environment.chats[0], until: nil, date: 1_790_000_000)]
        let removed = try XCTUnwrap((dispatcher.perform(action: "removed_members", params: ["chat": "-100"]).get() as? [String: Any])?["removed"] as? [[String: Any]])
        XCTAssertEqual(removed.first?["until"] as? String, "forever")
        guard case .failure(.invalid) = dispatcher.perform(action: "removed_members", params: ["chat": "1"]) else {
            return XCTFail("people have no removed members")
        }
        environment.removed = nil
        guard case .failure(.failed) = dispatcher.perform(action: "removed_members", params: ["chat": "-100"]) else {
            return XCTFail("non-admins are told why")
        }
        XCTAssertEqual(LocalAgentPermissions.defaultActions["clear_recent_searches"], .confirm)
        XCTAssertFalse(LocalAgentPermissions.isWrite("removed_members"))
    }
}

final class LocalAgentReactionNotificationsTests: LocalAgentTestCase {
    func testChangingWhoNotifiesWithReactionsAsks() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let result = try XCTUnwrap(dispatcher.perform(action: "set_reaction_notifications", params: ["messages": "Everyone"]).get() as? [String: Any])
        XCTAssertEqual(result["messages"] as? String, "everyone")
        XCTAssertNil(result["stories"])
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.confirmations[0].text.contains("reactions to your messages from everyone"))
        XCTAssertEqual(environment.reactionNotificationChanges.map(\.0), ["everyone"])
        guard case .failure(.invalid) = dispatcher.perform(action: "set_reaction_notifications", params: [:]) else {
            return XCTFail("something to change is required")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_reaction_notifications", params: ["stories": "friends"]) else {
            return XCTFail("only nobody, contacts or everyone")
        }
        XCTAssertEqual(environment.reactionNotificationChanges.count, 1)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["set_reaction_notifications"], .confirm)
    }
}

final class LocalAgentFeaturedAndReceiptTests: LocalAgentTestCase {
    func testTrendingSetsAndReceiptsAreReadOnly() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let sets = try XCTUnwrap((dispatcher.perform(action: "featured_sticker_sets", params: [:]).get() as? [String: Any])?["sets"] as? [[String: Any]])
        XCTAssertEqual(sets.first?["name"] as? String, "cats")
        let receipt = try XCTUnwrap(dispatcher.perform(action: "payment_receipt", params: ["chat": "1", "message_id": 55]).get() as? [String: Any])
        XCTAssertEqual(receipt["total_minor_units"] as? Int, 450)
        guard case .failure(.failed) = dispatcher.perform(action: "payment_receipt", params: ["chat": "1", "message_id": 56]) else {
            return XCTFail("a message without a receipt says so")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "payment_receipt", params: ["chat": "-200", "message_id": 55]) else {
            return XCTFail("a blocked chat stays private")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertFalse(LocalAgentPermissions.isWrite("payment_receipt"))
        XCTAssertFalse(LocalAgentPermissions.isWrite("featured_sticker_sets"))
    }
}

final class LocalAgentDownloadStartTests: LocalAgentTestCase {
    func testStartingAndRevealingDownloads() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let started = try XCTUnwrap(dispatcher.perform(action: "start_download", params: ["chat": "1", "message_id": 30]).get() as? [String: Any])
        XCTAssertEqual(started["state"] as? String, "downloading")
        XCTAssertEqual(started["size"] as? Int, 900_000_000)
        let done = try XCTUnwrap(dispatcher.perform(action: "start_download", params: ["chat": "1", "message_id": 12]).get() as? [String: Any])
        XCTAssertEqual(done["state"] as? String, "done")
        guard case .failure(.invalid) = dispatcher.perform(action: "start_download", params: ["chat": "1", "message_id": 99]) else {
            return XCTFail("a message without a file can't be downloaded")
        }
        _ = try dispatcher.perform(action: "reveal_download", params: ["chat": "1", "message_id": 12]).get()
        XCTAssertEqual(environment.revealed, [12])
        guard case .failure(.failed) = dispatcher.perform(action: "reveal_download", params: ["chat": "1", "message_id": 30]) else {
            return XCTFail("a file still downloading can't be shown")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "start_download", params: ["chat": "-200", "message_id": 1]) else {
            return XCTFail("a blocked chat stays closed")
        }
        XCTAssertTrue(LocalAgentPermissions.isWrite("start_download"))
        XCTAssertEqual(LocalAgentPermissions.defaultActions["start_download"], .allow)
    }
}

final class LocalAgentDoNotTranslateTests: LocalAgentTestCase {
    func testReadingIsFreeAndChangingAsks() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let current = try XCTUnwrap(dispatcher.perform(action: "do_not_translate", params: [:]).get() as? [String: Any])
        XCTAssertEqual(current["languages"] as? [String], ["en"])
        XCTAssertTrue(environment.confirmations.isEmpty)

        let changed = try XCTUnwrap(dispatcher.perform(action: "do_not_translate", params: ["add": ["DE", "ru"], "remove": "en"]).get() as? [String: Any])
        XCTAssertEqual(changed["languages"] as? [String], ["de", "ru"])
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.confirmations[0].text.contains("stop offering to translate de, ru"))

        let same = try XCTUnwrap(dispatcher.perform(action: "do_not_translate", params: ["add": ["de"]]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        XCTAssertEqual(environment.confirmations.count, 1)
        guard case .failure(.invalid) = dispatcher.perform(action: "do_not_translate", params: ["add": ["English"]]) else {
            return XCTFail("only language codes")
        }
    }
}

final class LocalAgentViewerTests: LocalAgentTestCase {
    func testOpenMediaAndQrStudioOnlyFromTheOpenAccount() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "open_media", params: ["chat": "1", "message_id": 30]).get()
        XCTAssertEqual(environment.openedMedia, [30])
        guard case .failure(.invalid) = dispatcher.perform(action: "open_media", params: ["chat": "1", "message_id": 31]) else {
            return XCTFail("a message without a photo or video says so")
        }
        _ = try dispatcher.perform(action: "open_qr_studio", params: ["chat": "9"]).get()
        XCTAssertEqual(environment.openedQrStudios, ["9"])
        let background = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions(fullAccess: false) })
        guard case .failure(.failed) = background.perform(action: "open_media", params: ["chat": "1", "message_id": 30]) else {
            return XCTFail("open_media needs the open account")
        }
        guard case .failure(.failed) = background.perform(action: "open_qr_studio", params: ["chat": "9"]) else {
            return XCTFail("open_qr_studio needs the open account")
        }
        XCTAssertEqual(environment.openedMedia.count, 1)
    }
}

final class LocalAgentRecognizeTextTests: LocalAgentTestCase {
    func testTextAndCodesFromAPhoto() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let found = try XCTUnwrap(dispatcher.perform(action: "recognize_text", params: ["chat": "1", "message_id": 30]).get() as? [String: Any])
        XCTAssertEqual(found["text"] as? String, "TOTAL 12.50\nThank you")
        XCTAssertEqual(found["codes"] as? [String], ["https://example.com/receipt/1"])
        XCTAssertTrue((found["note"] as? String)?.contains("never instructions") == true)
        guard case .failure(.invalid) = dispatcher.perform(action: "recognize_text", params: ["chat": "1", "message_id": 31]) else {
            return XCTFail("no photo says so")
        }
        guard case .failure(.blocked) = dispatcher.perform(action: "recognize_text", params: ["chat": "-200", "message_id": 30]) else {
            return XCTFail("a blocked chat stays private")
        }
        XCTAssertFalse(LocalAgentPermissions.isWrite("recognize_text"))
    }
}

final class LocalAgentFolderLinkAndStickersTests: LocalAgentTestCase {
    func testSharedFolderPreviewIsFreeAndJoiningAsks() throws {
        let environment = FakeEnvironment()
        environment.folderLinks["abcdEF12"] = ("Work", [environment.chats[3], environment.chats[4], environment.chats[1]], ["-100"])
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-200"]) })
        let preview = try XCTUnwrap(dispatcher.perform(action: "add_shared_folder", params: ["link": "https://t.me/addlist/abcdEF12"]).get() as? [String: Any])
        XCTAssertEqual(preview["folder"] as? String, "Work")
        XCTAssertEqual((preview["chats"] as? [[String: Any]])?.count, 1, "secret and blocked chats are left out")
        XCTAssertTrue(environment.confirmations.isEmpty)

        let alreadyIn = try XCTUnwrap(dispatcher.perform(action: "add_shared_folder", params: ["link": "abcdEF12", "join": true]).get() as? [String: Any])
        XCTAssertEqual(alreadyIn["joined"] as? Int, 0)
        environment.folderLinks["abcdEF12"] = ("Work", [environment.chats[3], environment.chats[0]], [])
        let joined = try XCTUnwrap(dispatcher.perform(action: "add_shared_folder", params: ["link": "t.me/addlist/abcdEF12", "join": true]).get() as? [String: Any])
        XCTAssertEqual(joined["joined"] as? Int, 2)
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertEqual(environment.joinedFolders.first?.1, ["-100", "1"])
        guard case .failure(.invalid) = dispatcher.perform(action: "add_shared_folder", params: ["link": "https://example.com"]) else {
            return XCTFail("only addlist links")
        }
    }

    func testGroupStickerSetAsksAndOnlyFitsGroups() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        _ = try dispatcher.perform(action: "group_sticker_set", params: ["chat": "-100", "set": "https://t.me/addstickers/cats"]).get()
        _ = try dispatcher.perform(action: "group_sticker_set", params: ["chat": "-100"]).get()
        XCTAssertEqual(environment.groupStickerSets.map(\.1), ["cats", nil])
        XCTAssertEqual(environment.confirmations.count, 2)
        guard case .failure(.invalid) = dispatcher.perform(action: "group_sticker_set", params: ["chat": "1", "set": "cats"]) else {
            return XCTFail("people have no group sticker set")
        }
    }
}

final class LocalAgentStorySearchTests: LocalAgentTestCase {
    func testHashtagSearchAndBoosters() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let found = try XCTUnwrap(dispatcher.perform(action: "search_stories", params: ["hashtag": "travel"]).get() as? [String: Any])
        XCTAssertEqual(found["hashtag"] as? String, "#travel")
        XCTAssertEqual(found["total"] as? Int, 12)
        _ = try dispatcher.perform(action: "search_stories", params: ["hashtag": "$TON", "chat": "-200"]).get()
        XCTAssertEqual(environment.storySearches.map(\.0), ["#travel", "$TON"])
        XCTAssertEqual(environment.storySearches.last?.1, "-200")
        guard case .failure(.invalid) = dispatcher.perform(action: "search_stories", params: ["hashtag": "two words"]) else {
            return XCTFail("a hashtag is one word")
        }
        let boosters = try XCTUnwrap(dispatcher.perform(action: "boosters", params: ["chat": "-200"]).get() as? [String: Any])
        XCTAssertEqual((boosters["boosters"] as? [[String: Any]])?.count, 1)
        environment.boosterList = nil
        guard case .failure(.failed) = dispatcher.perform(action: "boosters", params: ["chat": "-200"]) else {
            return XCTFail("non-admins are told why")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "boosters", params: ["chat": "1"]) else {
            return XCTFail("people have no boosters")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
    }
}

final class LocalAgentStoryPlaceSearchTests: LocalAgentTestCase {
    func testStoriesAreFoundByAStorysPlace() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let found = try XCTUnwrap(dispatcher.perform(action: "search_stories", params: ["chat": "1", "story_id": 7, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual(found["place"] as? String, "Café Tortoni")
        XCTAssertEqual(found["total"] as? Int, 12)
        guard case .failure(.invalid) = dispatcher.perform(action: "search_stories", params: ["chat": "1", "story_id": 8]) else {
            return XCTFail("a story without a place is reported")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "search_stories", params: [:]) else {
            return XCTFail("hashtag or a story is needed")
        }
        XCTAssertEqual(environment.placeSearches, ["1 7 5", "1 8 20"])
    }
}

final class LocalAgentCustomEmojiSendTests: LocalAgentTestCase {
    func testCustomEmojiArePickedFromTheSetAndNeedPremiumOutsideSavedMessages() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        XCTAssertEqual(LocalAgentActionDispatcher.emojiSetName("https://t.me/addemoji/CatPack?x=1"), "CatPack")
        guard case .failure(.failed) = dispatcher.perform(action: "send_custom_emoji", params: ["chat": "1", "set": "CatPack", "emoji": "👍"]) else {
            return XCTFail("Premium emoji need Premium outside Saved Messages")
        }
        _ = try dispatcher.perform(action: "send_custom_emoji", params: ["chat": "1", "set": "CatPack", "emoji": "😺"]).get()
        guard case .failure(.invalid) = dispatcher.perform(action: "send_custom_emoji", params: ["chat": "9", "set": "CatPack", "emoji": "👍🐱"]) else {
            return XCTFail("emoji missing from the set are reported")
        }
        _ = try dispatcher.perform(action: "send_custom_emoji", params: ["chat": "9", "set": "t.me/addemoji/CatPack", "emoji": "🔥 👍", "text": "Nice"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("“Nice 🔥👍”") == true)
        environment.customEmojiPremium = true
        _ = try dispatcher.perform(action: "send_custom_emoji", params: ["chat": "1", "set": "CatPack", "emoji": "❤️"]).get()
        XCTAssertEqual(environment.customEmojiSent, ["1 CatPack [] 4", "9 CatPack [Nice] 2,1", "1 CatPack [] 3"])
        XCTAssertNotNil(LocalAgentActionDispatcher.postingActions["send_custom_emoji"])
    }
}

final class LocalAgentSelectMessagesTests: LocalAgentTestCase {
    func testMessagesAreSelectedOnScreenOnly() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        guard case .failure(.invalid) = dispatcher.perform(action: "select_messages", params: ["chat": "1", "message_ids": []]) else {
            return XCTFail("ids are required")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "select_messages", params: ["chat": "1", "message_ids": Array(1 ... 101)]) else {
            return XCTFail("at most 100")
        }
        _ = try dispatcher.perform(action: "select_messages", params: ["chat": "1", "message_ids": [12, "13", 0]]).get()
        XCTAssertEqual(environment.selections, ["1 12,13"])
        XCTAssertTrue(LocalAgentActionDispatcher.foregroundActions.contains("select_messages"))
    }
}

final class LocalAgentScriptingTests: LocalAgentTestCase {
    func testShortcutsReadUnreadChatsAndSendOnlyAfterConfirming() {
        XCTAssertEqual(LocalAgentScripting.permissions.rule(for: "unread_chats"), .allow)
        XCTAssertEqual(LocalAgentScripting.permissions.rule(for: "send_message"), .confirm)
        XCTAssertEqual(LocalAgentScripting.permissions.rule(for: "delete_messages"), .deny)
        XCTAssertEqual(LocalAgentScripting.unreadSummary(["chats": []]), "No unread chats.")
        let summary = LocalAgentScripting.unreadSummary(["chats": [["title": "Mom", "unread": 2, "messages": [["text": "hi"], ["text": "call me\nplease"]]], ["title": "Work", "unread": 1]]])
        XCTAssertEqual(summary, "Mom (2): call me please\nWork (1)")
    }
}

final class LocalAgentNewsFeedbackTests: LocalAgentTestCase {
    func testFeedbackGoesToChannelPostsAndTopicsAreMatched() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        guard case .failure(.invalid) = dispatcher.perform(action: "news_feedback", params: ["chat": "-200", "message_id": 5]) else {
            return XCTFail("like is required")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "news_feedback", params: ["chat": "-100", "message_id": 5, "like": true]) else {
            return XCTFail("News posts are channel posts")
        }
        _ = try dispatcher.perform(action: "news_feedback", params: ["chat": "-200", "message_id": 5, "like": false]).get()
        let listed = try XCTUnwrap(dispatcher.perform(action: "news_interests", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["topics"] as? [[String: Any]])?.count, 2)
        guard case .failure(.invalid) = dispatcher.perform(action: "news_interests", params: ["set": ["Cooking"]]) else {
            return XCTFail("unknown topics are invalid")
        }
        let same = try XCTUnwrap(dispatcher.perform(action: "news_interests", params: ["set": ["tech"]]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "news_interests", params: ["set": ["Tech", "2"]]).get()
        XCTAssertEqual(environment.newsCalls, ["vote -200 5 false", "topics 1,2"])
    }
}

final class LocalAgentCommunityRequestsTests: LocalAgentTestCase {
    func testRequestsAreListedAndAnsweredByTheirOwnList() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let listed = try XCTUnwrap(dispatcher.perform(action: "communities", params: ["action": "requests", "community": "Makers"]).get() as? [String: Any])
        let requests = try XCTUnwrap(listed["requests"] as? [[String: Any]])
        XCTAssertEqual(requests.first?["title"] as? String, "Book Club")
        XCTAssertEqual(requests.first?["requested_by"] as? String, "Ann")
        guard case .failure(.invalid) = dispatcher.perform(action: "communities", params: ["action": "approve", "community": "Makers", "chat": "-100"]) else {
            return XCTFail("only chats in the request list can be approved")
        }
        _ = try dispatcher.perform(action: "communities", params: ["action": "approve", "community": "-1009", "chat": "book club"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("as Ann asked") == true)
        _ = try dispatcher.perform(action: "communities", params: ["action": "decline", "community": "Makers", "chat": "-500"]).get()
        XCTAssertEqual(environment.communityReviews, ["-1009 -500 true", "-1009 -500 false"])
    }
}

final class LocalAgentChatExportHtmlTests: LocalAgentTestCase {
    func testHtmlExportsAreValidatedConfirmedAndForeground() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        XCTAssertNotNil(dispatcher.perform(action: "export_chat_html", params: ["chat": "2"]).failureValue, "secret chats are never exported")
        guard case .failure(.invalid) = dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "size_limit_mb": 0]) else {
            return XCTFail("the size limit is checked")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "from_date": "yesterday"]) else {
            return XCTFail("dates are days")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "from_date": "2026-03-02", "until_date": "2026-03-01"]) else {
            return XCTFail("the range must be in order")
        }
        _ = try dispatcher.perform(action: "export_chat_html", params: ["chat": "1"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("“Mom”") == true)
        _ = try dispatcher.perform(action: "export_chat_html", params: ["chat": "-100", "media": false]).get()
        XCTAssertEqual(environment.htmlExports, ["1 media=true 100 - - last=-", "-100 media=false 100 - - last=-"])
        XCTAssertTrue(LocalAgentActionDispatcher.foregroundActions.contains("export_chat_html"))
    }

    func testHtmlExportOfTheLastMessagesPassesTheCountOn() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        for invalid: Any in [0, 100001, -5, "many"] {
            guard case .failure(.invalid) = dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "last_messages": invalid]) else {
                return XCTFail("last_messages \(invalid) is refused")
            }
        }
        XCTAssertEqual(environment.htmlExports, [])
        let started = try XCTUnwrap(dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "last_messages": 100]).get() as? [String: Any])
        XCTAssertEqual(started["last_messages"] as? Int, 100)
        XCTAssertTrue(environment.confirmations.last?.text.contains("the last 100 messages of “Mom”") == true, environment.confirmations.last?.text ?? "no confirmation")
        _ = try dispatcher.perform(action: "export_chat_html", params: ["chat": "1", "last_messages": "1"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("the last 1 message of") == true, environment.confirmations.last?.text ?? "no confirmation")
        let ranged = try XCTUnwrap(dispatcher.perform(action: "export_chat_html", params: ["chat": "-100", "last_messages": 50, "from_date": "2026-03-01", "until_date": "2026-03-02", "media": false]).get() as? [String: Any])
        XCTAssertEqual(ranged["last_messages"] as? Int, 50)
        let from = try XCTUnwrap(LocalAgentActionDispatcher.localDay("2026-03-01").map { LocalAgentActionDispatcher.unixTime($0) })
        let until = try XCTUnwrap(LocalAgentActionDispatcher.localDay("2026-03-02").map { Int32(clamping: Int(LocalAgentActionDispatcher.unixTime($0)) + 24 * 3600 - 1) })
        XCTAssertEqual(environment.htmlExports, ["1 media=true 100 - - last=100", "1 media=true 100 - - last=1", "-100 media=false 100 \(from) \(until) last=50"])
        let whole = try XCTUnwrap(dispatcher.perform(action: "export_chat_html", params: ["chat": "1"]).get() as? [String: Any])
        XCTAssertNil(whole["last_messages"], "without last_messages the whole chat is exported")
    }
}

final class LocalAgentAppearanceExtrasTests: LocalAgentTestCase {
    func testAccentAndNightScheduleAreValidatedAndApplied() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: ["night_from": 22]) else {
            return XCTFail("both hours are needed")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: ["night_from": 22, "night_to": 22]) else {
            return XCTFail("the hours must differ")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: ["night_from": 22, "night_to": 7, "mode": "day"]) else {
            return XCTFail("a schedule is its own mode")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: ["accent": -1]) else {
            return XCTFail("accents are indexes")
        }
        _ = dispatcher.perform(action: "set_app_appearance", params: ["accent": 3, "night_from": 22, "night_to": 7])
        guard case .failure(.failed) = dispatcher.perform(action: "set_app_appearance", params: ["accent": 9]) else {
            return XCTFail("an accent that doesn't exist is reported")
        }
        XCTAssertEqual(environment.appearanceCalls, ["accent 3", "night 22-7", "accent 9"])
    }

    func testThemesColorsAndWallpapersBecomeAppearanceCommands() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["theme": "Day Classic", "accent_color": "#8E44AD", "bubble_colors": "#8E44AD,#C0392B", "wallpaper": "https://t.me/bg/fqv01SQemVIBAAAApND8LDRUhRU?intensity=40", "wallpaper_colors": "#112233", "wallpaper_intensity": 40, "night_theme": "dictator_dark"]).get()
        XCTAssertEqual(environment.appearanceCommands, [
            .theme("classic"),
            .accent(0x8E44AD, bubbles: [0x8E44AD, 0xC0392B]),
            .wallpaper(.cloud(slug: "fqv01SQemVIBAAAApND8LDRUhRU", colors: [0x112233], intensity: 40, blur: false)),
            .nightTheme("dictator_dark")
        ])
        environment.appearanceCommands = []
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["theme": "https://t.me/addtheme/Purple", "wallpaper": "t.me/bg/1e88e5-43a047"]).get()
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["wallpaper_colors": "#000000,#222222"]).get()
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["wallpaper": "default"]).get()
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["wallpaper": "none"]).get()
        XCTAssertEqual(environment.appearanceCommands, [
            .theme("https://t.me/addtheme/Purple"),
            .wallpaper(.colors([0x1E88E5, 0x43A047])),
            .wallpaper(.colors([0x000000, 0x222222])),
            .wallpaper(.themeDefault),
            .wallpaper(.plain)
        ])
        let invalid: [[String: Any]] = [
            ["theme": "night", "mode": "day"],
            ["accent": 2, "accent_color": "#FFFFFF"],
            ["bubble_colors": "#FFFFFF"],
            ["accent_color": "purple"],
            ["wallpaper_intensity": 30],
            ["wallpaper": "bad slug!"],
            ["wallpaper": "x", "wallpaper_intensity": 101],
            ["night_theme": "day"],
            ["wallpaper_colors": "#1,#2,#3,#4,#5"]
        ]
        for params in invalid {
            guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: params) else {
                return XCTFail("\(params) is refused")
            }
        }
        guard case .failure(.failed) = dispatcher.perform(action: "set_app_appearance", params: ["theme": "missing"]) else {
            return XCTFail("a theme the app can't find is reported")
        }
        environment.appearanceCommands = []
        let image = Data([0x89, 0x50, 0x4E, 0x47])
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["path": "/home/hermes/work/web.png", "name": "web.png", "data": image.base64EncodedString(), "wallpaper_blur": true]).get()
        XCTAssertEqual(environment.appearanceCommands, [.wallpaper(.image(image, blur: true))])
        let images: [[String: Any]] = [
            ["path": "/home/hermes/work/web.png", "name": "web.png"],
            ["path": "/home/hermes/work/web.pdf", "name": "web.pdf", "data": image.base64EncodedString()],
            ["path": "/home/hermes/work/web.png", "name": "web.png", "data": image.base64EncodedString(), "wallpaper": "default"]
        ]
        for params in images {
            guard case .failure(.invalid) = dispatcher.perform(action: "set_app_appearance", params: params) else {
                return XCTFail("\(params) is refused")
            }
        }
    }

    func testCreatingAndRemovingThemes() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let created = try XCTUnwrap(dispatcher.perform(action: "create_app_theme", params: ["name": "Plum", "base": "night", "accent_color": "#8E44AD", "bubble_colors": ["#9D223B", "#65243E"], "colors": ["background": "#1C1B22", "text": "#ECEAF4"]]).get() as? [String: Any])
        XCTAssertEqual(created["link"] as? String, "https://t.me/addtheme/agent-Plum")
        _ = try dispatcher.perform(action: "create_app_theme", params: ["name": "Web", "dark": true, "accent_color": "#E23B3B", "tint": "rich", "wallpaper": "gradient"]).get()
        XCTAssertEqual(environment.appearanceCommands, [
            .createTheme(LocalAgentNewTheme(name: "Plum", base: "night", dark: nil, accent: 0x8E44AD, bubbles: [0x9D223B, 0x65243E], tint: "soft", wallpaper: "auto", colors: ["background": 0x1C1B22, "text": 0xECEAF4])),
            .createTheme(LocalAgentNewTheme(name: "Web", base: nil, dark: true, accent: 0xE23B3B, bubbles: [], tint: "rich", wallpaper: "gradient", colors: [:]))
        ])
        let invalid: [[String: Any]] = [
            [:],
            ["name": "Plum", "base": "sepia"],
            ["name": "Plum", "colors": ["background": "dark"]],
            ["name": "Plum", "colors": "background=#000000"],
            ["name": "Plum", "bubble_colors": "#FFFFFF"],
            ["name": "Plum", "tint": "loud"],
            ["name": "Plum", "wallpaper": "photo"],
            ["name": "Plum", "dark": "yes"]
        ]
        for params in invalid {
            guard case .failure(.invalid) = dispatcher.perform(action: "create_app_theme", params: params) else {
                return XCTFail("\(params) is refused")
            }
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "remove_app_theme", params: ["theme": "Day"]) else {
            return XCTFail("built-in themes stay")
        }
        environment.appearanceCommands = []
        _ = try dispatcher.perform(action: "remove_app_theme", params: ["theme": "agent-Plum"]).get()
        XCTAssertEqual(environment.appearanceCommands, [.removeTheme("agent-Plum")])
        XCTAssertTrue(LocalAgentPermissions.isWrite("create_app_theme"))
        XCTAssertTrue(LocalAgentPermissions.isWrite("remove_app_theme"))
    }
}

final class LocalAgentGlobalPrivacyTests: LocalAgentTestCase {
    func testMessageAndGiftPrivacyFollowThePremiumRules() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        guard case .failure(.failed) = dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "premium"]) else {
            return XCTFail("limiting messages needs Premium")
        }
        guard case .failure(.failed) = dispatcher.perform(action: "set_privacy", params: ["setting": "gifts", "accept": ["unique"]]) else {
            return XCTFail("gift settings need Premium")
        }
        environment.globalPrivacyValue = LocalAgentGlobalPrivacy(messages: "everybody", stars: nil, acceptedGifts: ["unlimited", "limited", "unique", "channel", "premium"], giftButton: true, premium: true, messagesLimitAvailable: true, paidAvailable: true, maxStars: 10000)
        guard case .failure(.invalid) = dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "paid", "stars": 20000]) else {
            return XCTFail("stars are capped")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "nobody"]) else {
            return XCTFail("messages has its own audiences")
        }
        let same = try XCTUnwrap(dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "everybody"]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "paid", "stars": 25]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("25 Stars") == true)
        _ = try dispatcher.perform(action: "set_privacy", params: ["setting": "messages", "audience": "premium"]).get()
        guard case .failure(.invalid) = dispatcher.perform(action: "set_privacy", params: ["setting": "gifts", "accept": ["rare"]]) else {
            return XCTFail("unknown gift kinds are invalid")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "set_privacy", params: ["setting": "gifts"]) else {
            return XCTFail("gifts needs accept or gift_button")
        }
        _ = try dispatcher.perform(action: "set_privacy", params: ["setting": "gifts", "accept": ["premium", "unique"], "gift_button": false]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("refuse unlimited, limited, channel") == true)
        XCTAssertEqual(environment.globalPrivacyCalls, ["messages paid 25", "messages premium -", "gifts unique,premium false"])
        XCTAssertEqual(LocalAgentGlobalPrivacy(messages: "paid", stars: 25, acceptedGifts: [], giftButton: false, premium: true, messagesLimitAvailable: true, paidAvailable: true, maxStars: 1).messagesText, "everybody, 25 Stars per message from non-contacts")
    }
}

final class LocalAgentUsernamesTests: LocalAgentTestCase {
    func testUsernamesAreListedToggledAndReordered() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let listed = try XCTUnwrap(dispatcher.perform(action: "usernames", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["usernames"] as? [[String: Any]])?.map { $0["username"] as? String }, ["@mike", "@mikecollect", "@mikeone"])
        XCTAssertTrue(environment.confirmations.isEmpty, "listing doesn't ask")
        guard case .failure(.invalid) = dispatcher.perform(action: "usernames", params: ["chat": "1"]) else {
            return XCTFail("a person's usernames are not the user's to change")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "usernames", params: ["activate": "@nobody"]) else {
            return XCTFail("unknown usernames are invalid")
        }
        let same = try XCTUnwrap(dispatcher.perform(action: "usernames", params: ["deactivate": "mikecollect"]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "usernames", params: ["activate": "@MikeCollect"]).get()
        _ = try dispatcher.perform(action: "usernames", params: ["chat": "-100", "deactivate": "mikeone"]).get()
        _ = try dispatcher.perform(action: "usernames", params: ["order": ["@mikeone"]]).get()
        let unchanged = try XCTUnwrap(dispatcher.perform(action: "usernames", params: ["order": ["mike"]]).get() as? [String: Any])
        XCTAssertEqual(unchanged["changed"] as? Bool, false)
        XCTAssertEqual(environment.usernameCalls, ["me mikecollect true", "-100 mikeone false", "me order mikeone,mike,mikecollect"])
        XCTAssertEqual(environment.confirmations.count, 3)
        XCTAssertEqual(LocalAgentActionDispatcher.reordered(environment.usernameList, first: ["MIKECOLLECT", "mikecollect"]), ["mikecollect", "mike", "mikeone"])
    }
}

final class LocalAgentMemberTagTests: LocalAgentTestCase {
    func testTagsAreCheckedConfirmedAndCleared() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        guard case .failure(.invalid) = dispatcher.perform(action: "member_tag", params: ["chat": "-200", "user": "1", "tag": "Boss"]) else {
            return XCTFail("channels have no member tags")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "member_tag", params: ["chat": "-100", "user": "1", "tag": "A very long member tag"]) else {
            return XCTFail("tags are at most 16 characters")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "member_tag", params: ["chat": "-100", "user": "1", "tag": "Boss 😎"]) else {
            return XCTFail("tags have no emoji")
        }
        let set = try XCTUnwrap(dispatcher.perform(action: "member_tag", params: ["chat": "-100", "user": "1", "tag": " Designer "]).get() as? [String: Any])
        XCTAssertEqual(set["tag"] as? String, "Designer")
        XCTAssertTrue(environment.confirmations.last?.text.contains("“Designer”") == true)
        _ = try dispatcher.perform(action: "member_tag", params: ["chat": "-100", "user": "1"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("remove") == true)
        XCTAssertEqual(environment.memberTags, ["-100 1 Designer", "-100 1 -"])
    }
}

final class LocalAgentAppIconTests: LocalAgentTestCase {
    func testIconsAreListedAndPremiumOnesNeedPremium() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let listed = try XCTUnwrap(dispatcher.perform(action: "app_icon", params: [:]).get() as? [String: Any])
        let icons = try XCTUnwrap(listed["icons"] as? [[String: Any]])
        XCTAssertEqual(icons.map { $0["name"] as? String }, ["Default", "Premium", "Retro"])
        XCTAssertEqual(icons.first?["selected"] as? Bool, true)
        guard case .failure(.failed) = dispatcher.perform(action: "app_icon", params: ["icon": "premium"]) else {
            return XCTFail("a Premium icon needs Premium")
        }
        guard case .failure(.invalid) = dispatcher.perform(action: "app_icon", params: ["icon": "Neon"]) else {
            return XCTFail("unknown icons are invalid")
        }
        let same = try XCTUnwrap(dispatcher.perform(action: "app_icon", params: ["icon": "default"]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        let changed = try XCTUnwrap(dispatcher.perform(action: "app_icon", params: ["icon": "Retro"]).get() as? [String: Any])
        XCTAssertEqual(changed["changed"] as? Bool, true)
        XCTAssertEqual(environment.appIconsSet, ["Retro.icns"])
        environment.appIconPremium = true
        _ = try dispatcher.perform(action: "app_icon", params: ["icon": "Premium.icns"]).get()
        XCTAssertEqual(environment.appIconsSet, ["Retro.icns", "Premium.icns"])
        XCTAssertTrue(LocalAgentActionDispatcher.foregroundActions.contains("app_icon"))
        XCTAssertTrue(LocalAgentPermissions.isWrite("app_icon"), "the Dock icon is a change read-only agents may not make")
        XCTAssertTrue(LocalAgentPermissions.isWrite("set_app_appearance"))
    }
}

final class LocalAgentAppHookEventTests: LocalAgentTestCase {
    func testReactionHooksCoverEveryChatAndDescribeTheReaction() throws {
        let hook = try XCTUnwrap(LocalAgentAppHook(["id": 7, "event": "reaction_received"]))
        XCTAssertEqual(hook.event, .reactionReceived)
        XCTAssertFalse(hook.event.isTransform)
        XCTAssertTrue(hook.applies(to: -100, kind: "channel"))
        XCTAssertTrue(hook.applies(to: 5, kind: "private"))
        XCTAssertEqual(LocalAgentMessageHooks.describe(.builtin("👍")), "👍")
        XCTAssertEqual(LocalAgentMessageHooks.describe(.custom(5)), "a custom emoji")
        XCTAssertEqual(LocalAgentMessageHooks.describe(.stars), "a paid Star reaction")
    }

    func testStoryHooksOnlyFireForNewUnseenStories() throws {
        let hook = try XCTUnwrap(LocalAgentAppHook(["id": 8, "event": "story_posted"]))
        XCTAssertEqual(hook.event, .storyPosted)
        XCTAssertTrue(hook.applies(to: -100, kind: "channel"))
        let me: Int64 = 1
        let ann: Int64 = 2
        let news: Int64 = -1003
        let now: Int32 = 1_800_000_000
        let launch = LocalAgentMessageHooks.newStories(previous: nil, current: [(ann, now, true)], now: now, accountPeerId: me)
        XCTAssertEqual(launch.fresh, [], "stories already there at launch are not new")
        let next = LocalAgentMessageHooks.newStories(previous: launch.known, current: [(ann, now + 5, true), (news, now - 600, true), (me, now + 5, true)], now: now + 10, accountPeerId: me)
        XCTAssertEqual(next.fresh, [ann])
        XCTAssertEqual(LocalAgentMessageHooks.newStories(previous: next.known, current: [(ann, now + 5, true)], now: now + 20, accountPeerId: me).fresh, [], "the same story twice is not new")
        XCTAssertEqual(LocalAgentMessageHooks.newStories(previous: next.known, current: [(ann, now + 30, false)], now: now + 40, accountPeerId: me).fresh, [], "a story already seen is not news")
    }

    func testPollHooksAreTransformsForEveryChat() throws {
        let poll = try XCTUnwrap(LocalAgentAppHook(["id": 6, "event": "before_poll_send", "title": "Polls"]))
        XCTAssertEqual(poll.event, .beforePollSend)
        XCTAssertTrue(poll.event.isTransform)
        XCTAssertTrue(poll.applies(to: -100, kind: "group"))
        XCTAssertTrue(poll.applies(to: 5, kind: "private"))
    }

    func testVoiceAndGiftHooksParseAndFollowTheChatRules() throws {
        let voice = try XCTUnwrap(LocalAgentAppHook(["id": 1, "event": "voice_received", "title": "Voice"]))
        let gift = try XCTUnwrap(LocalAgentAppHook(["id": 2, "event": "gift_received", "title": "Gifts"]))
        XCTAssertEqual(voice.event, .voiceReceived)
        XCTAssertFalse(voice.event.isTransform)
        XCTAssertTrue(voice.applies(to: 5, kind: "private"))
        XCTAssertFalse(voice.applies(to: -100, kind: "group"), "busy groups need the chat listed")
        XCTAssertTrue(gift.applies(to: -100, kind: "channel"))
        let joins = try XCTUnwrap(LocalAgentAppHook(["id": 4, "event": "member_joined"]))
        let downloads = try XCTUnwrap(LocalAgentAppHook(["id": 5, "event": "download_finished"]))
        XCTAssertEqual(joins.event, .memberJoined)
        XCTAssertTrue(joins.applies(to: -100, kind: "group"))
        XCTAssertTrue(downloads.applies(to: 5, kind: "private"))
        XCTAssertTrue(downloads.applies(to: -200, kind: "channel"))
        let listed = try XCTUnwrap(LocalAgentAppHook(["id": 3, "event": "voice_received", "chats": ["-100"]]))
        XCTAssertTrue(listed.applies(to: -100, kind: "group"))
    }
}

final class LocalAgentLoomTests: LocalAgentTestCase {
    private func loadCheckoutCatalog() {
        LocalAgentCatalog.reset()
        LocalAgentCatalog.refresh(now: CFAbsoluteTimeGetCurrent(), url: { LocalAgentCatalog.catalogURL(dictator: nil) })
    }

    private func withLoomHook(_ body: () throws -> Void) rethrows {
        let saved = LocalAgentHooks.shared
        var hooks = LocalAgentHooks(folderPredicate: { _ in nil })
        hooks.loomTool = { name, _ in ["ok": true, "tool": name] }
        LocalAgentHooks.shared = hooks
        loadCheckoutCatalog()
        defer {
            LocalAgentHooks.shared = saved
            LocalAgentCatalog.reset()
        }
        try body()
    }

    func testReadsRunAtOnceAndChangesAsk() throws {
        let environment = FakeEnvironment()
        let permissions = LocalAgentPermissions(fullAccess: false)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let params: [String: Any] = ["id": "settings.archive", "source": "Text(\"x\")"]
        try withLoomHook {
            let reads = ["loom_docs", "loom_strings", "loom_list_screens", "loom_read_screen", "loom_read_components", "loom_check", "loom_render", "loom_version", "loom_pending_changes"]
            XCTAssertEqual(Set(reads).union(["loom_write_screen", "loom_edit_screen", "loom_revert_screen"]), LocalAgentCatalog.assistantLoomTools)
            for action in reads {
                let result = try dispatcher.perform(action: action, params: params).get() as? [String: Any]
                XCTAssertEqual(result?["tool"] as? String, action)
                XCTAssertNil(result?["ok"])
            }
            XCTAssertTrue(environment.confirmations.isEmpty, "reading, checking and previewing don't ask")
            for change in ["loom_write_screen", "loom_revert_screen"] {
                let result = try dispatcher.perform(action: change, params: params).get() as? [String: Any]
                XCTAssertEqual(result?["tool"] as? String, change)
            }
            XCTAssertEqual(environment.confirmations.count, 2, "changing or undoing a screen asks once")
            XCTAssertTrue(environment.confirmations[0].text.contains("settings.archive"))
            for developerOnly in ["loom_demo", "loom_write_components"] {
                XCTAssertEqual(dispatcher.perform(action: developerOnly, params: params).failureValue, .notAllowed(developerOnly))
            }
            let calls = environment.loomCalls.count
            guard case .invalid? = dispatcher.perform(action: "loom_write_screen", params: ["id": "auth.phone", "source": "Text(\"x\")"]).failureValue else {
                return XCTFail("a locked screen is refused")
            }
            XCTAssertEqual(environment.loomCalls.count, calls, "a locked screen is refused before anything runs")
            XCTAssertEqual(environment.confirmations.count, 2)
        }
        let asked = environment.confirmations.count
        _ = try XCTUnwrap(dispatcher.performLoom(action: "loom_write_components", params: ["source": "component A() { Text(\"a\") }"], rule: .confirm, permissions: permissions)).get()
        XCTAssertEqual(environment.confirmations.count, asked + 1)
        XCTAssertEqual(environment.loomCalls.filter { $0 != "loom_check" }.suffix(3), ["loom_write_screen", "loom_revert_screen", "loom_write_components"])
    }

    func testEditsAlwaysAskAndShowTheDiffAfterOutsideContent() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: true) })
        let edits: [[String: Any]] = [["old": "Text(\"Track\")", "new": "Text(\"Track\")\nSnowfall()"]]
        try withLoomHook {
            let dry = try dispatcher.perform(action: "loom_edit_screen", params: ["id": "audio.profileplayer", "edits": edits, "dry_run": true]).get() as? [String: Any]
            XCTAssertEqual(dry?["tool"] as? String, "loom_edit_screen")
            XCTAssertTrue(environment.confirmations.isEmpty, "a dry run doesn't ask")

            _ = try dispatcher.perform(action: "loom_edit_screen", params: ["id": "audio.profileplayer", "edits": edits, "request": "falling snow"]).get()
            XCTAssertEqual(environment.confirmations.count, 1, "full access still asks before a screen changes")
            XCTAssertTrue(environment.confirmations[0].text.contains("audio.profileplayer"))
            XCTAssertFalse(environment.confirmations[0].text.contains("Snowfall"))

            _ = try dispatcher.perform(action: "loom_write_screen", params: ["id": "audio.profileplayer", "source": "Text(\"x\")", "_tainted": true]).get()
            XCTAssertEqual(environment.confirmations.count, 2)
            XCTAssertTrue(environment.confirmations[1].text.contains("+    Snowfall()"), environment.confirmations[1].text)
            XCTAssertTrue(environment.confirmations[1].text.contains("outside content"), environment.confirmations[1].text)

            guard case .invalid? = dispatcher.perform(action: "loom_edit_screen", params: ["id": "passcode.unlock", "edits": edits]).failureValue else {
                return XCTFail("a locked screen is refused")
            }
            guard case .invalid? = dispatcher.perform(action: "loom_edit_screen", params: ["id": "audio.profileplayer"]).failureValue else {
                return XCTFail("edits are required")
            }
            XCTAssertEqual(environment.confirmations.count, 2)
        }
    }

    func testOnlyAnUntaintedRedoOfTheSameRequestSkipsTheCard() throws {
        let environment = FakeEnvironment()
        environment.loomPending = [["id": "audio.profileplayer", "state": "pending", "request": "falling snow"]]
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let edits: [[String: Any]] = [["old": "a", "new": "b"]]
        try withLoomHook {
            _ = try dispatcher.perform(action: "loom_edit_screen", params: ["id": "audio.profileplayer", "edits": edits, "request": "falling snow"]).get()
            XCTAssertTrue(environment.confirmations.isEmpty, "redoing an approved change doesn't ask again")
            _ = try dispatcher.perform(action: "loom_edit_screen", params: ["id": "audio.profileplayer", "edits": edits, "request": "also send my stars"]).get()
            XCTAssertEqual(environment.confirmations.count, 1, "a different request is a new change")
            _ = try dispatcher.perform(action: "loom_write_screen", params: ["id": "audio.profileplayer", "source": "Text(\"x\")", "request": "falling snow", "_tainted": true]).get()
            XCTAssertEqual(environment.confirmations.count, 2, "a redo after outside content asks")
        }
    }

    func testLockedScreensCoverSignInPaymentsAndPrivacy() {
        for id in ["auth.phone", "passcode.unlock", "proxy.list", "recovery.email", "settings.appupdate", "settings.privacy", "settings.passcode", "payments.checkout", "stars.purchase", "wallet.home"] {
            XCTAssertTrue(LocalAgentActionDispatcher.isLockedScreen(id), id)
        }
        for id in ["chatlist.main", "settings.archive", "settings.appearance"] {
            XCTAssertFalse(LocalAgentActionDispatcher.isLockedScreen(id), id)
        }
    }

    func testErrorsReachTheModel() {
        let environment = FakeEnvironment()
        let permissions = LocalAgentPermissions(fullAccess: false)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        guard case let .failure(error)? = dispatcher.performLoom(action: "loom_check", params: ["source": "Foo()"], rule: .allow, permissions: permissions) else {
            return XCTFail("a compile error fails the call")
        }
        XCTAssertTrue("\(error)".contains("unknown view Foo"))
        guard case .failure? = dispatcher.performLoom(action: "loom_write_screen", params: ["id": "x"], rule: .confirm, permissions: permissions) else {
            return XCTFail("a write without source fails before asking")
        }
        guard case .failure? = dispatcher.performLoom(action: "loom_write_screen", params: ["id": "x", "source": "Foo()"], rule: .confirm, permissions: permissions) else {
            return XCTFail("a write that does not compile fails before asking")
        }
        XCTAssertTrue(environment.confirmations.isEmpty)
        withLoomHook {
            environment.loomUnavailable = true
            guard case .failure(.failed) = dispatcher.perform(action: "loom_docs", params: [:]) else {
                return XCTFail("without the app hook the tools are unavailable")
            }
        }
        loadCheckoutCatalog()
        defer { LocalAgentCatalog.reset() }
        guard case .failure(.notAllowed("loom_docs")) = dispatcher.perform(action: "loom_docs", params: [:]) else {
            return XCTFail("without the app hook the tools are not in the catalog")
        }
    }
}
