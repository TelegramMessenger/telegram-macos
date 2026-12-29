import TelegramCore

public func hiddenChatsStrangerChannel(_ channel: TelegramChannel) -> TelegramChannel {
    guard channel.participationStatus == .member else {
        return channel
    }
    var flags = channel.flags
    flags.remove(.isCreator)
    return TelegramChannel(id: channel.id, accessHash: channel.accessHash, title: channel.title, username: channel.username, photo: channel.photo, creationDate: channel.creationDate, version: channel.version, participationStatus: .left, info: channel.info, flags: flags, restrictionInfo: channel.restrictionInfo, adminRights: nil, bannedRights: nil, defaultBannedRights: channel.defaultBannedRights, usernames: channel.usernames, storiesHidden: channel.storiesHidden, nameColor: channel.nameColor, backgroundEmojiId: channel.backgroundEmojiId, profileColor: channel.profileColor, profileBackgroundEmojiId: channel.profileBackgroundEmojiId, emojiStatus: channel.emojiStatus, approximateBoostLevel: channel.approximateBoostLevel, subscriptionUntilDate: channel.subscriptionUntilDate, verificationIconFileId: channel.verificationIconFileId, sendPaidMessageStars: channel.sendPaidMessageStars, linkedMonoforumId: channel.linkedMonoforumId, linkedCommunityId: channel.linkedCommunityId)
}
