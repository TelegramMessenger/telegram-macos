@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLinkTests: SampleAppTests {
    private func title(_ run: SampleApp) -> String? { run.app.window?.value("chat").fields?["title"]?.asString }

    private func shows(_ run: SampleApp, notice key: String) throws {
        let text = run.app.strings.localized(key)
        try run.settle(key) { run.dialog == text }
        try run.tap("primary")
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

    private func active(_ run: SampleApp) -> ProxyServerSettings? {
        first(run.app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]))?.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer
    }

    private func rows(_ run: SampleApp, _ link: String) throws -> [String] {
        let old = run.app.screens["sheet"]
        run.app.visit(link)
        try run.settle("the sheet") { run.app.screens["sheet"] !== old && run.shows("Connect") }
        run.draw(2)
        return try run.texts(in: XCTUnwrap(run.app.screens["sheet"])).filter { !$0.isEmpty && $0 != "Connect" && !$0.contains("\n\n") }
    }

    func testAProxyLinkShowsTheServerAndSavesItOnlyWithConnect() throws {
        let run = try sample(), old = active(run), link = "tg://socks?server=other.example.net&port=1080&user=guest&pass=secret-word"
        XCTAssertEqual(Array(try rows(run, link).suffix(10)), ["Server", "other.example.net", "Port", "1080", "Username", "guest", "Password", "secret-word", "Status", "[Check Status](check)"])
        try run.corner("sheet-outside")
        try run.settle("no sheet") { !run.shows("sheet-page") }
        XCTAssertEqual(active(run), old)
        _ = try rows(run, link)
        try run.tap("Connect")
        let wanted = ProxyServerSettings(host: "other.example.net", port: 1080, connection: .socks5(username: "guest", password: "secret-word"))
        try run.settle("connection") { active(run) == wanted }
        XCTAssertFalse(run.shows("sheet-page"))
    }

    func testAProxyIsCheckedOnlyAfterTheWarning() throws {
        let run = try sample(), warning = run.app.strings.localized("Proxy.WarningInfo"), check = "[Check Status](check)"
        for (link, status) in ["tg://proxy?server=proxy.example.org&port=443&secret=ee000102030405060708090a0b0c0d0e0f7777772e6578616d706c652e6f7267": "137 ms ping",
                               "tg://socks?server=socks.example.net&port=1080&user=sample&pass=sample": run.app.strings.localized("ProxySettings.Item.NeverConnected")] {
            _ = try rows(run, link)
            for answer in ["secondary", "primary"] {
                XCTAssertEqual(run.app.screens["sheet"]?.send("link", ["check"]), true)
                try run.settle("the warning") { run.dialog == warning }
                XCTAssertTrue(run.shows(check))
                try run.tap(answer)
                run.draw(5)
                XCTAssertEqual(run.shows(check), answer == "secondary")
            }
            try run.settle(status) { run.shows(status) }
        }
        let web = try rows(run, ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: Data(0 ..< 16), path: "")).link)
        XCTAssertTrue(web.contains(run.app.strings.localized("ProxySettings.Web.NotTested")), "\(web)")
        XCTAssertFalse(run.shows(check))
    }

    func testBeforeSigningInAProxyLinkAsksTheAppsQuestion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-" + UUID().uuidString), documents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/fixtures")
        let run = try sample(), app = try ClientApp(ClientOptions(["--root", root.path, "--documents", documents.standardized.path, "--sample"])), window = try XCTUnwrap(app.window)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let proxies = ClientProxies(app, network: run.account.network), secret = Data([0xdd] + (0 ..< 16)), text = app.strings.localized
        let servers = [ProxyServerSettings(host: "socks.example.net", port: 1080, connection: .socks5(username: nil, password: nil)): ("socks.example.net:1080", ""),
                       ProxyServerSettings(host: "proxy.example.org", port: 443, connection: .mtp(secret: secret)): ("proxy.example.org:443", "\n\n" + text("Proxy.ForceEnable.MTPDesc")),
                       ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: secret, path: "")): ("relay.example.com", "\n\n" + text("ProxySettings.Web.Warning.Text"))]
        proxies.offer(ProxyServerSettings(host: String(repeating: "a", count: 256), port: 443, connection: .mtp(secret: secret)))
        window.frame(CGSize(width: 900, height: 640), scale: 1, time: 0)
        XCTAssertEqual(window.value("dialog"), .null, "a host that is too long")
        for (server, (address, warning)) in servers {
            for answer in ["cancel", "ok"] {
                proxies.offer(server)
                window.frame(CGSize(width: 900, height: 640), scale: 1, time: 0)
                XCTAssertEqual(window.value("sheet"), .null)
                XCTAssertEqual(window.value("dialog").fields?["title"], .string(text("ProxySettings.Title")))
                XCTAssertEqual(window.value("dialog").fields?["text"], .string(address + "\n\n" + text("Proxy.ForceEnable.Text") + warning))
                XCTAssertEqual(window.emitted?("answered", [.string(answer)]), true)
                let settings = first(app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }) { answer == "cancel" || $0.effectiveActiveServer == server }
                XCTAssertEqual(settings?.servers.contains(server), answer == "ok")
            }
        }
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
