import ColorPalette
import TelegramCore
import TelegramThemeShare
import XCTest

final class GroupAccessTests: XCTestCase {
    func testBasicGroupPermissionsRespectRolesAndDefaultBans() {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(31))
        let bans = TelegramChatBannedRights(flags: [.banChangeInfo, .banAddMembers], untilDate: .max)
        let cases: [(TelegramGroupRole, TelegramChatBannedRights?, [Bool], (member: Bool, admin: Bool))] = [
            (.member, bans, [false, false, false, false, false, true, false, false], (false, false)),
            (.member, nil, [true, false, true, false, false, true, false, false], (false, false)),
            (.admin(.init(rights: []), rank: nil), bans, [true, true, true, false, false, false, true, true], (true, false)),
            (.creator(rank: nil), bans, [true, true, true, true, true, false, true, true], (true, true)),
        ]
        for (role, banned, expected, removal) in cases {
            let group = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 3, role: role,
                                      membership: .Member, flags: [], defaultBannedRights: banned,
                                      migrationReference: nil, creationDate: 0, version: 0)
            let access = group.groupAccess
            XCTAssertTrue(access.highlightAdmins)
            XCTAssertFalse(access.isPublic)
            XCTAssertTrue(group.canManageDestructTimer)
            XCTAssertTrue(group.canClearHistory)
            XCTAssertFalse(group.clearsHistoryForEveryone)
            XCTAssertEqual(group.canInviteUsers, !group.hasBannedPermission(.banAddMembers))
            let participant = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(44))
            XCTAssertEqual(group.canRemoveParticipant(.member(id: participant, invitedBy: id, invitedAt: 0, rank: nil)), removal.member)
            XCTAssertEqual(group.canRemoveParticipant(.admin(id: participant, invitedBy: id, invitedAt: 0, rank: nil)), removal.admin)
            XCTAssertFalse(group.canRemoveParticipant(.creator(id: participant, rank: nil)))
            XCTAssertEqual(EnginePeer(group).hasBannedRights(.banAddMembers), group.hasBannedPermission(.banAddMembers))
            XCTAssertEqual([access.canEditGroupInfo, access.canEditMembers, access.canAddMembers, access.isCreator,
                            access.canCreateInviteLink, access.canReport, access.canMakeVoiceChat, access.canPostMessages], expected)
        }
    }

    func testPeerColorFallsBackFromDarkToLightAndFromUnknownToBlue() {
        let colors = PeerNameColors.defaultValue
        XCTAssertEqual(colors.get(.green, dark: true), PeerNameColors.defaultSingleColors[3])
        XCTAssertEqual(colors.get(.other(999)), PeerNameColors.defaultSingleColors[5])
    }

    func testCallingKeepsTheSpecialNumbersAndBotExclusion() {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(45))
        let bot = BotUserInfo(flags: [], inlinePlaceholder: nil)
        let cases: [(String?, BotUserInfo?, Bool)] = [(nil, nil, true), ("1234", nil, true), ("42777", nil, false),
            ("42470", nil, false), ("4240004", nil, false), (nil, bot, false)]
        for (phone, botInfo, expected) in cases {
            let user = TelegramUser(id: id, accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: phone, photo: [],
                                    botInfo: botInfo, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                    nameColor: .preset(.green), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                    subscriberCount: nil, verificationIconFileId: nil)
            XCTAssertEqual(user.canCall, expected)
            XCTAssertEqual(EnginePeer(user).namePeerColor, .green)
            XCTAssertEqual(user.canManageDestructTimer, botInfo == nil)
            XCTAssertTrue(user.canClearHistory)
            XCTAssertFalse(user.clearsHistoryForEveryone)
        }
    }

    func testCreatorWithExplicitChannelRightsUsesThosePostingAndDirectRights() {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(32))
        let rights: TelegramChatAdminRights = .init(rights: [.canInviteUsers, .canManageDirect])
        let channel = TelegramChannel(
            id: id, accessHash: nil, title: "Channel", username: "channel", photo: [], creationDate: 0, version: 0,
            participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [.isCreator],
            restrictionInfo: nil, adminRights: rights, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        let access = channel.groupAccess
        XCTAssertTrue(channel.isChannel)
        XCTAssertFalse(channel.isSupergroup)
        XCTAssertTrue(channel.isAdmin)
        XCTAssertFalse(channel.isGigagroup)
        XCTAssertTrue(channel.canManageDestructTimer)
        XCTAssertFalse(channel.canClearHistory)
        XCTAssertTrue(channel.clearsHistoryForEveryone)
        XCTAssertNil(channel.restrictionInfo)
        XCTAssertFalse(channel.storyArchived)
        XCTAssertTrue(channel.withUpdatedStoriesHidden(true).storyArchived)
        XCTAssertFalse(channel.withUpdatedFlags([.isCreator, .isMonoforum]).canManageDestructTimer)
        XCTAssertTrue(access.canManageDirect)
        XCTAssertFalse(access.canPostMessages)
        XCTAssertTrue(access.canManageGifts)
        XCTAssertTrue(access.canCreateInviteLink)
        XCTAssertTrue(access.canManageStories)
        XCTAssertFalse(access.canReport)
        let account = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(46))
        let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(47))
        let admin = ChannelParticipantAdminInfo(rights: rights, promotedBy: other, canBeEditedByAccountPeer: false)
        let member = ChannelParticipant.member(id: other, invitedAt: 0, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil)
        XCTAssertTrue(channel.canRemoveParticipant(member, accountId: account))
        XCTAssertFalse(channel.canRemoveParticipant(member, accountId: other))
        XCTAssertFalse(channel.canRemoveParticipant(.creator(id: other, adminInfo: nil, rank: nil), accountId: account))
        let regularMember = ChannelParticipant.member(id: other, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil)
        XCTAssertTrue(channel.canRemoveParticipant(regularMember, accountId: account))

        let nonCreator = channel.withUpdatedFlags([])
        XCTAssertFalse(nonCreator.clearsHistoryForEveryone || nonCreator.canClearHistory || nonCreator.canManageDestructTimer)
        XCTAssertFalse(nonCreator.canRemoveParticipant(regularMember, accountId: account))
        XCTAssertFalse(nonCreator.canRemoveParticipant(member, accountId: account))
        let promoted = ChannelParticipantAdminInfo(rights: rights, promotedBy: account, canBeEditedByAccountPeer: false)
        XCTAssertTrue(nonCreator.canRemoveParticipant(.member(id: other, invitedAt: 0, adminInfo: promoted, banInfo: nil, rank: nil, subscriptionUntilDate: nil), accountId: account))
        let supergroup = nonCreator.withUpdatedInfo(.group(.init(flags: []))).withUpdatedAddressName(nil)
        XCTAssertTrue(supergroup.isSupergroup)
        XCTAssertTrue(supergroup.canClearHistory)
        XCTAssertFalse(supergroup.withUpdatedFlags([.isCreator]).clearsHistoryForEveryone)
        XCTAssertFalse(supergroup.withUpdatedFlags([.hasGeo]).canClearHistory)
    }

    func testInviteLinksFollowTheInviteRightOfEveryKindOfAdmin() {
        func channel(_ flags: TelegramChannelFlags, _ rights: TelegramChatAdminRightsFlags?) -> TelegramChannel {
            TelegramChannel(
                id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(34)), accessHash: nil,
                title: "Channel", username: nil, photo: [], creationDate: 0, version: 0,
                participationStatus: .member, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil,
                adminRights: rights.map { .init(rights: $0) }, bannedRights: nil, defaultBannedRights: nil, usernames: [],
                storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                sendPaidMessageStars: nil, linkedMonoforumId: nil
            )
        }
        func group(_ role: TelegramGroupRole) -> TelegramGroup {
            TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(35)), title: "Group", photo: [],
                          participantCount: 3, role: role, membership: .Member, flags: [], defaultBannedRights: nil,
                          migrationReference: nil, creationDate: 0, version: 0)
        }
        XCTAssertTrue(channel([.isCreator], nil).groupAccess.canCreateInviteLink)
        XCTAssertTrue(channel([.isCreator], nil).groupAccess.canAddMembers)
        XCTAssertTrue(channel([], [.canInviteUsers]).groupAccess.canCreateInviteLink)
        XCTAssertFalse(channel([], [.canPostMessages]).groupAccess.canCreateInviteLink)
        XCTAssertFalse(channel([], nil).groupAccess.canCreateInviteLink)
        XCTAssertTrue(group(.admin(.init(rights: [.canInviteUsers]), rank: nil)).groupAccess.canCreateInviteLink)
        XCTAssertFalse(group(.admin(.init(rights: [.canPinMessages]), rank: nil)).groupAccess.canCreateInviteLink)
        XCTAssertTrue(group(.creator(rank: nil)).groupAccess.canCreateInviteLink)
        XCTAssertFalse(group(.member).groupAccess.canCreateInviteLink)
    }

    func testDirectMessagesOpenTopicsOnlyForManagers() {
        func channel(_ flags: TelegramChannelFlags, _ rights: TelegramChatAdminRightsFlags) -> TelegramChannel {
            TelegramChannel(
                id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(33)), accessHash: nil,
                title: "Chat", username: nil, photo: [], creationDate: 0, version: 0,
                participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil,
                adminRights: rights.isEmpty ? nil : .init(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [],
                storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                sendPaidMessageStars: nil, linkedMonoforumId: nil
            )
        }
        XCTAssertTrue(channel([.isForum], []).opensShareTopics)
        XCTAssertTrue(channel([.isMonoforum], [.canManageDirect]).opensShareTopics)
        XCTAssertFalse(channel([.isMonoforum], []).opensShareTopics)
    }

    func testBasicGroupOrderingUsesInvitationDateThenPeerIdBeforeCreator() {
        func peer(_ id: Int64) -> EnginePeer.Id {
            EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
        }
        let creator = GroupParticipant.creator(id: peer(1), rank: nil)
        let older = GroupParticipant.admin(id: peer(2), invitedBy: peer(1), invitedAt: 10, rank: nil)
        let newer = GroupParticipant.admin(id: peer(4), invitedBy: peer(1), invitedAt: 20, rank: nil)
        let sameTime = GroupParticipant.member(id: peer(3), invitedBy: peer(1), invitedAt: 20, rank: nil)
        XCTAssertEqual([creator, older, newer, sameTime].sorted(), [sameTime, newer, older, creator])
    }
}
