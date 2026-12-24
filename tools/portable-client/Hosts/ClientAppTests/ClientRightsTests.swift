@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientRightsTests: XCTestCase {
    private let own = SamplePeers.id(1), other = SamplePeers.id(2), person = SamplePeers.id(3)

    private func group(_ role: TelegramGroupRole, _ membership: TelegramGroupMembership = .Member, banned: TelegramChatBannedRightsFlags = [], moved: Bool = false) -> TelegramGroup {
        TelegramGroup(id: SamplePeers.id(1, Namespaces.Peer.CloudGroup), title: "", photo: [], participantCount: 3, role: role, membership: membership, flags: [],
                      defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), migrationReference: moved ? TelegramGroupToChannelMigrationReference(peerId: person, accessHash: 0) : nil, creationDate: 0, version: 0)
    }

    private func channel(_ rights: TelegramChatAdminRightsFlags?, owner: Bool = false, broadcast: Bool = false, _ status: TelegramChannelParticipationStatus = .member, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        SamplePeers.channel(1, rights, owner: owner, broadcast: broadcast, status, banned: banned)
    }

    private func inChannel(_ id: PeerId, promotedBy promoter: PeerId? = nil, editable: Bool = false) -> ClientMember {
        let admin = promoter.map { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: []), promotedBy: $0, canBeEditedByAccountPeer: editable) }
        return ClientMember(ChannelParticipant.member(id: id, invitedAt: 0, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil))
    }

    private func actions(_ peer: Peer, _ member: ClientMember) -> [ClientMemberAction] { ClientRights(peer, account: own).actions(on: member) }

    func testReopenedChatMustReceiveAttachmentRightsBeforeSending() {
        var header = ClientChatHeader()
        XCTAssertFalse(header.canAttach(offersStart: false))
        header.attachable = true
        header.writable = false
        XCTAssertFalse(header.canAttach(offersStart: false))
        header.writable = true
        header.isClosed = true
        XCTAssertFalse(header.canAttach(offersStart: false))
        header.isClosed = false
        XCTAssertFalse(header.canAttach(offersStart: true))
        XCTAssertTrue(header.canAttach(offersStart: false))
    }

    func testVideosAndFilesHaveIndependentPermissions() {
        XCTAssertEqual(ClientHistory.bannedAttachments(group(.member, banned: [.banSendVideos, .banSendVoice])), [.banSendVideos])
        XCTAssertEqual(ClientHistory.bannedAttachments(channel(nil, banned: [.banSendPhotos, .banSendFiles])), [.banSendPhotos, .banSendFiles])
        XCTAssertEqual(ClientHistory.bannedAttachments(channel(nil, owner: true, banned: [.banSendVideos])), [])
    }

    func testInABasicGroupTheRoleDecides() {
        let admin = ClientMember(GroupParticipant.admin(id: person, invitedBy: own, invitedAt: 0, rank: nil)), guest = ClientMember(GroupParticipant.member(id: person, invitedBy: own, invitedAt: 0, rank: nil))
        let stranger = ClientMember(GroupParticipant.member(id: person, invitedBy: other, invitedAt: 0, rank: nil)), roles: [TelegramGroupRole] = [.creator(rank: nil), .admin(TelegramChatAdminRights(rights: .all), rank: nil), .member]
        XCTAssertEqual(roles.map { actions(group($0), admin) }, [[.demote, .remove], [], []])
        XCTAssertEqual(roles.map { actions(group($0), guest) }, [[.promote, .remove], [.remove], [.remove]])
        XCTAssertEqual(roles.map { actions(group($0), stranger) }, [[.promote, .remove], [.remove], []])
    }

    func testInAChannelEveryActionNeedsItsOwnRight() {
        let member = inChannel(person), mine = inChannel(person, promotedBy: own, editable: true), theirs = inChannel(person, promotedBy: other)
        let rights: [TelegramChatAdminRightsFlags?] = [nil, [], [.canBanUsers], [.canAddAdmins], [.canBanUsers, .canAddAdmins], TelegramChatAdminRightsFlags.all.subtracting([.canBanUsers, .canAddAdmins])]
        for broadcast in [false, true] {
            XCTAssertEqual(rights.map { actions(channel($0, broadcast: broadcast), member) }, [[], [], [.remove], [.promote], [.promote, .remove], []])
            XCTAssertEqual(rights.map { actions(channel($0, broadcast: broadcast), mine) }, [[], [], [.remove], [.demote], [.demote, .remove], []])
            XCTAssertEqual(rights.map { actions(channel($0, broadcast: broadcast), theirs) }, [[], [], [], [], [], []])
            XCTAssertEqual([member, mine, theirs].map { actions(channel(nil, owner: true, broadcast: broadcast), $0) }, [[.promote, .remove], [.demote, .remove], [.demote, .remove]])
        }
    }

    func testNobodyActsOnTheOwnerOrOnThemselves() {
        let owner = ClientMember(ChannelParticipant.creator(id: person, adminInfo: nil, rank: nil)), founder = ClientMember(GroupParticipant.creator(id: person, rank: nil))
        XCTAssertEqual(actions(channel(.all, owner: true), owner) + actions(channel(.all, owner: true), inChannel(own, promotedBy: own, editable: true)), [])
        XCTAssertEqual(actions(group(.creator(rank: nil)), founder) + actions(group(.creator(rank: nil)), ClientMember(GroupParticipant.admin(id: own, invitedBy: own, invitedAt: 0, rank: nil))), [])
    }

    func testNothingIsAllowedInAChatIAmNoLongerIn() {
        let gone: [Peer] = [channel(.all, owner: true, .left), channel(.all, owner: true, .kicked), group(.creator(rank: nil), .Left), group(.creator(rank: nil), .Removed), group(.creator(rank: nil), moved: true)]
        for peer in gone {
            let rights = ClientRights(peer, account: own)
            XCTAssertEqual(rights.actions(on: inChannel(person)), [])
            XCTAssertFalse(rights.addsMembers || rights.sharesLink)
        }
        XCTAssertFalse(ClientRights(nil, account: own).addsMembers || ClientRights(ClientSample.user(5, "Made Up").peer, account: own).addsMembers)
    }

    func testAddingFollowsTheRulesOfTheChat() {
        let member = TelegramGroupRole.member
        XCTAssertEqual([group(member), group(member, banned: .banAddMembers), group(.admin(TelegramChatAdminRights(rights: []), rank: nil), banned: .banAddMembers)].map { ClientRights($0, account: own).addsMembers }, [true, false, true])
        XCTAssertEqual([channel(nil), channel(nil, banned: .banAddMembers), channel([.canInviteUsers], banned: .banAddMembers), channel([.canBanUsers], banned: .banAddMembers)].map { ClientRights($0, account: own).addsMembers }, [true, false, true, false])
        XCTAssertEqual([channel(nil, broadcast: true), channel([.canPostMessages], broadcast: true), channel([.canInviteUsers], broadcast: true)].map { ClientRights($0, account: own).addsMembers }, [false, false, true])
    }

    func testTheInviteLinkIsOnlyForThoseWhoManageIt() {
        XCTAssertEqual([group(.creator(rank: nil)), group(.admin(TelegramChatAdminRights(rights: .all), rank: nil)), group(.member)].map { ClientRights($0, account: own).sharesLink }, [true, false, false])
        XCTAssertEqual([channel(nil, owner: true), channel([.canInviteUsers]), channel([.canBanUsers]), channel(nil)].map { ClientRights($0, account: own).sharesLink }, [true, true, false, false])
    }

    func testSubscribersAreOnlyListedForAdmins() {
        let peers: [Peer] = [channel(nil), channel(nil, broadcast: true), channel([], broadcast: true), group(.member)]
        XCTAssertEqual(peers.map { ClientRights($0, account: own).listsMembers }, [true, false, true, true])
    }

    func testOnlyThoseWhoMayChangeInfoEditIt() {
        let admin = TelegramGroupRole.admin(TelegramChatAdminRights(rights: []), rank: nil)
        XCTAssertEqual([group(.member), group(.member, banned: .banChangeInfo), group(admin, banned: .banChangeInfo), group(.creator(rank: nil), .Left)].map { ClientRights($0, account: own).editsInfo }, [true, false, true, false])
        XCTAssertEqual([channel(nil), channel(nil, banned: .banChangeInfo), channel([.canChangeInfo], banned: .banChangeInfo), channel([.canBanUsers], banned: .banChangeInfo)].map { ClientRights($0, account: own).editsInfo }, [true, false, true, false])
        XCTAssertEqual([channel(nil, broadcast: true), channel([.canPostMessages], broadcast: true), channel([.canChangeInfo], broadcast: true)].map { ClientRights($0, account: own).editsInfo }, [false, false, true])
        XCTAssertEqual([channel(.all), channel(nil, owner: true), channel(nil, owner: true, .left)].map { ClientRights($0, account: own).editsLink }, [false, true, false])
    }

    func testANewAdminNeverGetsMoreThanTheirPromoterHas() {
        let own = own
        func granted(_ peer: Peer) -> TelegramChatAdminRightsFlags { ClientRights(peer, account: own).promotion }
        XCTAssertEqual(granted(channel([.canBanUsers, .canAddAdmins, .canBeAnonymous, .canPostMessages])), [.canBanUsers])
        XCTAssertEqual(granted(channel([.canBanUsers, .canPostMessages], broadcast: true)), [.canBanUsers, .canPostMessages])
        for peer in [channel(nil, owner: true), channel(nil, owner: true, broadcast: true), group(.creator(rank: nil))] as [Peer] {
            XCTAssertTrue(granted(peer).isDisjoint(with: [.canAddAdmins, .canBeAnonymous]))
            XCTAssertTrue(granted(peer).isSuperset(of: [.canChangeInfo, .canDeleteMessages, .canBanUsers, .canInviteUsers]))
        }
        XCTAssertFalse(granted(channel(nil, owner: true)).contains(.canPostMessages))
    }

    func testEveryFailureHasAText() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        let strings = try Environment(table), labels = try SamplePeers.labels()
        let adding: [AddChannelMemberError] = [.generic, .restricted(nil), .notMutualContact, .limitExceeded, .tooMuchJoined, .bot(person), .botDoesntSupportGroups, .tooMuchBots, .kicked], grouped: [AddGroupMemberError] = [.generic, .groupFull, .privacy(nil), .notMutualContact, .tooManyChannels]
        var failures = [false, true].flatMap { group in adding.map { ClientFailure($0, person, group: group) } + adding.map { ClientFailure(.addMemberError($0), group: group) } + [.generic, .userBlocked, .adminsTooMuch, .notMemberCannotInvite].map { ClientFailure($0, group: group) } }
        failures += grouped.map { ClientFailure($0, person) } + grouped.map { ClientFailure(.addMemberError($0)) } + [ClientFailure(AddGroupAdminError.generic), ClientFailure(AddGroupAdminError.adminsTooMuch)]
        for case let .text(key) in failures { XCTAssertNotNil(strings.strings[key], key) }
        XCTAssertEqual(failures.filter { $0 == .restricted(person) }.count, 3)
        for link in [false, true] {
            let dialog = ClientFailure.restricted(person).dialog(labels, name: "Oskar", link: link)
            XCTAssertTrue(dialog.text.contains("Oskar"), dialog.text)
            XCTAssertEqual([dialog.single, dialog.ok.isEmpty, dialog.title.isEmpty], [!link, !link, false])
        }
    }
}
