@testable import ClientApp
import Foundation
import Postbox
import SettingsRules
import TelegramCore
import XCTest

final class ClientRouteTests: XCTestCase {
    private func peer(_ namespace: PeerId.Namespace, _ id: Int64) -> ClientRoute.Target { .peer(PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))) }

    private func check(_ routes: [(String, ClientRoute)], line: UInt = #line) {
        for (link, route) in routes { XCTAssertEqual(ClientRoute(link), route, link, line: line) }
    }

    func testChatLinksNameAPeerAndAMessage() {
        let channel = peer(Namespaces.Peer.CloudChannel, 123), user = peer(Namespaces.Peer.CloudUser, 42)
        check([
            ("tg://resolve?domain=durov", .chat(.name("durov"), message: nil)),
            ("TG://resolve?domain=durov&post=12", .chat(.name("durov"), message: 12)),
            ("tg://resolve&domain=durov", .chat(.name("durov"), message: nil)),
            ("tg://resolve?domain=durov&post=12&comment=34", .chat(.name("durov"), message: 12)),
            ("tg://resolve?phone=15550100145", .chat(.phone("15550100145"), message: nil)),
            ("tg://privatepost?channel=123&post=45", .chat(channel, message: 45)),
            ("tg://user?id=42", .chat(user, message: nil)),
            ("tg://openmessage?user_id=42&message_id=7", .chat(user, message: 7)),
            (" https://t.me/durov ", .chat(.name("durov"), message: nil)),
            ("https://T.me/durov/12", .chat(.name("durov"), message: 12)),
            ("http://telegram.me/durov/", .chat(.name("durov"), message: nil)),
            ("https://durov.t.me", .chat(.name("durov"), message: nil)),
            ("https://t.me/c/123/45", .chat(channel, message: 45)),
            ("https://t.me/c/123/10/45", .chat(channel, message: 45)),
            ("https://t.me/+15550100145", .chat(.phone("15550100145"), message: nil)),
        ])
    }

    func testChatLinksCarryAStartParameterOrADraft() {
        let start = ClientRoute.Action.start("Ab_c-1")
        check([
            ("tg://resolve?domain=kite_helper_bot&start=Ab_c-1", .chat(.name("kite_helper_bot"), message: nil, action: start)),
            ("https://t.me/kite_helper_bot?start=Ab_c-1", .chat(.name("kite_helper_bot"), message: nil, action: start)),
            ("https://t.me/kite_helper_bot?start", .chat(.name("kite_helper_bot"), message: nil)),
            ("https://t.me/kite_helper_bot?start=a%20b", .chat(.name("kite_helper_bot"), message: nil)),
            ("https://t.me/kite_helper_bot?start=" + String(repeating: "a", count: 65), .chat(.name("kite_helper_bot"), message: nil)),
            ("tg://resolve?domain=mira&text=See%20you%0Aat%20seven", .chat(.name("mira"), message: nil, action: .write("See you\nat seven"))),
            ("https://t.me/mira?text=%40gif%20cat", .chat(.name("mira"), message: nil, action: .write(" @gif cat"))),
            ("https://t.me/mira?text=a%00b%1Bc", .chat(.name("mira"), message: nil, action: .write("abc"))),
            ("https://t.me/mira?text=%20%0A", .chat(.name("mira"), message: nil)),
            ("https://t.me/+15550100145?text=Hi", .chat(.phone("15550100145"), message: nil, action: .write("Hi"))),
        ])
    }

    func testLinksNameAProfileOrAUser() {
        let user = ClientRoute.Target.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2)))
        check([
            ("https://t.me/mira?profile", .chat(.name("mira"), message: nil, action: .profile)),
            ("tg://resolve?domain=mira&profile", .chat(.name("mira"), message: nil, action: .profile)),
            ("https://t.me/@id2", .chat(user, message: nil)),
            ("https://t.me/@id0", .rejected),
            ("https://t.me/@idmira", .rejected),
        ])
    }

    func testShareLinksKeepTheAddressAndTheText() {
        for link in ["https://t.me/share/url?url=https%3A%2F%2Fexample.org%2Fa&text=Read+this", "tg://msg_url?url=https%3A%2F%2Fexample.org%2Fa&text=Read+this"] { check([(link, .share("https://example.org/a\nRead this"))]) }
        check([
            ("https://t.me/share/url?url=https://example.org", .share("https://example.org")),
            ("tg://msg_url?url=%40gif%20cat", .rejected),
            ("tg://msg_url?url=", .rejected),
        ])
    }

    func testInviteLinksKeepTheirHash() {
        check(["tg://join?invite=AbC_d-1", "https://t.me/+AbC_d-1", "https://telegram.dog/joinchat/AbC_d-1"].map { ($0, .invite("AbC_d-1")) })
        check(["tg://call?slug=AbC_d-1", "https://t.me/call/AbC_d-1"].map { ($0, .call("AbC_d-1")) })
        check(["tg://addlist?slug=AbC_d-1", "https://t.me/addlist/AbC_d-1"].map { ($0, .folder("AbC_d-1")) })
    }

    func testProxyLinksKeepTheServer() {
        let secret = Data(0 ..< 16), socks = ProxyServerSettings(host: "socks.example.com", port: 1080, connection: .socks5(username: "us+er name", password: "p&ss=w+rd"))
        let plain = ProxyServerSettings(host: "192.0.2.7", port: 1081, connection: .socks5(username: nil, password: nil))
        let mtproxy = ProxyServerSettings(host: "proxy.example.com", port: 443, connection: .mtp(secret: secret)), web = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: secret, path: "office"))
        check([socks, plain, mtproxy, web].map { (ClientProxies.link($0), .proxy($0)) })
        check(["a.example&server=b.example", "[2001:db8::1]", "прокси.example", "100%25.example"].map { host in
            let server = ProxyServerSettings(host: host, port: 1080, connection: .socks5(username: nil, password: nil))
            return (ClientProxies.link(server), .proxy(server))
        })
        check([("https://t.me/socks?server=192.0.2.7&port=1081", .proxy(plain)), ("https://t.me/proxy?server=proxy.example.com&port=443&secret=000102030405060708090a0b0c0d0e0f", .proxy(mtproxy))])
    }

    func testOtherAddressesGoToTheSystem() throws {
        for link in ["https://example.org/a?b=1", "http://example.org", "mailto:a@example.org", "tel:+15550100145", "https://t.me/addstickers/Animals", "https://t.me/s/durov", "https://t.me.example.org/durov", "https://t.me@example.org/durov"] {
            check([(link, .web(try XCTUnwrap(URL(string: link))))])
        }
    }

    func testCommandsWithoutAPageAreUnsupported() {
        check(["tg://addstickers?set=Animals", "tg://login?code=12345", "tg://settings", "tg://something"].map { ($0, .unsupported) })
    }

    func testMalformedAndUnsafeLinksAreRejected() {
        check([
            "", "durov", "tg:", "tg://", "tg://resolve", "tg://resolve?domain=du rov", "tg://resolve?domain=../a", "tg://resolve?domain=durov\nx", "tg://privatepost?channel=-5&post=1", "tg://user?id=abc",
            "tg://join", "tg://join?invite=a/b", "https://t.me/joinchat/a%2Fb", "tg://addlist?slug=a/b", "https://t.me/proxy?server=proxy.example.com",
            "tg://proxy?server=proxy.example.com&port=443&secret=zz", "tg://socks?server=&port=1080", "tg://socks?server=a/b&port=1080", "tg://socks?server=socks.example.com&port=0", "tg://socks?server=socks.example.com&port=70000",
            "javascript:alert(1)", "file:///etc/passwd", "data:text/html,a", "ssh://example.org", "tg://resolve?domain=" + String(repeating: "a", count: 5000),
        ].map { ($0, .rejected) })
    }

    func testLinksAreTakenOutOfTheArguments() {
        let options = ClientOptions(["--sample", "tg://join?invite=a", "--type", "https://example.org", "--theme", "Night", "https://t.me/durov", "--", "file:///etc/passwd", "--sample"])
        XCTAssertEqual(options.links, ["tg://join?invite=a", "https://t.me/durov", "file:///etc/passwd", "--sample"])
        XCTAssertEqual(options.rest, ["--type", "https://example.org", "--theme", "Night"])
        XCTAssertTrue(options.sample)
    }

    func testOnlyAClientWithItsUsualFolderOpensTheLinksOfTheSystem() {
        for arguments in [[], ["--production"], ["--theme", "Night"], ["--", "tg://resolve?domain=durov"]] { XCTAssertTrue(ClientOptions(arguments).opensSystemLinks, "\(arguments)") }
        for arguments in [["--sample"], ["--root", "folder"], ["--walk", "3"], ["--shot", "a.png"]] { XCTAssertFalse(ClientOptions(arguments).opensSystemLinks, "\(arguments)") }
    }
}
