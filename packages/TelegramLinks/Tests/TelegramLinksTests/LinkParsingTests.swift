import XCTest
import TelegramCore
@testable import TelegramLinks

final class LinkParsingTests: XCTestCase {
    private let enabled = InAppLinkParsingOptions(hasContext: true, hasOpenInfo: true, hasHashtag: true, hasCommand: true, hasApplyProxy: true)

    private func parse(_ value: String, options: InAppLinkParsingOptions? = nil) -> ParsedInAppLink {
        parseInAppLink(value as NSString, options: options ?? enabled)
    }

    private func assertPeer(_ value: String, username: String, post: Int32? = nil, action: ParsedChatLinkAction? = nil, options: InAppLinkParsingOptions? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .followResolvedName(_, actualName, actualPost, _, actualAction) = parse(value, options: options) else {
            return XCTFail("Expected a peer link: \(value)", file: file, line: line)
        }
        XCTAssertEqual(actualName, username, file: file, line: line)
        XCTAssertEqual(actualPost, post, file: file, line: line)
        XCTAssertEqual(actualAction, action, file: file, line: line)
    }

    private func assertExternal(_ links: String..., options: InAppLinkParsingOptions? = nil, line: UInt = #line) {
        for link in links {
            guard case let .external(value, _) = parse(link, options: options) else {
                XCTFail("Expected an external link: \(link)", line: line)
                continue
            }
            XCTAssertEqual(value, link, line: line)
        }
    }

    private func assertNothing(_ value: String, options: InAppLinkParsingOptions? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard case .nothing = parse(value, options: options) else {
            return XCTFail("Expected nothing: \(value)", file: file, line: line)
        }
    }

    func testAddressedLinksIncludeEveryTelegramHostWithoutScheme() {
        for value in ["t.me/durov", "telegram.me/durov", "telegram.dog/+inviteHash", "Telegram.Me/joinchat/inviteHash", "https://telegram.me/durov", "tg://resolve?domain=durov", "@durov"] {
            XCTAssertTrue(isAddressedTelegramLink(value), value)
        }
        for value in ["durov", "telegram.me.example.com/durov", "/start", "#telegram", ""] {
            XCTAssertFalse(isAddressedTelegramLink(value), value)
        }
    }

    func testBotInvitationLinks() {
        for value in ["https://t.me/botinvite/Some_Bot", "t.me/botinvite/Some_Bot", "tg://botinvite?username=Some_Bot"] {
            guard case let .botInvite(_, username) = parse(value) else {
                XCTFail("Expected a bot invitation: \(value)")
                continue
            }
            XCTAssertEqual(username, "Some_Bot")
        }
    }

    func testBotInvitationLinksRejectInvalidTargets() {
        for value in ["https://t.me/botinvite/", "https://t.me/botinvite/a/b", "https://t.me/botinvite/a%2Fb", "https://t.me/botinvite/@Some_Bot", "tg://botinvite", "tg://botinvite?username=a&username=b", "tg://botinvite/path?username=Some_Bot"] {
            assertNothing(value)
        }
        assertExternal("https://t.me.example.com/botinvite/Some_Bot")
        assertNothing("tg://botinvite?username=Some_Bot", options: .init())
        assertExternal("https://t.me/botinvite/Some_Bot", options: .init())
    }

    func testSubdomainLinkKeepsItsQueryWithoutASlash() {
        guard case let .followResolvedName(_, username, _, _, action) = parse("https://somebot.t.me?start=ref"),
              case .start("ref", _) = action else {
            return XCTFail("Lost the start parameter")
        }
        XCTAssertEqual(username, "somebot")
    }

    func testTrailingSlashKeepsInviteAndSlugLinks() {
        guard case .joinchat(_, "abc") = parse("https://t.me/joinchat/abc/") else {
            return XCTFail("Expected an invite link")
        }
        for value in ["https://t.me/$bill/", "https://t.me/invoice/bill/"] {
            guard case .invoice(_, "bill") = parse(value) else {
                XCTFail("Expected an invoice: \(value)")
                continue
            }
        }
    }

    func testTrailingSlashKeepsPackLanguageBoostAndWallpaperLinks() {
        for ending in ["/", "/?utm_source=site"] {
            guard case .stickerPack(_, .stickers("cats"), _) = parse("https://t.me/addstickers/cats" + ending) else { return XCTFail("Expected stickers: \(ending)") }
            guard case .stickerPack(_, .emoji("cats"), _) = parse("https://t.me/addemoji/cats" + ending) else { return XCTFail("Expected emoji: \(ending)") }
            guard case .applyLocalization(_, "en") = parse("https://t.me/setlanguage/en" + ending) else { return XCTFail("Expected a language: \(ending)") }
            guard case .boost(_, "alice") = parse("https://t.me/boost/alice" + ending) else { return XCTFail("Expected a boost: \(ending)") }
        }
        guard case let .wallpaper(_, .slug(slug, settings)) = parse("https://t.me/bg/abcdefghijklmnopqrstuvwxyz1234/?mode=blur") else { return XCTFail("Expected a wallpaper") }
        XCTAssertEqual(slug, "abcdefghijklmnopqrstuvwxyz1234")
        XCTAssertTrue(settings.blur)
    }

    func testTelegramDomainsAndSubdomains() {
        for domain in ["t.me", "telegram.me", "telegram.dog"] {
            assertPeer("https://\(domain)/alice/42", username: "alice", post: 42)
        }
        assertPeer("https://alice.t.me/42", username: "alice", post: 42)
        assertPeer("@alice", username: "alice")
        assertPeer("TG://resolve?domain=alice&post=42", username: "alice", post: 42)
    }

    func testTrailingSlashKeepsTheTarget() {
        guard case let .joinchat(_, hash) = parse("https://t.me/+AbCdEf/") else {
            return XCTFail("Expected an invite link")
        }
        XCTAssertEqual(hash, "AbCdEf")
        assertPeer("https://t.me/+1112223333/", username: "1112223333")
        assertPeer("https://t.me/alice/42/", username: "alice", post: 42)
        assertPeer("https://t.me/c/123/45/", username: "_private_123", post: 45)
    }

    func testAnEmojiBeforeTheHostIsNotATelegramLink() {
        for value in ["tg:🚀t.me/durov", "tg://🚀t.me/durov", "tg://🚀telegram.me/durov", "🚀t.me/durov", "https://🚀t.me/durov"] {
            if case .followResolvedName = parse(value) { XCTFail("Opened a chat: \(value)") }
        }
        assertPeer("tg://t.me/durov", username: "durov")
        assertPeer("https://t.me/durov", username: "durov")
    }

    func testATelegramHostInThePathOfAnotherSiteIsNotATelegramLink() {
        assertExternal("x.com/t.me/durov", "x.com//t.me/durov", "bit.ly/t.me/+AbCdEf", "m.vk.co/t.me/durov", "x.com/telegram.me/durov", "x.com/telegram.dog/durov", "ftp://t.me/durov", "t.me/s/telegram.me/durov")
        guard case .unsupportedScheme = parse("tg://a/t.me/durov") else { return XCTFail("Expected an unsupported scheme") }
        for domain in ["t.me", "telegram.me", "telegram.dog"] {
            for scheme in ["", "//", "tg://", "http://", "https://"] {
                assertPeer("\(scheme)\(domain)/durov", username: "durov")
            }
        }
    }

    func testTelegramHostIgnoresCase() {
        for value in ["T.me/Alice", "T.ME/Alice", "https://T.me/Alice", "HTTPS://T.ME/Alice", "Telegram.me/Alice", "https://Telegram.Dog/Alice", "Alice.T.me", "https://Alice.T.Me"] {
            assertPeer(value, username: "Alice")
        }
        assertPeer("https://T.me/Alice/42", username: "Alice", post: 42)
        guard case let .joinchat(link, hash) = parse("T.me/+AbCdEf") else {
            return XCTFail("Expected an invite link")
        }
        XCTAssertEqual(link, "t.me/+AbCdEf")
        XCTAssertEqual(hash, "AbCdEf")
        assertExternal("https://Example.com/T.me/Alice", "https://Not-T.me/Alice", "Example.com/?to=T.me/Alice", "https://user:T.ME@Example.com:443/path", "https://Alice.T.Me@Example.com:443/path")
        assertPeer("https://Alice.T.Me:443", username: "Alice")
        assertPeer("https://Alice.T.Me:443/42", username: "Alice", post: 42)
        assertPeer("https://www.T.Me:443/Alice/42", username: "Alice", post: 42)
        assertPeer("https://somebot.T.Me:443?start=ref", username: "somebot", action: .start(parameter: "ref", behavior: .none))
        for value in ["https://Alice.T.Me:443/path", "https://user:PASS@Alice.T.Me:443/path"] {
            assertPeer(value, username: "Alice", action: .makeWebview(appname: "path", command: nil))
        }
        let loweredPortCases = [
            ("https://T.ME:443/alice", "https://t.me:443/alice"),
            ("https://Telegram.Me:443/alice", "https://telegram.me:443/alice"),
            ("https://Telegram.Dog:443/alice", "https://telegram.dog:443/alice"),
            ("https://user:PASS@T.ME:443/alice", "https://user:PASS@t.me:443/alice"),
            ("https://user:PASS@T.ME/alice", "https://user:PASS@t.me/alice"),
            ("https://user:PASS@Telegram.Dog:443/alice", "https://user:PASS@telegram.dog:443/alice"),
            ("https://T.ME:443/T.ME", "https://t.me:443/T.ME"),
            ("T.ME:443/alice", "t.me:443/alice"),
            ("https://T.ME:/alice", "https://t.me:/alice"),
        ]
        for (input, expected) in loweredPortCases {
            guard case let .external(actual, _) = parse(input) else {
                XCTFail("Expected an external link: \(input)")
                continue
            }
            XCTAssertEqual(actual, expected, input)
        }
    }

    func testFreeMessageLinks() {
        let cases = [
            ("t.me/user?free=AAAA", "user", "AAAA"),
            ("tg://resolve?username=user&free=AAAA", "user", "AAAA"),
            ("t.me/+1112223333?free=AAAA", "1112223333", "AAAA"),
            ("tg://resolve?phone=1112223333&free=AAAA", "1112223333", "AAAA"),
            ("https://t.me/user?free=AbC_123-xy", "user", "AbC_123-xy"),
            ("https://t.me/+1112223333?free=AbC_123-xy", "1112223333", "AbC_123-xy"),
            ("tg://resolve?domain=user&free=AbC_123-xy", "user", "AbC_123-xy"),
            ("TG://resolve?username=user&free=AbC%2B123%3D", "user", "AbC+123=")
        ]
        for (value, expectedTarget, expectedToken) in cases {
            guard case let .noPaidMessagesToken(link, target, token) = parse(value) else {
                XCTFail("Expected a free message link: \(value)")
                continue
            }
            XCTAssertEqual(link, normalizeURLScheme(value as NSString) as String)
            XCTAssertEqual(target, expectedTarget, value)
            XCTAssertEqual(token, expectedToken, value)
        }
    }

