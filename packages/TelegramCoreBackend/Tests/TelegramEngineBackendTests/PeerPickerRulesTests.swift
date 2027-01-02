import HiddenChats; import LoomCore
import PlatformServices
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PeerPickerRulesTests: XCTestCase {
    private let me = PickerPeers.user(1, "Me")
    private let anna = PickerPeers.user(2, "Anna", last: "B"), boris = PickerPeers.user(3, "Boris", last: "A")
    private let deleted = PickerPeers.user(4, nil), groupBot = PickerPeers.user(5, "Bot", last: "C", bot: [.worksWithGroups]), soloBot = PickerPeers.user(6, "Solo", last: "D", bot: [])

    private func describe(_ rows: [PeerPickerRow]) -> [String] {
        rows.map { row in
            if case let .section(section) = row { return "\(section)" }
            if case let .peer(peer, _, enabled) = row { return "\(peer.id.id._internalGetInt64Value())" + (enabled ? "" : " off") }
            XCTFail("Unexpected picker row from peer rules")
            return ""
        }
    }
    private func contacts(_ people: [EngineRawPeer]? = nil, recent: [EngineRawPeer]? = nil, blocks: [PeerPickerBlock] = [], selected: [EnginePeer.Id] = [], excluded: Set<EnginePeer.Id> = [], excludeBots: Bool = false, visibility: HiddenChatsVisibility = .unfiltered) -> [String] {
        describe(PeerPickerRules.contactRows(contacts: people ?? [anna, me, soloBot, groupBot, deleted, boris], account: me, recent: recent, blocks: blocks, defaultSelected: selected, excluded: excluded, excludeBots: excludeBots, visibility: visibility, presence: { _ in nil }))
    }

    func testContactsAreSortedByLastNameWithoutTheAccountDeletedPeopleAndBotsThatCannotJoinGroups() {
        XCTAssertEqual(contacts(), ["3", "2", "5"])
        XCTAssertEqual(contacts(excludeBots: true), ["3", "2"])
        XCTAssertEqual(contacts(visibility: HiddenChatsVisibility(hiddenPeerIds: [boris.id], privatePeerIds: nil)), ["2", "5"])
    }

    func testContactsFollowTheAlphabetInAnyCaseAndWithAccents() {
        let people = [("Zoe", nil), ("alex", nil), ("Fred", nil), ("Émile", nil), ("Anna", "Young"), ("Bob", "de Vries"), ("Carl", "Åberg")].enumerated().map { PickerPeers.user(Int64(20 + $0.offset), $0.element.0, last: $0.element.1) }
        let surnames = SystemLanguage.compare("Åberg", "de Vries") == .orderedAscending ? ["26", "25", "24"] : ["25", "24", "26"]
        XCTAssertEqual(contacts(people), ["21", "23", "22", "20"] + surnames)
    }

    func testExcludedContactsStayInTheListDisabled() {
        XCTAssertEqual(contacts(excluded: [anna.id]), ["3", "2 off", "5"])
    }

    func testBlocksThenSelectedThenFrequentThenTheRestWithoutRepeats() {
        let blocks: [PeerPickerBlock] = [(section: .you, peerIds: [me.id, groupBot.id]), (section: .birthdayToday, peerIds: [deleted.id])]
        XCTAssertEqual(contacts(recent: [anna, me, groupBot], blocks: blocks, selected: [boris.id]), ["you", "1", "5", "3", "frequent", "2", "contacts"])
        XCTAssertEqual(contacts([anna, groupBot, boris], blocks: blocks), ["you", "5", "1", "3", "2"])
    }

    func testSearchKeepsLocalResultsOutOfTheGlobalOnes() {
        let news = PickerPeers.channel(7, "News"), team = PickerPeers.channel(8, "Team", group: true)
        func find(_ settings: PeerPickerSettings) -> [String] {
            let found = PeerPickerRules.contactMatches(local: [me, anna, soloBot, news], remote: [anna, boris, team, groupBot], query: "a", settings: settings, visibility: .unfiltered, accountPeerId: me.id)
            return describe(PeerPickerRules.contactMatchRows(found, excluded: [boris.id], presences: [:]))
        }
        XCTAssertEqual(find([]), ["2", "globalPeers", "3 off", "5"])
        XCTAssertEqual(find([.groups, .channels, .excludeBots]), ["2", "7", "globalPeers", "3 off", "8"])
    }

    func testMembersContactsAndGlobalResultsAppearOnce() {
        let member = RenderedChannelParticipant(participant: .creator(id: anna.id, adminInfo: nil, rank: nil), peer: .init(anna))
        XCTAssertEqual(describe(PeerPickerRules.memberRows([member], contacts: [(anna, nil), (boris, nil)], global: [(boris, nil), (me, nil), (groupBot, nil)], accountPeerId: me.id)), ["2", "memberContacts", "3", "memberGlobal", "5"])
        let bot = RenderedChannelParticipant(participant: .creator(id: groupBot.id, adminInfo: nil, rank: nil), peer: .init(groupBot))
        XCTAssertEqual(describe(PeerPickerRules.ownerRows(admins: [bot], members: [member, bot], query: "", accountPeerId: me.id, title: { _ in "" })), ["groupMembers", "2"])
    }

    func testGroupSearchMatchesTheStartOfAnyWord() {
        let list: [GroupParticipant] = [.creator(id: anna.id, rank: nil), .admin(id: boris.id, invitedBy: anna.id, invitedAt: 0, rank: nil)]
        let title: (EngineRawPeer) -> String = { $0.id == self.anna.id ? "Anna Bell" : "Boris" }
        func find(_ query: String) -> [EnginePeer.Id]? { PeerPickerRules.groupMembers(list, peers: [anna.id: anna, boris.id: boris], query: query, accountPeerId: anna.id, title: title)?.map(\.peer.id) }
        XCTAssertEqual(find("B"), [anna.id, boris.id])
        XCTAssertEqual(find("ell"), [])
        XCTAssertNil(PeerPickerRules.groupMembers([list[1]], peers: [boris.id: boris], query: "", accountPeerId: anna.id, title: title))
        let members = list + [.member(id: me.id, invitedBy: anna.id, invitedAt: 1, rank: nil)]
        let admins = PeerPickerRules.groupMembers(members, peers: [anna.id: anna, boris.id: boris, me.id: me], query: "", accountPeerId: anna.id, adminsOnly: true, title: title)
        XCTAssertEqual(admins?.map(\.peer.id), [anna.id, boris.id])
    }

    func testOwnerSearchKeepsAdminsByAnyWordAndLeavesMembersToTheServer() {
        let people = [anna, boris].map { RenderedChannelParticipant(participant: .creator(id: $0.id, adminInfo: nil, rank: nil), peer: .init($0)) }
        func find(_ query: String, members: [RenderedChannelParticipant] = []) -> [String] {
            describe(PeerPickerRules.ownerRows(admins: people, members: members, query: query, accountPeerId: me.id, title: { $0.id == self.anna.id ? "Anna Bell" : "Boris" }))
        }
        XCTAssertEqual(find(""), ["groupAdmins", "2", "3"])
        XCTAssertEqual(find("B"), ["groupAdmins", "2", "3"])
        XCTAssertEqual(find("bor"), ["groupAdmins", "3"])
        XCTAssertEqual(find("ell"), [])
        XCTAssertEqual(find("bor", members: people), ["groupAdmins", "3", "groupMembers", "2"])
    }

    func testWordsInAnyOrderUserNameAlphabetAndKeyboardFindAPerson() {
        let anna = PickerPeers.user(11, "Anna", last: "Kovalenko", username: "ak_music"), petr = PickerPeers.user(12, "Пётр", last: "Иванов"), flower = PickerPeers.user(13, "🌸")
        let people = [anna, petr, flower], titles = [anna.id: "Anna Kovalenko", petr.id: "Пётр Иванов", flower.id: "🌸"]
        let title: (EngineRawPeer) -> String = { titles[$0.id] ?? "" }
        let list = [GroupParticipant.creator(id: anna.id, rank: nil)] + [petr, flower].map { .member(id: $0.id, invitedBy: anna.id, invitedAt: 0, rank: nil) }
        let admins = people.map { RenderedChannelParticipant(participant: .creator(id: $0.id, adminInfo: nil, rank: nil), peer: .init($0)) }
        func find(_ query: String) -> [String] {
            let members = PeerPickerRules.groupMembers(list, peers: Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) }), query: query, accountPeerId: me.id, title: title)?.map(PeerPickerRules.row)
            let found = describe(members ?? [])
            XCTAssertEqual(describe(PeerPickerRules.ownerRows(admins: admins, members: [], query: query, accountPeerId: me.id, title: title)), found.isEmpty ? [] : ["groupAdmins"] + found, query)
            return found
        }
        for query in ["Anna Kovalenko", "kovalenko anna", " anna  kov ", "@ak_music", "анна", "фттф", "ЛЩМ фттф"] { XCTAssertEqual(find(query), ["11"], query) }
        for query in ["Пётр Иванов", "иванов п", "petr", "Petr "] { XCTAssertEqual(find(query), ["12"], query) }
        XCTAssertEqual(find("🌸"), ["13"])
        XCTAssertEqual(find("  "), ["11", "12", "13"])
        for query in ["anna ivanov", "ovalenko", "anna k b", "."] { XCTAssertEqual(find(query), [], query) }
    }

    func testCommunityChatsAreFoundByWordsUserNameAndAnyPartOfTheTitle() {
        let design = PickerPeers.channel(14, "Design Workshop", group: true, username: "dwork"), news = PickerPeers.channel(15, "News")
        func find(_ query: String, excluded: Set<EnginePeer.Id> = []) -> [EnginePeer.Id] {
            PeerPickerRules.communityChats([design, news], query: query, excluded: excluded, title: { $0.id == design.id ? "Design Workshop" : "News" }).map(\.id)
        }
        for query in ["shop", "n work", "workshop design", "design ", "dwork", "вуышпт"] { XCTAssertEqual(find(query), [design.id], query) }
        XCTAssertEqual(find(""), [design.id, news.id])
        XCTAssertEqual(find("workshop design", excluded: [design.id]), [])
        XCTAssertEqual(find("design news"), [])
    }

    func testBotRequestAsksForTheRightChats() {
        let own = PickerPeers.channel(9, "Own", flags: [.isCreator], rights: [.canPostMessages], username: "own"), other = PickerPeers.channel(10, "Other")
        let request = ReplyMarkupButtonRequestPeerType.channel(.init(isCreator: true, hasUsername: true, userAdminRights: .init(rights: [.canPostMessages]), botAdminRights: .init(rights: [.canPinMessages, .canPostMessages, .canPostStories])))
        XCTAssertEqual([own, other].map { PeerPickerRules.matchesBotRequest($0, request) }, [true, false])
        XCTAssertFalse(PeerPickerRules.matchesBotRequest(anna, request))
        XCTAssertTrue(PeerPickerRules.botRequirements(request) { _, _ in "" }.hasHeader)
    }

    func testBotRequestNamesTheRightsThePersonNeeds() {
        let person = TelegramChatAdminRights(rights: [.canDeleteStories, .canPostMessages, .canChangeInfo, .canManageTopics]), bot = TelegramChatAdminRights(rights: [.canPinMessages])
        let requests: [(ReplyMarkupButtonRequestPeerType, String)] = [
            (.channel(.init(isCreator: false, hasUsername: nil, userAdminRights: person, botAdminRights: bot)), "channel"),
            (.group(.init(isCreator: false, hasUsername: nil, isForum: nil, botParticipant: false, userAdminRights: person, botAdminRights: bot)), "group")
        ]
        for (request, kind) in requests {
            guard case let .record(record) = PeerPickerRules.botRequirements(request, rightTitle: { "\($1 ? "group" : "channel") \($0.rawValue)" }).record else { return XCTFail("Expected a record") }
            XCTAssertEqual(record["kind"], .string(kind))
            XCTAssertEqual(record["adminRights"], .list([TelegramChatAdminRightsFlags.canChangeInfo, .canPostMessages, .canDeleteStories, .canManageTopics].map { .string("\(kind) \($0.rawValue)") }))
        }
    }
}
