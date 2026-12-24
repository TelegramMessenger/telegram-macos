@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLinkTests: XCTestCase {
    private func title(_ run: SampleApp) -> String? { run.app.window?.value("chat").fields?["title"]?.asString }

    private func shows(_ run: SampleApp, notice key: String) throws {
        let text = run.app.strings.localized(key)
        try run.settle(key) { run.dialog == text }
        try run.tap("dialog-ok")
    }

    func testALinkOfTheCommandLineOpensItsChat() throws {
        let run = try SampleApp(self, ["tg://resolve?domain=mira"], opensSettings: false)
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
    }

    func testLinksOpenInTheRunningClient() throws {
        let run = try SampleApp(self), app = run.app
        app.visit("https://t.me/cloud_diary_sample")
        try run.settle("channel") { title(run) == "Cloud Diary" }
        app.screens["history"]?.opened?(ClientLink.masked + "tg://resolve?domain=mira")
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
        app.visit("tg://join?invite=sample-kite-club")
        try run.settle("group") { title(run) == "Kite Club" }
        app.visit("https://t.me/+expired")
        try shows(run, notice: "Link.Expired")
        app.visit("tg://privatepost?channel=99&post=1")
        try shows(run, notice: "Alert.PrivateChannel.AccessError")
        app.screens["history"]?.opened?(ClientLink.masked + "file:///etc/passwd")
        try shows(run, notice: "InAppLinks.InvalidWalletLink")
        app.visit("tg://settings")
        try shows(run, notice: "MediaCell.Unsupported")
        XCTAssertEqual(title(run), "Kite Club")
    }

    private func draft(_ run: SampleApp) -> String? { run.app.window?.value("draft").asString }

    private func isStart(_ run: SampleApp) -> Bool { run.app.window?.value("chat").fields?["start"] == true }

    private func sent(_ run: SampleApp, to id: PeerId) -> [String] {
        first(run.account.postbox.transaction { transaction in
            var texts: [String] = []
            transaction.withAllMessages(peerId: id, namespace: Namespaces.Message.Local) { message in
                texts.append(message.text)
                return true
            }
            return texts
        }) ?? []
    }

    func testATextLinkAddsToTheDraftAndSendsNothing() throws {
        let run = try SampleApp(self, opensSettings: false), mira = SamplePeers.id(2)
        run.app.visit("https://t.me/mira?text=See%20you")
        try run.settle("draft") { title(run) == "Mira Lindqvist" && draft(run) == "See you" }
        run.app.visit("tg://resolve?domain=mira&text=at%20seven")
        try run.settle("both texts") { draft(run) == "See you\nat seven" }
        XCTAssertEqual(sent(run, to: mira), [])
        try run.tap("send")
        try run.settle("message") { sent(run, to: mira) == ["See you\nat seven"] }
        XCTAssertEqual(draft(run), "")
    }

    func testATextLinkKeepsAStoredDraft() throws {
        let run = try SampleApp(self, opensSettings: false), mira = SamplePeers.id(2), engine = TelegramEngine(account: run.account)
        func stored() -> String? { (first(engine.peers.getOpaqueChatInterfaceState(peerId: mira, threadId: nil)) ?? nil)?.synchronizeableInputState?.text }
        let input = ClientDraftSync.encode(ClientDraftSync.normalized(text: "Unsent", reply: nil), timestamp: 1_700_000_000)
        let _ = engine.peers.setOpaqueChatInterfaceState(peerId: mira, threadId: nil, state: OpaqueChatInterfaceState(opaqueData: nil, historyScrollMessageIndex: nil, mediaDraftState: nil, synchronizeableInputState: input)).start()
        try run.settle("stored draft") { stored() == "Unsent" }
        run.app.visit("https://t.me/mira?text=See%20you")
        try run.settle("both texts") { title(run) == "Mira Lindqvist" && draft(run) == "Unsent\nSee you" }
        try run.settle("saved draft") { stored() == "Unsent\nSee you" }
        XCTAssertEqual(sent(run, to: mira), [])
    }

    func testAShareLinkWaitsForAChat() throws {
        let run = try SampleApp(self), link = "https://t.me/share/url?url=https%3A%2F%2Fexample.org&text=Read%20this"
        run.app.visit(link)
        try run.settle("chat list") { run.shows("forwarding") && run.shows("chats") }
        XCTAssertEqual(run.texts("forwarding"), ["Share", "https://example.org Read this"])
        try run.tap(PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil).row)
        try run.settle("draft") { title(run) == "Tomas Berg" && draft(run) == "https://example.org\nRead this" }
        XCTAssertFalse(run.shows("forwarding"))
        run.app.visit(link)
        try run.tap("forward-close")
        try run.settle("cancel") { !run.shows("forwarding") }
        try run.tap(PeerAndThreadId(peerId: SamplePeers.id(4), threadId: nil).row)
        try run.settle("chat") { title(run) == "Ada Park" }
        XCTAssertEqual(draft(run), "")
    }

    func testAShareLinkReachesATopic() throws {
        let run = try SampleApp(self, opensSettings: false), forum = ClientSample.forum.id, topic = PeerAndThreadId(peerId: forum, threadId: 3)
        run.app.visit("tg://msg_url?url=https%3A%2F%2Fexample.org")
        try run.tap(PeerAndThreadId(peerId: forum, threadId: nil).row)
        try run.settle("topics") { run.place == ClientSample.forum.title && run.shows("forwarding") }
        try run.tap(topic.row)
        try run.settle("draft") { run.history?.place == topic && draft(run) == "https://example.org" }
        XCTAssertFalse(run.shows("forwarding"))
    }

    func testABotStartsOnlyWhenItsButtonIsPressed() throws {
        let run = try SampleApp(self, opensSettings: false), bot = ClientSample.bot.id
        run.app.visit("https://t.me/kite_helper_bot?start=flight-7")
        try run.settle("start") { title(run) == "Kite Helper" && isStart(run) && run.shows("chat-start") }
        XCTAssertFalse(run.shows("composer"))
        XCTAssertEqual(sent(run, to: bot), [])
        try run.tap("chat-start")
        try run.settle("message") { sent(run, to: bot) == ["/start"] && run.shows("composer") }
        run.app.visit("tg://resolve?domain=kite_helper_bot")
        run.draw(20)
        XCTAssertFalse(isStart(run))
        run.app.visit("tg://resolve?domain=kite_helper_bot&start=flight-8")
        try run.settle("start again") { isStart(run) }
        run.app.visit("tg://resolve?domain=kite_helper_bot")
        try run.settle("composer again") { !isStart(run) && run.shows("composer") }
        run.app.visit("tg://resolve?domain=kite_helper_bot&start=flight-9")
        try run.settle("start once more") { isStart(run) }
        run.app.visit("tg://resolve?domain=mira&start=flight-9")
        try run.settle("person") { title(run) == "Mira Lindqvist" }
        XCTAssertFalse(isStart(run))
        try run.tap(PeerAndThreadId(peerId: bot, threadId: nil).row)
        try run.settle("bot") { title(run) == "Kite Helper" && run.shows("composer") }
        XCTAssertEqual(sent(run, to: bot), ["/start"])
    }

    func testLinksOpenAProfileAndAKnownUser() throws {
        let run = try SampleApp(self, opensSettings: false)
        run.app.visit("https://t.me/mira?profile")
        try run.settle("profile") { run.title == "Info" && run.shows("page") }
        XCTAssertNil(title(run))
        run.app.visit("https://t.me/@id2")
        try run.settle("chat") { title(run) == "Mira Lindqvist" && !run.shows("page") }
        run.app.visit("https://t.me/@id999999")
        try shows(run, notice: "Alert.UserDoesntExists")
    }

    func testATextLinkKeepsAnUnfinishedEdit() {
        var draft = ClientMain.Draft()
        draft.input = Updated_ChatTextInputState(string: "Unsent")
        draft.edit = (MessageId(peerId: SamplePeers.id(2), namespace: Namespaces.Message.Cloud, id: 1), "Old", Updated_ChatTextInputState(string: "New"))
        draft.write("See you")
        XCTAssertEqual(draft.input.string, "New")
        draft.closeQuote()
        XCTAssertEqual(draft.input.string, "Unsent\nSee you")
    }

    func testATextLinkToAPostKeepsTheText() throws {
        let run = try SampleApp(self, opensSettings: false)
        run.app.visit("tg://resolve?domain=mira&post=5&text=See%20you")
        try run.settle("draft") { title(run) == "Mira Lindqvist" && draft(run) == "See you" }
    }

    func testAProxyLinkAsksBeforeItConnects() throws {
        let run = try SampleApp(self), manager = run.app.session.manager
        func server() -> ProxyServerSettings? {
            first(manager.sharedData(keys: [SharedDataKeys.proxySettings]))?.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer
        }
        let old = server()
        run.app.visit("tg://socks?server=other.example.net&port=1080&user=guest&pass=hidden-word")
        try run.settle("proxy") { run.dialog.contains("other.example.net") }
        XCTAssertTrue(run.dialog.contains("1080") && run.dialog.contains("guest"), run.dialog)
        XCTAssertFalse(run.dialog.contains("hidden-word"))
        XCTAssertEqual(server(), old)
        try run.tap("dialog-ok")
        let wanted = ProxyServerSettings(host: "other.example.net", port: 1080, connection: .socks5(username: "guest", password: "hidden-word"))
        try run.settle("connection") { server() == wanted }
    }

    func testAnInviteTellsWhatItOpens() throws {
        let strings = try SampleApp(self).app.strings
        let group = ClientInvite(title: "Kite Club", about: "Open field on Saturdays", members: 6, isChannel: false, needsApproval: true).dialog(strings)
        XCTAssertEqual([group.title, group.ok], ["Kite Club", "Request to Join"])
        XCTAssertEqual(group.text, "6 members\n\nOpen field on Saturdays\n\n" + strings.localized("RequestJoin.Desc.Group"))
        let channel = ClientInvite(title: "Cloud Diary", about: "", members: 0, isChannel: true, needsApproval: false).dialog(strings)
        XCTAssertEqual([channel.title, channel.text, channel.ok], ["Cloud Diary", "", "Join"])
    }

    #if os(Linux) || os(Windows)
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testASecondStartHandsItsLinksOver() throws {
        let folder = try folder()
        var received: [[String]] = []
        ClientInstance.received = { received.append($0) }
        defer { ClientInstance.received = { _ in } }
        let links = ["tg://resolve?domain=mira", "https://t.me/durov"]
        XCTAssertFalse(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand([], in: folder.path))
        let end = Date().addingTimeInterval(10)
        while received.count < 2, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(received, [links, []])
    }
    #endif

    #if os(Linux)
    func testOnlyTheUserReachesTheSocket() throws {
        let folder = try folder(), own = folder.appendingPathComponent("instance"), files = FileManager.default
        try files.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        let modes = try ["", "/socket", "/lock"].map { try files.attributesOfItem(atPath: own.path + $0)[.posixPermissions] as? Int }
        XCTAssertEqual(modes, [0o700, 0o600, 0o600])
    }

    func testALinkToAnotherFolderIsNotUsed() throws {
        let folder = try folder(), other = try self.folder(), files = FileManager.default
        try files.createSymbolicLink(at: folder.appendingPathComponent("instance"), withDestinationURL: other)
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: other.path), [])
    }
    #endif
}
