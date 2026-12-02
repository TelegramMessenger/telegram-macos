import AppKit
import LoomCore
@testable import LoomPlugins
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

extension StudioTestCase {
    static let agentQueries: [String: String] = [
        "quick tldr button on messages": "a button on messages that shows a TL;DR summary of the message",
        "кнопка быстрого ответа в чате": "a quick reply button in the chat",
        "кнопка замьютить чат на час": "a button that mutes the chat for an hour",
        "кнопка сохранить черновик ответа": "a button that saves a reply draft",
        "быстро создать опрос в чате": "quickly create a poll in the chat",
        "хочу видеть кто мне пишет по работе": "I want to see who writes to me about work",
        "да, сделай компактную панель чатов": "yes, make a compact panel with chats",
        "напоминай про непрочитанные от мамы": "remind me about unread messages from mom",
        "покажи статистику канала за неделю графиком": "show the channel statistics for the week as a chart",
        "кнопку перевести в сообщениях": "a translate button on messages",
        "виджет со звёздами": "a widget with my Stars",
        "покажи закреплённые в этом чате": "show the pinned messages in this chat",
        "сколько фото и файлов в чате": "how many photos and files are in the chat",
        "сделай саммари сообщения": "summarize a message",
        "виджет сколько непрочитанных сообщений": "a widget with the number of unread messages",
        "покажи избранное по тегам": "show saved messages by tags",
        "кто сейчас в сети из контактов": "which contacts are online now",
        "история пропущенных звонков": "missed call history",
        "помечай важные чаты": "label important chats",
        "уведомляй когда приходит реакция": "notify me when a reaction arrives",
        "команда /task чтобы записывать дела": "a /task command to write down to-dos",
        "страница настроек для списка ключевых слов": "a settings page for a list of keywords",
        "кто больше всего пишет в чате за неделю": "who writes the most in the chat this week",
        "покажи ссылки из этого чата": "show the links from this chat",
        "кто поставил реакции на сообщение": "who reacted to the message",
        "у кого сегодня сторис": "who posted stories today"
    ]

    func assertCapabilityMatches(
        _ result: [String: Any],
        anyOf needles: [String],
        forbidNone: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        ok(result, file: file, line: line)
        let matches = result["matches"] as? [[String: Any]] ?? []
        if forbidNone {
            XCTAssertFalse(matches.contains { $0["kind"] as? String == "none" }, "unexpected none match: \(matches)", file: file, line: line)
        }
        let haystack = matches.map { item -> String in
            let name = item["name"] as? String ?? ""
            let summary = item["summary"] as? String ?? ""
            let whereText = item["where"] as? String ?? ""
            return "\(name) \(summary) \(whereText)".lowercased()
        }
        let hit = needles.contains { needle in
            let lowered = needle.lowercased()
            return haystack.contains { $0.contains(lowered) }
        }
        XCTAssertTrue(hit, "expected one of \(needles) in \(matches)", file: file, line: line)
    }

    func assertUnavailableMatches(
        _ result: [String: Any],
        anyOf needles: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        ok(result, file: file, line: line)
        let matches = result["matches"] as? [[String: Any]] ?? []
        let haystack = matches.map { item -> String in
            let kind = item["kind"] as? String ?? ""
            let summary = item["summary"] as? String ?? ""
            return "\(kind) \(summary)".lowercased()
        }
        let signalsLimitation = haystack.contains {
            $0.hasPrefix("none ") || $0.contains("can't") || $0.contains("unavailable") || $0.contains("not available") || $0.contains("extension points") || $0.contains("appearance setting")
        }
        XCTAssertTrue(signalsLimitation, "expected limitation signal in \(matches)", file: file, line: line)
        let hit = needles.contains { needle in
            let lowered = needle.lowercased()
            return haystack.contains { $0.contains(lowered) }
        }
        XCTAssertTrue(hit, "expected one of \(needles) in \(matches)", file: file, line: line)
    }

    func manifestText(
        id: String,
        name: String,
        documents: [String: String] = ["main": "documents/main.loom"],
        permissions: [(String, String)],
        extensions: [[String: Any]],
        hosts: [String] = []
    ) -> String {
        let object: [String: Any] = [
            "format": 1,
            "id": id,
            "name": name,
            "version": "1.0.0",
            "author": "AI Assistant",
            "minimumEngineVersion": "1.0.0",
            "documents": documents,
            "permissions": permissions.flatMap { permission -> [[String: Any]] in
                let ids = permission.0 == "network" ? hosts.map { "network:" + $0 } : [permission.0]
                return ids.map { ["id": $0, "required": false, "reason": permission.1] }
            },
            "extensions": extensions
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    }

    func runStandardBuild(
        request: String,
        query: String? = nil,
        kind: String,
        name: String,
        explicitID: String? = nil,
        expectedCapability: [String],
        extraCapabilityCheck: [String]? = nil,
        permissions: [(String, String)],
        extensions: [[String: Any]],
        documents: [String: String] = ["main": "documents/main.loom"],
        files: [String: String],
        previewEntry: String? = nil,
        previewPayload: String? = nil,
        previewActions: [[String: Any]]? = nil,
        checkNight: Bool = false,
        expectedPreviewTexts: [String],
        summary: String,
        answerText: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> String {
        var newArgs: [String: Any] = ["kind": kind, "name": name]
        if let explicitID { newArgs["id"] = explicitID }
        let createdID: (Agent) -> String = { $0.result("addon_new")["id"] as? String ?? "assistant.missing" }
        var steps: [(Agent) -> Agent.Step?] = [
            call("addon_capabilities", ["query": query ?? Self.agentQueries[request] ?? request]),
            call("addon_new", newArgs),
            { agent in
                let id = createdID(agent)
                var merged = files
                merged["plugin.json"] = self.manifestText(id: id, name: name, documents: documents, permissions: permissions, extensions: extensions)
                return .call("addon_write", ["id": id, "files": merged])
            },
            { .call("addon_check", ["id": createdID($0)]) },
            { .call("addon_test", ["id": createdID($0)]) },
            { agent in
                var args: [String: Any] = ["id": createdID(agent)]
                if let previewEntry { args["entry"] = previewEntry }
                if let previewPayload { args["payload"] = previewPayload }
                if let previewActions { args["actions"] = previewActions }
                return .call("addon_preview", args)
            }
        ]
        if checkNight {
            steps.append { agent in
                var args: [String: Any] = ["id": createdID(agent), "theme": "night"]
                if let previewEntry { args["entry"] = previewEntry }
                if let previewPayload { args["payload"] = previewPayload }
                return .call("addon_preview", args)
            }
        }
        steps.append { .call("addon_apply", ["id": createdID($0), "summary": summary]) }
        steps.append(reply(answerText))
        let script = Script(steps)
        let answer = agent.run(request, script.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: expectedCapability, file: file, line: line)
        if let extraCapabilityCheck {
            assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: extraCapabilityCheck, file: file, line: line)
        }
        let id = createdID(agent)
        XCTAssertTrue(id.hasPrefix("assistant."), id, file: file, line: line)
        if explicitID == nil {
            XCTAssertNotEqual(id, "assistant.addon", "name \"\(name)\" collapsed to generic slug", file: file, line: line)
        }
        ok(agent.result("addon_check"), file: file, line: line)
        let tested = agent.result("addon_test")
        XCTAssertEqual(tested["passed"] as? Bool, true, "\(tested)", file: file, line: line)
        let preview = agent.result("addon_preview", 0)
        ok(preview, file: file, line: line)
        png(preview, file: file, line: line)
        let shown = texts(preview)
        for expected in expectedPreviewTexts {
            XCTAssertTrue(shown.contains { $0.contains(expected) }, "missing \"\(expected)\" in preview \(shown)", file: file, line: line)
        }
        if checkNight {
            let night = agent.result("addon_preview", 1)
            ok(night, file: file, line: line)
            png(night, file: file, line: line)
            XCTAssertEqual(night["theme"] as? String, "night", file: file, line: line)
        }
        let applied = agent.result("addon_apply")
        ok(applied, file: file, line: line)
        XCTAssertEqual(user.sheets.last?.permissions, permissions.map(\.0).sorted(), file: file, line: line)
        XCTAssertTrue(user.sheets.last?.detail.hasPrefix("Made by Dictator") == true, file: file, line: line)
        XCTAssertEqual(registry.record(id)?.manifest.author, "Dictator", file: file, line: line)
        XCTAssertEqual(studio.origin(of: id), "Made by Dictator · " + summary, file: file, line: line)
        assertPlainUserText(answer, file: file, line: line)
        return id
    }
}

final class RealLifeScenarioTests: StudioTestCase {
    func testR01WhoWritesToMeForWorkRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state chats = nil from telegram.chats.folderChats(folderId: 2, count: 30)

