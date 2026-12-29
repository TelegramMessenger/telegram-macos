import Foundation
import TelegramCore

func makeTestUser(id: EnginePeer.Id = EnginePeer.Id(1), firstName: String = "Test", flags: UserInfoFlags = []) -> TelegramUser {
    TelegramUser(id: id, accessHash: nil, firstName: firstName, lastName: nil, username: nil,
                 phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil,
                 usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                 profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func makeTestParticipant(_ participant: ChannelParticipant) -> RenderedChannelParticipant {
    RenderedChannelParticipant(participant: participant, peer: .user(makeTestUser(id: participant.peerId)))
}

func makeTestMember(_ number: Int64, title: String? = nil, admin: Bool = false, invitedAt: Int32 = 0) -> RenderedChannelParticipant {
    let info = admin ? ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canDeleteMessages]), promotedBy: EnginePeer.Id(1), canBeEditedByAccountPeer: true) : nil
    return makeTestParticipant(.member(id: EnginePeer.Id(number), invitedAt: invitedAt, adminInfo: info, banInfo: nil, rank: title, subscriptionUntilDate: nil))
}

func liveBlocks() -> Int {
    #if os(macOS)
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return Int(statistics.blocks_in_use)
    #else
    return 0
    #endif
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
