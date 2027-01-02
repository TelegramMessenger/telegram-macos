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
        assertExternal("https://t.me.example.com/botinvite/Some_Bot")
    }

    func testTelegramDomainsAndSubdomains() {
        for domain in ["t.me", "telegram.me", "telegram.dog"] {
            assertPeer("https://\(domain)/alice/42", username: "alice", post: 42)
        }
        assertPeer("https://alice.t.me/42", username: "alice", post: 42)
        assertPeer("@alice", username: "alice")
        assertPeer("TG://resolve?domain=alice&post=42", username: "alice", post: 42)
    }

    func testFreeMessageLinks() {
        guard case let .noPaidMessagesToken(link, target, token) = parse("TG://resolve?username=user&free=AbC%2B123%3D") else {
            return XCTFail("Expected a free message link")
        }
        XCTAssertEqual(link, "tg://resolve?username=user&free=AbC%2B123%3D")
        XCTAssertEqual(target, "user")
        XCTAssertEqual(token, "AbC+123=")
    }

    func testContactLinksPreserveFreeMessageToken() {
        guard case let .contactToken(_, token, freeToken) = parse("https://t.me/contact/XXXX:YYYZZZ?free=AABBCC") else {
            return XCTFail("Expected a contact link")
        }
        XCTAssertEqual(token, "XXXX:YYYZZZ")
        XCTAssertEqual(freeToken, "AABBCC")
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
        assertPeer("https://t.me/alice?startattach=foo&choose=users+bots", username: "alice", action: .attachBot("alice", "foo", ["users", "bots"]))
        guard case .followResolvedName(_, "alice", nil, true, _) = parse("https://t.me/alice?profile") else { return XCTFail("Expected a profile") }
        guard case .inviteBotToGroup(_, "alice", .start(parameter: "p", behavior: .automatic), "ban", false) = parse("https://t.me/alice?startgroup=p&admin=ban") else { return XCTFail("Expected a group invitation") }
        assertPeer("https://t.me/alice/app?startapp=payload", username: "alice", action: .makeWebview(appname: "app", command: "payload"))
        assertPeer("https://t.me/alice/a/4", username: "alice", action: .album(album: 4, mode: .stories))
        assertPeer("https://t.me/alice/c/5", username: "alice", action: .album(album: 5, mode: .gifts))
    }

    func testMiniAppLinks() {
        for link in ["https://t.me/alice/app", "t.me/alice?startapp", "t.me/alice?startApp", "tg://resolve?domain=alice&appname=app", "https://t.me/alice?attach=bot"] { XCTAssertTrue(opensMiniApp(link), link) }
        for link in ["https://t.me/alice", "https://t.me/alice/42", "https://t.me/alice?start=app", "https://example.org/alice/app"] { XCTAssertFalse(opensMiniApp(link), link) }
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
            ("tg://settings/themes", .page("settings.appearance")),
            ("tg://settings/devices", .devices(nil)),
            ("tg://settings/devices/terminate-sessions", .devices(.terminate_sessions)),
            ("tg://settings/devices/auto-terminate", .page("settings.sessions", focus: "ttl")),
            ("tg://settings/folders", .shortcut(.folders)),
            ("tg://settings/folders/new", .shortcut(.newFolder)),
            ("tg://settings/folders/edit", .shortcut(.folders)),
            ("tg://settings/privacy", .privacy(nil)),
            ("tg://settings/privacy/phone", .selectivePrivacy("phoneNumber")),
            ("tg://settings/privacy/calls", .selectivePrivacy("voiceCalls")),
            ("tg://settings/privacy/p2p", .selectivePrivacy("voiceCalls")),
            ("tg://settings/privacy/forwards", .selectivePrivacy("forwards")),
            ("tg://settings/privacy/profile-photos", .selectivePrivacy("profilePhoto")),
            ("tg://settings/privacy/bio", .selectivePrivacy("bio")),
            ("tg://settings/privacy/birthday", .selectivePrivacy("birthday")),
            ("tg://settings/privacy/gifts", .selectivePrivacy("gifts")),
            ("tg://settings/privacy/blocked", .page("settings.blocked")),
            ("tg://settings/privacy/passcode", .privacy(.passcode)),
            ("tg://settings/privacy/two-step", .privacy(.two_step)),
            ("tg://settings/privacy/email", .privacy(.email)),
            ("tg://settings/privacy/auto-delete", .shortcut(.autoDelete)),
            ("tg://settings/privacy/auto-delete/delete-all", .shortcut(.autoDelete)),
            ("tg://settings/privacy/data-settings", .page("sessions.websites")),
            ("tg://settings/privacy/saved-music", .selectivePrivacy("savedMusic")),
            ("tg://settings/privacy/unknown", .privacy(nil)),
            ("tg://settings/phone_privacy", .selectivePrivacy("phoneNumber")),
            ("tg://settings/enable_log", .enable_log),
            ("tg://settings/password", .password),
            ("tg://settings/send-gift", .sendGift(stars: false)),
            ("tg://settings/send-gift/self", .shortcut(.giftToSelf)),
            ("tg://settings/ask-question", .shortcut(.askQuestion)),
            ("tg://settings/faq", .shortcut(.faq)),
            ("tg://settings/privacy-policy", .shortcut(.privacyPolicy)),
            ("tg://settings/search", .shortcut(.search)),
            ("tg://settings/business", .business(focus: "")),
            ("tg://settings/business/do-not-hide-ads", .business(focus: "toggle_ads")),
            ("tg://settings/stars", .stars(ton: false, topUp: false)),
            ("tg://settings/stars/top-up", .stars(ton: false, topUp: true)),
            ("tg://settings/stars/stats", .shortcut(.starStats)),
            ("tg://settings/stars/gift", .sendGift(stars: true)),
            ("tg://settings/stars/earn", .shortcut(.earnStars)),
            ("tg://settings/premium", .premium),
            ("tg://settings/language", .page("settings.language")),
            ("tg://settings/translation", .page("settings.language", focus: "")),
            ("tg://settings/translation/do-not-translate", .page("settings.language", focus: "doNotTranslate")),
            ("tg://settings/ton", .stars(ton: true, topUp: false)),
            ("tg://settings/appearance", .page("settings.appearance")),
            ("tg://settings/appearance/text-size", .page("settings.appearance", focus: "theme_text_size")),
            ("tg://settings/appearance/wallpapers", .shortcut(.wallpapers)),
            ("tg://settings/appearance/themes", .page("settings.appearance", focus: "theme_list")),
            ("tg://settings/appearance/color-theme", .page("settings.appearance", focus: "theme_accent_list")),
            ("tg://settings/appearance/stickers-and-emoji", .page("stickers.installed")),
            ("tg://settings/appearance/stickers-and-emoji/emoji", .page("stickers.installed")),
            ("tg://settings/data", .page("settings.data_storage")),
            ("tg://settings/data/storage", .page("storage.usage")),
            ("tg://settings/data/network", .page("settings.network_usage")),
            ("tg://settings/data/auto-download", .page("settings.data_storage", focus: "reset")),
            ("tg://settings/data/proxy", .shortcut(.proxy)),
            ("tg://settings/data/proxy/add", .shortcut(.addProxy)),
            ("tg://settings/notifications", .page("settings.notifications", focus: "")),
            ("tg://settings/notifications/include-channels", .page("settings.notifications", focus: "includeChannels")),
            ("tg://settings/notifications/include-muted-chats", .page("settings.notifications", focus: "includeMutedChats")),
            ("tg://settings/notifications/count-unread-messages", .page("settings.notifications", focus: "unreadCountCategory")),
            ("tg://settings/notifications/sound", .page("settings.notifications", focus: "tone")),
            ("tg://settings/notifications/message-effect", .page("settings.notifications", focus: "messageEffect")),
            ("tg://settings/notifications/badge", .page("settings.notifications", focus: "badgeEnabled")),
            ("tg://settings/notifications/show", .page("settings.notifications", focus: "messagePreviews")),
            ("tg://settings/notifications/accounts", .page("settings.notifications", focus: "allAccounts")),
            ("tg://settings/notifications/new-contacts", .page("settings.notifications", focus: "joinedNotifications")),
            ("tg://settings/notifications/reset", .page("settings.notifications", focus: "reset")),
            ("tg://settings/notifications/groups/sound", .category("groupChats", focus: "sound", stories: false)),
            ("tg://settings/notifications/private-chats/add-exception", .category("privateChats", focus: "addException", stories: false)),
            ("tg://settings/notifications/channels/preview", .category("channels", focus: "previews", stories: false)),
            ("tg://settings/notifications/stories/show-sender", .category("stories", focus: "previews", stories: true)),
            ("tg://settings/notifications/reactions", .page("settings.reactionnotifications", focus: "")),
            ("tg://settings/notifications/reactions/messages", .page("settings.reactionnotifications", focus: "messages")),
            ("tg://settings/calls", .shortcut(.calls)),
            ("tg://settings/calls/start-call", .shortcut(.startCall)),
            ("tg://settings/edit-profile", .editProfile(focus: "")),
            ("tg://settings/edit/username", .editProfile(focus: "username")),
            ("tg://settings/change-number", .change_number),
            ("tg://settings/my-stories", .shortcut(.myStories)),
            ("tg://settings/chat", .shortcut(.chat)),
            ("tg://settings/privacy/phone-number", .selectivePrivacy("phoneNumber")),
            ("tg://settings/privacy/active-websites", .page("sessions.websites")),
            ("tg://settings/privacy/last-seen", .selectivePrivacy("presence")),
            ("tg://settings/privacy/last-seen/never", .selectivePrivacy("presence")),
            ("tg://settings/privacy/voice/always", .selectivePrivacy("voiceMessages")),
            ("tg://settings/privacy/invites", .selectivePrivacy("groupInvitations")),
            ("tg://settings/privacy/2sv/change-email", .privacy(.two_step)),
            ("tg://settings/privacy/login-email", .privacy(.email)),
            ("tg://settings/login_email", .privacy(.email)),
            ("tg://settings/profile-color/name/use-gift", .editProfile(focus: "")),
            ("tg://settings/profile-photo/use-emoji", .editProfile(focus: "")),
            ("tg://settings/emoji-status", .general),
            ("tg://settings/unknown", .general),
            ("tg://settings/unknown/page", .general),
            ("tg://settings/", .general),
            ("tg://settings?source=site", .general),
            ("tg://settings/devices?source=site", .devices(nil)),
            ("tg://settings/auto_delete", .shortcut(.autoDelete)),
            ("tg://settings/folders/create", .shortcut(.newFolder)),
            ("tg://settings/language/do-not-translate", .page("settings.language", focus: "doNotTranslate")),
            ("tg://settings/data/usage", .page("settings.network_usage")),
            ("tg://settings/data/proxy/add-proxy", .shortcut(.addProxy)),
            ("tg://settings/edit_profile", .editProfile(focus: "")),
            ("tg://settings/edit/change-number", .change_number),
            ("tg://settings/change_number", .change_number),
            ("tg://settings/my-profile", .shortcut(.myProfile)),
            ("tg://settings/qr-code", .shortcut(.qrCode)),
            ("tg://settings/power-saving", .page("settings.litemode"))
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
        for url in ["tg://socks?server=localhost&port=1080&user=alice&pass=secret", "https://t.me/socks?server=localhost&port=1080&user=alice&pass=secret", "https://t.me/proxy?server=localhost&port=1080&user=alice&pass=secret"] {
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

    func testSendGramsCrossesToSwift() {
        let address = "UQA4a56Xk3ZyZ8Hn0fbrkDsGqfvlBkq1pX9hC2uWhvbZcyGL"
        let cases: [(String, ParsedSendGramsLink)] = [
            ("", .wallet),
            ("?to=@monk&amount=200.5", .send(recipient: .username("monk"), amount: 200_500_000_000)),
            ("?to=\(address)", .send(recipient: .address(address), amount: nil)),
            ("?amount=200", .invalid),
            ("/stake", .staking),
        ]
        for (query, expected) in cases {
            guard case let .sendGrams(_, data) = parse("https://t.me/sendgrams" + query) else {
                XCTFail("Expected sendgrams: \(query)")
                continue
            }
            XCTAssertEqual(data, expected, query)
        }
        guard case .external = parse("https://t.me/sendgrams?to=@monk", options: InAppLinkParsingOptions()) else { return XCTFail("Context required") }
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

    func testWallpapersCrossToSwift() {
        guard case let .wallpaper(link, .gradient(webId, webColors, web)) = parse("https://t.me/bg/ff0000~00ff00?rotation=45&intensity=20&mode=blur") else {
            return XCTFail("Expected a web gradient")
        }
        XCTAssertEqual(link, "https://t.me/bg/ff0000~00ff00?rotation=45&intensity=20&mode=blur")
        XCTAssertNil(webId)
        XCTAssertEqual(webColors, [0xffff0000, 0xff00ff00])
        XCTAssertEqual(web.colors, webColors)
        XCTAssertEqual(web.rotation, 45)
        XCTAssertEqual(web.intensity, 20)
        XCTAssertTrue(web.blur)
        guard case let .wallpaper(_, .gradient(id, _, settings)) = parse("tg://bg?gradient=abcdef-123456&rotation=135") else {
            return XCTFail("Expected a scheme gradient")
        }
        XCTAssertEqual(id, 0)
        XCTAssertEqual(settings.colors, [])
        XCTAssertEqual(settings.rotation, 135)
        guard case let .wallpaper(_, .slug(slug, _)) = parse("tg://bg?slug=pattern") else {
            return XCTFail("Expected a wallpaper slug")
        }
        XCTAssertEqual(slug, "pattern")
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
        assertExternal("https://example.com/?text=%ZZ")
        guard case .nothing = parse("file:///tmp/example") else { return XCTFail("File links must not execute") }
        guard case let .unsupportedScheme(_, path) = parse("tg://unknown?value=1") else { return XCTFail("Expected unsupported scheme") }
        XCTAssertEqual(path, "unknown")
        guard case .external = parse("tg://unknown", options: InAppLinkParsingOptions()) else { return XCTFail("Expected external fallback") }
        guard case .nothing = parse("tg://resolve") else { return XCTFail("Missing required arguments") }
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

    func testBotCreationCrossesToSwift() {
        guard case let .createBot(_, manager, username, title) = parse("https://t.me/newbot/OpenClawBot/durgerkingbot?name=Durger+King") else {
            return XCTFail("Expected a bot creation link")
        }
        XCTAssertEqual(manager, "OpenClawBot")
        XCTAssertEqual(username, "durgerkingbot")
        XCTAssertEqual(title, "Durger King")
        guard case .createBot(_, "OpenClawBot", "", nil) = parse("tg://newbot?manager=OpenClawBot") else {
            return XCTFail("A missing name has no title")
        }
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

    func testPeerByIdCrossesToSwift() {
        assertPeerById("tg://user?id=7000000001", namespace: Namespaces.Peer.CloudUser, id: 7000000001, openChat: false)
        assertPeerById("tg://openmessage?message_id=9&chat_id=4001", namespace: Namespaces.Peer.CloudGroup, id: 4001, message: 9, openChat: true)
        guard case .peer = parse("TG://user?id=42") else { return XCTFail("The scheme is not case sensitive") }
        assertNothing("tg://user?id=0")
    }

    func testSchemeLinksWithoutSlashesOpenInTheApp() {
        assertPeer("tg:resolve?domain=alice&post=42", username: "alice", post: 42)
        assertPeer("TG:resolve?domain=alice", username: "alice")
        guard case let .settings(link, .general) = parse("tg:settings") else { return XCTFail("Expected settings") }
        XCTAssertEqual(link, "tg://settings")
    }

    func testPeerByIdLinksNeedNavigation() {
        for link in ["tg://user?id=42", "tg://openmessage?user_id=42", "tg://openmessage?chat_id=4001&message_id=3"] {
            assertNothing(link, options: InAppLinkParsingOptions(hasContext: true))
            assertNothing(link, options: InAppLinkParsingOptions())
        }
    }

    func testURLHelpersPreserveDecodingAndEmptyFlags() {
        let (values, flags) = urlVars(with: "https://example.com/?TEXT=a%3Db%2520c&text=last&flag&empty=&token=a=b")
        XCTAssertEqual(values["text"], "last")
        XCTAssertEqual(values["empty"], "")
        XCTAssertEqual(values["token"], "a=b")
        XCTAssertEqual(flags, ["flag"])
        XCTAssertEqual(urlVars(with: "text=a%2520b").0["text"], "a%20b")
        XCTAssertEqual(escape(with: "a%20b", addPercent: false), "a b")
        guard case .followResolvedName("tg://resolve?domain=Alice", "Alice", nil, false, nil) = parse("TG://resolve?domain=Alice") else { return XCTFail("The scheme keeps its case") }
        for address in ["example.com", "httpbin.org/get", "http-server.dev", "HTTPbin.org/get"] {
            XCTAssertEqual(explicitUrl(address), "https://\(address)")
        }
        for url in ["http://example.com", "https://example.com", "HTTP:example.com", "HTTPS:example.com", "HtTpS:foo"] {
            XCTAssertEqual(explicitUrl(url), url)
        }
        XCTAssertEqual(urlWithoutScheme(from: URL(string: "https://example.com/path?q=1#part")!)?.url, "example.com/path?q=1#part")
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
