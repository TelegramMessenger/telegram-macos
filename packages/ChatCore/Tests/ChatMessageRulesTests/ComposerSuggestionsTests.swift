import ChatMessageRules
import TelegramCore
import XCTest

final class ComposerSuggestionsTests: XCTestCase {
    private func user(_ id: Int64, _ name: String, username: String? = nil, inline: Bool? = nil) -> TelegramUser {
        let bot = inline.map { BotUserInfo(flags: [], inlinePlaceholder: $0 ? "Search" : nil) }
        return TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: username, phone: nil, photo: [], botInfo: bot, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func name(_ peer: EngineRawPeer) -> String { (peer as? TelegramUser)?.firstName ?? "" }

    private lazy var me = user(1, "Me", username: "me")
    private lazy var alice = user(2, "Alice", username: "alice")
    private lazy var bob = user(3, "Bob")
    private lazy var carol = user(4, "Carol", username: "singer")
    private lazy var gif = user(5, "Gif", username: "gif", inline: true)

    private func mentions(_ query: String, recentBots: [(EngineRawPeer, Double)] = [], pairedBot: EngineRawPeer? = nil, isChannel: Bool = false) -> [String] {
        ComposerSuggestions.mentions(members: [me, alice, bob, carol, user(6, "")], recentBots: recentBots, pairedBot: pairedBot, query: query, account: me.id, isChannel: isChannel, title: name).map(name)
    }

    func testWhoWroteLastComesFirstAndTheRestByName() {
        let sorted = { [self] (first: EnginePeer.Id?) in ComposerSuggestions.ordered([alice, carol, bob, me], latestAuthors: [carol.id, bob.id, carol.id], first: first, title: name).map(name) }
        XCTAssertEqual(sorted(nil), ["Carol", "Bob", "Alice", "Me"])
        XCTAssertEqual(sorted(me.id), ["Me", "Carol", "Bob", "Alice"])
        XCTAssertEqual(sorted(gif.id), ["Carol", "Bob", "Alice", "Me"])
    }

    func testTheRestFollowsTheAlphabetInAnyCaseAndWithAccents() {
        let sorted = { [self] (names: [String]) in
            ComposerSuggestions.ordered(names.enumerated().map { user(Int64(20 + $0.offset), $0.element) }, latestAuthors: [], first: nil, title: name).map(name)
        }
        XCTAssertEqual(sorted(["Zoe", "alex", "Mira", "bob"]), ["alex", "bob", "Mira", "Zoe"])
        XCTAssertEqual(sorted(["Zoe", "Émile", "alex", "Fred"]), ["alex", "Émile", "Fred", "Zoe"])
    }

    func testMentionsMatchNamesAndUsernamesWithoutMe() {
        XCTAssertEqual(mentions(""), ["Alice", "Bob", "Carol"])
        XCTAssertEqual(mentions("AL"), ["Alice"])
        XCTAssertEqual(mentions("sing"), ["Carol"])
        XCTAssertEqual(mentions("lice"), [])
        XCTAssertEqual(mentions("m"), [])
    }

    func testBotsUsedOftenAreOfferedAboveTheMembers() {
        XCTAssertEqual(mentions("", recentBots: [(gif, 0.14), (user(7, "Rare", inline: true), 0.13)]), ["Gif", "Alice", "Bob", "Carol"])
        XCTAssertEqual(mentions("g", recentBots: [(gif, 1)]), ["Gif"])
        XCTAssertEqual(mentions("", recentBots: [(gif, 1)], pairedBot: alice), ["Alice", "Gif", "Bob", "Carol"])
        XCTAssertEqual(mentions("", isChannel: true), [], "a channel has no members to mention")
    }

    func testMentionsOfTheSearch() {
        let search = { [self] (query: String, nameless: Bool, bots: Bool, excluded: EnginePeer.Id?) in
            ComposerSuggestions.searchedMentions(members: [alice, bob, gif], chats: [user(8, "Chat")], account: me, query: query, includesNameless: nameless, includesInlineBots: bots, excluded: excluded, isDeleted: { self.name($0) == "Bob" }).map(name)
        }
        XCTAssertEqual(search("", true, false, nil), ["Me", "Alice", "Chat"])
        XCTAssertEqual(search("", false, true, me.id), ["Alice", "Gif"])
        XCTAssertEqual(search("G", true, true, nil), ["Gif"])
    }

    func testHashtagsAndCommandsStartWithTheQuery() {
        XCTAssertEqual(ComposerSuggestions.hashtags(["News", "new", "old"], query: "NEW"), ["News", "new"])
        XCTAssertEqual(ComposerSuggestions.commands(["start", "stop", "help"], query: "ST", text: { $0 }), ["start", "stop"])
        XCTAssertEqual(ComposerSuggestions.commands(["start"], query: "", text: { $0 }), ["start"])
    }
}
