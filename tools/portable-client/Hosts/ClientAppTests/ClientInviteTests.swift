@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class ClientInviteTests: SampleAppTests {
    private typealias Invite = ExternalJoiningChatState.Invite

    private final class Server: ClientJoining {
        var links: [String: ExternalJoiningChatState] = [:]
        var calls: [(hash: String, call: LoomCall)] = []
        let slow = Promise<ClientInvitation>()

        func invitation(_ hash: String) -> Signal<ClientInvitation, JoinLinkInfoError> { hash == "slow" ? slow.get() |> castError(JoinLinkInfoError.self) : links[hash].map { .single(ClientInvitation($0)) } ?? .fail(.flood) }
        func join(_ hash: String, _ call: LoomCall) { calls.append((hash, call)) }

        func answer(_ status: String, _ peer: PeerId? = nil) { calls.last?.call.reply(["status": .string(status), "peer": peer.map { .peerKey($0) } ?? .null]) }
    }

    private func invite(_ title: String, count: Int32 = 10, about: String? = nil, facts: Set<String> = [], people: [TelegramUser]? = nil) -> ExternalJoiningChatState {
        let flags = Invite.Flags(isChannel: facts.contains("channel"), isBroadcast: facts.contains("channel"), isPublic: false, isMegagroup: false, requestNeeded: facts.contains("asks"),
                                 isVerified: facts.contains("verified"), isScam: facts.contains("scam"), isFake: facts.contains("fake"), canRefulfillSubscription: false)
        return .invite(Invite(flags: flags, title: title, about: about, photoRepresentation: nil, participantsCount: count, participants: people?.map { EnginePeer($0) }, nameColor: nil,
                              subscriptionPricing: facts.contains("paid") ? StarsSubscriptionPricing(period: 2_592_000, amount: StarsAmount(value: 50, nanos: 0)) : nil, subscriptionFormId: nil, verification: nil))
    }

    private func start(_ links: [String: ExternalJoiningChatState]) throws -> (run: SampleApp, server: Server) {
        let run = try sample(), server = Server()
        run.app.sheet.close()
        run.draw()
        server.links = links
        try XCTUnwrap(run.app.main).pages.account.joining = server
        return (run, server)
    }

    private func chat(_ run: SampleApp) -> String? { run.app.window?.value("chat").fields?["title"]?.asString }

    private func isLoading(_ run: SampleApp) -> Bool { run.app.window?.value("sheet").fields?["loading"]?.isTruthy == true }

    private func open(_ run: SampleApp, _ link: String, _ text: String) throws {
        run.app.visit(link)
        try run.settle(text) { run.shows("sheet-primary") && run.app.screens["sheet"].map { run.texts(in: $0).contains(text) } == true }
    }

    private func told(_ run: SampleApp, _ key: String) throws {
        try run.settle(key) { run.dialog == run.app.strings.localized(key) }
        try run.tap("dialog-ok")
        try run.settle("no question") { run.dialog.isEmpty }
    }

    func testAnInviteBecomesTheAppsOwnRecord() throws {
        let people = ClientSample.people.prefix(4).map(\.peer), state = invite("Design Chat", about: "Open", people: people)
        guard case let .invite(invite) = state, case let .sheet(shown) = ClientInvitation(state) else { return XCTFail("no sheet") }
        XCTAssertEqual(LoomRecord(shown.state), LoomRecord(InviteJoinScreens.state(invite)))
        XCTAssertEqual(shown.people.map(\.id), [PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0))] + people.map(\.id))
        XCTAssertFalse(shown.asks)
        let sample = try XCTUnwrap(ClientSampleJoining.invites["sample-design-chat"])
        XCTAssertEqual(Set(sample.state.keys), Set(shown.state.keys))
        XCTAssertEqual(sample.state["preview"], self.preview(shown, title: "Design Chat"))
        guard case let .sheet(request) = ClientInvitation(self.invite("News", facts: ["channel", "asks"])) else { return XCTFail("no request") }
        XCTAssertTrue(request.asks)
        guard case .paid = ClientInvitation(self.invite("Paid", facts: ["paid"])) else { return XCTFail("a paid channel was offered for nothing") }
        guard case .expired = ClientInvitation(.invalidHash) else { return XCTFail("not expired") }
        guard case .chat(people[0].id) = ClientInvitation(.alreadyJoined(EnginePeer(people[0]))) else { return XCTFail("no chat") }
    }

    private func preview(_ invite: ClientInvite, title: String) -> Value { invite.state["preview"] ?? .null }

    func testTheSheetOfAGroupShowsItsPeopleAndJoinsOnce() throws {
        let people = ClientSample.people.prefix(4).map(\.peer)
        let (run, server) = try start(["a": invite("Design Chat", count: 1240, people: people)])
        XCTAssertNotEqual(chat(run), "Mira Lindqvist")
        try open(run, "https://t.me/+a", "Design Chat")
        let sheet = try XCTUnwrap(run.app.screens["sheet"]), texts = run.texts(in: sheet)
        XCTAssertEqual(texts.filter { !$0.isEmpty }, ["Design Chat", "1240 members", "+1.2K"])
        XCTAssertEqual(run.images(in: sheet), [LoomPeerAvatars.name(PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0)))] + people.prefix(3).map { LoomPeerAvatars.name($0.id) })
        for name in run.images(in: sheet) { XCTAssertTrue(try XCTUnwrap(run.app.main).pages.avatars.draw(name, Canvas(), CGRect(x: 0, y: 0, width: 50, height: 50), on: sheet), name) }
        XCTAssertEqual(run.app.window?.value("sheet").fields?["button"], "Join")
        try run.tap("sheet-primary")
        try run.settle("a request") { server.calls.count == 1 && isLoading(run) }
        try run.tap("sheet-primary")
        XCTAssertEqual(server.calls.map(\.hash), ["a"])
        server.answer("joined", people[0].id)
        try run.settle("the chat") { chat(run) == "Mira Lindqvist" }
        XCTAssertFalse(run.shows("sheet-page"))
    }

    func testARefusalKeepsThePreview() throws {
        let (run, server) = try start(["a": invite("Design Chat")]), before = chat(run)
        try open(run, "tg://join?invite=a", "Design Chat")
        for (status, key) in ["tooMuchJoined": "Join.ChannelsTooMuch", "tooMuchUsers": "Group.UsersTooMuchError", "flood": "JoinLink.FloodError", "generic": "UnknownError"] {
            let count = server.calls.count
            try run.tap("sheet-primary")
            try run.settle("a request") { server.calls.count == count + 1 }
            server.answer(status)
            try told(run, key)
            XCTAssertTrue(run.shows("sheet-page"), status)
            XCTAssertFalse(isLoading(run), status)
        }
        XCTAssertEqual(chat(run), before)
    }

    func testARequestIsSentOnceAndTold() throws {
        let (run, server) = try start(["a": invite("Loom News", count: 7, about: "The engine and its tools", facts: ["channel", "asks", "verified"])]), before = chat(run)
        for (status, key) in ["requestSent": "RequestJoin.Sent", "tooMuchJoined": "Join.ChannelsTooMuch", "tooMuchUsers": "Group.UsersTooMuchError", "flood": "JoinLink.FloodError", "generic": "UnknownError"] {
            let count = server.calls.count
            try open(run, "https://t.me/joinchat/a", "Loom News")
            let texts = try run.texts(in: XCTUnwrap(run.app.screens["sheet"]))
            for text in ["7 subscribers", "The engine and its tools"] { XCTAssertTrue(texts.contains(text), "\(texts)") }
            XCTAssertEqual(run.app.window?.value("sheet").fields?["button"], "Request to Join")
            try run.tap("sheet-primary")
            try run.settle("a request") { server.calls.count == count + 1 && isLoading(run) }
            server.answer(status)
            try told(run, key)
            XCTAssertFalse(run.shows("sheet-page"), status)
            XCTAssertEqual(chat(run), before)
        }
    }

    func testALateAnswerOpensNoChat() throws {
        let (run, server) = try start(["a": invite("Design Chat"), "b": invite("Kite Friends")]), before = chat(run), person = ClientSample.people[1].peer.id
        for close in ["sheet-close", "sheet-outside", "escape"] {
            try open(run, "https://t.me/+a", "Design Chat")
            try run.tap("sheet-primary")
            try run.settle("a request") { isLoading(run) }
            if close == "escape" { XCTAssertEqual(run.app.window?.send("escape"), true) } else { try run.corner(close) }
            try run.settle("no sheet") { !run.shows("sheet-page") }
            server.answer("joined", person)
            run.draw(5)
            XCTAssertEqual(chat(run), before, close)
        }
        try open(run, "https://t.me/+a", "Design Chat")
        try run.tap("sheet-primary")
        try run.settle("a request") { isLoading(run) }
        let old = run.app.screens["sheet"]
        try open(run, "https://t.me/+b", "Kite Friends")
        withExtendedLifetime(old) {
            server.answer("joined", person)
            run.draw(5)
        }
        XCTAssertTrue(run.shows("sheet-page"))
        XCTAssertFalse(isLoading(run))
        XCTAssertEqual(chat(run), before)
    }

    func testTheLastLinkWins() throws {
        let (run, server) = try start([:])
        run.app.visit("https://t.me/+slow")
        run.app.visit("tg://socks?server=socks.example.net&port=1080")
        try run.settle("the proxy") { run.shows("Connect") }
        server.slow.set(.single(ClientInvitation(invite("Design Chat"))))
        run.draw(5)
        XCTAssertTrue(run.shows("Connect"))
        run.app.visit("https://t.me/addlist/sample-weekend")
        try run.settle("the folder") { run.shows("modal-page") }
        XCTAssertFalse(run.shows("sheet-page"))
        try run.tap("modal-close")
        try run.settle("no folder") { !run.shows("modal-page") }
    }

    func testReturnJoinsAndAQuestionAboveTheSheetComesFirst() throws {
        let (run, server) = try start(["a": invite("Design Chat")]), window = try XCTUnwrap(run.app.window)
        XCTAssertFalse(window.takes("enter", modifiers: 0))
        try open(run, "https://t.me/+a", "Design Chat")
        XCTAssertTrue(window.takes("enter", modifiers: 0))
        try run.settle("a request") { server.calls.count == 1 }
        server.answer("flood")
        try run.settle("the reason") { !run.dialog.isEmpty }
        XCTAssertFalse(window.takes("enter", modifiers: 0))
        XCTAssertEqual(server.calls.count, 1)
        XCTAssertEqual(window.send("escape"), true)
        try run.settle("the sheet again") { run.dialog.isEmpty }
        XCTAssertTrue(run.shows("sheet-page"))
    }

    func testALinkLeavesAnOpenFormAsItWas() throws {
        let (run, _) = try start(["a": invite("Design Chat")])
        try run.sheet("proxy", "Proxy Settings") {
            for close in ["sheet-close", "escape"] {
                try open(run, "https://t.me/+a", "Design Chat")
                XCTAssertEqual(run.sheet, "Proxy Settings")
                if close == "escape" { XCTAssertEqual(run.app.window?.send("escape"), true) } else { try run.tap(close) }
                try run.settle("the form") { !run.shows("sheet-page") }
                XCTAssertTrue(run.shows("modal-page"), close)
            }
        }
    }

    func testAnotherAccountClosesTheSheet() throws {
        let run = try SampleApp(self)
        run.app.visit("https://t.me/+sample-design-chat")
        try run.settle("the invite") { run.shows("sheet-page") }
        let account = run.app.main?.account.id
        XCTAssertTrue(try XCTUnwrap(run.app.screens["settings"]).send("open", ["addAccount"]))
        try run.settle("another account") { run.app.main.map { $0.account.id != account } == true }
        run.draw(5)
        XCTAssertFalse(run.shows("sheet-page"))
        XCTAssertNil(run.app.screens["sheet"])
    }

    func testTheSheetIsAsHighAsItsContent() throws {
        let (run, _) = try start(["a": invite("Design Chat", people: ClientSample.people.map(\.peer)), "b": invite("Loom News", about: "The engine and its tools", facts: ["channel", "asks"]), "c": invite("Free Gifts", facts: ["asks"])])
        for (hash, title) in ["a": "Design Chat", "b": "Loom News", "c": "Free Gifts"] {
            try open(run, "https://t.me/+" + hash, title)
            run.draw(3)
            let page = try XCTUnwrap(run.app.screens["sheet"])
            XCTAssertEqual(page.root.kind.isScroll ? Double(page.root.contentSize.height) : 0, Double(page.size.height), accuracy: 1, title)
            XCTAssertEqual(run.app.window?.value("sheet").fields?["content"]?.asDouble ?? 0, Double(page.size.height), accuracy: 1, title)
        }
    }

    func testMarksAreShownInTheirOwnSize() throws {
        let (run, _) = try start(["a": invite("Free Gifts", facts: ["asks", "scam"]), "b": invite("Free Gifts", facts: ["asks", "fake"]), "c": invite("Loom News", facts: ["asks", "verified"])])
        for (hash, icon, isDrawn) in [("a", "icon.scam", true), ("b", "icon.fake", true), ("c", "icon.verifyDialog", false)] {
            run.app.visit("https://t.me/+" + hash)
            try run.settle(icon) { run.element(icon) != nil }
            let size = try XCTUnwrap(run.element(icon)).frame.size, drawn = run.app.screens["sheet"]?.images.natural[icon]
            XCTAssertEqual(drawn != nil, isDrawn, icon)
            XCTAssertEqual(Double(size.width), Double(drawn?.width ?? 16), accuracy: 2, icon)
            XCTAssertEqual(Double(size.height), 16, accuracy: 2, icon)
        }
    }

    func testTheSampleJoinsAGroupAndAsksForAChannel() throws {
        let run = try SampleApp(self, ["https://t.me/+sample-design-chat"], opensSettings: false)
        try run.settle("the invite") { run.shows("sheet-page") }
        try run.tap("sheet-primary")
        try run.settle("the group") { chat(run) == "Design Chat" }
        run.app.visit("https://t.me/+sample-design-chat")
        run.draw(10)
        XCTAssertFalse(run.shows("sheet-page"), "a member sees the chat at once")
        try open(run, "https://t.me/+sample-loom-news", "Loom News")
        try run.tap("sheet-primary")
        try told(run, "RequestJoin.Sent")
        XCTAssertEqual(chat(run), "Design Chat")
    }
}