    func testContactLinksPreserveFreeMessageToken() {
        for value in ["https://t.me/contact/XXXX:YYYZZZ?free=AABBCC", "tg://contact?token=XXXX%3AYYYZZZ&free=AABBCC"] {
            guard case let .contactToken(_, token, freeToken) = parse(value) else {
                XCTFail("Expected contact link: \(value)")
                continue
            }
            XCTAssertEqual(token, "XXXX:YYYZZZ")
            XCTAssertEqual(freeToken, "AABBCC")
        }
        for value in ["t.me/contact/XXXX:YYYZZZ", "tg://contact?token=XXXX:YYYZZZ&free="] {
            guard case let .contactToken(_, token, freeToken) = parse(value) else {
                XCTFail("Expected ordinary contact link: \(value)")
                continue
            }
            XCTAssertEqual(token, "XXXX:YYYZZZ")
            XCTAssertNil(freeToken)
        }
    }

    func testContactLinksRequireNavigation() {
        for options in [InAppLinkParsingOptions(), InAppLinkParsingOptions(hasContext: true), InAppLinkParsingOptions(hasOpenInfo: true)] {
            assertExternal("https://t.me/contact/XXXX:YYYZZZ?free=AABBCC", options: options)
            assertNothing("tg://contact?token=XXXX:YYYZZZ&free=AABBCC", options: options)
        }
    }

    func testFreeMessageLinksRequireTokenAndNavigation() {
        for query in ["free", "free="] {
            assertPeer("https://t.me/user?\(query)", username: "user")
            assertPeer("https://t.me/+1112223333?\(query)", username: "1112223333")
            assertPeer("tg://resolve?domain=user&\(query)", username: "user")
            assertPeer("tg://resolve?phone=1112223333&\(query)", username: "1112223333")
        }
        for options in [InAppLinkParsingOptions(), InAppLinkParsingOptions(hasContext: true), InAppLinkParsingOptions(hasOpenInfo: true)] {
            for value in ["https://t.me/user?free=AAAA", "https://t.me/+1112223333?free=AAAA"] {
                assertExternal(value, options: options)
            }
            for value in ["tg://resolve?username=user&free=AAAA", "tg://resolve?domain=user&free=AAAA", "tg://resolve?phone=1112223333&free=AAAA"] {
                assertNothing(value, options: options)
            }
        }
        assertNothing("tg://resolve?free=AAAA")
    }

    func testContextAndCallbackAvailabilityPreservesFallback() {
        for options in [InAppLinkParsingOptions(), InAppLinkParsingOptions(hasContext: true), InAppLinkParsingOptions(hasOpenInfo: true)] {
            assertExternal("https://t.me/alice", options: options)
            assertNothing("tg://resolve?domain=alice", options: options)
        }
        guard case let .external(value, confirm) = parse("https://example.com", options: InAppLinkParsingOptions(confirm: true)) else {
            return XCTFail("Expected external link")
        }
        XCTAssertEqual(value, "https://example.com")
        XCTAssertTrue(confirm)
    }

    func testCommandsAndHashtagsRequireOnlyTheirCallbackCapability() {
        guard case let .botCommand(command) = parse("/help", options: InAppLinkParsingOptions(hasCommand: true)) else {
            return XCTFail("Expected command")
        }
        XCTAssertEqual(command, "/help")
        guard case .external("/help", true) = parse("/help", options: InAppLinkParsingOptions(hasCommand: true, confirm: true)) else {
            return XCTFail("A link with other words is no command")
        }
        for value in ["#topic", "$topic"] {
            guard case let .hashtag(tag) = parse(value, options: InAppLinkParsingOptions(hasHashtag: true)) else {
                return XCTFail("Expected hashtag")
            }
            XCTAssertEqual(tag, value)
        }
        for value in ["/help", "#topic"] {
            guard case .external = parse(value, options: InAppLinkParsingOptions()) else {
                return XCTFail("Missing callbacks must preserve external fallback")
            }
        }
    }

    func testChatActionPayloads() {
        assertPeer("https://t.me/alice?start=hello%20world", username: "alice", action: .start(parameter: "hello world", behavior: .none))
        assertPeer("tg://resolve?domain=alice&text=hello%20world", username: "alice", action: .inputText(text: "hello world", behavior: .automatic))
        assertPeer("tg://resolve?phone=%2B1112223333&text=hello%20world", username: "1112223333", action: .inputText(text: "hello world", behavior: .automatic))
        for link in ["tg://resolve?domain=alice&", "https://t.me/alice?"] {
            for name in ["voicechat", "videochat", "livestream"] {
                assertPeer(link + name, username: "alice", action: .joinVoiceChat(nil))
                assertPeer(link + name + "=abc", username: "alice", action: .joinVoiceChat("abc"))
            }
        }
        assertPeer("tg://resolve?domain=alice&startapp", username: "alice", action: .makeWebview(appname: "", command: nil))
        assertPeer("tg://resolve?domain=alice&attach=bot&choose=users+groups", username: "alice", action: .attachBot("bot", nil, ["bot"]))
        assertPeer("tg://resolve?domain=alice&direct", username: "alice", action: .direct)
        assertPeer("https://t.me/alice/app?startapp=payload", username: "alice", action: .makeWebview(appname: "app", command: "payload"))
        assertPeer("https://t.me/alice/a/4", username: "alice", action: .album(album: 4, mode: .stories))
        assertPeer("https://t.me/alice/c/5", username: "alice", action: .album(album: 5, mode: .gifts))
    }

    func testMiniAppLinks() {
        for link in ["https://t.me/alice/app", "t.me/alice?startapp", "t.me/alice?startApp", "tg://resolve?domain=alice&appname=app", "https://t.me/alice?attach=bot"] { XCTAssertTrue(opensMiniApp(link), link) }
        for link in ["https://t.me/alice", "https://t.me/alice/42", "https://t.me/alice?start=app", "https://example.org/alice/app"] { XCTAssertFalse(opensMiniApp(link), link) }
    }

    func testADraftThatStartsWithAMentionGetsASpace() {
        for link in ["tg://resolve?domain=alice&text=", "tg://resolve?phone=1112223333&text=", "https://t.me/alice?text=", "https://t.me/+1112223333?text="] {
            for (text, draft) in [("@gif%20cat", " @gif cat"), ("%40gif%20cat", " @gif cat"), ("%20@gif", " @gif"), ("hi%20@bob", "hi @bob")] {
                assertPeer(link + text, username: link.contains("alice") ? "alice" : "1112223333", action: .inputText(text: draft, behavior: .automatic))
            }
        }
    }

    func testAttachLinksOpenTheNamedBotWithItsParameter() {
        for link in ["https://t.me/alice?attach=bot&startattach=foo", "tg://resolve?domain=alice&attach=bot&startattach=foo"] {
            assertPeer(link, username: "alice", action: .attachBot("bot", "foo", ["bot"]))
        }
        assertPeer("https://t.me/+1112223333?attach=bot&startattach=foo", username: "1112223333", action: .attachBot("bot", "foo", ["bot"]))
        assertPeer("https://t.me/alice?attach=bot&startattach", username: "alice", action: .attachBot("bot", nil, ["bot"]))
    }

    func testAlbumAndCollectionQueriesOpenTheSameTabAsTheirPaths() {
        assertPeer("https://t.me/alice?album=4", username: "alice", action: .album(album: 4, mode: .stories))
        assertPeer("https://t.me/alice?collection=5", username: "alice", action: .album(album: 5, mode: .gifts))
        assertPeer("https://alice.t.me/?album=4", username: "alice", action: .album(album: 4, mode: .stories))
    }

    func testPhoneLinksOpenTheAttachedBotInBothForms() {
        for link in ["https://t.me/+1112223333?", "tg://resolve?phone=+1112223333&"] {
            assertPeer(link + "attach=bot&startattach=x", username: "1112223333", action: .attachBot("bot", "x", ["bot"]))
            assertPeer(link + "text=hi&attach=bot", username: "1112223333", action: .attachBot("bot", nil, ["bot"]))
        }
    }

    func testMessageShareLinksShareTheirAddress() {
        for link in ["https://t.me/msg/url?", "https://t.me/msg/url/?", "t.me/msg/url?"] {
            guard case let .shareUrl(_, url, text) = parse(link + "url=https%3A%2F%2Fexample.com&text=two+words") else {
                XCTFail("Expected a share link: \(link)")
                continue
            }
            XCTAssertEqual(url, "https://example.com")
            XCTAssertEqual(text, "two words")
        }
        assertPeer("https://t.me/msg", username: "msg")
        assertPeer("https://t.me/msg/42", username: "msg", post: 42)
    }

    func testWebLoginLinksCarryTheirCode() {
        for link in ["https://t.me/login/12345", "https://t.me/login/12345/", "https://t.me/login/12345?a=b"] {
            guard case let .loginCode(_, code) = parse(link) else {
                XCTFail("Expected a login code: \(link)")
                continue
            }
            XCTAssertEqual(code, "12345")
        }
        assertPeer("https://t.me/login", username: "login")
    }