        VStack(spacing: 10, alignment: .leading) {
            Text(l10n("Title")).font(size: 18, weight: .semibold).id("title")
            let items = filter(chats.items ?? [], c => c.unreadCount > 0)
            if count(items) == 0 {
                Text(l10n("Empty")).font(size: 13).color(.secondary).id("empty")
            }
            List {
                for row in items key row.id {
                    HStack(spacing: 8) {
                        Text(row.title ?? "").font(size: 13).grow(1)
                        Text("\(row.unreadCount)").font(size: 12, weight: .semibold).color(.accent)
                    }.padding(8).fillWidth().id("row:\(row.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows unread work folder chats" {
            expectCall("telegram.chats.folderChats", args: [2, 30])
            expect(element("row:peer:2:42").exists)
            expect(element("row:peer:2:43").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.folderChats": {"value": {"items": [
            {"id": "peer:2:42", "peerId": "peer:2:42", "title": "Design Team", "unreadCount": 5, "isUnread": true, "isMuted": false},
            {"id": "peer:2:43", "peerId": "peer:2:43", "title": "Backend", "unreadCount": 2, "isUnread": true, "isMuted": false}
        ], "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
        """#
        let id = try runStandardBuild(
            request: "хочу видеть кто мне пишет по работе",
            query: "unread chats from the work folder",
            kind: "panel",
            name: "Рабочие чаты",
            expectedCapability: ["telegram.chats.folderChats", "telegram.chats.folders"],
            extraCapabilityCheck: ["floatingPanel", "panel"],
            permissions: [("chats.read", "Показывать непрочитанные чаты из рабочей папки.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Рабочие чаты"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Рабочие чаты"]
            ],
            files: [
                "documents/main.loom": source,
                "l10n/en.json": "{\"Title\": \"Work chats\", \"Empty\": \"No unread work messages\"}",
                "l10n/ru.json": "{\"Title\": \"Кто пишет по работе\", \"Empty\": \"По работе всё прочитано\"}",
                "tests/main.test.loom": test,
                "tests/main.mock.json": mock
            ],
            checkNight: true,
            expectedPreviewTexts: ["Design Team", "Backend"],
            summary: "Панель с непрочитанными рабочими чатами",
            answerText: "Готово: открыл панель «Рабочие чаты» в меню чата, она показывает непрочитанные из рабочей папки."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel", locale: Locale(identifier: "ru")))
        let live = presenter.liveTexts(id)
        XCTAssertTrue(live.contains("Кто пишет по работе"), "\(live)")
        XCTAssertTrue(live.contains("Design Team"), "\(live)")
    }

    func testR02MakeChatListSmallerBoundaryAndCompactAlternativeRU() throws {
        let probe = Script([
            call("addon_capabilities", ["query": "make the chat list smaller"]),
            call("addon_capabilities", ["topic": "screens"]),
            call("addon_list"),
            reply("Менять высоту строк в основном списке чатов напрямую нельзя, но могу сделать компактную панель со списком чатов рядом. Сделать?")
        ])
        let firstAnswer = agent.run("сделай поменьше список чатов", probe.next)
        assertUnavailableMatches(agent.result("addon_capabilities", 0), anyOf: ["extension points", "appearance setting", "chat list", "screen", "layout"])
        XCTAssertEqual(agent.result("addon_list")["screen_changes_available"] as? Bool, false)
        XCTAssertTrue(user.sheets.isEmpty)
        XCTAssertTrue(user.confirmations.isEmpty)
        assertPlainUserText(firstAnswer)

        let source = #"""
        import telegram

        state context = [:]
        state chats = nil from telegram.chats.list(folder: "root", count: 30)

        VStack(spacing: 4, alignment: .leading) {
            Text("Компактные чаты").font(size: 14, weight: .semibold).id("title")
            List {
                for row in chats.items ?? [] key row.id {
                    HStack(spacing: 6) {
                        Text(row.title ?? "").font(size: 12).lineLimit(1).grow(1)
                        if row.unreadCount > 0 {
                            Text("\(row.unreadCount)").font(size: 11, weight: .semibold).color(.accent)
                        }
                    }.padding(4).fillWidth().id("row:\(row.id)")
                }
            }.grow(1)
        }.padding(10).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "renders compact chat list" {
            expect(element("title").text == "Компактные чаты")
            expect(element("row:peer:2:42").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.list": {"value": {"items": [
            {"id": "peer:2:42", "peerId": "peer:2:42", "title": "Design Team", "unreadCount": 5, "isUnread": true, "isMuted": false}
        ], "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
        """#
        let id = try runStandardBuild(
            request: "да, сделай компактную панель чатов",
            kind: "panel",
            name: "Компактные чаты",
            expectedCapability: ["floatingPanel", "panel"],
            permissions: [("chats.read", "Показать компактный список ваших чатов.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Компактные чаты"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Компактные чаты"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Компактные чаты", "Design Team"],
            summary: "Компактная панель со списком чатов",
            answerText: "Сделал компактную панель «Компактные чаты» — откройте её через меню любого чата."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Design Team"))
    }

    func testR03RemindAboutUnreadFromMomRU() throws {
        let timerSource = #"""
        import telegram
        import plugin

        state context = [:]
        state unread = nil from telegram.chats.peerUnread(peerId: "peer:0:8")
        state notified = false

        on invoke(input) {}

        on change(name) {
            if name == "unread" && (unread.unreadCount ?? 0) > 0 && !notified {
                notified = true
                plugin.notify("Непрочитанные от мамы: \(unread.unreadCount)")
            }
        }

        Text("")
        """#
        let panelSource = #"""
        import telegram

        state context = [:]
        state peer = nil from telegram.profile.peer(id: "peer:0:8")
        state unread = nil from telegram.chats.peerUnread(peerId: "peer:0:8")

        VStack(spacing: 8, alignment: .leading) {
            Text("Напоминание про маму").font(size: 18, weight: .semibold).id("title")
            Text(peer.title ?? "Mom").font(size: 14).id("peer")
            Text("Непрочитано: \(unread.unreadCount ?? 0)").font(size: 13).color(.secondary).id("count")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let timerTest = #"""
        test "notifies when mom has unread messages" {
            expectCall("plugin.notify", args: ["Непрочитанные от мамы: 2"])
        }
        test "stays quiet when read" {
            scenario("quiet")
            expectCall("plugin.notify", count: 0)
        }
        """#
        let timerMock = #"""
        {"libraries": {"telegram.chats.peerUnread": {"value": {"peerId": "peer:0:8", "unreadCount": 2, "isUnread": true, "isMuted": false}}},
         "scenarios": {"quiet": {"libraries": {"telegram.chats.peerUnread": {"value": {"peerId": "peer:0:8", "unreadCount": 0, "isUnread": false, "isMuted": false}}}}}}
        """#
        let panelTest = #"""
        test "shows mom status" {
            expect(element("peer").text == "Mom")
            expect(element("count").text == "Непрочитано: 2")
        }
        """#
        let panelMock = #"""
        {"libraries": {
            "telegram.profile.peer": {"value": {"id": "peer:0:8", "kind": "user", "title": "Mom"}},
            "telegram.chats.peerUnread": {"value": {"peerId": "peer:0:8", "unreadCount": 2, "isUnread": true, "isMuted": false}}
        }}
        """#
        let id = try runStandardBuild(
            request: "напоминай про непрочитанные от мамы",
            kind: "automation",
            name: "Напоминание про маму",
            expectedCapability: ["timer", "automation"],
            extraCapabilityCheck: ["telegram.chats.peerUnread", "telegram.chats.unreadPeerIds", "unread"],
            permissions: [
                ("chats.read", "Проверять непрочитанные сообщения от мамы."),
                ("profile.read", "Показывать имя контакта на карточке статуса."),
                ("notifications", "Напоминать, когда есть непрочитанные от мамы.")
            ],
            extensions: [
                ["point": "timer", "id": "timer", "document": "main", "title": "Напоминание про маму", "interval": 1800],
                ["point": "floatingPanel", "id": "status", "document": "status", "title": "Напоминание про маму"]
            ],
            documents: ["main": "documents/main.loom", "status": "documents/status.loom"],
            files: [
                "documents/main.loom": timerSource,
                "documents/status.loom": panelSource,
                "tests/main.test.loom": timerTest,
                "tests/main.mock.json": timerMock,
                "tests/status.test.loom": panelTest,
                "tests/status.mock.json": panelMock
            ],
            previewEntry: "status",
            expectedPreviewTexts: ["Напоминание про маму", "Mom"],
            summary: "Напоминание каждые 30 минут о непрочитанных от мамы",
            answerText: "Настроил напоминание: каждые полчаса буду проверять чат с мамой и присылать уведомление, если есть непрочитанные."
        )
        fixtureBackend.overrides["telegram.chats.peerUnread"] = .record([
            "peerId": .string("peer:0:8"), "unreadCount": .int(2), "isMarkedUnread": .bool(false),
            "isUnread": .bool(true), "isMuted": .bool(false), "unreadMentions": .int(0), "unreadReactions": .int(0), "unreadPollVotes": .int(0)
        ])
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first { $0.pluginID == id })
        runtime.runBackground(item, context: .timer)
        XCTAssertTrue(waitUntil { !notices.isEmpty })
        XCTAssertEqual(notices, ["Непрочитанные от мамы: 2"])
    }

    func testR04ChannelWeeklyStatsChartRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state access = nil from telegram.stats.canView(peerId: context.peerId)
        state stats = nil from telegram.stats.channel(peerId: context.peerId)

        VStack(spacing: 10, alignment: .leading) {
            Text("Статистика канала за неделю").font(size: 18, weight: .semibold).id("title")
            if access != nil && access.canViewStats == false {
                Text("Нет прав на статистику канала").font(size: 13).color(.secondary).id("denied")
            } else {
                Text("Подписчики: \(round(stats.followers.current ?? 0))").font(size: 13).id("followers")
                let posts = slice(stats.postInteractions ?? [], 0, 7)
                let top = max(1, first(sortBy(posts, p => 0 - (p.views ?? 0))).views ?? 1)
                for post in posts key post.id {
                    HStack(spacing: 8) {
                        Text(post.id).font(size: 11).lineLimit(1).frame(width: 80)
                        Rectangle().frame(width: 10 + 160 * (post.views ?? 0) / top, height: 14).background(.accent).cornerRadius(3)
                        Text("\(post.views ?? 0)").font(size: 12).color(.secondary)
                    }.id("bar:\(post.id)")
                }
            }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "draws weekly channel chart" {
            expectCall("telegram.stats.canView", args: ["peer:2:42"])
            expectCall("telegram.stats.channel", args: ["peer:2:42"])
            expect(element("followers").text == "Подписчики: 48200")
            expect(element("bar:message:2:42:0:1").exists)
        }
        """#
        let mock = #"""
        {"libraries": {
            "telegram.stats.canView": {"value": {"peerId": "peer:2:42", "canViewStats": true, "isChannel": true}},
            "telegram.stats.channel": {"value": {
                "followers": {"current": 48200, "previous": 46100},
                "postInteractions": [
                    {"id": "message:2:42:0:1", "views": 14200, "forwards": 310, "reactions": 920},
                    {"id": "message:2:42:0:2", "views": 23800, "forwards": 790, "reactions": 1820}
                ]
            }}
        }}
        """#
        let id = try runStandardBuild(
            request: "покажи статистику канала за неделю графиком",
            kind: "chart",
            name: "Статистика канала",
            expectedCapability: ["telegram.stats.channel", "stats.read"],
            extraCapabilityCheck: ["chart"],
            permissions: [
                ("chats.read", "Определить канал, для которого открыт график."),
                ("stats.read", "Читать статистику канала для построения графика.")
            ],
            extensions: [
                ["point": "floatingPanel", "id": "chart", "document": "main", "title": "Статистика канала"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Статистика канала"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            checkNight: true,
            expectedPreviewTexts: ["Статистика канала за неделю", "48200"],
            summary: "График статистики канала за неделю",
            answerText: "Готово: откройте меню канала и выберите «Статистика канала», чтобы увидеть график просмотров и подписчиков за неделю."
        )
        XCTAssertNotNil(presenter.open(id, entry: "chart"))
        XCTAssertTrue(presenter.liveTexts(id).contains { $0.contains("48200") })
    }

    func testR05TranslateButtonInMessagesRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state translated = nil from telegram.messages.translate(messageId: context.messageId, toLang: "ru", tone: "neutral")

        VStack(spacing: 12, alignment: .leading) {
            Text("Перевод").font(size: 18, weight: .semibold).id("title")
            Text(translated.originalText ?? "").font(size: 12).color(.secondary).id("original")
            Text(translated.translatedText ?? "Перевод недоступен").font(size: 14).padding(10).fillWidth().background(.surface).cornerRadius(8).id("translated")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "translates chosen message into Russian" {
            expectCall("telegram.messages.translate", args: ["message:2:42:0:7", "ru", "neutral"])
            expect(element("translated").text == "Привет! Готово к проверке")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.translate": {"value": {
            "messageId": "message:2:42:0:7", "toLang": "ru", "tone": "neutral",
            "originalText": "Bonjour ! Ready for review", "translatedText": "Привет! Готово к проверке",
            "cached": false, "available": true
        }}}}
        """#
        let id = try runStandardBuild(
            request: "кнопку перевести в сообщениях",
            kind: "menu_action",
            name: "Перевести",
            expectedCapability: ["telegram.messages.translate"],
            extraCapabilityCheck: ["messageMenu", "menu_action"],
            permissions: [("messages.read", "Прочитать и перевести выбранное сообщение.")],
            extensions: [["point": "messageMenu", "id": "translate", "document": "main", "title": "Перевести"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Перевод", "ru"],
            summary: "Кнопка перевода в контекстном меню сообщения",
            answerText: "Добавил кнопку «Перевести» в меню любого сообщения."
        )
        let message = LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7)
        XCTAssertEqual(runtime.contributions(.messageMenu(message)).first { $0.pluginID == id }?.title, "Перевести")
        XCTAssertNotNil(presenter.open(id, entry: "translate"))
    }

    func testR06StarsWidgetRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state balance = nil from telegram.stars.balance()

        VStack(spacing: 6, alignment: .leading) {
            Text("Звёзды").font(size: 13).color(.secondary).id("title")
            Text(balance.amount ?? "—").font(size: 32, weight: .bold).id("amount")
            Text("Баланс Telegram Stars").font(size: 11).color(.secondary)
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let test = #"""
        test "shows stars balance" {
            expectCall("telegram.stars.balance", args: [])
            expect(element("amount").text == "125")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.stars.balance": {"value": {"amount": "125", "nanos": 0, "isPending": false, "isLoading": false}}}}
        """#
        let id = try runStandardBuild(
            request: "виджет со звёздами",
            kind: "widget",
            name: "Звёзды",
            expectedCapability: ["telegram.stars.balance", "stars.read"],
            extraCapabilityCheck: ["widget"],
            permissions: [("stars.read", "Показывать ваш баланс Звёзд на виджете.")],
            extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Звёзды"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            checkNight: true,
            expectedPreviewTexts: ["Звёзды", "125"],
            summary: "Виджет с балансом Звёзд",
            answerText: "Добавил виджет «Звёзды» в карусель — там отображается ваш текущий баланс."
        )
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("125"))
    }

    func testR07RemoveThisPanelFollowUpRU() throws {
        let id = "assistant.work-panel"
        let setup = Script([
            call("addon_new", ["kind": "panel", "name": "Рабочая панель", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Рабочая панель"]),
            reply("Готово.")
        ])
        agent.run("панель непрочитанных", setup.next)
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertFalse(presenter.liveTexts(id).isEmpty)

        let followUp = Script([
            call("addon_capabilities", ["query": "remove this panel"]),
            call("addon_list"),
            call("addon_remove", ["id": id]),
            reply("Убрал панель «Рабочая панель». Если понадобится, её можно вернуть.")
        ])
        let answer = agent.run("убери эту панель", followUp.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["addon_remove", "addon_set_enabled"])
        ok(agent.result("addon_remove"))
        XCTAssertNil(registry.record(id))
        XCTAssertEqual(user.confirmations.last, "Remove Рабочая панель?")
        XCTAssertTrue(presenter.liveTexts(id).isEmpty)
        XCTAssertEqual(studio.items.first { $0.id == id }?.removed, true)
        assertPlainUserText(answer)
    }

    func testR08UndoRevertFollowUpRU() throws {
        let id = "assistant.unread-ru-undo"
        let v1 = #"""
        import telegram
        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")
        VStack(spacing: 6, alignment: .leading) {
            Text("Счётчик v1").font(size: 13).id("title")
            Text("\(count(unread ?? []))").font(size: 30, weight: .bold).id("value")
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let v2 = #"""
        import telegram
        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")
        VStack(spacing: 6, alignment: .leading) {
            Text("Счётчик v2").font(size: 13).id("title")
            Text("\(count(unread ?? []))").font(size: 30, weight: .bold).id("value")
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let testV1 = "test \"v1\" { expect(element(\"title\").text == \"Счётчик v1\") }"
        let testV2 = "test \"v2\" { expect(element(\"title\").text == \"Счётчик v2\") }"
        let setup = Script([
            call("addon_new", ["kind": "widget", "name": "Счётчик", "id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": v1, "tests/main.test.loom": testV1]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Первая версия"]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": v2, "tests/main.test.loom": testV2]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Вторая версия"]),
            reply("Обновил.")
        ])
        agent.run("обнови виджет", setup.next)
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("Счётчик v2"))

        let undo = Script([
            call("addon_capabilities", ["query": "put it back the way it was"]),
            call("addon_list"),
            call("addon_history", ["id": id]),
            call("addon_rollback", ["id": id]),
            reply("Вернул предыдущую версию виджета «Счётчик».")
        ])
        let answer = agent.run("верни как было", undo.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["addon_rollback", "addon_history"])
        let rolled = agent.result("addon_rollback")
        ok(rolled)
        XCTAssertEqual(rolled["restored"] as? String, "1.0.0")
        XCTAssertEqual(rolled["version"] as? String, "1.0.2")
        XCTAssertTrue(presenter.liveTexts(id).contains("Счётчик v1"), "\(presenter.liveTexts(id))")
        assertPlainUserText(answer)
    }

    func testR09MakeItDarkerFollowUpRU() throws {
        let id = "assistant.panel-dark"
        let setup = Script([
            call("addon_new", ["kind": "panel", "name": "Обзор", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Светлая панель обзора"]),
            reply("Готово.")
        ])
        agent.run("сделай панель обзора", setup.next)
        XCTAssertNotNil(presenter.open(id, entry: "panel"))

        let darker = #"""
        import telegram

        state context = [:]
        state chats = nil from telegram.chats.list(folder: "root", count: 30)
        state rows = []

        on change(name) {
            if name == "chats" { rows = filter(chats.items ?? [], c => c.unreadCount > 0) }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Обзор (тёмный)").font(size: 20, weight: .semibold).color("#E5E7EB").id("title")
            if count(rows) == 0 {
                Text("Нет непрочитанных").font(size: 13).color("#9CA3AF").id("empty")
            }
            ScrollView {
                VStack(spacing: 6, alignment: .leading) {
                    for row in rows key row.id {
                        HStack(spacing: 8) {
                            Text(row.title ?? "Chat").font(size: 13).color("#F3F4F6").lineLimit(1).grow(1)
                            Text("\(row.unreadCount)").font(size: 12, weight: .semibold).color("#60A5FA")
                        }.padding(8).fillWidth().background("#181C24").cornerRadius(8).id("row:\(row.id)")
                    }
                }.fillWidth()
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background("#0E1117")
        """#
        let darkerTest = #"""
        test "renders darker panel" {
            expect(element("title").text == "Обзор (тёмный)")
            expect(element("row:peer:2:42").exists)
        }
        """#
        let followUp = Script([
            call("addon_capabilities", ["query": "make it darker"]),
            call("addon_list"),
            call("addon_read", ["id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": darker, "tests/main.test.loom": darkerTest]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "theme": "night"]),
            call("addon_apply", ["id": id, "summary": "Более тёмная палитра панели"]),
            reply("Сделал панель «Обзор» темнее и обновил её сразу на экране.")
        ])
        let answer = agent.run("сделай темнее", followUp.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["night", "dark", "theme", "background"])
        ok(agent.result("addon_check"))
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertEqual(preview["theme"] as? String, "night")
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["open_views_reloaded"] as? Int, 1)
        XCTAssertTrue(presenter.liveTexts(id).contains("Обзор (тёмный)"))
        assertPlainUserText(answer)
    }

    func testR10MovePanelToRightSideFollowUpRU() throws {
        let id = "assistant.movable-panel"
        let setup = Script([
            call("addon_new", ["kind": "panel", "name": "Сводка", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Плавающая панель сводки"]),
            reply("Готово.")
        ])
        agent.run("сделай панель сводки", setup.next)
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        XCTAssertTrue(runtime.contributions(.floatingPanel(peer)).contains { $0.pluginID == id })
        XCTAssertFalse(runtime.contributions(.sidePanel(peer)).contains { $0.pluginID == id })

        let sideManifest = manifestText(
            id: id, name: "Сводка",
            permissions: [("chats.read", "Показывать чаты с непрочитанными сообщениями.")],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Сводка"]]
        )
        let followUp = Script([
            call("addon_capabilities", ["query": "can it be on the right?"]),
            call("addon_list"),
            call("addon_read", ["id": id]),
            call("addon_write", ["id": id, "files": ["plugin.json": sideManifest]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "entry": "side"]),
            call("addon_apply", ["id": id, "summary": "Перенёс панель на правый край чата"]),
            reply("Готово: теперь «Сводка» открывается справа рядом с чатом.")
        ])
        let answer = agent.run("а можно справа?", followUp.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["sidePanel", "side_panel"])
        ok(agent.result("addon_check"))
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        png(agent.result("addon_preview"))
        ok(agent.result("addon_apply"))
        XCTAssertTrue(runtime.contributions(.sidePanel(peer)).contains { $0.pluginID == id })
        XCTAssertFalse(runtime.contributions(.floatingPanel(peer)).contains { $0.pluginID == id })
        XCTAssertNotNil(presenter.open(id, entry: "side"))
        assertPlainUserText(answer)
    }

    func testR11PinnedMessagesInChatRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state pinned = nil from telegram.messages.pinned(peerId: context.peerId, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Закреплённые").font(size: 18, weight: .semibold).id("title")
            List {
                for item in pinned.items ?? [] key item.id {
                    Text(item.text).font(size: 13).padding(8).fillWidth().id("pin:\(item.id)")
                }
            }.grow(1)
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists pinned messages" {
            expectCall("telegram.messages.pinned", args: ["peer:2:42", 20])
            expect(element("pin:message:2:42:0:7").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.pinned": {"value": {"items": [
            {"id": "message:2:42:0:7", "peerId": "peer:2:42", "text": "Release checklist", "timestamp": 1795212000, "isIncoming": true}
        ], "hasEarlier": false, "hasLater": false}}}}
        """#
        let id = try runStandardBuild(
            request: "покажи закреплённые в этом чате",
            kind: "side_panel",
            name: "Закреплённые",
            expectedCapability: ["telegram.messages.pinned"],
            permissions: [("messages.read", "Показывать закреплённые сообщения этого чата.")],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Закреплённые"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Закреплённые", "Bonjour ! Ready for review"],
            summary: "Боковая панель с закреплёнными сообщениями чата",
            answerText: "Добавил панель «Закреплённые» справа от чата — откройте её из меню чата."
        )
        XCTAssertNotNil(presenter.open(id, entry: "side"))
    }

    func testR12MediaCountsHeaderButtonRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state counts = nil from telegram.messages.mediaCounts(peerId: context.peerId)

        VStack(spacing: 10, alignment: .leading) {
            Text("Медиа в чате").font(size: 18, weight: .semibold).id("title")
            Text("Фото: \(counts.photos ?? 0)").font(size: 13).id("photos")
            Text("Файлы: \(counts.files ?? 0)").font(size: 13).id("files")
            Text("Ссылки: \(counts.links ?? 0)").font(size: 13).id("links")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "counts photos and files" {
            expectCall("telegram.messages.mediaCounts", args: ["peer:2:42"])
            expect(element("photos").text == "Фото: 42")
            expect(element("files").text == "Файлы: 18")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.mediaCounts": {"value": {"photos": 42, "files": 18, "links": 27}}}}
        """#
        let id = try runStandardBuild(
            request: "сколько фото и файлов в чате",
            kind: "header_button",
            name: "Медиа",
            expectedCapability: ["telegram.messages.mediaCounts", "telegram.messages.media"],
            permissions: [("messages.read", "Посчитать количество фото и файлов в чате.")],
            extensions: [
                ["point": "chatHeader", "id": "header", "document": "main", "title": "Медиа"],
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Медиа"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewEntry: "panel",
            expectedPreviewTexts: ["Фото: 42", "Файлы: 18"],
            summary: "Кнопка в шапке чата со счётчиком фото и файлов",
            answerText: "Добавил кнопку «Медиа» в шапку чата — она показывает число фото, файлов и ссылок."
        )
        XCTAssertEqual(runtime.contributions(.chatHeader(LoomPluginPeer(namespace: 2, id: 42))).first { $0.pluginID == id }?.title, "Медиа")
    }

    func testR13SummarizeMessageButtonRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state summary = nil from telegram.messages.summarize(messageId: context.messageId, toLang: "ru")

        VStack(spacing: 10, alignment: .leading) {
            Text("Кратко").font(size: 18, weight: .semibold).id("title")
            Text(summary.summaryText ?? "Не удалось сократить").font(size: 13).padding(10).fillWidth().background(.surface).cornerRadius(8).id("summary")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "summarizes the chosen message" {
            expectCall("telegram.messages.summarize", args: ["message:2:42:0:7", "ru"])
            expect(element("summary").text == "Короткая выжимка сообщения")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.summarize": {"value": {
            "messageId": "message:2:42:0:7", "toLang": "ru", "summaryText": "Короткая выжимка сообщения", "available": true
        }}}}
        """#
        let id = try runStandardBuild(
            request: "сделай саммари сообщения",
            kind: "menu_action",
            name: "Кратко",
            expectedCapability: ["telegram.messages.summarize"],
            extraCapabilityCheck: ["messageMenu", "menu_action"],
            permissions: [("messages.read", "Сделать краткую выжимку выбранного сообщения.")],
            extensions: [["point": "messageMenu", "id": "summarize", "document": "main", "title": "Кратко"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Кратко", "Ready for review"],
            summary: "Кнопка краткого пересказа в меню сообщения",
            answerText: "Добавил пункт «Кратко» в меню любого сообщения."
        )
        let msg = LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7)
        XCTAssertEqual(runtime.contributions(.messageMenu(msg)).first { $0.pluginID == id }?.title, "Кратко")
    }

    func testR14UnreadSummaryWidgetRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state summary = nil from telegram.chats.unreadSummary()

        VStack(spacing: 6, alignment: .leading) {
            Text("Непрочитано").font(size: 13).color(.secondary).id("title")
            Text("\(summary.unreadMessages ?? 0)").font(size: 34, weight: .bold).id("messages")
            Text("в \(summary.unreadChats ?? 0) чатах").font(size: 12).color(.secondary).id("chats")
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let test = #"""
        test "shows unread messages and chats" {
            expectCall("telegram.chats.unreadSummary", args: [])
            expect(element("messages").text == "20")
            expect(element("chats").text == "в 4 чатах")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.unreadSummary": {"value": {"unreadMessages": 20, "unreadChats": 4, "totalUnreadMessages": 20, "totalUnreadChats": 4}}}}
        """#
        let id = try runStandardBuild(
            request: "виджет сколько непрочитанных сообщений",
            kind: "widget",
            name: "Счётчик непрочитанных",
            expectedCapability: ["telegram.chats.unreadSummary", "telegram.chats.unreadPeerIds"],
            extraCapabilityCheck: ["widget"],
            permissions: [("chats.read", "Считать количество непрочитанных сообщений и чатов.")],
            extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Непрочитано"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Непрочитано", "20", "в 4 чатах"],
            summary: "Виджет с числом непрочитанных сообщений и чатов",
            answerText: "Добавил виджет «Непрочитано» в карусель — он показывает число непрочитанных сообщений и чатов."
        )
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("20"))
    }

    func testR15SavedMessagesByTagsRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state tags = [] from telegram.savedMessages.tags()
        state saved = nil from telegram.savedMessages.messages(tag: nil, count: 20)

        VStack(spacing: 10, alignment: .leading) {
            Text("Избранное по тегам").font(size: 18, weight: .semibold).id("title")
            HStack(spacing: 6) {
                for tag in slice(tags ?? [], 0, 5) key tag.title {
                    Text("\(tag.title ?? "") (\(tag.count ?? 0))").font(size: 12).padding(6).background(.surface).cornerRadius(6).id("tag:\(tag.title ?? "")")
                }
            }
            List {
                for note in saved.items ?? [] key note.id {
                    Text(note.text).font(size: 13).padding(8).fillWidth().id("note:\(note.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows saved tags and notes" {
            expectCall("telegram.savedMessages.tags", args: [])
            expect(element("tag:Important").exists)
            expect(element("note:message:0:1:0:81").exists)
        }
        """#
        let mock = #"""
        {"libraries": {
            "telegram.savedMessages.tags": {"value": [{"title": "Important", "count": 14}]},
            "telegram.savedMessages.messages": {"value": {"items": [{"id": "message:0:1:0:81", "peerId": "peer:0:1", "text": "Release checklist", "timestamp": 1795212000, "isIncoming": false}], "hasEarlier": false}}
        }}
        """#
        let id = try runStandardBuild(
            request: "покажи избранное по тегам",
            kind: "panel",
            name: "Избранное по тегам",
            expectedCapability: ["telegram.savedMessages.tags", "telegram.savedMessages.messages"],
            permissions: [("messages.read", "Показывать заметки и теги из Избранного.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Избранное по тегам"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Избранное по тегам"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Избранное по тегам", "Important (14)"],
            summary: "Панель с тегами и заметками из Избранного",
            answerText: "Готово: открывайте «Избранное по тегам» из меню чата."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR16WhoIsOnlineFromContactsRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state contacts = [] from telegram.contacts.withPresence()

        VStack(spacing: 10, alignment: .leading) {
            Text("Сейчас в сети").font(size: 18, weight: .semibold).id("title")
            let online = filter(contacts ?? [], c => c.presence.isOnline == true)
            if count(online) == 0 {
                Text("Никого нет в сети").font(size: 13).color(.secondary).id("empty")
            }
            List {
                for item in online key item.peer.id {
                    Text(item.peer.title ?? "").font(size: 13).padding(8).fillWidth().id("online:\(item.peer.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "filters online contacts" {
            expectCall("telegram.contacts.withPresence", args: [])
            expect(element("online:peer:0:7").exists)
            expect(!element("online:peer:0:8").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.contacts.withPresence": {"value": [
            {"peer": {"id": "peer:0:7", "kind": "user", "title": "Anna"}, "presence": {"status": "online", "isOnline": true}},
            {"peer": {"id": "peer:0:8", "kind": "user", "title": "Mom"}, "presence": {"status": "recently", "isOnline": false}}
        ]}}}
        """#
        let id = try runStandardBuild(
            request: "кто сейчас в сети из контактов",
            kind: "panel",
            name: "Кто в сети",
            expectedCapability: ["telegram.contacts.withPresence", "contacts.read"],
            permissions: [("contacts.read", "Показывать, кто из контактов сейчас онлайн.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Кто в сети"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Кто в сети"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Сейчас в сети", "Anna"],
            summary: "Панель с контактами в сети",
            answerText: "Добавил панель «Кто в сети» в меню чата — она показывает контакты онлайн."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Anna"))
    }

    func testR17MissedCallsHistoryRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state calls = nil from telegram.calls.history(scope: "missed", count: 20)

        VStack(spacing: 10, alignment: .leading) {
            Text("Пропущенные звонки").font(size: 18, weight: .semibold).id("title")
            List {
                for call in calls.items ?? [] key call.id {
                    HStack(spacing: 8) {
                        Text(call.peer.title ?? "").font(size: 13).grow(1)
                        Text(call.discardReason ?? "").font(size: 12).color(.secondary)
                    }.padding(8).fillWidth().id("call:\(call.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists missed calls" {
            expectCall("telegram.calls.history", args: ["missed", 20])
            expect(element("call:message:0:7:0:4").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.calls.history": {"value": {"items": [
            {"id": "message:0:7:0:4", "peerId": "peer:0:7", "peer": {"id": "peer:0:7", "title": "Anna"}, "discardReason": "missed", "isIncoming": true, "isVideo": false, "count": 1}
        ], "hasEarlier": false}}}}
        """#
        let id = try runStandardBuild(
            request: "история пропущенных звонков",
            kind: "panel",
            name: "Пропущенные звонки",
            expectedCapability: ["telegram.calls.history", "calls.read"],
            permissions: [("calls.read", "Показывать список пропущенных звонков.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Пропущенные звонки"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Пропущенные звонки"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Пропущенные звонки", "Anna"],
            summary: "Панель с историей пропущенных звонков",
            answerText: "Готово: панель «Пропущенные звонки» доступна из меню любого чата."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR18TagImportantChatsBadgeRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state peer = nil from telegram.profile.peer(id: context.peerId)

        VStack(spacing: 8, alignment: .leading) {
            Text("Важный").font(size: 16, weight: .semibold).id("title")
            Text(peer.title ?? "Откройте из чата").font(size: 13).id("chat")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows badged chat title" {
            expect(element("chat").text == "Design Team")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.profile.peer": {"value": {"id": "peer:2:42", "kind": "group", "title": "Design Team"}}}}
        """#
        let id = try runStandardBuild(
            request: "помечай важные чаты",
            kind: "chat_badge",
            name: "Важный",
            expectedCapability: ["chatListBadge", "chat_badge"],
            permissions: [
                ("chats.read", "Определять чат, на котором открыта метка."),
                ("profile.read", "Показывать название отмеченного чата.")
            ],
            extensions: [["point": "chatListBadge", "id": "badge", "document": "main", "title": "Важный"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Важный", "Design Team"],
            summary: "Метка «Важный» на чатах",
            answerText: "Добавил метку «Важный» в списке чатов."
        )
        XCTAssertEqual(runtime.contributions(.chatListBadge(LoomPluginPeer(namespace: 2, id: 42))).first { $0.pluginID == id }?.title, "Важный")
    }

    func testR19ReactionWatcherRU() throws {
        let bgSource = #"""
        import store
        import plugin

        state context = [:]

        on invoke(input) {
            let n = (store.get("count") ?? 0) + 1
            store.set("count", n)
            plugin.notify("Новая реакция (#\(n))")
        }

        Text("")
        """#
        let panelSource = #"""
        import store

        state context = [:]
        state total = 0 from store.watch("count", 0)

        VStack(spacing: 8, alignment: .leading) {
            Text("Реакции").font(size: 18, weight: .semibold).id("title")
            Text("Получено: \(total)").font(size: 14).id("total")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let bgTest = #"""
        test "notifies on incoming reaction" {
            expectCall("store.set", args: ["count", 1])
            expectCall("plugin.notify", args: ["Новая реакция (#1)"])
        }
        """#
        let panelTest = #"""
        test "shows reaction counter" {
            expect(element("total").text == "Получено: 0")
        }
        """#
        let id = try runStandardBuild(
            request: "уведомляй когда приходит реакция",
            kind: "watcher",
            name: "Реакции",
            expectedCapability: ["reaction"],
            extraCapabilityCheck: ["notifications", "messages.read"],
            permissions: [
                ("messages.read", "Отслеживать новые реакции на сообщения."),
                ("store", "Считать полученные реакции."),
                ("notifications", "Показывать уведомление при новой реакции.")
            ],
            extensions: [
                ["point": "reaction", "id": "watch", "document": "main", "title": "Реакции"],
                ["point": "floatingPanel", "id": "panel", "document": "panel", "title": "Реакции"]
            ],
            documents: ["main": "documents/main.loom", "panel": "documents/panel.loom"],
            files: [
                "documents/main.loom": bgSource,
                "documents/panel.loom": panelSource,
                "tests/main.test.loom": bgTest,
                "tests/panel.test.loom": panelTest
            ],
            previewEntry: "panel",
            expectedPreviewTexts: ["Реакции", "Получено: 0"],
            summary: "Уведомление при новых реакциях на сообщения",
            answerText: "Включил уведомления о новых реакциях и добавил карточку со счётчиком."
        )
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        let chat = LoomPluginPeer(namespace: 2, id: 42)
        let msg = LoomPluginMessage(peer: chat, namespace: 0, id: 7)
        runtime.dispatchEvent(StudioFixtureBackend.event(.reaction, chat: chat, message: msg))
        XCTAssertTrue(waitUntil { !notices.isEmpty })
        XCTAssertEqual(notices, ["Новая реакция (#1)"])
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR20SlashCommandTasksRU() throws {
        let source = #"""
        import store

        state context = [:]
        state last = "" from store.watch("last", "")

        on invoke(input) {
            if (input.arguments ?? "") != "" { store.set("last", input.arguments) }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Задачи").font(size: 18, weight: .semibold).id("title")
            Text(context.arguments ?? last).font(size: 13).id("task")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "saves task from command" {
            expectCall("store.set", args: ["last", "позвонить клиенту"])
            expect(element("task").text == "позвонить клиенту")
        }
        """#
        let mock = #"""
        {"state": {"context": {"point": "command", "name": "task", "arguments": "позвонить клиенту", "peerId": "peer:2:42"}}}
        """#
        let id = try runStandardBuild(
            request: "команда /task чтобы записывать дела",
            kind: "command",
            name: "Задачи",
            expectedCapability: ["command"],
            extraCapabilityCheck: ["store"],
            permissions: [("store", "Сохранять записанные дела.")],
            extensions: [["point": "command", "id": "command", "document": "main", "title": "Задачи", "trigger": "task"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewPayload: "позвонить клиенту",
            expectedPreviewTexts: ["Задачи", "позвонить клиенту"],
            summary: "Команда /task для сохранения дел",
            answerText: "Готово: напишите /task и текст дела в любом чате, чтобы сохранить его."
        )
        let (item, context) = try XCTUnwrap(runtime.command("/task отправить отчёт", peer: LoomPluginPeer(namespace: 2, id: 42)))
        XCTAssertEqual(item.pluginID, id)
        XCTAssertNotNil(presenter.present(item, context: context))
        XCTAssertTrue(presenter.liveTexts(id).contains("отправить отчёт"))
    }

    func testR21SettingsPageForKeywordsRU() throws {
        let source = #"""
        import store

        state context = [:]
        state saved = "" from store.watch("keywords", "")
        state draft = ""
        state feedback = ""

        on change(name) {
            if name == "saved" { draft = saved ?? "" }
        }
        on save() {
            store.set("keywords", draft)
            feedback = "Сохранено"
        }

        VStack(spacing: 12, alignment: .leading) {
            Text("Ключевые слова").font(size: 18, weight: .semibold).id("title")
            TextField("Слова через запятую", text: $draft).limit(200).frame(height: 32).fillWidth().id("field")
            Button("Сохранить") { emit("save") }.id("save")
            if feedback != "" { Text(feedback).font(size: 12).color(.secondary).id("feedback") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "saves keywords list" {
            type("field", "счёт, договор")
            tap("save")
            expectCall("store.set", args: ["keywords", "счёт, договор"])
            expect(element("feedback").text == "Сохранено")
        }
        """#
        let id = try runStandardBuild(
            request: "страница настроек для списка ключевых слов",
            kind: "settings_page",
            name: "Ключевые слова",
            expectedCapability: ["settings", "settings_page"],
            extraCapabilityCheck: ["store"],
            permissions: [("store", "Хранить ваш список ключевых слов.")],
            extensions: [["point": "settings", "id": "settings", "document": "main", "title": "Ключевые слова"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test],
            previewActions: [["type": ["field", "релиз, срочно"]], ["tap": "save"]],
            expectedPreviewTexts: ["Ключевые слова", "Сохранено"],
            summary: "Страница настроек для ключевых слов",
            answerText: "Добавил страницу «Ключевые слова» в настройках — там можно задать и сохранить нужные слова."
        )
        XCTAssertEqual(runtime.contributions(LoomPluginPoint.settings).first { $0.pluginID == id }?.title, "Ключевые слова")
        let view = try XCTUnwrap(presenter.open(id, entry: "settings"))
        let field = try XCTUnwrap(StudioSandbox.element(view, "field"))
        XCTAssertTrue(view.automationType("дедлайн", into: field))
        view.tap(try XCTUnwrap(view.findTappable("save")))
        view.updateNow()
        XCTAssertTrue(waitUntil { self.registry.journal(id).contains { $0.operation == "store.write" && $0.allowed } })
    }

    func testR22TopChatAuthorsAnalyticsRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state stats = nil from telegram.analytics.messageStats(peerId: context.peerId, from: nil, to: nil, maxMessages: 1000, topWordsLimit: 10)

        VStack(spacing: 10, alignment: .leading) {
            Text("Активность за неделю").font(size: 18, weight: .semibold).id("title")
            let rows = slice(stats.countsBySender ?? [], 0, 6)
            let top = max(1, first(rows).count ?? 1)
            for row in rows key row.peerId {
                HStack(spacing: 8) {
                    Text(row.title ?? "").font(size: 12).frame(width: 80)
                    Rectangle().frame(width: 8 + 160 * row.count / top, height: 14).background(.accent).cornerRadius(3)
                    Text("\(row.count)").font(size: 12).color(.secondary)
                }.id("author:\(row.title ?? "")")
            }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows top authors from analytics" {
            expectCall("telegram.analytics.messageStats", args: ["peer:2:42", nil, nil, 1000, 10])
            expect(element("author:Lena").exists)
            expect(element("author:Max").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.analytics.messageStats": {"value": {
            "scannedCount": 5, "countsBySender": [
                {"peerId": "peer:0:1", "title": "Lena", "count": 2, "share": 0.4},
                {"peerId": "peer:0:2", "title": "Max", "count": 2, "share": 0.4}
            ]
        }}}}
        """#
        let id = try runStandardBuild(
            request: "кто больше всего пишет в чате за неделю",
            kind: "chart",
            name: "Топ авторов",
            expectedCapability: ["telegram.analytics.messageStats", "chart"],
            permissions: [("messages.read", "Посчитать активность участников в чате.")],
            extensions: [
                ["point": "floatingPanel", "id": "chart", "document": "main", "title": "Топ авторов"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Топ авторов"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Активность за неделю", "Lena", "Max"],
            summary: "График самых активных участников чата",
            answerText: "Готово: откройте меню чата и выберите «Топ авторов»."
        )
        XCTAssertNotNil(presenter.open(id, entry: "chart"))
    }

    func testR23LinksSharedInChatRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state links = nil from telegram.messages.linkPreviews(peerId: context.peerId, messageId: nil, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Ссылки чата").font(size: 18, weight: .semibold).id("title")
            List {
                for item in links.items ?? [] key item.url {
                    VStack(spacing: 2, alignment: .leading) {
                        Text(item.title ?? item.displayUrl ?? "").font(size: 13, weight: .semibold)
                        Text(item.displayUrl ?? "").font(size: 11).color(.secondary)
                    }.padding(8).fillWidth().id("link:\(item.messageId)")
                }
            }.grow(1)
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists chat links" {
            expectCall("telegram.messages.linkPreviews", args: ["peer:2:42", nil, 20])
            expect(element("link:message:2:42:0:7").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.linkPreviews": {"value": {"items": [
            {"messageId": "message:2:42:0:7", "url": "https://telegram.org/blog", "displayUrl": "telegram.org/blog", "title": "Telegram Blog"}
        ], "hasEarlier": false}}}}
        """#
        let id = try runStandardBuild(
            request: "покажи ссылки из этого чата",
            kind: "side_panel",
            name: "Ссылки чата",
            expectedCapability: ["telegram.messages.linkPreviews", "telegram.messages.media"],
            permissions: [("messages.read", "Показать ссылки, отправленные в этом чате.")],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Ссылки чата"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Ссылки чата", "telegram.org"],
            summary: "Боковая панель со ссылками из чата",
            answerText: "Добавил панель «Ссылки чата» справа от переписки."
        )
        XCTAssertNotNil(presenter.open(id, entry: "side"))
    }

    func testR24WhoReactedToMessageRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state reactors = nil from telegram.messages.reactors(messageId: context.messageId, reaction: nil, count: 30)

        VStack(spacing: 8, alignment: .leading) {
            Text("Кто отреагировал").font(size: 18, weight: .semibold).id("title")
            List {
                for item in reactors.items ?? [] key item.peer.id {
                    HStack(spacing: 8) {
                        Text(item.peer.title ?? "").font(size: 13).grow(1)
                        Text(item.reaction.value ?? "").font(size: 14)
                    }.padding(8).fillWidth().id("reactor:\(item.peer.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists people who reacted" {
            expectCall("telegram.messages.reactors", args: ["message:2:42:0:7", nil, 30])
            expect(element("reactor:peer:0:9").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.reactors": {"value": {"items": [
            {"peer": {"id": "peer:0:9", "title": "Avery Chen"}, "reaction": {"kind": "emoji", "value": "🔥"}}
        ], "totalCount": 1, "hasMore": false}}}}
        """#
        let id = try runStandardBuild(
            request: "кто поставил реакции на сообщение",
            kind: "menu_action",
            name: "Кто отреагировал",
            expectedCapability: ["telegram.messages.reactors"],
            extraCapabilityCheck: ["messageMenu"],
            permissions: [("messages.read", "Показать список людей, поставивших реакции на сообщение.")],
            extensions: [["point": "messageMenu", "id": "reactors", "document": "main", "title": "Кто отреагировал"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Кто отреагировал", "Avery Chen"],
            summary: "Пункт меню сообщения со списком реакций",
            answerText: "Добавил пункт «Кто отреагировал» в меню сообщения."
        )
        XCTAssertNotNil(presenter.open(id, entry: "reactors"))
    }

    func testR25StoriesTodayRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state subs = nil from telegram.stories.subscriptions(isHidden: false)

        VStack(spacing: 8, alignment: .leading) {
            Text("Сторис сегодня").font(size: 18, weight: .semibold).id("title")
            let unseen = filter(subs.items ?? [], s => s.hasUnseen == true)
            List {
                for item in unseen key item.peer.id {
                    HStack(spacing: 8) {
                        Text(item.peer.title ?? "").font(size: 13).grow(1)
                        Text("\(item.unseenCount ?? 0)").font(size: 12).color(.accent)
                    }.padding(8).fillWidth().id("story:\(item.peer.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows unseen stories" {
            expectCall("telegram.stories.subscriptions", args: [false])
            expect(element("story:peer:0:9").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.stories.subscriptions": {"value": {"items": [
            {"peer": {"id": "peer:0:9", "title": "Avery Chen"}, "hasUnseen": true, "unseenCount": 2}
        ]}}}}
        """#
        let id = try runStandardBuild(
            request: "у кого сегодня сторис",
            kind: "panel",
            name: "Сторис сегодня",
            expectedCapability: ["telegram.stories.subscriptions", "stories.read"],
            permissions: [("stories.read", "Показать контакты с новыми историями.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Сторис сегодня"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Сторис сегодня"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Сторис сегодня", "Avery Chen"],
            summary: "Панель с новыми историями контактов",
            answerText: "Добавил панель «Сторис сегодня» в меню чата."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR26WhoTextedMeFromWorkEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state work = nil from telegram.chats.folderChats(folderId: 2, count: 30)

        VStack(spacing: 10, alignment: .leading) {
            Text("Work inbox").font(size: 18, weight: .semibold).id("title")
            List {
                for chat in filter(work.items ?? [], c => c.unreadCount > 0) key chat.id {
                    HStack(spacing: 8) {
                        Text(chat.title ?? "").font(size: 13).grow(1)
                        Text("\(chat.unreadCount)").font(size: 12, weight: .semibold).color(.accent)
                    }.padding(8).fillWidth().id("chat:\(chat.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists unread work chats" {
            expectCall("telegram.chats.folderChats", args: [2, 30])
            expect(element("chat:peer:2:42").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.folderChats": {"value": {"items": [
            {"id": "peer:2:42", "peerId": "peer:2:42", "title": "Design Team", "unreadCount": 5, "isUnread": true, "isMuted": false}
        ], "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
        """#
        let id = try runStandardBuild(
            request: "who texted me from work",
            query: "unread chats in my work folder",
            kind: "panel",
            name: "Work inbox",
            expectedCapability: ["telegram.chats.folderChats", "telegram.chats.folders"],
            permissions: [("chats.read", "Read unread chats in your Work folder.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Work inbox"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Work inbox"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Work inbox", "Design Team"],
            summary: "Panel showing unread work chats",
            answerText: "Added Work inbox to the chat menu showing unread chats from your Work folder."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR27UnreadBadgeWidgetEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state summary = nil from telegram.chats.unreadSummary()

        VStack(spacing: 6, alignment: .leading) {
            Text("Unread").font(size: 13).color(.secondary).id("title")
            Text("\(summary.unreadMessages ?? 0)").font(size: 32, weight: .bold).id("count")
            Text("\(summary.unreadChats ?? 0) chats").font(size: 12).color(.secondary).id("chats")
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let test = #"""
        test "displays unread message count" {
            expect(element("count").text == "20")
            expect(element("chats").text == "4 chats")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.unreadSummary": {"value": {"unreadMessages": 20, "unreadChats": 4}}}}
        """#
        let id = try runStandardBuild(
            request: "unread badge widget",
            kind: "widget",
            name: "Unread badge",
            expectedCapability: ["widget"],
            extraCapabilityCheck: ["telegram.chats.unreadSummary", "telegram.chats.unreadPeerIds"],
            permissions: [("chats.read", "Count unread messages and chats.")],
            extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Unread badge"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Unread", "20"],
            summary: "Widget card showing unread message and chat counts",
            answerText: "Added an Unread badge card to the widget carousel."
        )
        XCTAssertNotNil(presenter.open(id))
    }

    func testR28QuickTLDRButtonOnMessagesEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state summary = nil from telegram.messages.summarize(messageId: context.messageId)

        VStack(spacing: 10, alignment: .leading) {
            Text("TL;DR").font(size: 18, weight: .semibold).id("title")
            Text(summary.summaryText ?? "Unavailable").font(size: 13).padding(10).fillWidth().background(.surface).cornerRadius(8).id("body")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows message summary" {
            expectCall("telegram.messages.summarize", args: ["message:2:42:0:7"])
            expect(element("body").text == "Ready for review")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.summarize": {"value": {"messageId": "message:2:42:0:7", "summaryText": "Ready for review", "available": true}}}}
        """#
        let id = try runStandardBuild(
            request: "quick tldr button on messages",
            kind: "menu_action",
            name: "TL;DR",
            expectedCapability: ["telegram.messages.summarize"],
            extraCapabilityCheck: ["messageMenu"],
            permissions: [("messages.read", "Summarize the message you select.")],
            extensions: [["point": "messageMenu", "id": "tldr", "document": "main", "title": "TL;DR"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["TL;DR", "Ready for review"],
            summary: "TL;DR button in the message menu",
            answerText: "Right-click any message and choose TL;DR for a quick summary."
        )
        XCTAssertNotNil(presenter.open(id, entry: "tldr"))
    }

    func testR29MissedCallsListEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state history = nil from telegram.calls.history(scope: "missed", count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Missed calls").font(size: 18, weight: .semibold).id("title")
            List {
                for item in history.items ?? [] key item.id {
                    Text(item.peer.title ?? "").font(size: 13).padding(8).fillWidth().id("call:\(item.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows missed calls" {
            expectCall("telegram.calls.history", args: ["missed", 20])
            expect(element("call:message:0:7:0:4").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.calls.history": {"value": {"items": [
            {"id": "message:0:7:0:4", "peerId": "peer:0:7", "peer": {"id": "peer:0:7", "title": "Anna"}, "discardReason": "missed"}
        ], "hasEarlier": false}}}}
        """#
        let id = try runStandardBuild(
            request: "missed calls list",
            kind: "panel",
            name: "Missed calls",
            expectedCapability: ["telegram.calls.history", "calls.read"],
            permissions: [("calls.read", "Show your missed calls.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Missed calls"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Missed calls"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Missed calls", "Anna"],
            summary: "Panel listing missed calls",
            answerText: "Added a Missed calls panel in the chat menu."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR30WhosOnlineRightNowEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state contacts = [] from telegram.contacts.withPresence()

        VStack(spacing: 8, alignment: .leading) {
            Text("Online now").font(size: 18, weight: .semibold).id("title")
            List {
                for c in filter(contacts ?? [], item => item.presence.isOnline == true) key c.peer.id {
                    Text(c.peer.title ?? "").font(size: 13).padding(8).fillWidth().id("peer:\(c.peer.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists online people" {
            expectCall("telegram.contacts.withPresence", args: [])
            expect(element("peer:peer:0:7").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.contacts.withPresence": {"value": [
            {"peer": {"id": "peer:0:7", "title": "Anna"}, "presence": {"status": "online", "isOnline": true}}
        ]}}}
        """#
        let id = try runStandardBuild(
            request: "who's online right now",
            kind: "panel",
            name: "Online now",
            expectedCapability: ["telegram.contacts.withPresence", "contacts.read"],
            permissions: [("contacts.read", "Show which contacts are online right now.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Online now"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Online now"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Online now", "Anna"],
            summary: "Panel showing contacts currently online",
            answerText: "Added Online now to the chat menu so you can see who is online."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }
}
