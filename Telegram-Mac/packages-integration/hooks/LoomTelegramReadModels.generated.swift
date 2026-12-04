import LoomCore
import TelegramCore

func project(_ value: EngineGroupCallDescription) -> Value {
    .record([
        "id": project(value.id),
        "title": projectOptional(value.title) { project($0) },
        "scheduledAt": projectOptional(value.scheduleTimestamp) { project($0) },
        "subscribed": project(value.subscribedToScheduled),
        "isStream": projectOptional(value.isStream) { project($0) },
    ])
}

func project(_ value: SuggestedLocalizationInfo) -> Value {
    .record([
        "code": project(value.languageCode),
        "languages": projectList(value.availableLocalizations, project),
    ])
}

func project(_ value: TelegramAIComposeToneExample) -> Value {
    .record([
        "original": project(value.from.text),
        "example": project(value.to.text),
    ])
}

func project(_ value: SendAsPeer) -> Value {
    .record([
        "peer": project(value.peer),
        "subscriberCount": projectOptional(value.subscribers) { project($0) },
        "requiresPremium": project(value.isPremiumRequired),
    ])
}

func project(_ value: TelegramAdminedPublicChannel) -> Value {
    .record([
        "peer": project(value.peer),
        "subscriberCount": projectOptional(value.subscriberCount) { project($0) },
    ])
}

func project(_ value: InactiveChannel) -> Value {
    .record([
        "peer": project(value.peer),
        "lastActivityAt": project(value.lastActivityDate),
        "participantCount": projectOptional(value.participantsCount) { project($0) },
    ])
}

func project(_ value: ChannelBoostStatus) -> Value {
    .record([
        "level": project(value.level),
        "boosts": project(value.boosts),
        "currentLevelBoosts": project(value.currentLevelBoosts),
        "nextLevelBoosts": projectOptional(value.nextLevelBoosts) { project($0) },
        "boostedByMe": project(value.boostedByMe),
    ])
}

func project(_ value: NotificationSoundList) -> Value {
    .record([
        "items": projectList(value.sounds, project),
    ])
}

func project(_ value: NotificationSoundList.NotificationSound) -> Value {
    .record([
        "file": project(value.file),
    ])
}

func project(_ value: PeerCommands) -> Value {
    .record([
        "items": projectList(value.commands, project),
    ])
}

func project(_ value: PeerCommand) -> Value {
    .record([
        "peer": project(value.peer),
        "command": project(value.command.text),
        "description": project(value.command.description),
    ])
}

func project(_ value: ChatFolderUpdates) -> Value {
    .record([
        "folderId": project(value.folderId),
        "availableChatsToJoin": project(value.availableChatsToJoin),
    ])
}

func project(_ value: AvailableMessageEffects) -> Value {
    .record([
        "items": projectList(value.messageEffects, project),
    ])
}

func project(_ value: AvailableMessageEffects.MessageEffect) -> Value {
    .record([
        "id": project(value.id),
        "emoji": project(value.emoticon),
        "isPremium": project(value.isPremium),
        "icon": projectOptional(value.staticIcon) { project($0) },
        "sticker": project(value.effectSticker),
        "animation": projectOptional(value.effectAnimation) { project($0) },
    ])
}

func project(_ value: EngineStoryItem) -> Value {
    .record([
        "id": project(value.id),
        "timestamp": project(value.timestamp),
        "expiresAt": project(value.expirationTimestamp),
        "text": project(value.text),
        "isPinned": project(value.isPinned),
        "isPublic": project(value.isPublic),
        "isExpired": project(value.isExpired),
        "media": projectOptional(value.media) { project($0) },
        "myReaction": projectOptional(value.myReaction) { project($0) },
    ])
}

func project(_ value: EngineStorySubscriptions.Item) -> Value {
    .record([
        "peer": project(value.peer),
        "hasUnseen": project(value.hasUnseen),
        "hasLiveItems": project(value.hasLiveItems),
        "storyCount": project(value.storyCount),
        "unseenCount": project(value.unseenCount),
        "lastTimestamp": project(value.lastTimestamp),
    ])
}

func project(_ value: EngineStorySubscriptions) -> Value {
    .record([
        "account": projectOptional(value.accountItem) { project($0) },
        "items": projectList(value.items, project),
    ])
}

