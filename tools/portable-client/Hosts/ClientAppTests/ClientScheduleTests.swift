@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientScheduleTests: XCTestCase {
    private let mira = ClientSample.people[0].peer.id

    private func start(_ peer: PeerId? = nil) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false), peer = peer ?? mira
        try sample.settle("chats") { sample.chats.contains(self.mira) }
        sample.app.main?.open(PeerAndThreadId(peerId: peer, threadId: nil))
        try sample.settle("the chat") { sample.history?.peerId == peer && sample.shows("draft") }
        return sample
    }

    private func text(_ key: String, _ sample: SampleApp) -> String { sample.app.strings.localized(key) }

    private func menu(_ sample: SampleApp) -> [String] { sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    private func write(_ text: String, _ sample: SampleApp) throws {
        try sample.tap("draft")
        sample.type(text)
        try sample.settle("the text") { sample.app.window?.value("draft").asString == text }
    }

    private func openMenu(_ sample: SampleApp) throws {
        try sample.tap("send", button: 1)
        try sample.settle("the menu") { !self.menu(sample).isEmpty }
    }

    private func messages(_ sample: SampleApp, _ peer: PeerId, isScheduled: Bool) -> [Message] {
        first(sample.account.postbox.transaction { transaction in
            var found: [Message] = []
            for space in isScheduled ? [Namespaces.Message.ScheduledCloud, Namespaces.Message.ScheduledLocal] : [Namespaces.Message.Cloud, Namespaces.Message.Local] {
                transaction.withAllMessages(peerId: peer, namespace: space) { found.append($0); return true }
            }
            return found
        }) ?? []
    }

    private func attach(_ name: String, _ sample: SampleApp) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample/\(name)").standardized
        XCTAssertEqual(sample.app.window?.emitted?("dropped", [[.string(file.path)]]), true)
        try sample.settle("the file") { self.attached(sample) == [name] && sample.app.window?.value("attached").asList?.first?.fields?["ready"] == true }
    }

    private func attached(_ sample: SampleApp) -> [String] { sample.app.window?.value("attached").asList?.compactMap { $0.fields?["name"]?.asString } ?? [] }

    private func openPlanned(_ sample: SampleApp) throws {
        try sample.settle("the button") { sample.shows("scheduled") }
        try sample.tap("scheduled")
        try sample.settle("the list") { sample.history?.isScheduled == true && sample.history?.count ?? 0 > 0 }
    }

    private func pickTime(_ sample: SampleApp, at time: Int? = nil) throws {
        try sample.settle("the time") { sample.sheet == self.text("ScheduleController.Title", sample) && sample.app.screens["modal"]?.value("sendTitle").asString?.isEmpty == false }
        let picker = try XCTUnwrap(sample.app.screens["modal"])
        XCTAssertEqual(picker.value("day").fields?["title"]?.asString?.isEmpty, false)
        if let time {
            XCTAssertTrue(picker.send("applyTime", [.int(time)]))
            XCTAssertEqual(picker.value("sendTitle").asString?.hasSuffix(sample.app.main?.labels.clock(Int32(time)) ?? "-"), true)
        }
        XCTAssertTrue(picker.send("primary"))
    }

    func testTheAnswerOfThePickerBecomesATime() {
        XCTAssertEqual(ClientSendTime(["date": 1_800_000_000, "period": 86_400]), ClientSendTime(time: 1_800_000_000, period: 86_400))
        XCTAssertEqual(ClientSendTime(["online": true, "period": .null]), .online)
        for answer in ["cancel", .null, [:], ["date": 0], ["date": -5], ["date": 9e12]] as [Value] { XCTAssertNil(ClientSendTime(answer)) }
    }

    func testATimeAddsOnlyWhatItNeeds() {
        XCTAssertTrue(ClientSendTime.now.attributes.isEmpty)
        XCTAssertEqual((ClientSendTime.silent.attributes.first as? NotificationInfoMessageAttribute)?.flags, .muted)
        let both = ClientSendTime(time: 1_800_000_000, period: 604_800).silenced(true).attributes
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual((both.last as? OutgoingScheduleInfoMessageAttribute)?.scheduleTime, 1_800_000_000)
        XCTAssertEqual((both.last as? OutgoingScheduleInfoMessageAttribute)?.repeatPeriod, 604_800)
    }

    func testTheMenuOfTheSendButtonDependsOnTheChat() throws {
        let sample = try start()
        try sample.tap("send", button: 1)
        sample.draw(5)
        XCTAssertEqual(menu(sample), [])
        try write("See you", sample)
        try openMenu(sample)
        XCTAssertEqual(menu(sample), ["Chat.Send.WithoutSound", "Chat.Send.SendWhenOnline", "Chat.Send.ScheduledMessage"].map { text($0, sample) })
        let own = try start(ClientSample.accounts[0].peer.id)
        try write("Buy milk", own)
        try openMenu(own)
        XCTAssertEqual(menu(own), [text("Chat.Send.SetReminder", own)])
    }

    func testAMessageWaitsForThePerson() throws {
        let away = ClientSample.people[2].peer.id, sample = try start(away)
        try write("Call me", sample)
        try openMenu(sample)
        try sample.pick(text("Chat.Send.SendWhenOnline", sample))
        try sample.settle("the list") { sample.history?.isScheduled == true && sample.history?.count ?? 0 > 0 }
        XCTAssertEqual(messages(sample, away, isScheduled: true).map(\.timestamp), [scheduleWhenOnlineTimestamp])
        XCTAssertFalse(messages(sample, away, isScheduled: false).contains { $0.text == "Call me" })
    }

    func testAMessageGoesWithoutSound() throws {
        let sample = try start()
        try write("No hurry", sample)
        try openMenu(sample)
        try sample.pick(text("Chat.Send.WithoutSound", sample))
        var sent: Message?
        try sample.settle("the message") {
            sent = self.messages(sample, self.mira, isScheduled: false).first { $0.text == "No hurry" }
            return sent != nil
        }
        XCTAssertEqual(sent?.attributes.compactMap { $0 as? NotificationInfoMessageAttribute }.first?.flags, .muted)
        XCTAssertEqual(sample.app.window?.value("draft"), "")
        XCTAssertEqual(sample.history?.isScheduled, false)
    }

    func testAMessageForLaterOpensTheListAndStaysOutOfTheChat() throws {
        let sample = try start(), later = Int(Date().timeIntervalSince1970) / 60 * 60 + 90_000
        let chat = try XCTUnwrap(sample.history), answered = try XCTUnwrap(messages(sample, mira, isScheduled: false).last { !$0.text.isEmpty && chat.message($0.id) != nil })
        sample.app.main?.history(chat, menu: answered, asGroup: false)
        try sample.pick(text("Message.Context.Reply1", sample))
        try write("Good morning", sample)
        try openMenu(sample)
        try sample.pick(text("Chat.Send.ScheduledMessage", sample))
        try pickTime(sample, at: later)
        try sample.settle("the list") { sample.history?.isScheduled == true && sample.history?.count ?? 0 > 0 }
        try sample.settle("its message") { self.messages(sample, self.mira, isScheduled: true).contains { $0.text == "Good morning" && Int($0.timestamp) == later } }
        XCTAssertFalse(messages(sample, mira, isScheduled: false).contains { $0.text == "Good morning" })
        XCTAssertEqual(sample.app.window?.value("chat").fields?["title"], .string(text("Chat.Title.ScheduledMessages", sample)))
        XCTAssertFalse(sample.shows("cluster|menu"))
        let list = try XCTUnwrap(sample.app.screens["history"]), rows = try XCTUnwrap(list.value("rows").asList)
        rows.compactMap { $0.fields?["k"] }.forEach { _ = list.emitted?("drawnRow", [$0, "reply"]) }
        try sample.settle("the message in the chat") { sample.history?.isScheduled == false && sample.history?.message(answered.id) != nil && sample.shows("cluster|menu") }
    }

    func testAClosedPickerKeepsTheText() throws {
        let sample = try start()
        try openPlanned(sample)
        try write("Not yet", sample)
        try sample.tap("send")
        try sample.settle("the time") { sample.sheet == self.text("ScheduleController.Title", sample) }
        try sample.tap("modal.left")
        try sample.settle("no sheet") { sample.sheet.isEmpty }
        XCTAssertEqual(sample.app.window?.value("draft"), "Not yet")
        XCTAssertEqual(messages(sample, mira, isScheduled: true).count, ClientSample.planned.count)
        try sample.tap("send")
        try pickTime(sample)
        try sample.settle("one more") { self.messages(sample, self.mira, isScheduled: true).count == ClientSample.planned.count + 1 }
        XCTAssertEqual(sample.app.window?.value("draft"), "")
    }

    func testAPlannedMessageIsSentNowMovedAndDeleted() throws {
        let sample = try start()
        try openPlanned(sample)
        let main = try XCTUnwrap(sample.app.main), history = try XCTUnwrap(sample.history)
        func choose(_ index: Int32, _ key: String) throws {
            let id = MessageId(peerId: mira, namespace: Namespaces.Message.ScheduledCloud, id: index)
            main.history(history, menu: try XCTUnwrap(history.message(id)), asGroup: false)
            try sample.settle("the menu") { !self.menu(sample).isEmpty }
            XCTAssertFalse(menu(sample).contains(text("Message.Context.Forward", sample)))
            try sample.pick(text(key, sample))
        }
        let later = Int(Date().timeIntervalSince1970) / 60 * 60 + 504_000
        try choose(1, "Chat.Context.Scheduled.Reschedule")
        try pickTime(sample, at: later)
        try sample.settle("another time") { self.messages(sample, self.mira, isScheduled: true).contains { $0.text == ClientSample.planned[0].text && Int($0.timestamp) == later } }
        try choose(1, "Chat.Context.Scheduled.SendNow")
        try sample.settle("the sent message") { self.messages(sample, self.mira, isScheduled: false).contains { $0.text == ClientSample.planned[0].text } }
        XCTAssertEqual(messages(sample, mira, isScheduled: true).map(\.text), [ClientSample.planned[1].text])
        try choose(2, "Message.Context.Delete")
        try sample.settle("the question") { !sample.dialog.isEmpty }
        try sample.tap("primary")
        try sample.settle("nothing planned") { self.messages(sample, self.mira, isScheduled: true).isEmpty }
        try sample.tap("scheduled-close")
        try sample.settle("the chat without the button") { sample.history?.isScheduled == false && sample.history?.isLoading == false && !sample.shows("scheduled") }
    }

    func testTheListKeepsItsOwnText() throws {
        let sample = try start(), other = ClientSample.people[1].peer.id
        try openPlanned(sample)
        let main = try XCTUnwrap(sample.app.main)
        try write("For later", sample)
        try sample.tap("scheduled-close")
        try sample.settle("the chat") { sample.history?.isScheduled == false && sample.app.window?.value("draft") == "" }
        try openPlanned(sample)
        XCTAssertEqual(sample.app.window?.value("draft"), "For later")
        main.history(try XCTUnwrap(sample.history), menu: try XCTUnwrap(sample.history?.message(MessageId(peerId: mira, namespace: Namespaces.Message.ScheduledCloud, id: 1))), asGroup: false)
        try sample.settle("the menu") { !self.menu(sample).isEmpty }
        try sample.pick(text("Message.Context.Edit", sample))
        try sample.settle("the text to edit") { sample.app.window?.value("draft").asString == ClientSample.planned[0].text }
        main.open(PeerAndThreadId(peerId: other, threadId: nil))
        try sample.settle("another chat") { sample.history?.peerId == other }
        main.open(PeerAndThreadId(peerId: mira, threadId: nil))
        try sample.settle("the first chat") { sample.history?.peerId == self.mira && sample.shows("scheduled") }
        XCTAssertEqual(sample.app.window?.value("draft"), "")
        XCTAssertEqual(sample.app.window?.value("quote"), .null)
    }

    func testTheListKeepsItsOwnFiles() throws {
        let sample = try start()
        try openPlanned(sample)
        try attach("music.mp3", sample)
        try sample.tap("scheduled-close")
        try sample.settle("the chat") { sample.history?.isScheduled == false && sample.history?.isLoading == false && self.attached(sample) == [] }
        let _ = first(sample.account.postbox.transaction { $0.deleteMessages(ClientSample.planned.indices.map { MessageId(peerId: self.mira, namespace: Namespaces.Message.ScheduledCloud, id: Int32($0) + 1) }, forEachMedia: { _ in }) })
        sample.draw(8)
        XCTAssertTrue(sample.shows("scheduled"))
        try sample.tap("scheduled")
        try sample.settle("the file of the list") { sample.history?.isScheduled == true && self.attached(sample) == ["music.mp3"] }
        try sample.tap("send")
        try pickTime(sample)
        try sample.settle("the planned file") { self.messages(sample, self.mira, isScheduled: true).contains { ($0.media.first as? TelegramMediaFile)?.fileName == "music.mp3" } }
        XCTAssertEqual(attached(sample), [])
    }

    func testASuggestedStickerInTheListAsksForItsTime() throws {
        let sample = try start()
        func stickers(isScheduled: Bool) -> Int { messages(sample, mira, isScheduled: isScheduled).filter { ($0.media.first as? TelegramMediaFile)?.isSticker == true }.count }
        let sent = stickers(isScheduled: false)
        try openPlanned(sample)
        sample.type("🦆")
        try sample.settle("suggestions") { sample.app.window?.value("suggestions").asDouble ?? 0 > 0 }
        sample.draw(5)
        ["down", "right", "enter"].forEach { sample.press($0) }
        try pickTime(sample)
        try sample.settle("the planned sticker") { stickers(isScheduled: true) == 1 }
        XCTAssertEqual(stickers(isScheduled: false), sent)
        XCTAssertEqual(sample.app.window?.value("draft"), "")
    }

    func testDaysOfPlannedMessagesSayWhatTheyMean() throws {
        let labels = try XCTUnwrap(start().app.main?.labels), now = Int32(Date().timeIntervalSince1970)
        XCTAssertEqual(labels.planned(now), labels.text("Chat.Date.ScheduledForToday"))
        XCTAssertEqual(labels.planned(scheduleWhenOnlineTimestamp), labels.text("Chat.Date.ScheduledUntilOnline"))
        XCTAssertEqual(labels.planned(now + 864_000), labels.text("Chat.Date.ScheduledFor", labels.heading(now + 864_000)))
    }
}
