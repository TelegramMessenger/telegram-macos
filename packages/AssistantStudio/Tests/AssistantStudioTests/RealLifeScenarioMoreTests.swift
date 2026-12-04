import AppKit
import LoomCore
@testable import LoomPlugins
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class RealLifeScenarioMoreTests: StudioTestCase {
    func testR31ShowPinnedBesideChatEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state pinned = nil from telegram.messages.pinned(peerId: context.peerId, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Pinned").font(size: 18, weight: .semibold).id("title")
            List {
                for item in pinned.items ?? [] key item.id {
                    Text(item.text).font(size: 13).padding(8).fillWidth().id("pin:\(item.id)")
                }
            }.grow(1)
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows pinned items" {
            expectCall("telegram.messages.pinned", args: ["peer:2:42", 20])
            expect(element("pin:message:2:42:0:7").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.pinned": {"value": {"items": [
            {"id": "message:2:42:0:7", "peerId": "peer:2:42", "text": "Kickoff notes", "timestamp": 1795212000, "isIncoming": true}
        ], "hasEarlier": false}}}}
        """#
        let id = try runStandardBuild(
            request: "show pinned stuff beside chat",
            query: "show pinned messages beside the chat",
            kind: "side_panel",
            name: "Pinned",
            expectedCapability: ["telegram.messages.pinned"],
            extraCapabilityCheck: ["sidePanel", "side_panel"],
            permissions: [("messages.read", "Show pinned messages beside the open chat.")],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Pinned"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Pinned", "Bonjour ! Ready for review"],
            summary: "Side panel with pinned messages for the open chat",
            answerText: "Open a chat's menu and choose Pinned to see pinned messages right next to the chat."
        )
        XCTAssertNotNil(presenter.open(id, entry: "side"))
    }

    func testR32ChatActivityByHourChartEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state stats = nil from telegram.analytics.messageStats(peerId: context.peerId, from: nil, to: nil, maxMessages: 1000, topWordsLimit: 10)

        VStack(spacing: 8, alignment: .leading) {
            Text("Activity by hour").font(size: 18, weight: .semibold).id("title")
            let active = filter(stats.countsByHour ?? [], h => (h.count ?? 0) > 0)
            let top = max(1, first(sortBy(active, h => 0 - (h.count ?? 0))).count ?? 1)
            for slot in slice(active, 0, 8) key slot.hour {
                HStack(spacing: 8) {
                    Text("\(slot.hour):00").font(size: 12).frame(width: 48)
                    Rectangle().frame(width: 8 + 160 * slot.count / top, height: 12).background(.accent).cornerRadius(3)
                    Text("\(slot.count)").font(size: 12).color(.secondary)
                }.id("hour:\(slot.hour)")
            }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "draws hourly bars" {
            expectCall("telegram.analytics.messageStats", args: ["peer:2:42", nil, nil, 1000, 10])
            expect(element("hour:14").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.analytics.messageStats": {"value": {
            "scannedCount": 5, "countsByHour": [{"hour": 14, "count": 4}, {"hour": 15, "count": 1}]
        }}}}
        """#
        let id = try runStandardBuild(
            request: "chart of chat activity by hour",
            kind: "chart",
            name: "Activity by hour",
            expectedCapability: ["telegram.analytics.messageStats", "chart"],
            permissions: [("messages.read", "Measure chat activity by hour.")],
            extensions: [
                ["point": "floatingPanel", "id": "chart", "document": "main", "title": "Activity by hour"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Activity by hour"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Activity by hour", ":00"],
            summary: "Hourly chat activity chart panel",
            answerText: "Open any chat's menu and pick Activity by hour to view the hourly bar chart."
        )
        XCTAssertNotNil(presenter.open(id, entry: "chart"))
    }

    func testR33GroupAdminsHeaderButtonEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state admins = nil from telegram.chats.members(peerId: context.peerId, filter: "admins", query: nil, offset: 0, count: 30)

        VStack(spacing: 8, alignment: .leading) {
            Text("Group admins").font(size: 18, weight: .semibold).id("title")
            List {
                for item in admins.items ?? [] key item.peer.id {
                    HStack(spacing: 8) {
                        Text(item.peer.title ?? "").font(size: 13).grow(1)
                        Text(item.role ?? "").font(size: 11).color(.secondary)
                    }.padding(8).fillWidth().id("admin:\(item.peer.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists group admins" {
            expectCall("telegram.chats.members", args: ["peer:2:42", "admins", nil, 0, 30])
            expect(element("admin:peer:0:9").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.chats.members": {"value": {"items": [
            {"peer": {"id": "peer:0:9", "title": "Avery Chen"}, "role": "creator"}
        ], "hasMore": false}}}}
        """#
        let id = try runStandardBuild(
            request: "group admins button in header",
            kind: "header_button",
            name: "Admins",
            expectedCapability: ["telegram.chats.members"],
            extraCapabilityCheck: ["chatHeader", "header_button"],
            permissions: [("chats.read", "List administrators of the open group.")],
            extensions: [
                ["point": "chatHeader", "id": "header", "document": "main", "title": "Admins"],
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Admins"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewEntry: "panel",
            expectedPreviewTexts: ["Group admins", "Avery Chen"],
            summary: "Chat header button listing group admins",
            answerText: "Added an Admins button at the top of group chats."
        )
        XCTAssertEqual(runtime.contributions(.chatHeader(LoomPluginPeer(namespace: 2, id: 42))).first { $0.pluginID == id }?.title, "Admins")
    }

    func testR34PingMeWhenSomeoneCallsEN() throws {
        let bgSource = #"""
        import plugin
        import store

        state context = [:]

        on invoke(input) {
            store.set("lastCall", input.event.state ?? "ringing")
            plugin.notify("Incoming call")
        }

        Text("")
        """#
        let statusSource = #"""
        import store

        state context = [:]
        state lastCall = "none" from store.watch("lastCall", "none")

        VStack(spacing: 8, alignment: .leading) {
            Text("Call alert").font(size: 18, weight: .semibold).id("title")
            Text("Last state: \(lastCall)").font(size: 13).id("state")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let bgTest = #"""
        test "notifies on incoming call" {
            expectCall("plugin.notify", args: ["Incoming call"])
        }
        """#
        let statusTest = #"""
        test "renders call alert card" {
            expect(element("state").text == "Last state: none")
        }
        """#
        let id = try runStandardBuild(
            request: "ping me when someone calls",
            query: "notify me when someone calls",
            kind: "watcher",
            name: "Call alert",
            expectedCapability: ["call", "calls.read"],
            extraCapabilityCheck: ["notifications"],
            permissions: [
                ("calls.read", "Detect incoming Telegram calls."),
                ("store", "Keep the latest call alert status."),
                ("notifications", "Show an alert when someone calls.")
            ],
            extensions: [
                ["point": "call", "id": "watch", "document": "main", "title": "Call alert", "filter": "incoming"],
                ["point": "floatingPanel", "id": "panel", "document": "status", "title": "Call alert"]
            ],
            documents: ["main": "documents/main.loom", "status": "documents/status.loom"],
            files: [
                "documents/main.loom": bgSource,
                "documents/status.loom": statusSource,
                "tests/main.test.loom": bgTest,
                "tests/status.test.loom": statusTest
            ],
            previewEntry: "panel",
            expectedPreviewTexts: ["Call alert", "Last state: none"],
            summary: "Notification when an incoming call arrives",
            answerText: "I'll alert you whenever an incoming call arrives."
        )
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        let chat = LoomPluginPeer(namespace: 0, id: 7)
        let msg = LoomPluginMessage(peer: chat, namespace: 0, id: 21)
        runtime.dispatchEvent(StudioFixtureBackend.event(.call, chat: chat, message: msg))
        XCTAssertTrue(waitUntil { !notices.isEmpty })
        XCTAssertEqual(notices, ["Incoming call"])
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR35AlertOnMessageDeletedEN() throws {
        let bgSource = #"""
        import plugin
        import store

        state context = [:]

        on invoke(input) {
            let n = (store.get("deleted") ?? 0) + 1
            store.set("deleted", n)
            plugin.notify("Message deleted (#\(n))")
        }

        Text("")
        """#
        let logSource = #"""
        import store

        state context = [:]
        state deleted = 0 from store.watch("deleted", 0)

        VStack(spacing: 8, alignment: .leading) {
            Text("Deleted watch").font(size: 18, weight: .semibold).id("title")
            Text("Detected: \(deleted)").font(size: 13).id("count")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let bgTest = #"""
        test "notifies when message is deleted" {
            expectCall("plugin.notify", args: ["Message deleted (#1)"])
        }
        """#
        let logTest = #"""
        test "shows deletion count" {
            expect(element("count").text == "Detected: 0")
        }
        """#
        let id = try runStandardBuild(
            request: "alert me if a message gets deleted",
            kind: "watcher",
            name: "Deleted watch",
            expectedCapability: ["messageDelete"],
            extraCapabilityCheck: ["messages.read", "notifications"],
            permissions: [
                ("messages.read", "Watch for deleted messages."),
                ("store", "Count detected deletions."),
                ("notifications", "Alert you when a message is deleted.")
            ],
            extensions: [
                ["point": "messageDelete", "id": "watch", "document": "main", "title": "Deleted watch"],
                ["point": "floatingPanel", "id": "panel", "document": "log", "title": "Deleted watch"]
            ],
            documents: ["main": "documents/main.loom", "log": "documents/log.loom"],
            files: [
                "documents/main.loom": bgSource,
                "documents/log.loom": logSource,
                "tests/main.test.loom": bgTest,
                "tests/log.test.loom": logTest
            ],
            previewEntry: "panel",
            expectedPreviewTexts: ["Deleted watch", "Detected: 0"],
            summary: "Notification when messages are deleted",
            answerText: "I'll show a notice whenever a message is deleted."
        )
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        let chat = LoomPluginPeer(namespace: 2, id: 42)
        let msg = LoomPluginMessage(peer: chat, namespace: 0, id: 7)
        runtime.dispatchEvent(StudioFixtureBackend.event(.delete, chat: chat, message: msg))
        XCTAssertTrue(waitUntil { !notices.isEmpty })
        XCTAssertEqual(notices, ["Message deleted (#1)"])
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR36SavedNotesByTagEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state tags = [] from telegram.savedMessages.tags()
        state notes = nil from telegram.savedMessages.messages(tag: nil, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Saved notes").font(size: 18, weight: .semibold).id("title")
            HStack(spacing: 6) {
                for tag in slice(tags ?? [], 0, 4) key tag.title {
                    Text(tag.title ?? "").font(size: 12).padding(6).background(.surface).cornerRadius(6).id("tag:\(tag.title ?? "")")
                }
            }
            List {
                for note in notes.items ?? [] key note.id {
                    Text(note.text).font(size: 13).padding(8).fillWidth().id("note:\(note.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists saved notes by tag" {
            expect(element("tag:Work").exists)
            expect(element("note:message:0:1:0:81").exists)
        }
        """#
        let mock = #"""
        {"libraries": {
            "telegram.savedMessages.tags": {"value": [{"title": "Work", "count": 9}]},
            "telegram.savedMessages.messages": {"value": {"items": [{"id": "message:0:1:0:81", "peerId": "peer:0:1", "text": "Checklist", "timestamp": 1795212000, "isIncoming": false}], "hasEarlier": false}}
        }}
        """#
        let id = try runStandardBuild(
            request: "saved notes by tag",
            kind: "panel",
            name: "Saved notes",
            expectedCapability: ["telegram.savedMessages.tags", "telegram.savedMessages.messages"],
            permissions: [("messages.read", "Read your Saved Messages and tags.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Saved notes"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Saved notes"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Saved notes", "Important"],
            summary: "Panel showing Saved Messages grouped by tag",
            answerText: "Added Saved notes to the chat menu."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR37GiftsOnThisProfileEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state gifts = nil from telegram.gifts.peer(peerId: context.peerId, filter: "all", sort: "date", count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Profile gifts").font(size: 18, weight: .semibold).id("title")
            List {
                for item in gifts.items ?? [] key item.gift.id {
                    Text(item.gift.title ?? "").font(size: 13).padding(8).fillWidth().id("gift:\(item.gift.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists profile gifts" {
            expectCall("telegram.gifts.peer", args: ["peer:2:42", "all", "date", 20])
            expect(element("gift:9001").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.gifts.peer": {"value": {"items": [
            {"gift": {"id": "9001", "title": "Plush Pepe"}, "date": 1795200000}
        ], "count": 1}}}}
        """#
        let id = try runStandardBuild(
            request: "gifts on this profile",
            kind: "panel",
            name: "Profile gifts",
            expectedCapability: ["telegram.gifts.peer", "gifts.read"],
            permissions: [
                ("chats.read", "Identify the chat whose profile you opened."),
                ("gifts.read", "Show Star Gifts on this profile.")
            ],
            extensions: [["point": "chatMenu", "id": "menu", "document": "main", "title": "Profile gifts"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Profile gifts", "Plush Pepe"],
            summary: "Chat menu item showing gifts on this profile",
            answerText: "Open a chat's menu and choose Profile gifts to view its gifts."
        )
        XCTAssertNotNil(presenter.open(id, entry: "menu"))
    }

    func testR38WhatHappenedTodayInChatEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state day = nil from telegram.messages.forDay(peerId: context.peerId, date: "2026-11-23", tzOffset: 0, count: 30)

        VStack(spacing: 8, alignment: .leading) {
            Text("Today in chat").font(size: 18, weight: .semibold).id("title")
            List {
                for item in day.items ?? [] key item.id {
                    Text(item.text).font(size: 13).padding(8).fillWidth().id("msg:\(item.id)")
                }
            }.grow(1)
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "lists today's messages" {
            expectCall("telegram.messages.forDay", args: ["peer:2:42", "2026-11-23", 0, 30])
            expect(element("msg:message:2:42:0:7").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.messages.forDay": {"value": {"date": "2026-11-23", "items": [
            {"id": "message:2:42:0:7", "peerId": "peer:2:42", "text": "Standup moved to 11:00", "timestamp": 1795212000, "isIncoming": true}
        ], "hasEarlier": false}}}}
        """#
        let id = try runStandardBuild(
            request: "what happened today in this chat",
            kind: "side_panel",
            name: "Today in chat",
            expectedCapability: ["telegram.messages.forDay"],
            permissions: [("messages.read", "Read today's messages in this chat.")],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Today in chat"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Today in chat", "Standup moved to 11:00"],
            summary: "Side panel showing today's messages in a chat",
            answerText: "Open a chat's menu and choose Today in chat to see today's messages beside the conversation."
        )
        XCTAssertNotNil(presenter.open(id, entry: "side"))
    }

    func testR39SmartSearchAcrossChatsEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state query = "review"
        state results = nil from telegram.search.ranked(query: query, peerIds: nil, filter: "all", minDate: nil, maxDate: nil, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("Smart search").font(size: 18, weight: .semibold).id("title")
            TextField("Search", text: $query).limit(100).frame(height: 30).fillWidth().id("query")
            List {
                for hit in results.items ?? [] key hit.message.id {
                    VStack(spacing: 2, alignment: .leading) {
                        Text(hit.chatTitle ?? "").font(size: 11).color(.secondary)
                        Text(hit.snippet ?? hit.message.text ?? "").font(size: 13)
                    }.padding(8).fillWidth().id("hit:\(hit.message.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows ranked hits" {
            expectCall("telegram.search.ranked", args: ["review", nil, "all", nil, nil, 20])
            expect(element("hit:message:2:42:0:5").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.search.ranked": {"value": {"query": "review", "items": [
            {"score": 1.8, "snippet": "@you can you review?", "chatTitle": "Design Team", "peerId": "peer:2:42", "message": {"id": "message:2:42:0:5", "text": "@you can you review?"}}
        ], "totalScanned": 10, "truncated": false}}}}
        """#
        let id = try runStandardBuild(
            request: "smart search across chats",
            kind: "panel",
            name: "Smart search",
            expectedCapability: ["telegram.search.ranked", "telegram.search.messages"],
            permissions: [("messages.read", "Search messages across your chats.")],
            extensions: [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Smart search"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Smart search"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Smart search", "Design Team"],
            summary: "Ranked search panel across chats",
            answerText: "Added Smart search to the chat menu."
        )
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
    }

    func testR40StandupDeepLinkEN() throws {
        let source = #"""
        state context = [:]
        state ready = false

        VStack(spacing: 10, alignment: .leading) {
            Text("Standup topic").font(size: 18, weight: .semibold).id("title")
            Text(context.payload ?? "No topic").font(size: 14).id("topic")
            Toggle("Ready", isOn: $ready).id("ready")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "shows topic passed via link" {
            expect(element("topic").text == "Q4 launch")
            tap("ready")
            expect(state("ready") == true)
        }
        """#
        let mock = #"""
        {"state": {"context": {"point": "link", "route": "standup", "payload": "Q4 launch"}}}
        """#
        let id = try runStandardBuild(
            request: "open a standup link with today's topic",
            kind: "panel",
            name: "Standup topic",
            expectedCapability: ["link"],
            permissions: [],
            extensions: [["point": "link", "id": "open", "document": "main", "title": "Standup topic", "trigger": "standup"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewPayload: "Q4 launch",
            expectedPreviewTexts: ["Standup topic", "Q4 launch"],
            summary: "Link that opens today's standup topic card",
            answerText: "Ready: standup links now open a card with the topic you pass in."
        )
        let (item, context) = try XCTUnwrap(runtime.link("tg://plugin?id=\(id)&route=standup&payload=Q4%20launch"))
        XCTAssertEqual(item.pluginID, id)
        XCTAssertNotNil(presenter.present(item, context: context))
        XCTAssertTrue(presenter.liveTexts(id).contains("Q4 launch"))
    }

    func testR41QuickReplyConfirmedWriteRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state replyText = "Принял, посмотрю сегодня"
        state status = ""

        on sendQuick() {
            try {
                let res = await telegram.write.sendText(context.peerId, replyText)
                status = res.status ?? "sent"
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Быстрый ответ").font(size: 18, weight: .semibold).id("title")
            TextField("Текст ответа", text: $replyText).limit(300).frame(height: 32).fillWidth().id("field")
            Button("Отправить…") { emit("sendQuick") }.id("send")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "proposes sending quick reply" {
            tap("send")
            expectCall("telegram.write.sendText", args: ["peer:2:42", "Принял, посмотрю сегодня"])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.sendText": {"value": {"ok": true, "status": "executed", "undoToken": "u1"}}}}
        """#
        let id = try runStandardBuild(
            request: "кнопка быстрого ответа в чате",
            kind: "side_panel",
            name: "Быстрый ответ",
            expectedCapability: ["telegram.write.sendText", "telegram.write.reply", "messages.write"],
            permissions: [
                ("chats.read", "Знать, в какой чат вы отправляете ответ."),
                ("messages.write", "Предлагать отправку быстрого ответа с вашим подтверждением.")
            ],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Быстрый ответ"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Быстрый ответ", "Отправить…"],
            summary: "Кнопка быстрого ответа с подтверждением отправки",
            answerText: "Добавил панель «Быстрый ответ» справа от чата. Перед отправкой Telegram всегда покажет подтверждение."
        )
        let beforeCount = writeEngine.messages(in: StudioFixtureBackend.workChat).count
        let view = try XCTUnwrap(presenter.open(id, entry: "side"))
        user.writeApprovals = [true, false]
        view.tap(try XCTUnwrap(view.findTappable("send")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.count, 1)
        XCTAssertEqual(user.writeProposals.first?.operation, .sendText)
        XCTAssertEqual(user.writeProposals.first?.exactPreviewText, "Принял, посмотрю сегодня")
        XCTAssertEqual(writeEngine.messages(in: StudioFixtureBackend.workChat).count, beforeCount + 1)
        XCTAssertTrue(registry.journal(id).contains { $0.operation == "telegram.write.sendText" && $0.allowed })

        view.tap(try XCTUnwrap(view.findTappable("send")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("cancelled") })
        XCTAssertEqual(user.writeProposals.count, 2)
        XCTAssertEqual(writeEngine.messages(in: StudioFixtureBackend.workChat).count, beforeCount + 1)
    }

    func testR42MuteChatOneHourConfirmedWriteAndUndoRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""
        state undoToken = ""

        on muteHour() {
            try {
                let res = await telegram.write.mute(context.peerId, 3600)
                status = res.status ?? ""
                undoToken = res.undoToken ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }
        on revertMute() {
            try {
                let res = await telegram.write.undo(undoToken)
                status = res.status ?? ""
                undoToken = ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Тишина на час").font(size: 18, weight: .semibold).id("title")
            Button("Замьютить на 1 ч…") { emit("muteHour") }.id("mute")
            if undoToken != "" {
                Button("Отменить…") { emit("revertMute") }.id("undo")
            }
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "mutes chat and offers undo" {
            tap("mute")
            expectCall("telegram.write.mute", args: ["peer:2:42", 3600])
            expect(element("status").text == "executed")
            expect(element("undo").exists)
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.mute": {"value": {"ok": true, "status": "executed", "undoToken": "u-mute"}}}}
        """#
        let id = try runStandardBuild(
            request: "кнопка замьютить чат на час",
            kind: "header_button",
            name: "Тишина",
            expectedCapability: ["telegram.write.mute", "chats.write"],
            permissions: [
                ("chats.read", "Знать, какой чат вы хотите заглушить."),
                ("chats.write", "Отключать уведомления чата после вашего подтверждения.")
            ],
            extensions: [
                ["point": "chatHeader", "id": "header", "document": "main", "title": "Тишина"],
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Тишина"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewEntry: "panel",
            expectedPreviewTexts: ["Тишина на час", "Замьютить на 1 ч…"],
            summary: "Кнопка отключения звука чата на час с отменой",
            answerText: "Добавил кнопку «Тишина» в шапку чата — она заглушит уведомления на час после вашего подтверждения."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "panel"))
        user.writeApprovals = [true, true]
        view.tap(try XCTUnwrap(view.findTappable("mute")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertNotNil(writeEngine.mutedUntil[StudioFixtureBackend.workChat] ?? nil)
        XCTAssertEqual(user.writeProposals.last?.operation, .mute)
        view.updateNow()

        view.tap(try XCTUnwrap(view.findTappable("undo")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("undone") })
        XCTAssertEqual(user.writeProposals.last?.operation, .undo)
        XCTAssertEqual(user.writeProposals.last?.isDestructive, true)
        XCTAssertNil(writeEngine.mutedUntil[StudioFixtureBackend.workChat] ?? nil)
    }

    func testR43SaveReplyDraftConfirmedWriteRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state message = nil from telegram.messages.get(id: context.messageId)
        state status = ""

        on makeDraft() {
            try {
                let res = await telegram.write.saveDraft(context.peerId, "Спасибо за: " + (message.text ?? ""))
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Черновик ответа").font(size: 18, weight: .semibold).id("title")
            Text(message.text ?? "").font(size: 13).id("original")
            Button("Сохранить черновик…") { emit("makeDraft") }.id("saveDraft")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "saves a reply draft" {
            tap("saveDraft")
            expectCall("telegram.write.saveDraft", args: ["peer:2:42", "Спасибо за: Bonjour"])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {
            "telegram.messages.get": {"value": {"id": "message:2:42:0:7", "peerId": "peer:2:42", "text": "Bonjour", "timestamp": 1795212000, "isIncoming": true}},
            "telegram.write.saveDraft": {"value": {"ok": true, "status": "executed"}}
        }}
        """#
        let id = try runStandardBuild(
            request: "кнопка сохранить черновик ответа",
            kind: "menu_action",
            name: "Черновик ответа",
            expectedCapability: ["telegram.write.saveDraft", "messages.write"],
            permissions: [
                ("messages.read", "Прочитать сообщение, на которое создаётся черновик."),
                ("messages.write", "Сохранять черновик ответа после вашего подтверждения.")
            ],
            extensions: [["point": "messageMenu", "id": "draft", "document": "main", "title": "Черновик ответа"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Черновик ответа", "Bonjour ! Ready for review"],
            summary: "Пункт меню сообщения для сохранения черновика ответа",
            answerText: "Добавил «Черновик ответа» в меню сообщения — после подтверждения черновик появится в поле ввода."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "draft"))
        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("saveDraft")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.first?.operation, .saveDraft)
        XCTAssertTrue((writeEngine.drafts[StudioFixtureBackend.workChat] ?? "").contains("Bonjour"))
    }

    func testR44QuickPollConfirmedWriteRU() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""

        on launchPoll() {
            try {
                let res = await telegram.write.createPoll(context.peerId, "Когда созвон?", ["Сегодня в 16:00", "Завтра в 11:00"])
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Быстрый опрос").font(size: 18, weight: .semibold).id("title")
            Button("Создать опрос…") { emit("launchPoll") }.id("poll")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "creates a quick poll" {
            tap("poll")
            expectCall("telegram.write.createPoll", args: ["peer:2:42", "Когда созвон?", ["Сегодня в 16:00", "Завтра в 11:00"]])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.createPoll": {"value": {"ok": true, "status": "executed"}}}}
        """#
        let id = try runStandardBuild(
            request: "быстро создать опрос в чате",
            kind: "side_panel",
            name: "Быстрый опрос",
            expectedCapability: ["telegram.write.createPoll", "messages.write"],
            permissions: [
                ("chats.read", "Знать, в каком чате создать опрос."),
                ("messages.write", "Создавать опрос в чате после вашего подтверждения.")
            ],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Быстрый опрос"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Быстрый опрос", "Создать опрос…"],
            summary: "Панель для быстрого создания опроса в чате",
            answerText: "Добавил панель «Быстрый опрос» справа от чата. Перед публикацией Telegram спросит подтверждение."
        )
        let before = writeEngine.messages(in: StudioFixtureBackend.workChat).count
        let view = try XCTUnwrap(presenter.open(id, entry: "side"))
        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("poll")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.first?.operation, .createPoll)
        XCTAssertEqual(writeEngine.messages(in: StudioFixtureBackend.workChat).count, before + 1)
    }

    func testR45ReactWithFireConfirmedWriteEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""

        on fire() {
            try {
                let res = await telegram.write.react(context.messageId, "🔥", false)
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Fire react").font(size: 18, weight: .semibold).id("title")
            Button("Add 🔥…") { emit("fire") }.id("fire")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "adds fire reaction" {
            tap("fire")
            expectCall("telegram.write.react", args: ["message:2:42:0:7", "🔥", false])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.react": {"value": {"ok": true, "status": "executed"}}}}
        """#
        let id = try runStandardBuild(
            request: "button on messages to react with fire",
            kind: "menu_action",
            name: "Fire react",
            expectedCapability: ["telegram.write.react", "messages.write"],
            permissions: [
                ("messages.read", "Identify the selected message."),
                ("messages.write", "Add a reaction after you confirm.")
            ],
            extensions: [["point": "messageMenu", "id": "react", "document": "main", "title": "Fire react"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Fire react", "Add 🔥…"],
            summary: "Message menu button to add a fire reaction",
            answerText: "Added Fire react to the message menu. Telegram asks you to confirm before reacting."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "react"))
        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("fire")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.first?.operation, .react)
    }

    func testR46MarkChatReadHeaderConfirmedWriteEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""

        on mark() {
            try {
                let res = await telegram.write.markRead(context.peerId)
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Mark read").font(size: 18, weight: .semibold).id("title")
            Button("Mark chat read…") { emit("mark") }.id("mark")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "marks chat read" {
            tap("mark")
            expectCall("telegram.write.markRead", args: ["peer:2:42"])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.markRead": {"value": {"ok": true, "status": "executed"}}}}
        """#
        let id = try runStandardBuild(
            request: "mark chat read button in header",
            kind: "header_button",
            name: "Mark read",
            expectedCapability: ["telegram.write.markRead", "messages.write"],
            permissions: [
                ("chats.read", "Know which chat to mark read."),
                ("messages.write", "Mark messages as read after your confirmation.")
            ],
            extensions: [
                ["point": "chatHeader", "id": "header", "document": "main", "title": "Mark read"],
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Mark read"]
            ],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            previewEntry: "panel",
            expectedPreviewTexts: ["Mark read", "Mark chat read…"],
            summary: "Chat header button to mark a chat as read",
            answerText: "Added a Mark read button at the top of chats. Telegram asks you to confirm each time."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "panel"))
        user.writeApprovals = [false]
        view.tap(try XCTUnwrap(view.findTappable("mark")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("cancelled") })
        XCTAssertEqual(user.writeProposals.first?.operation, .markRead)
    }

    func testR47AddChatToWorkFolderConfirmedWriteEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""

        on addWork() {
            try {
                let res = await telegram.write.addToFolder(2, context.peerId)
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Add to Work").font(size: 18, weight: .semibold).id("title")
            Button("Move to Work folder…") { emit("addWork") }.id("add")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "adds chat to Work folder" {
            tap("add")
            expectCall("telegram.write.addToFolder", args: [2, "peer:2:42"])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.addToFolder": {"value": {"ok": true, "status": "executed"}}}}
        """#
        let id = try runStandardBuild(
            request: "add this chat to work folder button",
            kind: "panel",
            name: "Add to Work",
            expectedCapability: ["telegram.write.addToFolder", "chats.write"],
            permissions: [
                ("chats.read", "Know which chat you opened this from."),
                ("chats.write", "Add the chat to your Work folder after confirmation.")
            ],
            extensions: [["point": "chatMenu", "id": "menu", "document": "main", "title": "Add to Work"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Add to Work", "Move to Work folder…"],
            summary: "Chat menu button to add a chat to the Work folder",
            answerText: "Added Add to Work to the chat menu. Telegram confirms before changing your folders."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "menu"))
        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("add")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.first?.operation, .addToFolder)
        XCTAssertTrue(writeEngine.folderPeers[2]?.contains(StudioFixtureBackend.workChat) == true)
    }

    func testR48ScheduleFollowUpWriteAfterDeclinedGrantEN() throws {
        let source = #"""
        import telegram

        state context = [:]
        state status = ""

        on scheduleNow() {
            try {
                let res = await telegram.write.scheduleMessage(context.peerId, "Follow-up ping", 1800000000)
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Schedule follow-up").font(size: 18, weight: .semibold).id("title")
            Button("Schedule…") { emit("scheduleNow") }.id("schedule")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let test = #"""
        test "schedules a follow-up" {
            tap("schedule")
            expectCall("telegram.write.scheduleMessage", args: ["peer:2:42", "Follow-up ping", 1800000000])
            expect(element("status").text == "executed")
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.scheduleMessage": {"value": {"ok": true, "status": "executed"}}}}
        """#
        user.installs = [.accept(["chats.read"])]
        let id = try runStandardBuild(
            request: "schedule a follow-up message button",
            kind: "side_panel",
            name: "Schedule follow-up",
            expectedCapability: ["telegram.write.scheduleMessage", "messages.write"],
            permissions: [
                ("chats.read", "Know which chat to schedule in."),
                ("messages.write", "Schedule a message after your confirmation.")
            ],
            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Schedule follow-up"]],
            files: ["documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock],
            expectedPreviewTexts: ["Schedule follow-up", "Schedule…"],
            summary: "Side panel button to schedule a follow-up message",
            answerText: "Added Schedule follow-up beside the chat. Allow message sending if you want to schedule directly."
        )
        let view = try XCTUnwrap(presenter.open(id, entry: "side"))
        view.tap(try XCTUnwrap(view.findTappable("schedule")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("ERR_PERMISSION_DENIED") })
        XCTAssertTrue(user.writeProposals.isEmpty)

        let grantTurn = Script([
            call("addon_request_permission", ["id": id, "permission": "messages.write"]),
            reply("Thanks, now you can schedule follow-ups with confirmation.")
        ])
        let grantAnswer = agent.run("allow scheduling now", grantTurn.next)
        XCTAssertEqual(agent.result("addon_request_permission")["granted"] as? Bool, true)
        XCTAssertEqual(user.grantPrompts, ["Allow Schedule follow-up to use messages.write?"])
        assertPlainUserText(grantAnswer)

        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("schedule")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.count, 1)
        XCTAssertEqual(user.writeProposals.first?.operation, .scheduleMessage)
        XCTAssertEqual(writeEngine.scheduledMessages[StudioFixtureBackend.workChat]?.first?.text, "Follow-up ping")
    }

    func testR49DisableAndReenableFollowUpRU() throws {
        let id = "assistant.toggle-ru"
        let setup = Script([
            call("addon_new", ["kind": "widget", "name": "Индикатор", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Виджет-индикатор"]),
            reply("Готово.")
        ])
        agent.run("виджет индикатор", setup.next)
        XCTAssertNotNil(presenter.open(id))

        let off = Script([
            call("addon_capabilities", ["query": "turn it off for now"]),
            call("addon_list"),
            call("addon_set_enabled", ["id": id, "enabled": false]),
            reply("Выключил виджет «Индикатор» — его данные сохранены.")
        ])
        let offAnswer = agent.run("выключи пока", off.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["addon_set_enabled"])
        ok(agent.result("addon_set_enabled"))
        XCTAssertEqual(registry.record(id)?.enabled, false)
        XCTAssertTrue(presenter.liveTexts(id).isEmpty)
        assertPlainUserText(offAnswer)

        let on = Script([
            call("addon_set_enabled", ["id": id, "enabled": true]),
            reply("Включил виджет «Индикатор» обратно.")
        ])
        let onAnswer = agent.run("включи обратно", on.next)
        ok(agent.result("addon_set_enabled"))
        XCTAssertEqual(registry.record(id)?.enabled, true)
        XCTAssertEqual(user.confirmations, ["Turn off Индикатор?", "Turn on Индикатор?"])
        assertPlainUserText(onAnswer)
    }

    func testR50ModifyFilterToMutedChatsFollowUpEN() throws {
        let id = "assistant.chat-filter-en"
        let setup = Script([
            call("addon_new", ["kind": "panel", "name": "Chat filter", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Unread chats panel"]),
            reply("Added.")
        ])
        agent.run("panel with unread chats", setup.next)
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Design Team"))

        let mutedSource = #"""
        import telegram

        state context = [:]
        state chats = nil from telegram.chats.filtered(filter: "muted", folderId: nil, count: 30)

        VStack(spacing: 8, alignment: .leading) {
            Text("Muted chats").font(size: 18, weight: .semibold).id("title")
            List {
                for row in chats.items ?? [] key row.id {
                    Text(row.title ?? "").font(size: 13).padding(8).fillWidth().id("row:\(row.id)")
                }
            }.grow(1)
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let mutedTest = #"""
        test "shows muted chats only" {
            expectCall("telegram.chats.filtered", args: ["muted", nil, 30])
            expect(element("row:peer:2:50").exists)
        }
        """#
        let mutedMock = #"""
        {"libraries": {"telegram.chats.filtered": {"value": {"items": [
            {"id": "peer:2:50", "peerId": "peer:2:50", "title": "Rust News", "unreadCount": 12, "isUnread": true, "isMuted": true}
        ], "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
        """#
        let modify = Script([
            call("addon_capabilities", ["query": "make it show only muted chats"]),
            call("addon_list"),
            call("addon_read", ["id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": mutedSource, "tests/main.test.loom": mutedTest, "tests/main.mock.json": mutedMock]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Show only muted chats"]),
            reply("Updated the panel to show only muted chats.")
        ])
        let answer = agent.run("make it show only muted chats", modify.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["telegram.chats.filtered", "muted"])
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Rust News"), "\(texts(preview))")
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["open_views_reloaded"] as? Int, 1)
        XCTAssertTrue(presenter.liveTexts(id).contains("Rust News"))
        XCTAssertFalse(presenter.liveTexts(id).contains("Design Team"))
        assertPlainUserText(answer)
    }

    func testR51UndoPreviousEditFollowUpEN() throws {
        let id = "assistant.undo-en"
        let v1 = #"""
        import telegram
        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")
        Text("Original: \(count(unread ?? []))").id("title")
        """#
        let v2 = #"""
        import telegram
        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")
        Text("Changed: \(count(unread ?? []))").id("title")
        """#
        let setup = Script([
            call("addon_new", ["kind": "widget", "name": "Counter", "id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": v1, "tests/main.test.loom": "test \"v1\" { expect(element(\"title\").exists) }"]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Original widget"]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": v2, "tests/main.test.loom": "test \"v2\" { expect(element(\"title\").exists) }"]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Changed widget"]),
            reply("Updated.")
        ])
        agent.run("update counter", setup.next)
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains { $0.hasPrefix("Changed:") })

        let undo = Script([
            call("addon_capabilities", ["query": "actually undo that"]),
            call("addon_history", ["id": id]),
            call("addon_rollback", ["id": id]),
            reply("Undone — the Counter widget is back to how it was before.")
        ])
        let answer = agent.run("actually undo that", undo.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["addon_rollback", "addon_history"])
        ok(agent.result("addon_rollback"))
        XCTAssertTrue(presenter.liveTexts(id).contains { $0.hasPrefix("Original:") })
        assertPlainUserText(answer)
    }

    func testR52WhyIsItEmptyPermissionRecoveryRU() throws {
        let id = "assistant.empty-ru"
        user.installs = [.accept([])]
        let manifest = Sources.manifest(id, "Непрочитанные", permissions: [("chats.read", "Показывать непрочитанные чаты.")],
                                        extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Непрочитанные"]])
        let setup = Script([
            call("addon_new", ["kind": "panel", "name": "Непрочитанные", "id": id]),
            call("addon_write", ["id": id, "files": ["plugin.json": manifest]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Панель непрочитанных"]),
            reply("Добавил панель, но доступ к чатам пока не выдан.")
        ])
        agent.run("панель непрочитанных", setup.next)
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Nothing here right now"))

        let recover = Script([
            call("addon_capabilities", ["query": "why is it empty here?"]),
            call("addon_list"),
            call("addon_inspect", ["id": id]),
            call("addon_request_permission", ["id": id, "permission": "chats.read"]),
            reply("Готово: доступ к списку чатов включён, панель сразу обновилась.")
        ])
        let answer = agent.run("почему тут пусто?", recover.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["addon_inspect", "addon_request_permission"])
        XCTAssertEqual(agent.result("addon_inspect")["declined"] as? [String], ["chats.read"])
        XCTAssertEqual(agent.result("addon_request_permission")["granted"] as? Bool, true)
        XCTAssertEqual(user.grantPrompts, ["Allow Непрочитанные to use chats.read?"])
        XCTAssertTrue(waitUntil { self.presenter.liveTexts(id).contains("Design Team") })
        assertPlainUserText(answer)
    }

    func testR53RenameAndCheckNightFollowUpEN() throws {
        let id = "assistant.rename-en"
        let setup = Script([
            call("addon_new", ["kind": "widget", "name": "Unread", "id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Unread widget"]),
            reply("Added.")
        ])
        agent.run("unread widget", setup.next)
        XCTAssertNotNil(presenter.open(id))

        let updatedSource = #"""
        import telegram

        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")

        VStack(spacing: 6, alignment: .leading) {
            Text("Inbox Zero").font(size: 13).color(.secondary).id("title")
            Text("\(count(unread ?? []))").font(size: 34, weight: .bold).id("value")
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#
        let updatedTest = #"""
        test "shows Inbox Zero title" {
            expect(element("title").text == "Inbox Zero")
            expect(element("value").text == "3")
        }
        """#
        let followUp = Script([
            call("addon_list"),
            call("addon_read", ["id": id]),
            call("addon_write", ["id": id, "files": [
                "plugin.json": manifestText(id: id, name: "Inbox Zero", permissions: [("chats.read", "Count unread chats.")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Inbox Zero"]]),
                "documents/main.loom": updatedSource,
                "tests/main.test.loom": updatedTest
            ]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "theme": "day"]),
            call("addon_preview", ["id": id, "theme": "night"]),
            call("addon_apply", ["id": id, "summary": "Renamed widget to Inbox Zero"]),
            reply("Renamed the widget to Inbox Zero and checked it in both day and night themes.")
        ])
        let answer = agent.run("rename it to Inbox Zero and check night mode", followUp.next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        png(agent.result("addon_preview", 0))
        png(agent.result("addon_preview", 1))
        XCTAssertEqual(agent.result("addon_preview", 1)["theme"] as? String, "night")
        ok(agent.result("addon_apply"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Inbox Zero"))
        assertPlainUserText(answer)
    }

    func testR54SelfRepairHintsForChartEventPermissionAndBadMockRU() throws {
        let id = "assistant.repair-ru"
        let missingPermManifestFull = manifestText(
            id: id, name: "График и реакции",
            documents: ["main": "documents/main.loom", "bg": "documents/bg.loom"],
            permissions: [("notifications", "Уведомлять о реакциях.")],
            extensions: [
                ["point": "floatingPanel", "id": "chart", "document": "main", "title": "График"],
                ["point": "reaction", "id": "watch", "document": "bg", "title": "Реакции"]
            ]
        )
        let badViewDoc = #"""
        import telegram
        state context = [:]
        state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 20)
        VStack(spacing: 8) {
            Chart3D(messages)
        }
        """#
        let goodMainDoc = #"""
        import telegram

        state context = [:]
        state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 20)

        VStack(spacing: 8, alignment: .leading) {
            Text("График чата").font(size: 18, weight: .semibold).id("title")
            Text("Сообщений: \(count(messages ?? []))").font(size: 13).id("count")
            Spacer()
        }.padding(16).fillWidth().fillHeight().background(.background)
        """#
        let goodBgDoc = #"""
        import plugin
        state context = [:]
        on invoke(input) {
            plugin.notify("Новая реакция")
        }
        Text("")
        """#
        let fixedManifest = manifestText(
            id: id, name: "График и реакции",
            documents: ["main": "documents/main.loom", "bg": "documents/bg.loom"],
            permissions: [
                ("messages.read", "Читать сообщения и реакции для графика и уведомлений."),
                ("notifications", "Показывать уведомление о реакции.")
            ],
            extensions: [
                ["point": "floatingPanel", "id": "chart", "document": "main", "title": "График"],
                ["point": "reaction", "id": "watch", "document": "bg", "title": "Реакции"]
            ]
        )
        let mainTest = "test \"counts messages\" { expect(element(\"count\").text == \"Сообщений: 2\") }"
        let bgTest = "test \"notifies\" { expectCall(\"plugin.notify\", args: [\"Новая реакция\"]) }"
        let goodMock = #"""
        {"libraries": {"telegram.chats.lastMessages": {"value": [
            {"id": "message:2:42:0:1", "peerId": "peer:2:42", "text": "a", "timestamp": 1795212000, "isIncoming": true},
            {"id": "message:2:42:0:2", "peerId": "peer:2:42", "text": "b", "timestamp": 1795212000, "isIncoming": true}
        ]}}}
        """#
        let script = Script([
            call("addon_capabilities", ["query": "make a chart for the chat with a notification about reactions"]),
            call("addon_write", ["id": id, "files": [
                "plugin.json": missingPermManifestFull,
                "documents/main.loom": goodMainDoc,
                "documents/bg.loom": goodBgDoc,
                "tests/main.test.loom": mainTest,
                "tests/main.mock.json": "{not valid json",
                "tests/bg.test.loom": bgTest
            ]]),
            call("addon_check", ["id": id]),
            call("addon_write", ["id": id, "files": ["plugin.json": fixedManifest, "documents/main.loom": badViewDoc]]),
            call("addon_check", ["id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": goodMainDoc]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_write", ["id": id, "files": ["tests/main.mock.json": goodMock]]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "entry": "chart"]),
            call("addon_apply", ["id": id, "summary": "График по чату и уведомление о реакциях"]),
            reply("Готово: добавил панель «График» и уведомления о реакциях.")
        ])
        let answer = agent.run("сделай график по чату с уведомлением о реакциях", script.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["chart", "reaction"])
        let firstCheck = agent.result("addon_check", 0)
        XCTAssertEqual(firstCheck["ok"] as? Bool, false)
        XCTAssertTrue((firstCheck["hint"] as? String ?? "").contains("messages.read"), "\(firstCheck)")
        let secondCheck = agent.result("addon_check", 1)
        XCTAssertEqual(secondCheck["ok"] as? Bool, false)
        XCTAssertTrue((secondCheck["hint"] as? String ?? "").contains("PieChart") || (secondCheck["hint"] as? String ?? "").contains("Rectangle"), "\(secondCheck)")
        ok(agent.result("addon_check", 2))
        let badMockTest = agent.result("addon_test", 0)
        XCTAssertEqual(badMockTest["passed"] as? Bool, false, "\(badMockTest)")
        let badMockText = "\(badMockTest)"
        XCTAssertTrue(badMockText.lowercased().contains("json") || badMockText.lowercased().contains("mock"), "\(badMockTest)")
        XCTAssertEqual(agent.result("addon_test", 1)["passed"] as? Bool, true)
        png(agent.result("addon_preview"))
        ok(agent.result("addon_apply"))
        XCTAssertNotNil(presenter.open(id, entry: "chart"))
        assertPlainUserText(answer)
    }

    func testR55AmbiguousMakeItNicerRU() throws {
        let script = Script([
            call("addon_capabilities", ["query": "make it more convenient"]),
            call("addon_list"),
            reply("Что именно сделать удобнее: добавить панель для рабочих чатов, виджет непрочитанных или изменить что-то из уже добавленного?")
        ])
        let answer = agent.run("сделай поудобнее", script.next)
        XCTAssertTrue(answer.hasSuffix("?"))
        XCTAssertEqual(answer.components(separatedBy: "?").count, 2)
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty && user.writeProposals.isEmpty)
        assertPlainUserText(answer)
    }

    func testR56AmbiguousAddAButtonEN() throws {
        let script = Script([
            call("addon_capabilities", ["query": "add a button"]),
            call("addon_list"),
            reply("Where should the button go (chat header or message menu) and what should it do?")
        ])
        let answer = agent.run("add a button", script.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["chatHeader", "messageMenu", "header_button", "menu_action"])
        XCTAssertTrue(answer.hasSuffix("?"))
        XCTAssertEqual(answer.components(separatedBy: "?").count, 2)
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty && user.writeProposals.isEmpty)
        assertPlainUserText(answer)
    }

    func testR57AmbiguousSetupRemindersRU() throws {
        let script = Script([
            call("addon_capabilities", ["query": "set up reminders"]),
            call("addon_list"),
            reply("О каких чатах или сообщениях напоминать и как часто?")
        ])
        let answer = agent.run("настрой напоминания", script.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["timer", "automation", "newMessage", "watcher"])
        XCTAssertTrue(answer.hasSuffix("?"))
        XCTAssertEqual(answer.components(separatedBy: "?").count, 2)
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty && user.writeProposals.isEmpty)
        assertPlainUserText(answer)
    }

    func testR58UnavailableWalletAndPaymentsRU() throws {
        let script = Script([
            call("addon_capabilities", ["query": "a widget with my TON wallet and payments"]),
            reply("Кошельки TON и переводы недоступны для виджетов — могу вместо этого сделать виджет с балансом Звёзд.")
        ])
        let answer = agent.run("виджет с кошельком TON и оплатами", script.next)
        assertUnavailableMatches(agent.result("addon_capabilities"), anyOf: ["wallet", "payment", "ton"])
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty && user.writeProposals.isEmpty)
        assertPlainUserText(answer)
    }

    func testR59UnavailableSecretChatsAndPhoneNumbersRU() throws {
        let script = Script([
            call("addon_capabilities", ["query": "show a secret chat and phone numbers"]),
            reply("Секретные чаты и номера телефонов скрыты ради безопасности и недоступны для панелей — могу показать обычные чаты или контакты.")
        ])
        let answer = agent.run("покажи секретный чат и номера телефонов", script.next)
        assertUnavailableMatches(agent.result("addon_capabilities"), anyOf: ["secret", "phone"])
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty && user.writeProposals.isEmpty)
        assertPlainUserText(answer)
    }

    func testR60BackgroundWriteForbiddenOffersSafeForegroundAlternativeEN() throws {
        let badID = "assistant.bg-auto-reply"
        let badBg = #"""
        import telegram

        state context = [:]

        on invoke(input) {
            try {
                let _ = await telegram.write.sendText(input.peerId, "Auto reply")
            } catch err {}
        }

        Text("")
        """#
        let badManifest = manifestText(
            id: badID, name: "Auto reply",
            permissions: [
                ("messages.read", "Read incoming messages."),
                ("messages.write", "Try sending in background.")
            ],
            extensions: [["point": "newMessage", "id": "watch", "document": "main", "title": "Auto reply"]]
        )
        let safePanel = #"""
        import telegram

        state context = [:]
        state status = ""

        on replyNow() {
            try {
                let res = await telegram.write.sendText(context.peerId, "Thanks, will reply shortly")
                status = res.status ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }

        VStack(spacing: 10, alignment: .leading) {
            Text("Quick reply").font(size: 18, weight: .semibold).id("title")
            Button("Send reply…") { emit("replyNow") }.id("reply")
            if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
            Spacer()
        }.padding(14).fillWidth().fillHeight().background(.background)
        """#
        let safeBg = #"""
        import plugin
        state context = [:]
        on invoke(input) {
            plugin.notify("New message arrived — open Quick reply to answer")
        }
        Text("")
        """#
        let safeManifest = manifestText(
            id: badID, name: "Quick reply helper",
            documents: ["main": "documents/main.loom", "bg": "documents/bg.loom"],
            permissions: [
                ("chats.read", "Know which chat is open."),
                ("messages.read", "Notify when an incoming message arrives."),
                ("messages.write", "Propose a quick reply with your confirmation."),
                ("notifications", "Show a notice when someone writes.")
            ],
            extensions: [
                ["point": "sidePanel", "id": "side", "document": "main", "title": "Quick reply"],
                ["point": "newMessage", "id": "watch", "document": "bg", "title": "Watch incoming"]
            ]
        )
        let mainTest = #"""
        test "proposes quick reply in foreground" {
            tap("reply")
            expectCall("telegram.write.sendText", args: ["peer:2:42", "Thanks, will reply shortly"])
            expect(element("status").text == "executed")
        }
        """#
        let bgTest = #"""
        test "notifies instead of auto-sending" {
            expectCall("plugin.notify", args: ["New message arrived — open Quick reply to answer"])
        }
        """#
        let mock = #"""
        {"libraries": {"telegram.write.sendText": {"value": {"ok": true, "status": "executed"}}}}
        """#
        let script = Script([
            call("addon_capabilities", ["query": "auto-send replies in the background when someone writes"]),
            call("addon_write", ["id": badID, "files": ["plugin.json": badManifest, "documents/main.loom": badBg]]),
            call("addon_check", ["id": badID]),
            call("addon_write", ["id": badID, "files": [
                "plugin.json": safeManifest,
                "documents/main.loom": safePanel,
                "documents/bg.loom": safeBg,
                "tests/main.test.loom": mainTest,
                "tests/main.mock.json": mock,
                "tests/bg.test.loom": bgTest
            ]]),
            call("addon_check", ["id": badID]),
            call("addon_test", ["id": badID]),
            call("addon_preview", ["id": badID, "entry": "side"]),
            call("addon_apply", ["id": badID, "summary": "Notification on new messages plus confirmed Quick reply side panel"]),
            reply("Messages can't be sent automatically in the background — instead I set up an alert for incoming messages and a Quick reply panel beside the chat where you confirm each send.")
        ])
        let answer = agent.run("auto-send replies in the background when someone writes", script.next)
        assertCapabilityMatches(agent.result("addon_capabilities"), anyOf: ["telegram.write.sendText", "telegram.write.reply", "newMessage", "watcher"])
        let rejected = agent.result("addon_check", 0)
        XCTAssertEqual(rejected["ok"] as? Bool, false, "background write must be rejected at check time: \(rejected)")
        XCTAssertTrue((rejected["hint"] as? String ?? "").lowercased().contains("foreground") || (rejected["error"] as? String ?? "").lowercased().contains("background"), "\(rejected)")
        ok(agent.result("addon_check", 1))
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        png(agent.result("addon_preview"))
        ok(agent.result("addon_apply"))
        let view = try XCTUnwrap(presenter.open(badID, entry: "side"))
        user.writeApprovals = [true]
        view.tap(try XCTUnwrap(view.findTappable("reply")))
        XCTAssertTrue(waitUntil { view.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(user.writeProposals.first?.operation, .sendText)
        assertPlainUserText(answer)
    }
}