func project(_ value: TelegramTheme) -> Value {
    .record([
        "id": project(value.id),
        "title": project(value.title),
        "slug": project(value.slug),
        "emoticon": projectOptional(value.emoticon) { project($0) },
        "isDefault": project(value.isDefault),
        "installCount": projectOptional(value.installCount) { project($0) },
        "file": projectOptional(value.file) { project($0) },
        "settings": projectOptional(value.settings) { projectList($0, project) },
    ])
}

func project(_ value: TelegramThemeSettings) -> Value {
    .record([
        "accentColor": project(value.accentColor),
        "outgoingAccentColor": projectOptional(value.outgoingAccentColor) { project($0) },
        "messageColors": projectList(value.messageColors, project),
        "wallpaper": projectOptional(value.wallpaper) { project($0) },
    ])
}

func project(_ value: AvailableReactions) -> Value {
    .record([
        "items": projectList(value.reactions, project),
    ])
}

func project(_ value: ArchivedStickerPackItem) -> Value {
    .record([
        "pack": project(value.info),
        "items": projectList(value.topItems, project),
    ])
}

func project(_ value: FoundPeer) -> Value {
    .record([
        "peer": project(value.peer),
        "subscriberCount": projectOptional(value.subscribers) { project($0) },
    ])
}

func project(_ value: TelegramPeerPhoto) -> Value {
    .record([
        "image": project(value.image),
        "date": project(value.date),
    ])
}

func project(_ value: TimeZoneList) -> Value {
    .record([
        "items": projectList(value.items, project),
    ])
}

func project(_ value: TimeZoneList.Item) -> Value {
    .record([
        "id": project(value.id),
        "title": project(value.title),
        "utcOffset": project(value.utcOffset),
    ])
}

func project(_ value: EngineInterestCategories) -> Value {
    .record([
        "items": projectList(value.categories, project),
        "selectedIds": projectList(value.selectedIds, project),
    ])
}

func project(_ value: EngineInterestCategory) -> Value {
    .record([
        "id": project(value.id),
        "title": project(value.title),
        "emoji": projectOptional(value.emoji) { project($0) },
        "emojiFileId": projectOptional(value.emojiFileId) { project($0) },
    ])
}

func project(_ value: EngineFeedEntry) -> Value {
    .record([
        "peerId": project(value.peerId),
        "messageIds": projectList(value.messageIds, project),
        "groupingKey": projectOptional(value.groupingKey) { project($0) },
    ])
}

func project(_ value: Country) -> Value {
    .record([
        "id": project(value.id),
        "name": project(value.name),
        "localizedName": projectOptional(value.localizedName) { project($0) },
        "isHidden": project(value.hidden),
    ])
}

func project(_ value: LocalizationInfo) -> Value {
    .record([
        "code": project(value.languageCode),
        "title": project(value.title),
        "localizedTitle": project(value.localizedTitle),
        "totalStringCount": project(value.totalStringCount),
        "translatedStringCount": project(value.translatedStringCount),
    ])
}

func project(_ value: DeepLinkInfo) -> Value {
    .record([
        "text": project(value.message),
        "requiresUpdate": project(value.updateApp),
    ])
}

func project(_ value: TelegramResolvedMessageLink) -> Value {
    .record([
        "peer": project(value.peer),
        "text": project(value.message),
    ])
}

func project(_ value: EmojiKeywordItem) -> Value {
    .record([
        "keyword": project(value.keyword),
        "emoticons": projectList(value.emoticons, project),
    ])
}

func project(_ value: RecommendedChannels) -> Value {
    .record([
        "channels": projectList(value.channels, project),
        "count": project(value.count),
        "isHidden": project(value.isHidden),
    ])
}

func project(_ value: RecommendedChannels.Channel) -> Value {
    .record([
        "peer": project(value.peer),
        "subscribers": project(value.subscribers),
    ])
}

func project(_ value: RecommendedBots) -> Value {
    .record([
        "bots": projectList(value.bots, project),
        "count": project(value.count),
    ])
}

func project(_ value: AttachMenuBot) -> Value {
    .record([
        "peer": project(value.peer),
        "shortName": project(value.shortName),
    ])
}

func project(_ value: ShortcutMessageList) -> Value {
    .record([
        "items": projectList(value.items, project),
        "isLoading": project(value.isLoading),
    ])
}

func project(_ value: ShortcutMessageList.Item) -> Value {
    .record([
        "id": projectOptional(value.id) { project($0) },
        "shortcut": project(value.shortcut),
        "topMessage": project(value.topMessage),
        "totalCount": project(value.totalCount),
    ])
}