    func testSourceMessageTimecodesAndPollOptions() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        let messageId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7)
        var options = enabled
        options.messageId = messageId
        assertPeer("https://t.me/alice/42", username: "alice", post: 42, action: .source(messageId, nil), options: options)
        assertPeer("https://t.me/alice/42?t=1h2m3s", username: "alice", post: 42, action: .openMedia(3723))
        assertPeer("https://t.me/c/123/42?t=90", username: "_private_123", post: 42, action: .openMedia(90))
        assertPeer("https://t.me/alice/42?t=90&option=AQ", username: "alice", post: 42, action: .pollOption(Data([1])))
    }

    func testSlashesAndQuestionMarksInTheQueryDoNotChangeTheTarget() {
        for text in ["24/7", "Why?"] {
            assertPeer("https://t.me/alice?text=\(text)", username: "alice", action: .inputText(text: text, behavior: .automatic))
        }
        assertPeer("https://t.me/alice/42?x=a/b", username: "alice", post: 42)
        assertPeer("https://t.me/c/123/42?x=a/b?", username: "_private_123", post: 42)
    }

    func testOtherParametersDoNotChangeTheTarget() {
        for query in ["", "?utm_source=site", "?fbclid=a/b", "?single&x=1#top", "#top"] {
            guard case let .joinchat(link, "abc") = parse("https://t.me/joinchat/abc" + query) else { return XCTFail("Expected an invite: \(query)") }
            XCTAssertEqual(link, "https://t.me/joinchat/abc" + query)
            guard case .stickerPack(_, .stickers("cats"), _) = parse("https://t.me/addstickers/cats" + query) else { return XCTFail("Expected stickers: \(query)") }
            guard case .stickerPack(_, .emoji("cats"), _) = parse("t.me/addemoji/cats" + query) else { return XCTFail("Expected emoji: \(query)") }
            guard case .applyLocalization(_, "en") = parse("https://t.me/setlanguage/en" + query) else { return XCTFail("Expected a language: \(query)") }
            guard case .boost(_, "alice") = parse("https://t.me/boost/alice" + query) else { return XCTFail("Expected a boost: \(query)") }
            assertPeer("https://t.me/alice" + query, username: "alice")
            assertPeer("https://t.me/alice/42" + query, username: "alice", post: 42)
        }
        for query in ["x=1", "x=a/b"] {
            guard case .boost(_, "_private_123") = parse("https://t.me/boost?c=123&" + query) else { return XCTFail("The query names a private channel: \(query)") }
        }
        guard case .shareUrl(_, "https://example.com/#part", "Hi") = parse("https://t.me/share/url?url=https://example.com/#part&text=Hi") else { return XCTFail("Shared addresses keep their fragment") }
    }

    func testFlagsWorkNextToOtherParameters() {
        for query in ["?startapp&mode=compact", "?mode=compact&startapp"] {
            assertPeer("https://t.me/alice" + query, username: "alice", action: .makeWebview(appname: "", command: nil))
        }
        assertPeer("https://t.me/alice?videochat&x=1", username: "alice", action: .joinVoiceChat(nil))
        assertPeer("https://t.me/alice?videochat&text=hi", username: "alice", action: .inputText(text: "hi", behavior: .automatic))
        assertPeer("https://t.me/alice?direct&x=1", username: "alice", action: .direct)
        for link in ["https://t.me/alice?boost&x=1", "https://t.me/alice?x&boost", "tg://resolve?domain=alice&boost"] {
            guard case .boost(_, "alice") = parse(link) else { return XCTFail("Expected a boost: \(link)") }
        }
        for query in ["?boost&single", "?single&boost", "?x&y&boost"] {
            guard case .boost(_, "_private_123") = parse("https://t.me/c/123" + query) else { return XCTFail("Expected a boost: \(query)") }
        }
        for (link, profile) in [("https://t.me/alice?text=hi&profile", true), ("https://t.me/alice?profile&text=hi", true), ("https://t.me/alice?Profile", true), ("https://t.me/profile", false), ("https://t.me/profile/42", false)] {
            guard case let .followResolvedName(_, _, _, forceProfile, _) = parse(link) else { return XCTFail("Expected a peer: \(link)") }
            XCTAssertEqual(forceProfile, profile, link)
        }
        for name in ["direct", "livestream", "startattach", "startapp"] {
            assertPeer("https://t.me/" + name, username: name)
        }
    }

    func testStartingABotTakesPrecedenceOverADraftInAnyOrder() {
        let start = ParsedChatLinkAction.start(parameter: "abc", behavior: .none)
        for index in 0 ..< 32 {
            for query in ["start=abc&text=hi", "text=hi&start=abc"] {
                assertPeer("tg://resolve?domain=alice&\(query)&x\(index)=1", username: "alice", action: start)
                assertPeer("https://t.me/alice?\(query)&x\(index)=1", username: "alice", action: start)
            }
        }
    }

    func testSchemeMessageLinksKeepThePollOption() {
        for query in ["option=AQ", "option=AQ&t=90"] {
            assertPeer("tg://resolve?domain=alice&post=42&\(query)", username: "alice", post: 42, action: .pollOption(Data([1])))
            assertPeer("tg://privatepost?channel=123&post=42&\(query)", username: "_private_123", post: 42, action: .pollOption(Data([1])))
        }
        assertPeer("tg://resolve?domain=alice&option=AQ", username: "alice")
    }

    func testMessageLinksUseTheSameMediaTimestamp() {
        assertPeer("https://t.me/alice/42?t=10:23", username: "alice", post: 42, action: .openMedia(623))
        assertPeer("https://t.me/c/123/42?t=10%3A23", username: "_private_123", post: 42, action: .openMedia(623))
        assertPeer("tg://resolve?domain=alice&post=42&t=10:23", username: "alice", post: 42, action: .openMedia(623))
        assertPeer("tg://privatepost?channel=123&post=42&t=10m23s", username: "_private_123", post: 42, action: .openMedia(623))
        assertPeer("tg://resolve?domain=alice&t=90", username: "alice")
        assertPeer("tg://resolve?domain=alice&post=42&t=oops", username: "alice", post: 42)
        assertPeer("tg://privatepost?channel=123&post=42&t=90", username: "_private_123", post: 42, action: .openMedia(90))
        assertPeer("tg://resolve?domain=alice&post=42&t=10:23&start=abc", username: "alice", post: 42, action: .start(parameter: "abc", behavior: .none))
        assertPeer("https://t.me/alice/42?t=0:0", username: "alice", post: 42, action: .openMedia(0))
        assertPeer("https://t.me/alice/42?t=35791394:07", username: "alice", post: 42, action: .openMedia(Int32.max))
    }

    func testOutOfRangeTimecodesAreIgnored() {
        let outOfRange = [
            "35791394:08", "1:234", "1:", ":10", "-1", "", "oops", "99999999999999999999",
            "3000000000000000h",
            "153722867280912931m",
            "9223372036854775807s",
            "2562047788015215h1000000m",
            "99999999999999999999h",
            "596524h",
            "596523h14m8s",
            "3000000000",
        ]
        for t in outOfRange {
            assertPeer("https://t.me/x/1?t=\(t)", username: "x", post: 1)
            assertPeer("https://t.me/c/123/42?t=\(t)", username: "_private_123", post: 42)
        }
        assertPeer("https://t.me/x/1?t=596523h14m7s", username: "x", post: 1, action: .openMedia(Int32.max))
        assertPeer("https://t.me/x/1?t=596523h", username: "x", post: 1, action: .openMedia(2147482800))
    }

    func testTopicsCommentsAndStories() {
        guard case let .comments(_, username, thread, comment) = parse("https://t.me/alice/42?comment=7") else {
            return XCTFail("Expected comments")
        }
        XCTAssertEqual(username, "alice")
        XCTAssertEqual(thread, 42)
        XCTAssertEqual(comment, 7)
        guard case let .topic(_, name, topic, post) = parse("https://t.me/c/123/4/42") else {
            return XCTFail("Expected private topic")
        }
        XCTAssertEqual(name, "_private_123")
        XCTAssertEqual(topic, 4)
        XCTAssertEqual(post, 42)
        guard case let .story(_, storyName, id, _) = parse("https://t.me/alice/s/9") else {
            return XCTFail("Expected story")
        }
        XCTAssertEqual(storyName, "alice")
        XCTAssertEqual(id, 9)
    }

    func testInvitesAndBotInvitation() {
        for url in ["https://t.me/+abc", "https://t.me/joinchat/abc", "tg://join?invite=abc"] {
            guard case let .joinchat(_, hash) = parse(url) else { return XCTFail("Expected invite: \(url)") }
            XCTAssertEqual(hash, "abc")
        }
        guard case let .inviteBotToGroup(_, name, action, rights, isChannel) = parse("tg://resolve?domain=bot&startchannel&admin=post_messages") else {
            return XCTFail("Expected bot invite")
        }
        XCTAssertEqual(name, "bot")
        XCTAssertNil(action)
        XCTAssertEqual(rights, "post_messages")
        XCTAssertTrue(isChannel)
    }

    func testSettingsDestinationsAndUnknownSections() {
        let cases: [(String, InAppSettingsSection)] = [
            ("tg://settings", .general),
            ("tg://settings/themes", .themes),
            ("tg://settings/devices", .devices(nil)),
            ("tg://settings/devices/terminate-sessions", .devices(.terminate_sessions)),
            ("tg://settings/devices/auto-terminate", .devices(.auto_terminate)),
            ("tg://settings/folders", .folders(nil)),
            ("tg://settings/folders/new", .folders(.new)),
            ("tg://settings/folders/edit", .folders(.edit)),
            ("tg://settings/privacy", .privacy(nil)),
            ("tg://settings/privacy/phone", .privacy(.phone)),
            ("tg://settings/privacy/calls", .privacy(.calls)),
            ("tg://settings/privacy/p2p", .privacy(.p2p)),
            ("tg://settings/privacy/forwards", .privacy(.forwards)),
            ("tg://settings/privacy/profile-photos", .privacy(.profile_photos)),
            ("tg://settings/privacy/bio", .privacy(.bio)),
            ("tg://settings/privacy/birthday", .privacy(.birthday)),
            ("tg://settings/privacy/gifts", .privacy(.gifts)),
            ("tg://settings/privacy/blocked", .privacy(.blocked)),
            ("tg://settings/privacy/passcode", .privacy(.passcode)),
            ("tg://settings/privacy/two-step", .privacy(.two_step)),
            ("tg://settings/privacy/email", .privacy(.email)),
            ("tg://settings/privacy/auto-delete", .privacy(.auto_delete(nil))),
            ("tg://settings/privacy/auto-delete/delete-all", .privacy(.auto_delete(.delete_all))),
            ("tg://settings/privacy/data-settings", .privacy(.data_settings)),
            ("tg://settings/privacy/saved-music", .privacy(.saved_music)),
            ("tg://settings/privacy/unknown", .privacy(nil)),
            ("tg://settings/phone_privacy", .phone_privacy),
            ("tg://settings/enable_log", .enable_log),
            ("tg://settings/password", .password),
            ("tg://settings/send-gift", .send_gift(nil)),
            ("tg://settings/send-gift/self", .send_gift(.self_)),
            ("tg://settings/ask-question", .ask_question),
            ("tg://settings/faq", .faq),
            ("tg://settings/privacy-policy", .privacy_policy),
            ("tg://settings/search", .search),
            ("tg://settings/business", .business(nil)),
            ("tg://settings/business/do-not-hide-ads", .business(.do_not_hide_ads)),
            ("tg://settings/stars", .stars(nil)),
            ("tg://settings/stars/top-up", .stars(.top_up)),
            ("tg://settings/stars/stats", .stars(.stats)),
            ("tg://settings/stars/gift", .stars(.gift)),
            ("tg://settings/stars/earn", .stars(.earn)),
            ("tg://settings/premium", .premium),
            ("tg://settings/language", .language),
            ("tg://settings/translation", .translation(nil)),
            ("tg://settings/translation/do-not-translate", .translation(.do_not_translate)),
            ("tg://settings/ton", .ton),
            ("tg://settings/appearance", .appearance(nil)),
            ("tg://settings/appearance/text-size", .appearance(.text_size)),
            ("tg://settings/appearance/wallpapers", .appearance(.wallpapers)),
            ("tg://settings/appearance/themes", .appearance(.themes)),
            ("tg://settings/appearance/color-theme", .appearance(.color_theme)),
            ("tg://settings/appearance/stickers-and-emoji", .appearance(.stickers_and_emoji(nil))),
            ("tg://settings/appearance/stickers-and-emoji/emoji", .appearance(.stickers_and_emoji(.emoji))),
            ("tg://settings/data", .data(nil)),
            ("tg://settings/data/storage", .data(.storage)),
            ("tg://settings/data/network", .data(.network)),
            ("tg://settings/data/auto-download", .data(.auto_download)),
            ("tg://settings/data/proxy", .data(.proxy(nil))),
            ("tg://settings/data/proxy/add", .data(.proxy(.add))),
            ("tg://settings/notifications", .notifications(nil)),
            ("tg://settings/notifications/include-channels", .notifications(.include_channels)),
            ("tg://settings/notifications/include-muted-chats", .notifications(.include_muted_chats)),
            ("tg://settings/notifications/count-unread-messages", .notifications(.count_unread_messages)),
            ("tg://settings/notifications/sound", .notifications(.sound)),
            ("tg://settings/notifications/message-effect", .notifications(.message_effect)),
            ("tg://settings/notifications/badge", .notifications(.badge)),
            ("tg://settings/notifications/show", .notifications(.show)),
            ("tg://settings/notifications/accounts", .notifications(.accounts)),
            ("tg://settings/notifications/new-contacts", .notifications(.new_contacts)),
            ("tg://settings/notifications/reset", .notifications(.reset)),
            ("tg://settings/notifications/groups/sound", .notifications(.groups(.sound))),
            ("tg://settings/notifications/private-chats/add-exception", .notifications(.private_chats(.add_exception))),
            ("tg://settings/notifications/channels/preview", .notifications(.channels(.preview))),
            ("tg://settings/notifications/stories/show-sender", .notifications(.stories(.show_sender))),
            ("tg://settings/notifications/reactions", .notifications(.reactions(nil))),
            ("tg://settings/notifications/reactions/messages", .notifications(.reactions(.messages))),
            ("tg://settings/calls", .calls(nil)),
            ("tg://settings/calls/start-call", .calls(.start_call)),
            ("tg://settings/edit-profile", .edit_profile(nil)),
            ("tg://settings/edit/username", .edit_profile(.username)),
            ("tg://settings/change-number", .change_number),
            ("tg://settings/my-stories", .my_stories),
            ("tg://settings/chat", .chat),
            ("tg://settings/privacy/phone-number", .privacy(.phone)),
            ("tg://settings/privacy/active-websites", .privacy(.data_settings)),
            ("tg://settings/privacy/last-seen", .privacy(.last_seen)),
            ("tg://settings/privacy/last-seen/never", .privacy(.last_seen)),
            ("tg://settings/privacy/voice/always", .privacy(.voice)),
            ("tg://settings/privacy/invites", .privacy(.invites)),
            ("tg://settings/privacy/2sv/change-email", .privacy(.two_step)),
            ("tg://settings/privacy/login-email", .privacy(.email)),
            ("tg://settings/login_email", .privacy(.email)),
            ("tg://settings/profile-color/name/use-gift", .edit_profile(nil)),
            ("tg://settings/profile-photo/use-emoji", .edit_profile(nil)),
            ("tg://settings/emoji-status", .general),
            ("tg://settings/unknown", .general),
            ("tg://settings/unknown/page", .general),
            ("tg://settings/", .general),
            ("tg://settings?source=site", .general),
            ("tg://settings/devices?source=site", .devices(nil)),
            ("tg://settings/auto_delete", .privacy(.auto_delete(nil))),
            ("tg://settings/folders/create", .folders(.new)),
            ("tg://settings/language/do-not-translate", .translation(.do_not_translate)),
            ("tg://settings/data/usage", .data(.network)),
            ("tg://settings/data/proxy/add-proxy", .data(.proxy(.add))),
            ("tg://settings/edit_profile", .edit_profile(nil)),
            ("tg://settings/edit/change-number", .change_number),
            ("tg://settings/change_number", .change_number),
            ("tg://settings/my-profile", .my_profile),
            ("tg://settings/qr-code", .qr_code),
            ("tg://settings/power-saving", .power_saving)
        ]
        for (url, expected) in cases {
            guard case let .settings(_, section) = parse(url) else { return XCTFail("Expected settings: \(url)") }
            XCTAssertEqual(section, expected)
        }
        guard case .nothing = parse("tg://settingsunknown") else { return XCTFail("Expected nothing") }
    }

    func testCompanionAndAgentLinksOpenTheDictatorPromo() {
        for url in ["tg://companion", "tg://agent", "tg://agent?ref=chat", "tg://companion/", "tg://dictator", "tg://dictator?connect=1", "tg://dictator/"] {
            guard case let .dictator(link) = parse(url) else { return XCTFail("Expected the Dictator promo: \(url)") }
            XCTAssertEqual(link, url)
        }
        for url in ["tg://agents", "tg://companionship", "tg://dictators"] {
            if case .dictator = parse(url) {
                XCTFail("Only the exact command opens the promo: \(url)")
            }
        }
    }

    func testStickerPackKindsAndPeerIdentifiers() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(9))
        var options = enabled
        options.peerId = peerId
        guard case let .stickerPack(_, source, actualPeer) = parse("https://t.me/addstickers/cats", options: options) else {
            return XCTFail("Expected stickers")
        }
        XCTAssertEqual(source, .stickers("cats"))
        XCTAssertEqual(actualPeer, peerId)
        guard case let .stickerPack(_, emoji, schemePeer) = parse("tg://addemoji?set=cats", options: options) else {
            return XCTFail("Expected emoji")
        }
        XCTAssertEqual(emoji, .emoji("cats"))
        XCTAssertNil(schemePeer)
    }

    func testProxyLinksAndMissingRequirements() {
        for url in ["tg://socks?server=localhost&port=1080&user=alice&pass=secret", "https://t.me/socks?server=localhost&port=1080&user=alice&pass=secret"] {
            guard case let .socks(_, settings) = parse(url) else { return XCTFail("Expected socks proxy") }
            XCTAssertEqual(settings.host, "localhost")
            XCTAssertEqual(settings.port, 1080)
            guard case let .socks5(username, password) = settings.connection else { return XCTFail("Expected SOCKS5") }
            XCTAssertEqual(username, "alice")
            XCTAssertEqual(password, "secret")
        }
        let secret = String(repeating: "01", count: 16)
        guard case let .socks(_, settings) = parse("tg://proxy?server=localhost&port=443&secret=\(secret)") else {
            return XCTFail("Expected MTProto proxy")
        }
        guard case .mtp = settings.connection else { return XCTFail("Expected MTProto") }
        guard case .socks = parse("tg://webproxy?server=example.com&secret=\(secret)") else {
            return XCTFail("Expected web proxy")
        }
        for url in ["tg://socks?server=localhost&port=bad", "tg://proxy?server=localhost&port=443&secret=invalid"] {
            guard case .nothing = parse(url) else { return XCTFail("Malformed proxy must not be accepted") }
        }
        assertNothing("tg://socks?server=localhost&port=1080", options: InAppLinkParsingOptions(hasContext: true))
        let (socks, matched) = proxySettings(from: "tg://socksExtra?server=ignored&SERVER=example.com&port=bad&PORT=1080&user=a%2Bb&pass=%2520")
        XCTAssertTrue(matched); XCTAssertEqual(socks?.host, "example.com"); XCTAssertEqual(socks?.port, 1080)
        guard case let .socks5(username, password)? = socks?.connection else { return XCTFail("Expected SOCKS5 settings") }
        XCTAssertEqual(username, "a+b"); XCTAssertEqual(password, "%20")
        let (mtp, mtpMatched) = proxySettings(from: "tg://proxy?server=localhost&port=443&secret=\(secret)")
        XCTAssertTrue(mtpMatched); guard case .mtp? = mtp?.connection else { return XCTFail("Expected MTProto settings") }
        for (url, expected) in [("tg://socks?server=localhost&port=bad", true), ("tg://socks?server=localhost&port=2147483648", true), ("tg://proxy?server=localhost&port=443&secret=invalid", false), ("https://t.me/socks?server=localhost&port=1080", false)] {
            let (settings, matched) = proxySettings(from: url); XCTAssertNil(settings, url); XCTAssertEqual(matched, expected, url)
        }
        let (upperSocks, upperSocksMatched) = proxySettings(from: "tg://SOCKS?server=Example.COM&port=1080&user=Alice&pass=Secret")
        XCTAssertTrue(upperSocksMatched)
        XCTAssertEqual(upperSocks?.host, "Example.COM")
        XCTAssertEqual(upperSocks?.port, 1080)
        guard case .socks5("Alice", "Secret")? = upperSocks?.connection else { return XCTFail("Expected SOCKS5 settings") }
        let (upperMtp, upperMtpMatched) = proxySettings(from: "TG://PROXY?server=localhost&port=443&secret=\(secret)")
        XCTAssertTrue(upperMtpMatched)
        guard case .mtp? = upperMtp?.connection else { return XCTFail("Expected MTProto settings") }
        for (url, expected) in [
            "TG://socks?server=localhost&port=bad": true,
            "tg://SOCKS?server=localhost&port=bad": true,
            "tg://PROXY?server=localhost&port=443&secret=invalid": false,
        ] {
            let (settings, matched) = proxySettings(from: url)
            XCTAssertNil(settings, url)
            XCTAssertEqual(matched, expected, url)
        }
    }

    func testWalletTransferDataAndMissingContext() {
        for host in ["ton://transfer", "TON://TRANSFER", "Ton://Transfer"] {
            let value = host + "/address?amount=123&text=hello%20world"
            guard case let .tonTransfer(_, data) = parse(value) else { return XCTFail("Expected transfer") }
            XCTAssertEqual(data.address, "address")
            XCTAssertEqual(data.amount, 123)
            XCTAssertEqual(data.comment, "hello world")
            guard case .nothing = parse(value, options: InAppLinkParsingOptions()) else { return XCTFail("Context required") }
        }
        XCTAssertNil(parseWalletUrl(URL(string: "ton://transfer/")!))
        XCTAssertNil(parseWalletUrl(URL(string: "https://transfer/address")!))
        XCTAssertNil(parseWalletUrl(URL(string: "ton://transfer/address?amount=bad")!)?.amount)
        let upper = parseWalletUrl(URL(string: "TON://TRANSFER/address?amount=42&text=hi")!)
        XCTAssertEqual(upper?.address, "address")
        XCTAssertEqual(upper?.amount, 42)
        XCTAssertEqual(upper?.comment, "hi")
        XCTAssertEqual(parseWalletUrl(URL(string: "Ton://Transfer/address")!)?.address, "address")
        let repeated = parseWalletUrl(URL(string: "ton://transfer/address?amount=123&amount=42&amount=bad&text=a&text=b&text&text=")!)
        XCTAssertEqual(repeated?.amount, 42)
        XCTAssertEqual(repeated?.comment, "b")
    }

    func testTelegramLinkQueryNormalization() {
        XCTAssertEqual(
            normalizedTelegramLinkQuery("tg://sendgrams&startapp=tonconnect-v__2"),
            "tg://sendgrams?startapp=tonconnect-v__2"
        )
        XCTAssertEqual(
            normalizedTelegramLinkQuery("telegram://sendgrams&startapp=a&b=c"),
            "telegram://sendgrams?startapp=a&b=c"
        )
        for unchanged in [
            "tg://sendgrams?startapp=a&b=c",
            "tg://resolve?domain=alice",
            "tg://sendgrams",
            "https://t.me/sendgrams&startapp=a"
        ] {
            XCTAssertEqual(normalizedTelegramLinkQuery(unchanged), unchanged, unchanged)
        }
    }

    func testSendGramsLinks() {
        let address = "UQA4a56Xk3ZyZ8Hn0fbrkDsGqfvlBkq1pX9hC2uWhvbZcyGL"
        let cases: [(String, ParsedSendGramsLink)] = [
            ("", .wallet),
            ("?to=@monk", .send(recipient: .username("monk"), amount: nil)),
            ("?to=%40monk", .send(recipient: .username("monk"), amount: nil)),
            ("?to=\(address)", .send(recipient: .address(address), amount: nil)),
            ("?to=@monk&amount=200", .send(recipient: .username("monk"), amount: 200_000_000_000)),
            ("?to=@monk&amount=200.5", .send(recipient: .username("monk"), amount: 200_500_000_000)),
            ("?to=@monk&amount=0.000000001", .send(recipient: .username("monk"), amount: 1)),
            ("?amount=200", .invalid),
            ("?to=@monk&amount=200,5", .invalid),
            ("?to=@monk&amount=200.", .invalid),
            ("?to=@monk&amount=.5", .invalid),
            ("?to=@monk&amount=0", .invalid),
            ("?to=@monk&amount=-1", .invalid),
            ("?to=@monk&amount=1.0000000001", .invalid),
            ("?to=@monk&amount=99999999999", .invalid),
            ("?to=@", .invalid),
            ("?to=@bad-name", .invalid),
            ("?to=not%20an%20address", .invalid),
            ("?to=https://example.com", .invalid),
            ("?to=short", .invalid),
        ]
        for (query, expected) in cases {
            for base in ["https://t.me/sendgrams", "tg://sendgrams"] {
                guard case let .sendGrams(_, data) = parse(base + query) else {
                    XCTFail("Expected sendgrams: \(base + query)")
                    continue
                }
                XCTAssertEqual(data, expected, base + query)
            }
        }
        guard case .sendGrams(_, .wallet) = parse("https://t.me/SendGrams/") else { return XCTFail("Expected sendgrams") }
        let tonConnectStart = "https://t.me/sendgrams?startapp=tonconnect-v__2-id__ca7fa7bada33f4040f13abd9d1bcbfa9404f23ae250df0bfbfb9a209bd421706-ret__back"
        guard case .sendGrams(_, .wallet) = parse(tonConnectStart) else {
            return XCTFail("A TON Connect start parameter must not be read as a transfer")
        }
        assertPeer("https://t.me/sendgramsbot", username: "sendgramsbot")
        guard case .nothing = parse("tg://sendgramsbot") else { return XCTFail("Only the exact action matches") }
        guard case .external = parse("https://t.me/sendgrams?to=@monk", options: InAppLinkParsingOptions()) else { return XCTFail("Context required") }
        guard case .nothing = parse("tg://sendgrams?to=@monk", options: InAppLinkParsingOptions()) else { return XCTFail("Context required") }
    }

    func testStakingLinks() {
        let routes = ["https://t.me/sendgrams/stake", "https://t.me/SendGrams/Stake/", "tg://sendgrams/stake", "tg://sendgrams/stake/?to=@monk", "https://t.me/sendgrams/stake#position"]
        for route in routes {
            guard case .sendGrams(_, .staking) = parse(route) else {
                XCTFail("Expected staking: \(route)")
                continue
            }
        }
        for route in ["https://t.me/sendgrams/staker", "tg://sendgrams/stake/more", "https://t.me/sendgrams?startapp=stake"] {
            if case .sendGrams(_, .staking) = parse(route) {
                XCTFail("Unexpected staking: \(route)")
            }
        }
    }

    func testTonSitesAndURLAuthenticationPrecedence() {
        for scheme in ["tonsite", "TONSITE"] {
            guard case let .tonsite(site) = parse("\(scheme)://mock_site.t.me/page?x=1#section") else { return XCTFail("Expected TON Site") }
            XCTAssertEqual(site, "tonsite://mock_site.t.me/page?x=1#section")
        }
        for (input, expected) in [
            ("https://alice.ton/path", "tonsite://alice.ton/path"),
            ("https://alice.TON/path", "tonsite://alice.TON/path"),
            ("HTTPS://ALICE.TON/path", "tonsite://ALICE.TON/path"),
            ("alice.TON/path", "tonsite://alice.TON/path"),
        ] {
            guard case let .tonsite(value) = parse(input) else { return XCTFail("Expected tonsite: \(input)") }
            XCTAssertEqual(value, expected, input)
        }
        if case .tonsite = parse("TG://TON") { return XCTFail("tg://TON is not a TON Site") }
        var options = enabled
        options.urlAuthDomains = ["t.me"]
        guard case .urlAuth = parse("https://t.me/alice", options: options) else { return XCTFail("Authentication precedes peer parsing") }
        options.hasContext = false
        guard case .external = parse("https://t.me/alice", options: options) else { return XCTFail("Authentication requires context") }
    }

    func testWallpaperSettings() {
        guard case let .wallpaper(_, .gradient(_, colors, settings)) = parse("https://t.me/bg/ff0000~00ff00?rotation=45&intensity=20&mode=blur") else {
            return XCTFail("Expected gradient")
        }
        XCTAssertEqual(colors.count, 2)
        XCTAssertEqual(settings.rotation, 45)
        XCTAssertEqual(settings.intensity, 20)
        XCTAssertTrue(settings.blur)
        guard case let .wallpaper(_, .slug(slug, invalidSettings)) = parse("tg://bg?slug=wallpaper&rotation=46") else {
            return XCTFail("Expected wallpaper slug")
        }
        XCTAssertEqual(slug, "wallpaper")
        XCTAssertNil(invalidSettings.rotation)
    }

    func testACommentLinkToAPrivateChannelOpensTheComment() {
        for url in ["https://t.me/c/123/42?comment=7", "tg://privatepost?channel=123&post=42&comment=7"] {
            guard case let .comments(link, username, thread, comment) = parse(url) else {
                XCTFail("Expected a comment for \(url)")
                continue
            }
            XCTAssertEqual(link, url)
            XCTAssertEqual(username, "_private_123")
            XCTAssertEqual(thread, 42)
            XCTAssertEqual(comment, 7)
        }
        assertPeer("https://t.me/c/123?comment=7", username: "_private_123")
    }

    func testEveryWallpaperRotationTheAppSharesIsRead() {
        for rotation in stride(from: Int32(45), to: 360, by: 45) {
            guard case let .wallpaper(_, .gradient(_, _, settings)) = parse("https://t.me/bg/123456-abcdef?rotation=\(rotation)") else {
                XCTFail("Expected a gradient for \(rotation)")
                continue
            }
            XCTAssertEqual(settings.rotation, rotation)
        }
    }

    func testWallpaperGradientColorsAndSettings() {
        let cases: [(String, Int64?, [UInt32], [UInt32], Int32?, Int32?, Bool)] = [
            ("https://t.me/bg/12345678~fEdCbA~invalid?rotation=315&mode=blur", nil, [0x78123456, 0xfffedcba], [0x78123456, 0xfffedcba], 315, 80, true),
            ("t.me/bg/abcdef0-123456?rotation=310&intensity=invalid", nil, [0xffabcdef, 0xff123456], [0xffabcdef, 0xff123456], nil, nil, false),
            ("tg://bg?bg_color=12345678~fEdCbA&rotation=45&mode=blur&intensity=20", 0, [0x78123456, 0xfffedcba], [], 45, nil, false),
            ("tg://bg?bg_color=123456", 0, [0xff123456], [], nil, nil, false),
            ("tg://bg?color=abcdef&bg_color=fedcba", 0, [0xffabcdef], [], nil, nil, false),
            ("tg://bg?gradient=abcdef-123456&rotation=135", 0, [0xffabcdef, 0xff123456], [], 135, nil, false),
            ("tg://bg?gradient=abcdef~123456~fedcba", 0, [0xffabcdef, 0xff123456, 0xfffedcba], [], nil, nil, false),
        ]
        for (url, id, colors, settingsColors, rotation, intensity, blur) in cases {
            guard case let .wallpaper(link, .gradient(actualId, actualColors, settings)) = parse(url) else {
                XCTFail("Expected a wallpaper gradient for \(url)")
                continue
            }
            XCTAssertEqual(link, url)
            XCTAssertEqual(actualId, id)
            XCTAssertEqual(actualColors, colors)
            XCTAssertEqual(settings.colors, settingsColors)
            XCTAssertEqual(settings.rotation, rotation)
            XCTAssertEqual(settings.intensity, intensity)
            XCTAssertEqual(settings.blur, blur)
        }
    }

    func testWallpaperSlugsAndColorFallbacks() {
        let slug = "abcdefghijklmnopqrstuvwxyz_"
        let cases: [(String, String, [UInt32], Int32?)] = [
            ("https://t.me/bg/\(slug)?bg_color=012345-abcdef&intensity=-5", slug, [0xff012345, 0xffabcdef], -5),
            ("https://t.me/bg/abcdef?bg_color=not-a-color", "", [], 80),
            ("tg://bg?slug=pattern&bg_color=012345~abcdef&intensity=32", "pattern", [0xff012345, 0xffabcdef], 32),
            ("tg://bg?slug=pattern&bg_color=111111-222222-333333", "pattern", [], 80),
        ]
        for (url, slug, colors, intensity) in cases {
            guard case let .wallpaper(link, .slug(actualSlug, settings)) = parse(url) else {
                XCTFail("Expected a wallpaper slug for \(url)")
                continue
            }
            XCTAssertEqual(link, url)
            XCTAssertEqual(actualSlug, slug)
            XCTAssertEqual(settings.colors, colors)
            XCTAssertEqual(settings.intensity, intensity)
        }
        assertNothing("tg://bg?bg_color=111111-222222-333333")
    }

    func testWallpaperGradientPreservesEveryComponentValue() {
        let table = (0 ... 255).map { byte in
            String(format: "%02x%02x%02x%02x", byte, byte, byte, byte)
        }.joined(separator: "~")
        let expected = (0 ... 255).map { UInt32($0) * 0x01010101 }
        for url in ["https://t.me/bg/\(table)", "tg://bg?bg_color=\(table)"] {
            guard case let .wallpaper(_, .gradient(_, colors, _)) = parse(url) else {
                XCTFail("Expected a wallpaper gradient")
                continue
            }
            XCTAssertEqual(colors, expected)
        }
    }

    func testSecureIDLegacyAndModernPayloads() {
        let cases = [
            ("tg://passport?bot_id=123&scope=identity&public_key=key&payload=abc", false, "identity"),
            ("tg://resolve?domain=telegrampassport&bot_id=123&scope=%7B%7D&public_key=key&nonce=abc", true, "{}")
        ]
        for (url, modern, scope) in cases {
            guard case let .requestSecureId(_, request) = parse(url) else { return XCTFail("Expected secure ID") }
            XCTAssertEqual(request.scope, scope)
            XCTAssertEqual(request.isModern, modern)
            XCTAssertEqual(request.publicKey, "key")
            XCTAssertEqual(request.nonce, Data("abc".utf8))
        }
    }

    func testASecureIDRequestWithABotIdTelegramCannotReadIsNotARequest() {
        for bot in ["99999999999999999", "9223372036854775807", "4503599627370496", "0", "-5", "abc"] {
            for url in ["tg://passport?bot_id=\(bot)&scope=identity&public_key=key&payload=abc", "tg://resolve?domain=telegrampassport&bot_id=\(bot)&scope=%7B%7D&public_key=key&nonce=abc"] {
                if case .requestSecureId = parse(url) {
                    XCTFail("A bot id Telegram can't read must not open a passport request: \(url)")
                }
            }
        }
    }

    func testPassportEntryPointsRouteToUnavailableAlert() {
        for value in [
            "tg://passport", "TG://PASSPORT", "tg://passport?bot_id=bad",
            "tg://resolve?domain=telegrampassport", "tg://resolve?domain=telegram%70assport",
            "tg://resolve?username=TelegramPassport", "tg://resolve&domain=telegrampassport",
            "t.me/telegrampassport", "https://t.me/Passport/",
            "https://telegram.me/telegrampassport", "https://telegrampassport.t.me"
        ] {
            let route = passportUnavailableRoute(value)
            XCTAssertEqual(route?.link, value)
            XCTAssertNil(route?.cancellationURL)
        }

        for value in [
            "tg://passportx", "tg://resolve?domain=passport",
            "tg://resolve?domain=alice&start=telegrampassport",
            "https://example.com/t.me/telegrampassport", "https://t.me.example.com/telegrampassport",
            "https://t.me/alice?start=passport", "https://t.me/telegrampassport/42"
        ] {
            XCTAssertNil(passportUnavailableRoute(value), value)
        }
    }

    func testPassportAuthFormCallbacksReportCancellation() {
        for prefix in ["tg://passport?", "tg://resolve?domain=telegrampassport&", "t.me/telegrampassport?"] {
            let link = prefix + "bot_id=123&scope=%7B%7D&public_key=key&nonce=abc"
            XCTAssertEqual(
                passportUnavailableRoute(link + "&callback_url=https%3A%2F%2Fexample.com%2Freturn%3Fa%3D%252B%26tg_passport%3Dsuccess%23done")?.cancellationURL,
                "https://example.com/return?a=%2B&tg_passport=cancel#done"
            )
            XCTAssertEqual(
                passportUnavailableRoute(link + "&callback_url=tgbot123%3A%2F%2Fpassport")?.cancellationURL,
                "tgbot123://passport/cancel"
            )
            XCTAssertNil(passportUnavailableRoute(link + "&callback_url=tgbot456%3A%2F%2Fpassport")?.cancellationURL)
        }
    }

    func testShareLinksDecodeQueryValuesOnce() {
        for route in ["https://t.me/share/url", "tg://msg_url"] {
            let link = route + "?url=https%3A%2F%2Fexample.org%2Fa%2Bb&text=C%2B%2B+100%25+%252B"
            guard case let .shareUrl(_, url, text) = parse(link) else { return XCTFail(link) }
            XCTAssertEqual(url, "https://example.org/a+b", route)
            XCTAssertEqual(text, "C++ 100% %2B", route)
            guard case let .shareUrl(_, rawUrl, rawText) = parse(route + "?url=example.org/100%&text=100%+sure") else { return XCTFail(route) }
            XCTAssertEqual(rawUrl, "example.org/100%", route)
            XCTAssertEqual(rawText, "100% sure", route)
        }
        XCTAssertEqual(urlVars(with: "tg://resolve?domain=a+b").0["domain"], "a+b")
    }

    func testSharingAndLoginWithoutNavigation() {
        guard case let .shareUrl(_, url, text) = parse("tg://msg_url?url=https%3A%2F%2Fexample.com&text=hello+world") else {
            return XCTFail("Expected share data")
        }
        XCTAssertEqual(url, "https://example.com")
        XCTAssertEqual(text, "hello world")
        guard case let .loginCode(_, code) = parse("tg://login?code=12345", options: InAppLinkParsingOptions()) else {
            return XCTFail("Login code does not require context")
        }
        XCTAssertEqual(code, "12345")
    }

    func testUnknownAndFileSchemes() {
        guard case .nothing = parse("file:///tmp/example") else { return XCTFail("File links must not execute") }
        guard case let .unsupportedScheme(_, path) = parse("tg://unknown?value=1") else { return XCTFail("Expected unsupported scheme") }
        XCTAssertEqual(path, "unknown")
        guard case .external = parse("tg://unknown", options: InAppLinkParsingOptions()) else { return XCTFail("Expected external fallback") }
        guard case .nothing = parse("tg://resolve") else { return XCTFail("Missing required arguments") }
    }

    func testChannelsWhoseNamesStartWithBoostAreNotBoostLinks() {
        assertPeer("https://t.me/boosty/123", username: "boosty", post: 123)
        assertPeer("https://t.me/boostchannel/45", username: "boostchannel", post: 45)
        assertPeer("https://t.me/boost_news/7?single", username: "boost_news", post: 7)
    }

    func testNamesThatStartWithACommandAreNotCommands() {
        let commands = ["addtheme", "invoice", "addlist", "giftcode", "m", "nft", "call", "auction", "addstyle", "joinchat", "addstickers", "addemoji",
                        "setlanguage", "bg", "newbot", "confirmphone", "socks", "proxy", "boost", "sendgrams", "c", "s", "iv"]
        for name in commands.flatMap({ [$0 + "clicks", $0 + "_news"] }) {
            assertPeer("https://t.me/\(name)/734", username: name, post: 734)
            assertPeer("https://t.me/\(name)/734?single", username: name, post: 734)
            assertPeer("https://t.me/\(name)", username: name)
        }
    }

    func testWebQueryCommandsDoNotCaptureOrdinaryPeerLinks() {
        let proxyQuery = "?server=example.org&port=1080&secret=" + String(repeating: "01", count: 16)
        let phoneQuery = "?phone=123&hash=abc"
        for (name, query) in [("socks_news", proxyQuery), ("proxy_news", proxyQuery), ("confirmphone_news", phoneQuery)] {
            assertPeer("https://t.me/" + name + query, username: name)
            assertPeer("https://t.me/" + name + "/42" + query, username: name, post: 42)
        }
        for suffix in ["", "/"] {
            guard case let .socks(_, socksSettings) = parse("https://t.me/socks" + suffix + proxyQuery),
                  case .socks5 = socksSettings.connection else {
                return XCTFail("Expected SOCKS5 proxy")
            }
            guard case let .socks(_, settings) = parse("https://t.me/proxy" + suffix + proxyQuery),
                  case .mtp = settings.connection else {
                return XCTFail("Expected MTProto proxy")
            }
            guard case .confirmPhone(_, "123", "abc") = parse("https://t.me/confirmphone" + suffix + phoneQuery) else {
                return XCTFail("Expected phone confirmation")
            }
        }
    }

    func testFeatureRoutePayloads() {
        let cases: [(String, (ParsedInAppLink) -> Bool)] = [
            ("tg://confirmphone?phone=123&hash=abc", { if case .confirmPhone(_, "123", "abc") = $0 { return true }; return false }),
            ("tg://setlanguage?lang=en", { if case .applyLocalization(_, "en") = $0 { return true }; return false }),
            ("https://t.me/addtheme/night", { if case .theme(_, "night") = $0 { return true }; return false }),
            ("tg://invoice?slug=invoice", { if case .invoice(_, "invoice") = $0 { return true }; return false }),
            ("tg://premium_offer?ref=test", { if case .premiumOffer(_, "test") = $0 { return true }; return false }),
            ("tg://restore_purchases", { if case .restorePurchase = $0 { return true }; return false }),
            ("tg://addlist?slug=folder", { if case .folder(_, "folder") = $0 { return true }; return false }),
            ("tg://boost?channel=123", { if case .boost(_, "_private_123") = $0 { return true }; return false }),
            ("tg://giftcode?slug=gift", { if case .gift(_, "gift") = $0 { return true }; return false }),
            ("tg://message?slug=business", { if case .businessLink(_, "business") = $0 { return true }; return false }),
            ("tg://stars_topup?balance=100&purpose=test", { if case .starsTopup(_, 100, "test") = $0 { return true }; return false }),
            ("tg://gifts?collection=Plush_Pepe&q=Ice%20Cream", { if case let .giftMarket(_, p) = $0 { return p == ["collection": "Plush_Pepe", "q": "Ice Cream"] }; return false }),
            ("tg://premium_multigift", { if case .multigift = $0 { return true }; return false }),
            ("tg://nft?slug=gift", { if case .nft(_, "gift") = $0 { return true }; return false }),
            ("tg://call?slug=call", { if case .joinCall(_, "call") = $0 { return true }; return false }),
            ("tg://stars", { if case .starsInfo(_, false) = $0 { return true }; return false }),
            ("tg://ton", { if case .starsInfo(_, true) = $0 { return true }; return false }),
            ("tg://stargift_auction?slug=gift", { if case .auction(_, "gift") = $0 { return true }; return false }),
            ("tg://oauth?token=token", { if case .oauth(_, "token") = $0 { return true }; return false }),
            ("tg://newbot?manager=owner&username=bot&name=My%20Bot", { if case .createBot(_, "owner", "bot", "My Bot") = $0 { return true }; return false }),
            ("https://t.me/addstyle/style", { if case .addStyle(_, "style") = $0 { return true }; return false })
        ]
        for (url, matches) in cases {
            XCTAssertTrue(matches(parse(url)), "Incorrect payload for \(url)")
        }
    }

    func testWebFeatureRouteAliasesPreserveTheirPayloads() {
        let cases: [(String, (ParsedInAppLink) -> Bool)] = [
            ("https://telegram.me/invoice/bill", { if case .invoice(link: "https://telegram.me/invoice/bill", slug: "bill") = $0 { return true }; return false }),
            ("https://t.me/$bill", { if case .invoice(_, "bill") = $0 { return true }; return false }),
            ("https://telegram.dog/joinchat/invite", { if case .joinchat(_, "invite") = $0 { return true }; return false }),
            ("https://telegram.me/addemoji/emoji", { if case .stickerPack(_, .emoji("emoji"), nil) = $0 { return true }; return false }),
            ("https://t.me/addlist/folder", { if case .folder(_, "folder") = $0 { return true }; return false }),
            ("https://t.me/boost/alice", { if case .boost(_, "alice") = $0 { return true }; return false }),
            ("https://t.me/boost?c=123", { if case .boost(_, "_private_123") = $0 { return true }; return false }),
            ("https://t.me/giftcode/gift", { if case .gift(_, "gift") = $0 { return true }; return false }),
            ("https://t.me/m/business", { if case .businessLink(_, "business") = $0 { return true }; return false }),
            ("https://t.me/nft/gift", { if case .nft(_, "gift") = $0 { return true }; return false }),
            ("https://t.me/call/call", { if case .joinCall(_, "call") = $0 { return true }; return false }),
            ("https://t.me/auction/gift", { if case .auction(_, "gift") = $0 { return true }; return false }),
            ("https://t.me/confirmphone?phone=123&hash=abc", { if case .confirmPhone(_, "123", "abc") = $0 { return true }; return false }),
            ("https://t.me/setlanguage/en", { if case .applyLocalization(_, "en") = $0 { return true }; return false }),
        ]
        for (url, matches) in cases {
            XCTAssertTrue(matches(parse(url)), "Incorrect payload for \(url)")
        }
    }

    func testBotCreationLinksFollowTheSubmoduleUrlRules() {
        func createBot(_ value: String) -> (manager: String, username: String, title: String?)? {
            guard case let .createBot(_, manager, username, title) = parse(value) else {
                return nil
            }
            return (manager, username, title)
        }

        for link in ["https://t.me/newbot/OpenClawBot/durgerkingbot?name=Durger+King", "tg://newbot?manager=OpenClawBot&username=durgerkingbot&name=Durger%20King"] {
            let bot = createBot(link)
            XCTAssertEqual(bot?.manager, "OpenClawBot", link)
            XCTAssertEqual(bot?.username, "durgerkingbot", link)
            XCTAssertEqual(bot?.title, "Durger King", link)
        }
        for link in ["https://t.me/newbot/OpenClawBot", "tg://newbot?manager=OpenClawBot"] {
            let bot = createBot(link)
            XCTAssertEqual(bot?.manager, "OpenClawBot", link)
            XCTAssertEqual(bot?.username, "", link)
            XCTAssertNil(bot?.title, link)
            if case .createBot = parse(link, options: InAppLinkParsingOptions()) {
                XCTFail("A bot creation link needs a context: \(link)")
            }
        }

        XCTAssertEqual(createBot("https://t.me/newbot/OpenClawBot?name=Durger%20King")?.title, "Durger King")
        XCTAssertEqual(createBot("https://t.me/newbot/OpenClawBot?name=1%2B1")?.title, "1 1")
        XCTAssertNil(createBot("https://t.me/newbot/OpenClawBot?title=Durger")?.title)
        XCTAssertEqual(createBot("tg://newbot?manager=OpenClawBot&name=Durger+King")?.title, "Durger+King")

        XCTAssertNil(createBot("tg://newbot?username=durgerkingbot&name=Durger"))
        XCTAssertNil(createBot("tg://newbot?manager=&username=durgerkingbot"))
        XCTAssertNil(createBot("https://t.me/newbot/"))
        XCTAssertNil(createBot("https://t.me/newbot"))
    }

    private func assertPeerById(_ value: String, namespace: EnginePeer.Id.Namespace, id: Int64, message: Int32? = nil, openChat: Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .peer(link, peerId, messageId, opensChat) = parse(value) else {
            return XCTFail("Expected a peer by id: \(value)", file: file, line: line)
        }
        XCTAssertEqual(link, value, file: file, line: line)
        XCTAssertEqual(peerId, EnginePeer.Id(namespace: namespace, id: EnginePeer.Id.Id._internalFromInt64Value(id)), file: file, line: line)
        XCTAssertEqual(messageId, message, file: file, line: line)
        XCTAssertEqual(opensChat, openChat, file: file, line: line)
    }

    func testPeerByIdLinks() {
        assertPeerById("tg://user?id=42", namespace: Namespaces.Peer.CloudUser, id: 42, openChat: false)
        assertPeerById("tg://user?id=7000000001", namespace: Namespaces.Peer.CloudUser, id: 7000000001, openChat: false)
        assertPeerById("tg://user/?id=42", namespace: Namespaces.Peer.CloudUser, id: 42, openChat: false)
        assertPeerById("tg://user?id=42#top", namespace: Namespaces.Peer.CloudUser, id: 42, openChat: false)
        assertPeerById("tg://openmessage?user_id=42", namespace: Namespaces.Peer.CloudUser, id: 42, openChat: true)
        assertPeerById("tg://openmessage?user_id=7000000001&message_id=15", namespace: Namespaces.Peer.CloudUser, id: 7000000001, message: 15, openChat: true)
        assertPeerById("tg://openmessage?chat_id=4001", namespace: Namespaces.Peer.CloudGroup, id: 4001, openChat: true)
        assertPeerById("tg://openmessage?message_id=9&chat_id=4001", namespace: Namespaces.Peer.CloudGroup, id: 4001, message: 9, openChat: true)
        guard case let .peer(_, peerId, _, _) = parse("TG://user?id=42") else {
            return XCTFail("The scheme is not case sensitive")
        }
        XCTAssertEqual(peerId.namespace, Namespaces.Peer.CloudUser)
    }

    func testSchemeLinksWithoutSlashesOpenInTheApp() {
        assertPeer("tg:resolve?domain=alice&post=42", username: "alice", post: 42)
        assertPeer("TG:resolve?domain=alice", username: "alice")
        guard case let .settings(link, .general) = parse("tg:settings") else { return XCTFail("Expected settings") }
        XCTAssertEqual(link, "tg://settings")
    }

    func testSchemeLinksIgnoreTheirFragment() {
        assertPeer("tg://resolve?domain=alice#top", username: "alice")
        assertPeer("tg://resolve?domain=alice&start=abc#top", username: "alice", action: .start(parameter: "abc", behavior: .none))
        guard case .settings(_, .general) = parse("tg://settings#top") else { return XCTFail("Expected settings") }
        guard case .shareUrl(_, "https://example.com/#part", "Hi") = parse("tg://msg_url?url=https://example.com/#part&text=Hi") else {
            return XCTFail("Shared addresses keep their fragment")
        }
    }

    func testPollOptionsUseTheURLAlphabet() {
        for link in ["https://t.me/alice/42?option=-_-_", "https://t.me/c/123/42?option=-_-_", "tg://resolve?domain=alice&post=42&option=-_-_", "https://t.me/alice/42?option=%2B/%2B/"] {
            guard case let .followResolvedName(_, _, _, _, action) = parse(link) else {
                XCTFail("Expected a message: \(link)")
                continue
            }
            XCTAssertEqual(action, .pollOption(Data([0xfb, 0xff, 0xbf])), link)
        }
    }

    func testReservedSubdomainsAreNotUsernames() {
        assertExternal("https://web.t.me/k/", "https://k.t.me/", "https://a.t.me?start=1", "https://auth.t.me/page")
        assertPeer("https://www.t.me/alice/42", username: "alice", post: 42)
        assertPeer("www.t.me/alice?start=abc", username: "alice", action: .start(parameter: "abc", behavior: .none))
        assertPeer("https://webmaster.t.me", username: "webmaster")
    }

    func testPeerByIdLinksNeedNavigation() {
        for link in ["tg://user?id=42", "tg://openmessage?user_id=42", "tg://openmessage?chat_id=4001&message_id=3"] {
            assertNothing(link, options: InAppLinkParsingOptions(hasContext: true))
            assertNothing(link, options: InAppLinkParsingOptions())
        }
    }

    func testMalformedPeerByIdLinksDoNothing() {
        let malformed = [
            "tg://user", "tg://user?id=", "tg://user?id=0", "tg://user?id=-5", "tg://user?id=+5", "tg://user?id=abc", "tg://user?id=4x", "tg://user?id=4.2",
            "tg://user?id=4503599627370496", "tg://user?id=99999999999999999999999999", "tg://user?id=٤٢", "tg://user?user_id=42",
            "tg://openmessage", "tg://openmessage?user_id=0", "tg://openmessage?user_id=-1", "tg://openmessage?chat_id=abc", "tg://openmessage?id=42",
            "tg://openmessage?user_id=42&chat_id=4001", "tg://openmessage?user_id=42&message_id=0", "tg://openmessage?user_id=42&message_id=-3",
            "tg://openmessage?user_id=42&message_id=abc", "tg://openmessage?user_id=42&message_id=2147483648", "tg://openmessage?chat_id=4503599627370496",
            "tg://openmessage?channel_id=42", "tg://openmessage?user_id=&message_id=4"
        ]
        for link in malformed {
            assertNothing(link)
        }
        assertPeerById("tg://user?id=4503599627370495", namespace: Namespaces.Peer.CloudUser, id: 4503599627370495, openChat: false)
        assertPeerById("tg://openmessage?user_id=42&message_id=2147483647", namespace: Namespaces.Peer.CloudUser, id: 42, message: 2147483647, openChat: true)
    }

    func testPeerByIdCommandsDoNotCaptureOtherCommands() {
        for (link, expected) in [("tg://username?id=42", "username"), ("tg://users?id=42", "users"), ("tg://openmessages?user_id=42", "openmessages"), ("tg://user_id?id=42", "user_id")] {
            guard case let .unsupportedScheme(_, path) = parse(link) else {
                return XCTFail("Expected an unsupported scheme: \(link)")
            }
            XCTAssertEqual(path, expected)
        }
        guard case let .settings(_, section) = parse("tg://settings") else {
            return XCTFail("Settings links keep their place in the command table")
        }
        XCTAssertEqual(section, .general)
        guard case .sendGrams = parse("tg://sendgrams?to=EQD&amount=1") else {
            return XCTFail("The last earlier command keeps its place in the command table")
        }
        assertPeer("tg://privatepost?channel=1234&post=7", username: "\(privateTelegramPeerPrefix)1234", post: 7)
    }

    func testMalformedAndRepeatedValuesKeepExistingBehavior() {
        assertPeer("tg://resolve?domain=first&domain=last", username: "last")
        assertPeer("tg://resolve?domain=alice&text=hello%2520world", username: "alice", action: .inputText(text: "hello world", behavior: .automatic))
        assertPeer("tg://resolve?domain=alice&post=invalid", username: "alice", post: 0)
        assertNothing("tg://stars_topup?balance=invalid&purpose=test")
        assertExternal("https://example.com/?text=%ZZ")
    }

    func testURLHelpersPreserveDecodingAndEmptyFlags() {
        let (values, flags) = urlVars(with: "https://example.com/?TEXT=a%3Db%2520c&text=last&flag&empty=&token=a=b")
        XCTAssertEqual(values["text"], "last")
        XCTAssertEqual(values["empty"], "")
        XCTAssertEqual(values["token"], "a=b")
        XCTAssertEqual(flags, ["flag"])
        XCTAssertEqual(urlVars(with: "text=a%2520b").0["text"], "a%20b")
        XCTAssertEqual(escape(with: "a%20b", addPercent: false), "a b")
        XCTAssertEqual(normalizeURLScheme("TG://resolve?domain=Alice"), "tg://resolve?domain=Alice")
        for address in ["example.com", "httpbin.org/get", "http-server.dev", "HTTPbin.org/get"] {
            XCTAssertEqual(explicitUrl(address), "https://\(address)")
        }
        for url in ["http://example.com", "https://example.com", "HTTP:example.com", "HTTPS:example.com", "HtTpS:foo"] {
            XCTAssertEqual(explicitUrl(url), url)
        }
        XCTAssertEqual(urlWithoutScheme(from: URL(string: "https://example.com/path?q=1#part")!)?.url, "example.com/path?q=1#part")
    }

    func testAdditionalRoutingEdgeCases() {
        assertPeer("alice.t.me", username: "alice")
        assertPeer("https://alice.t.me/?start=abc", username: "alice", action: .start(parameter: "abc", behavior: .none))
        assertPeer("https://t.me/alice/?start=abc", username: "alice", action: .start(parameter: "abc", behavior: .none))
        assertPeer("https://t.me/alice?startapp", username: "alice", action: .makeWebview(appname: "", command: nil))
        assertPeer("https://t.me/alice?startapp=foo", username: "alice", action: .makeWebview(appname: "", command: "foo"))
        assertPeer("https://t.me/alice?startattach=foo&choose=users+bots", username: "alice", action: .attachBot("alice", "foo", ["users", "bots"]))
        assertPeer("https://t.me/alice?startattach", username: "alice", action: .attachBot("alice", nil, nil))
        assertPeer("https://t.me/alice?text=hi%20there", username: "alice", action: .inputText(text: "hi there", behavior: .automatic))
        assertPeer("https://t.me/alice?direct", username: "alice", action: .direct)
        assertPeer("https://t.me/alice/app/extra?startapp=x", username: "alice", action: .makeWebview(appname: "app", command: "x"))
        assertPeer("https://t.me/c/123", username: "_private_123")
        assertPeer("https://t.me/c/123/42?option=AQ", username: "_private_123", post: 42, action: .pollOption(Data([1])))
        assertPeer("tg://resolve?domain=alice&album=3", username: "alice", action: .album(album: 3, mode: .stories))
        assertPeer("tg://resolve?domain=alice&collection=4", username: "alice", action: .album(album: 4, mode: .gifts))
        assertPeer("tg://resolve?domain=alice&appname=my&startapp=cmd", username: "alice", action: .makeWebview(appname: "my", command: "cmd"))
        assertPeer("tg://resolve?domain=alice&startattach=p", username: "alice", action: .attachBot("alice", "p", nil))
        assertPeer("tg://resolve?domain=alice&startattach", username: "alice", action: .attachBot("alice", nil, nil))
        assertPeer("tg://resolve?domain=alice&startattach&choose=users+bots", username: "alice", action: .attachBot("alice", nil, ["users", "bots"]))

        let cases: [(String, InAppLinkParsingOptions?, (ParsedInAppLink) -> Bool)] = [
            ("tonsite://alice.ton/path", nil, { if case .tonsite("tonsite://alice.ton/path") = $0 { return true }; return false }),
            ("alice.ton/path", nil, { if case .tonsite("tonsite://alice.ton/path") = $0 { return true }; return false }),
            ("https://t.me/proxy?server=localhost&port=1080&user=u&pass=p", nil, { if case .socks(_, let s) = $0, case .socks5("u", "p") = s.connection { return true }; return false }),
            ("https://t.me/bg/", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/bg/ff0000", InAppLinkParsingOptions(), { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/addtheme/a/b", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/invoice/a/b", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/addlist/a/b", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/iv", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/", nil, { if case .external(_, true) = $0 { return true }; return false }),
            ("https://t.me/s/alice", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/iv?url=https://example.com", nil, { if case .external(_, false) = $0 { return true }; return false }),
            ("https://t.me/share/url?url=https%3A%2F%2Fexample.com&text=hi+there", nil, { if case .shareUrl(_, "https://example.com", "hi there") = $0 { return true }; return false }),
            ("https://t.me/share?url=https%3A%2F%2Fexample.com", nil, { if case .shareUrl(_, "https://example.com", nil) = $0 { return true }; return false }),
            ("https://t.me/alice?startgroup=p&admin=ban", nil, { if case .inviteBotToGroup(_, "alice", .start(parameter: "p", behavior: .automatic), "ban", false) = $0 { return true }; return false }),
            ("https://t.me/alice?startchannel&admin=post", nil, { if case .inviteBotToGroup(_, "alice", nil, "post", true) = $0 { return true }; return false }),
            ("https://t.me/alice?profile", nil, { if case .followResolvedName(_, "alice", nil, true, _) = $0 { return true }; return false }),
            ("https://t.me/+1234567890?profile", nil, { if case .followResolvedName(_, "1234567890", nil, true, _) = $0 { return true }; return false }),
            ("https://t.me/%20abc", nil, { if case .joinchat(_, "abc") = $0 { return true }; return false }),
            ("https://t.me/alice?boost", nil, { if case .boost(_, "alice") = $0 { return true }; return false }),
            ("https://t.me/alice?story=7", nil, { if case .story(_, "alice", 7, nil) = $0 { return true }; return false }),
            ("https://t.me/alice?topic=5", nil, { if case .topic(_, "alice", 5, nil) = $0 { return true }; return false }),
            ("https://t.me/c/123?boost", nil, { if case .boost(_, "_private_123") = $0 { return true }; return false }),
            ("https://t.me/c/123/42?thread=10", nil, { if case .comments(_, "_private_123", 10, 42) = $0 { return true }; return false }),
            ("https://t.me/c/123/42?topic=10", nil, { if case .topic(_, "_private_123", 10, 42) = $0 { return true }; return false }),
            ("https://t.me/alice/42?thread=10", nil, { if case .comments(_, "alice", 10, 42) = $0 { return true }; return false }),
            ("https://t.me/alice/42?topic=10", nil, { if case .topic(_, "alice", 10, 42) = $0 { return true }; return false }),
            ("https://t.me/alice/10/42", nil, { if case .topic(_, "alice", 10, 42) = $0 { return true }; return false }),
            ("https://t.me/alice/10/42?t=30", nil, { if case .followResolvedName(_, "alice", 42, false, .openMedia(30)?) = $0 { return true }; return false }),
            ("https://t.me/c/123/42?topic=10&t=30", nil, { if case .followResolvedName(_, "_private_123", 42, false, .openMedia(30)?) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&post=42&topic=10&t=30", nil, { if case .followResolvedName(_, "alice", 42, false, .openMedia(30)?) = $0 { return true }; return false }),
            ("tg://privatepost?channel=123&post=42&topic=10&option=AQ", nil, { if case .followResolvedName(_, "_private_123", 42, false, .pollOption?) = $0 { return true }; return false }),
            ("https://t.me/alice/profile", nil, { if case .followResolvedName(_, "alice", nil, true, _) = $0 { return true }; return false }),
            ("tg://resolve?domain=oauth&startapp=tok", nil, { if case .oauth(_, "tok") = $0 { return true }; return false }),
            ("tg://resolve?domain=addtheme", nil, { if case .theme(_, "") = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&post=42&comment=7", nil, { if case .comments(_, "alice", 42, 7) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&post=42&thread=10", nil, { if case .comments(_, "alice", 10, 42) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&topic=5&comment=7", nil, { if case .comments(_, "alice", 5, 7) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&post=42&topic=10", nil, { if case .topic(_, "alice", 10, 42) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&topic=5", nil, { if case .topic(_, "alice", 5, nil) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&story=9", nil, { if case .story(_, "alice", 9, nil) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&profile", nil, { if case .followResolvedName(_, "alice", nil, true, _) = $0 { return true }; return false }),
            ("tg://resolve?phone=12345&profile", nil, { if case .followResolvedName(_, "12345", nil, true, _) = $0 { return true }; return false }),
            ("tg://resolve?domain=alice&startgroup=p&admin=r", nil, { if case .inviteBotToGroup(_, "alice", .start(parameter: "p", behavior: .none), "r", false) = $0 { return true }; return false }),
            ("tg://privatepost?channel=123&post=42&thread=10", nil, { if case .comments(_, "_private_123", 10, 42) = $0 { return true }; return false }),
            ("tg://privatepost?channel=123&post=42&topic=10", nil, { if case .topic(_, "_private_123", 10, 42) = $0 { return true }; return false }),
            ("tg://privatepost?channel=123&profile", nil, { if case .followResolvedName(_, "_private_123", nil, true, _) = $0 { return true }; return false }),
            ("tg://addtheme?slug=night", nil, { if case .theme(_, "night") = $0 { return true }; return false }),
            ("tg://boost?domain=alice", nil, { if case .boost(_, "alice") = $0 { return true }; return false }),
            ("tg://grams", nil, { if case .starsInfo(_, true) = $0 { return true }; return false }),
            ("tg://addstyle?slug=s", nil, { if case .addStyle(_, "s") = $0 { return true }; return false }),
            ("tg://addstickers?set=s", nil, { if case .stickerPack(_, .stickers("s"), nil) = $0 { return true }; return false }),
        ]
        for (url, options, matches) in cases {
            XCTAssertTrue(matches(parse(url, options: options)), "Unexpected parse result for \(url)")
        }
    }

    func testNumbersOfALinkAreReadFromAnyLetters() {
        for (letters, number) in [("7%F0%9D%9F%B6", Int32(7)), ("%F0%9F%98%80", 0), ("-%D9%A3", 0), ("%20+12x", 12), ("99999999999", Int32.max)] {
            guard case let .story(_, _, story, _) = parse("t.me/durov?story=\(letters)") else { return XCTFail(letters) }
            XCTAssertEqual(story, number, letters)
            guard case let .comments(_, _, thread, comment) = parse("tg://resolve?domain=durov&post=5&thread=\(letters)") else { return XCTFail(letters) }
            XCTAssertEqual(thread, number, letters)
            XCTAssertEqual(comment, 5, letters)
        }
    }
}
