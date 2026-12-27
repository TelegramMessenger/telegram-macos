import Foundation
import Localization

enum L {
    enum account {
        static var viewControllerWalletUnavailable: String { Localization.translate(key: "Account.ViewController.WalletUnavailable", hash: 0x45c123103df6c110) }
    }

    enum authSessions {
        static func messageApp(_ p1: String) -> String { Localization.translate(key: "AuthSessions.MessageApp", hash: 0x51a60cb73bb060c9, [p1]) }
    }

    enum bot {
        static func invitationServiceTextInvitedUser(_ p1: String) -> String { Localization.translate(key: "Bot.InvitationServiceText.InvitedUser", hash: 0x3b191d2f626d0bb2, [p1]) }
        static func invitationServiceTextInvitedYou(_ p1: String) -> String { Localization.translate(key: "Bot.InvitationServiceText.InvitedYou", hash: 0x409c34c5e168a767, [p1]) }
        static var invitationServiceTextUserInvited: String { Localization.translate(key: "Bot.InvitationServiceText.UserInvited", hash: 0xac514c33d7a6a663) }
        static var invitationServiceTextYouInvited: String { Localization.translate(key: "Bot.InvitationServiceText.YouInvited", hash: 0x98a499dbb531518e) }
    }

    enum channelBoost {
        static func boosterStars(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Booster.Stars_other", pluralHashes: .init(zeroHolder: 0x1f76ad3c27f4d3c7, zero: 0x5bacacdcea31e908, one: 0x156161de77eeca02, two: 0x171c2acccf3d9fce, few: 0x22455ba8ea91c63e, many: 0x1943f1f77ad87daf, other: 0x739ada7dbaed526b), [p1]) }
    }

    enum chat {
        static func autoremoveTimerSetUserGlobal(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.AutoremoveTimerSetUserGlobal", hash: 0xfbf60ac17b0f4263, [p1, p2]) }
        static func autoremoveTimerSetUserGlobalYou(_ p1: String) -> String { Localization.translate(key: "Chat.AutoremoveTimerSetUserGlobalYou", hash: 0x791d58c1a61589d4, [p1]) }
        static var listContact: String { Localization.translate(key: "Chat.List.Contact", hash: 0x45b3bc682d95d5c9) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var listInstantVideo: String { Localization.translate(key: "Chat.List.InstantVideo", hash: 0xf156125e7b5e5ce2) }
        static var listMap: String { Localization.translate(key: "Chat.List.Map", hash: 0x527a711df029150e) }
        static func listPhoto1(_ p1: Int) -> String { Localization.translate(key: "Chat.List.Photo1_other", pluralHashes: .init(zeroHolder: 0x87d89f9f1c318cab, zero: 0xc83de4c91aaeb50e, one: 0xf4a184475c44fbea, two: 0xfe79d1db00392dc1, few: 0xddb3d51b2521d790, many: 0x8161dde423df0d1d, other: 0x44d90fdcfb02ac48), [p1]) }
        static func listServicePaymentSent(_ p1: String) -> String { Localization.translate(key: "Chat.List.Service.PaymentSent", hash: 0xd08a0714f03a5dbe, [p1]) }
        static func listSticker(_ p1: String) -> String { Localization.translate(key: "Chat.List.Sticker", hash: 0xacd523931b7715b4, [p1]) }
        static func listVideo1(_ p1: Int) -> String { Localization.translate(key: "Chat.List.Video1_other", pluralHashes: .init(zeroHolder: 0x187b81008c3e191b, zero: 0x2e7dabb50a2f2541, one: 0x152160879520eb10, two: 0x63a3f191226dc762, few: 0x22a2a3c6ea8d466f, many: 0xf129d408fc3fdd90, other: 0x11f9309bc4da4fe1), [p1]) }
        static var listVoice: String { Localization.translate(key: "Chat.List.Voice", hash: 0x7b45047586818572) }
        static var messageUnsupported: String { Localization.translate(key: "Chat.Message.Unsupported", hash: 0x6a42bb1b0aee7593) }
        static func serviceBirthdaySuggestedToOther(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToOther", hash: 0x7df1d2fffeb8a679, [p1]) }
        static func serviceBirthdaySuggestedToYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToYou", hash: 0x499b2ffc8528fb57, [p1]) }
        static func serviceBotPermissionAllowed(_ p1: String) -> String { Localization.translate(key: "Chat.Service.BotPermissionAllowed", hash: 0x57b41871c5ff6503, [p1]) }
        static var serviceBotWriteAllowed: String { Localization.translate(key: "Chat.Service.BotWriteAllowed", hash: 0x94fb95cd67cfd91f) }
        static var serviceChannelDisabledTimer: String { Localization.translate(key: "Chat.Service.Channel.DisabledTimer", hash: 0x70bd162f9bde2bb5) }
        static var serviceChannelRemovedPhoto: String { Localization.translate(key: "Chat.Service.Channel.RemovedPhoto", hash: 0x83012964474d2a3a) }
        static func serviceChannelSetTimer(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Channel.SetTimer", hash: 0xb2f25f04bc1b1f36, [p1]) }
        static var serviceChannelUpdatedPhoto: String { Localization.translate(key: "Chat.Service.Channel.UpdatedPhoto", hash: 0xd0c9c71fcbc53135) }
        static func serviceChannelUpdatedTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Channel.UpdatedTitle", hash: 0x42b2ee0847d38feb, [p1]) }
        static var serviceChannelUpdatedVideo: String { Localization.translate(key: "Chat.Service.Channel.UpdatedVideo", hash: 0xd687897e22c7293a) }
        static func serviceDisabledTheme(_ p1: String) -> String { Localization.translate(key: "Chat.Service.DisabledTheme", hash: 0xd177c15ffce2bf89, [p1]) }
        static var serviceDisabledThemeYou: String { Localization.translate(key: "Chat.Service.DisabledTheme.You", hash: 0x03cd23d91c47663e) }
        static var serviceGiftLink: String { Localization.translate(key: "Chat.Service.GiftLink", hash: 0xe24ea42fdd57cc13) }
        static var serviceGiftLinkSent: String { Localization.translate(key: "Chat.Service.GiftLink.Sent", hash: 0xe498191a97bdfd2d) }
        static func serviceGiveawayStarted(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GiveawayStarted", hash: 0xc2f6baa3b4d7c8f7, [p1]) }
        static func serviceGiveawayStartedStars(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Chat.Service.GiveawayStarted.Stars_other", pluralHashes: .init(zeroHolder: 0x5a7fec16cc2eae84, zero: 0x214244211bc0d164, one: 0x207d77963656ad46, two: 0x0aade789d55f0cd3, few: 0xd2e7666ce497a733, many: 0x97cd75254e05a42a, other: 0x5c6d87c22ce3563c), [p1, p2]) }
        static func serviceGramTransfer(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.GramTransfer", hash: 0x816c74a6bf7a95dd, [p1, p2]) }
        static func serviceGramTransferIncoming(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GramTransferIncoming", hash: 0x0d19018af8810212, [p1]) }
        static func serviceGramTransferReceived(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GramTransferReceived", hash: 0xd08e67a2ba94ae34, [p1]) }
        static func serviceGramTransferUnknown(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GramTransferUnknown", hash: 0x9b684f615cbcc32f, [p1]) }
        static func serviceGramTransferYou(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.GramTransferYou", hash: 0xe32e5c185363417e, [p1, p2]) }
        static func serviceGroupAddedMembers1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.AddedMembers1", hash: 0xb56645197f40a7c2, [p1, p2]) }
        static func serviceGroupAddedSelf(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.AddedSelf", hash: 0x41a60e4fd43b165b, [p1]) }
        static func serviceGroupCreated1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.Created1", hash: 0x17708bcf0052b6cc, [p1, p2]) }
        static var serviceGroupDisabledTimer: String { Localization.translate(key: "Chat.Service.Group.DisabledTimer", hash: 0x7f10dab9589f624a) }
        static func serviceGroupJoinedByLink(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.JoinedByLink", hash: 0x7a4166522450d05c, [p1]) }
        static var serviceGroupMigratedToSupergroup: String { Localization.translate(key: "Chat.Service.Group.MigratedToSupergroup", hash: 0x374208a53d657c71) }
        static func serviceGroupRemovedMembers1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedMembers1", hash: 0x337e45854933c551, [p1, p2]) }
        static func serviceGroupRemovedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedPhoto", hash: 0x490b9350eaba66b1, [p1]) }
        static func serviceGroupRemovedSelf(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedSelf", hash: 0x97cce23d9ac7a805, [p1]) }
        static func serviceGroupSetTimer(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.SetTimer", hash: 0x6850f93320c0f90c, [p1]) }
        static func serviceGroupTookScreenshot(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TookScreenshot", hash: 0x289dc83b4a595448, [p1]) }
        static func serviceGroupTopicCreated(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicCreated", hash: 0xb6f40334cdfe61ac, [p1]) }
        static func serviceGroupTopicCreatedIcon(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicCreated.Icon", hash: 0x5fc6fe6831375c27, [p1, p2]) }
        static func serviceGroupTopicEditedHided(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Hided", hash: 0x6134e52ddadff09a, [p1]) }
        static func serviceGroupTopicEditedIcon(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Icon", hash: 0x0160fd653de76da4, [p1, p2]) }
        static func serviceGroupTopicEditedIconRemoved(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Icon.Removed", hash: 0xb094a1cc9c0476f8, [p1]) }
        static func serviceGroupTopicEditedPaused(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Paused", hash: 0x63a5396a665817d0, [p1]) }
        static func serviceGroupTopicEditedResumed(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Resumed", hash: 0x20052cb04a134fb5, [p1]) }
        static func serviceGroupTopicEditedTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Title", hash: 0x3e7c526049ca2823, [p1, p2]) }
        static func serviceGroupTopicEditedUnhided(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Unhided", hash: 0x8e4704463c911338, [p1]) }
        static var serviceGroupTopicEditedYouHided: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Hided", hash: 0x2e4bd45d5eae5342) }
        static func serviceGroupTopicEditedYouIcon(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Icon", hash: 0xde41c5f591d809bc, [p1]) }
        static var serviceGroupTopicEditedYouIconRemoved: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Icon.Removed", hash: 0xf5e4449fd6c4f9e5) }
        static var serviceGroupTopicEditedYouPaused: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Paused", hash: 0x8dcdf0d3e8a71b1d) }
        static var serviceGroupTopicEditedYouResumed: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Resumed", hash: 0xd3be36971eaa3005) }
        static func serviceGroupTopicEditedYouTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Title", hash: 0xead5e95b60190728, [p1]) }
        static var serviceGroupTopicEditedYouUnhided: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Unhided", hash: 0x9abae3077730c5f7) }
        static func serviceGroupUpdatedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedPhoto", hash: 0x105d75ae0e33d5e3, [p1]) }
        static func serviceGroupUpdatedPinnedMessage1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedPinnedMessage1", hash: 0x1e7f98603d7db9f0, [p1, p2]) }
        static func serviceGroupUpdatedTitle1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedTitle1", hash: 0xd1fcd21e29f7159e, [p1, p2]) }
        static func serviceGroupUpdatedVideo(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedVideo", hash: 0xc5aa3669d1f6b92c, [p1]) }
        static func serviceItemBoughtViaProvider(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.BoughtViaProvider", hash: 0x2a7821d73c08e120, [p1, p2]) }
        static var serviceOfferExpired: String { Localization.translate(key: "Chat.Service.Offer.Expired", hash: 0x6d8c58b96f2832da) }
        static func serviceOfferExpiredOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.ExpiredOther", hash: 0x2c66ff127882b6a6, [p1, p2, p3]) }
        static func serviceOfferExpiredYou(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.ExpiredYou", hash: 0x2162f8228a5091e2, [p1, p2, p3]) }
        static func serviceOfferReceivedOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.ReceivedOffer", hash: 0x16da61cfb2ae6d9f, [p1, p2, p3]) }
        static var serviceOfferRejected: String { Localization.translate(key: "Chat.Service.Offer.Rejected", hash: 0x11ae05746bbeb64e) }
        static func serviceOfferRejectedOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.RejectedOther", hash: 0x4f34e24b90887cff, [p1, p2, p3]) }
        static func serviceOfferRejectedYou(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.RejectedYou", hash: 0x2bb71ab82e6ace8f, [p1, p2, p3]) }
        static func serviceOfferSentOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SentOffer", hash: 0x3e695cff5deba7e6, [p1, p2, p3]) }
        static func servicePeerJoinedTelegram(_ p1: String) -> String { Localization.translate(key: "Chat.Service.PeerJoinedTelegram", hash: 0x9b3cf1e6bcd1a3b9, [p1]) }
        static func servicePeerRequested(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PeerRequested", hash: 0x628476de2bfdbf94, [p1, p2]) }
        static func servicePeerRequestedMultiple(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PeerRequested.Multiple", hash: 0x162bde17ed6ed61b, [p1, p2]) }
        static var servicePinnedMessage: String { Localization.translate(key: "Chat.Service.PinnedMessage", hash: 0xfd2fd78bfe47abe0) }
        static func servicePremiumGiftSent(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.Sent", hash: 0x9d11ff34e7c563c9, [p1, p2]) }
        static func servicePremiumGiftSentYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.SentYou", hash: 0x0ef27e1b398e6910, [p1]) }
        static var servicePremiumUnknown: String { Localization.translate(key: "Chat.Service.Premium.Unknown", hash: 0xb3df64a10802f4cf) }
        static func serviceRefundedBack(_ p1: String, _ p2: String, _ p3: Int) -> String { Localization.translate(key: "Chat.Service.RefundedBack_other", pluralHashes: .init(zeroHolder: 0xc1493e10ef170625, zero: 0xf80df85344d70c24, one: 0xe34631bf95b0ef6a, two: 0x6462e251d190b439, few: 0x0a7efb7d2b6f3392, many: 0x87da06e5273949a3, other: 0x51dceed4d767b858), [p1, p2, p3]) }
        static func serviceSecretChatDisabledTimer1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.DisabledTimer1", hash: 0xd172322d07ce22b0, [p1]) }
        static var serviceSecretChatDisabledTimerSelf1: String { Localization.translate(key: "Chat.Service.SecretChat.DisabledTimer.Self1", hash: 0x5e293aa145be8114) }
        static func serviceSecretChatSetTimer1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.SetTimer1", hash: 0xdd6bea236f77656d, [p1, p2]) }
        static func serviceSecretChatSetTimerSelf1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.SetTimer.Self1", hash: 0x7a071d8755f3898e, [p1]) }
        static func serviceSecureIdAccessGranted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SecureId.AccessGranted", hash: 0x4af1612bdb2f7cd7, [p1, p2]) }
        static func serviceStarGiftChannelSelt(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.StarGift.ChannelSelt", hash: 0xce98654d4aeaf182, [p1, p2, p3]) }
        static func serviceStarGiftSent(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.StarGift.Sent", hash: 0x478ecd29b067893d, [p1, p2]) }
        static func serviceStarGiftSentYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.SentYou", hash: 0xf105326a5519f0fa, [p1]) }
        static var serviceStoryExpiredMentionTextIncoming: String { Localization.translate(key: "Chat.Service.StoryExpiredMentionTextIncoming", hash: 0xed3bdef5ada6026b) }
        static func serviceStoryExpiredMentionTextOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryExpiredMentionTextOutgoing", hash: 0xe99918de78bc2faf, [p1]) }
        static func serviceStoryMentioned(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryMentioned", hash: 0x574e059af17808fd, [p1]) }
        static func serviceStoryMentionedYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryMentioned.You", hash: 0x69dac1e4184b607a, [p1]) }
        static var serviceSuggestPostRefundedDeleted: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.Deleted", hash: 0x5c713cf673002778) }
        static var serviceSuggestPostRefundedOther: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.Other", hash: 0xef97b1257bdac50c) }
        static var serviceSuggestPostRefundedUser: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.User", hash: 0x8dbb58d16852e7a5) }
        static var serviceSuggestPostStatusApproved: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Approved", hash: 0x24cb60716288b10e) }
        static var serviceSuggestPostStatusRejected: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected", hash: 0x7fbffd83e3f43ea0) }
        static func serviceSuggestPostSuccessReceived(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Success.Received", hash: 0x5269c10fbf1c0775, [p1, p2]) }
        static func serviceSuggestedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestedPhoto", hash: 0xbbb81e6292fdbfc0, [p1]) }
        static var serviceTodoAdded: String { Localization.translate(key: "Chat.Service.Todo.Added", hash: 0xe788db755ad8ccfe) }
        static var serviceTodoAddedMulti: String { Localization.translate(key: "Chat.Service.Todo.Added.Multi", hash: 0x20b187c71c8bb6c9) }
        static var serviceTodoAddedMultiYou: String { Localization.translate(key: "Chat.Service.Todo.Added.Multi.You", hash: 0x22aa80c5bdca8905) }
        static var serviceTodoAddedYou: String { Localization.translate(key: "Chat.Service.Todo.Added.You", hash: 0xa0009cde8885b069) }
        static var serviceTodoMarkedDone: String { Localization.translate(key: "Chat.Service.Todo.Marked.Done", hash: 0x9ddfeefa8cdcc044) }
        static var serviceTodoMarkedDoneYou: String { Localization.translate(key: "Chat.Service.Todo.Marked.Done.You", hash: 0x07ca6a6a7d581e79) }
        static var serviceTodoMarkedUndone: String { Localization.translate(key: "Chat.Service.Todo.Marked.Undone", hash: 0x2472a53fe17e5188) }
        static var serviceTodoMarkedUndoneYou: String { Localization.translate(key: "Chat.Service.Todo.Marked.Undone.You", hash: 0x738168b8eb888550) }
        static func serviceUpdateTheme(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.UpdateTheme", hash: 0xa6934412c7566f2b, [p1, p2]) }
        static func serviceUpdateThemeYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.UpdateTheme.You", hash: 0x3af986b672a765a2, [p1]) }
        static func serviceVoiceChatFinished(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinished", hash: 0xfefedde035396779, [p1, p2]) }
        static func serviceVoiceChatFinishedChannel1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinished.Channel1", hash: 0x0b0fe80c092f1363, [p1]) }
        static func serviceVoiceChatFinishedYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinishedYou", hash: 0xe80dc4ae78f3438f, [p1]) }
        static var serviceWalletRequest: String { Localization.translate(key: "Chat.Service.WalletRequest", hash: 0x595cbd31c649e8e2) }
        static var serviceWalletRequestAccepted: String { Localization.translate(key: "Chat.Service.WalletRequestAccepted", hash: 0xd5381aa6a9f29931) }
        static var serviceWalletRequestDeclined: String { Localization.translate(key: "Chat.Service.WalletRequestDeclined", hash: 0x0cd6cd8869df38e9) }
        static func serviceWalletRequestFrom(_ p1: String) -> String { Localization.translate(key: "Chat.Service.WalletRequestFrom", hash: 0xfca08b55ba7b4854, [p1]) }
        static func serviceWalletRequestFromAccepted(_ p1: String) -> String { Localization.translate(key: "Chat.Service.WalletRequestFromAccepted", hash: 0x8044b38fbce21ac8, [p1]) }
        static func serviceWalletRequestFromDeclined(_ p1: String) -> String { Localization.translate(key: "Chat.Service.WalletRequestFromDeclined", hash: 0xaab1d5b08274172f, [p1]) }
        static func serviceWebData(_ p1: String) -> String { Localization.translate(key: "Chat.Service.WebData", hash: 0x44fe25867b0790f8, [p1]) }
        static var serviceYou: String { Localization.translate(key: "Chat.Service.You", hash: 0x0ddca19d7154a3e4) }
        static var serviceYouSuggestedPhoto: String { Localization.translate(key: "Chat.Service.YouSuggestedPhoto", hash: 0x95eeffe4f8e6f90f) }
        static func starsGiftSentYou(_ p1: String) -> String { Localization.translate(key: "Chat.StarsGift.SentYou", hash: 0x59fc0ae1ffc66374, [p1]) }
        static func starsGiftUpgradeOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.StarsGift.Upgrade.Other", hash: 0x60c45166d792cacc, [p1, p2, p3]) }
        static func starsGiftUpgradeSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.StarsGift.Upgrade.Self", hash: 0x3754bcf2824278e8, [p1, p2]) }
        static func starsGiftUpgradeSent(_ p1: String) -> String { Localization.translate(key: "Chat.StarsGift.UpgradeSent", hash: 0x40e91055872ebc9f, [p1]) }
        static func starsGiftUpgradeSentBy(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.StarsGift.UpgradeSentBy", hash: 0xfe8bf7c4ab39b582, [p1, p2]) }
        static func themeOtherSet(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Theme.OtherSet", hash: 0xad3e2bc31cbc5c51, [p1, p2]) }
        static func themeSelfSet(_ p1: String) -> String { Localization.translate(key: "Chat.Theme.SelfSet", hash: 0x132dd3b04068991d, [p1]) }
    }

    enum chatList {
        static var draft: String { Localization.translate(key: "ChatList.Draft", hash: 0x7317a0c2bfae5027) }
        static var livePhoto: String { Localization.translate(key: "ChatList.LivePhoto", hash: 0x7f7533ece1369500) }
        static func secretChatCreated(_ p1: String) -> String { Localization.translate(key: "ChatList.SecretChat.Created", hash: 0xb9d9a59ddc0490d9, [p1]) }
        static var secretChatExKeys: String { Localization.translate(key: "ChatList.SecretChat.ExKeys", hash: 0xa5c6366e25db6e70) }
        static func secretChatJoined(_ p1: String) -> String { Localization.translate(key: "ChatList.SecretChat.Joined", hash: 0xc080645eafdcc612, [p1]) }
        static var secretChatTerminated: String { Localization.translate(key: "ChatList.SecretChat.Terminated", hash: 0x7aaa1050b7ac6317) }
        static var serviceCallCancelled: String { Localization.translate(key: "ChatList.Service.Call.Cancelled", hash: 0x540c1edb14f8ab62) }
        static func serviceCallIncoming(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.Call.incoming", hash: 0xa2cd69534286666a, [p1]) }
        static var serviceCallMissed: String { Localization.translate(key: "ChatList.Service.Call.Missed", hash: 0x3aec3b66779c66ab) }
        static func serviceCallOutgoing(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.Call.outgoing", hash: 0x8345d5bde7718ae8, [p1]) }
        static var serviceDestructingPhoto: String { Localization.translate(key: "ChatList.Service.DestructingPhoto", hash: 0x44016730f5f70cc8) }
        static var serviceDestructingVideo: String { Localization.translate(key: "ChatList.Service.DestructingVideo", hash: 0xdca662ae5d9d7516) }
        static func serviceGameScored1(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ChatList.Service.GameScored1_other", pluralHashes: .init(zeroHolder: 0xca4ca331cdc92e84, zero: 0xb746ac63cadd9ad0, one: 0xaca5783821e69bf5, two: 0xb202489d13bbfbc6, few: 0x5a88c3bccad86286, many: 0x4f6960d31b25aaeb, other: 0x2a7a404f8029f059), [p1, p2]) }
        static var serviceVideoCallCancelled: String { Localization.translate(key: "ChatList.Service.VideoCall.Cancelled", hash: 0xd69a1cbb83d9f1ef) }
        static func serviceVideoCallIncoming(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VideoCall.incoming", hash: 0x6ddced6bba00dedb, [p1]) }
        static var serviceVideoCallMissed: String { Localization.translate(key: "ChatList.Service.VideoCall.Missed", hash: 0x5c951c7375dd4729) }
        static func serviceVideoCallOutgoing(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VideoCall.outgoing", hash: 0x2aada1fc7e93d34d, [p1]) }
        static func serviceVoiceChatInvitation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatInvitation", hash: 0x5a9c612230ff5370, [p1, p2]) }
        static func serviceVoiceChatInvitationByYou(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatInvitationByYou", hash: 0x74dadb8676835f2d, [p1]) }
        static func serviceVoiceChatInvitationForYou(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatInvitationForYou", hash: 0x50e546c48634cfe2, [p1]) }
        static func serviceVoiceChatScheduled(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatScheduled", hash: 0xa30a72d3c63cde23, [p1, p2]) }
        static func serviceVoiceChatScheduledChannel1(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatScheduled.Channel1", hash: 0x361fcad0b717095a, [p1]) }
        static func serviceVoiceChatScheduledYou(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatScheduledYou", hash: 0xb16adbd024f1b167, [p1]) }
        static func serviceVoiceChatStarted(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.VoiceChatStarted", hash: 0xba83f90a90e039bf, [p1]) }
        static var serviceVoiceChatStartedChannel1: String { Localization.translate(key: "ChatList.Service.VoiceChatStarted.Channel1", hash: 0x3abe0ddf5a0900be) }
        static var serviceVoiceChatStartedYou: String { Localization.translate(key: "ChatList.Service.VoiceChatStartedYou", hash: 0x2f9add0df5290a7c) }
        static var story: String { Localization.translate(key: "ChatList.Story", hash: 0x9282e78ae9813c4b) }
        static var storyExpired: String { Localization.translate(key: "ChatList.Story.Expired", hash: 0x8e0d6960549e008b) }
        static func textUniqueGift(_ p1: String) -> String { Localization.translate(key: "ChatList.Text.UniqueGift", hash: 0xc95fb167b2368702, [p1]) }
        static var unsupportedMessage: String { Localization.translate(key: "ChatList.UnsupportedMessage", hash: 0x242590a915fda273) }
        static var you: String { Localization.translate(key: "ChatList.You", hash: 0xde0aa4a1626b0631) }
    }

    enum chatService {
        static func changedToSameWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.ChangedToSameWallpaper", hash: 0xd3c87c7404b5c0a4, [p1]) }
        static func changedWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.ChangedWallpaper", hash: 0xf70316100a3d78e7, [p1]) }
        static var channelCreated: String { Localization.translate(key: "ChatService.ChannelCreated", hash: 0xb984847f6ba6c605) }
        static var copyProtectionRequestExpired: String { Localization.translate(key: "ChatService.CopyProtection.RequestExpired", hash: 0x17f4c90cc18b752d) }
        static func copyProtectionSharingDisabled(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.SharingDisabled", hash: 0xdb834804b090e75b, [p1]) }
        static func copyProtectionSharingEnabled(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.SharingEnabled", hash: 0x1c982587681587d8, [p1]) }
        static func copyProtectionWouldLikeDisable(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeDisable", hash: 0x1aab705565e9be2e, [p1]) }
        static func copyProtectionWouldLikeEnable(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeEnable", hash: 0x75965c4173118e54, [p1]) }
        static var craftedUniqueCollectible: String { Localization.translate(key: "ChatService.CraftedUniqueCollectible", hash: 0x29f52dc7aed4917f) }
        static func giveawayResults(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResults_other", pluralHashes: .init(zeroHolder: 0x4ed3e15751d843f9, zero: 0x621904081ce28ab6, one: 0xf46d7deb3cef3741, two: 0xd8bccf5e7f683e40, few: 0xeb296212837cef71, many: 0xaa5c61cd34e238a3, other: 0x2cf6bd1b8bee9369), [p1]) }
        static func giveawayResultsMixedUnclaimed(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedUnclaimed_other", pluralHashes: .init(zeroHolder: 0xbe58de6d353813ec, zero: 0x05b6fa2af54398c2, one: 0x2501a9ee34896761, two: 0x9ae632b7b8879b83, few: 0x02d6a8ba7c256fa4, many: 0x422520d701bc67d7, other: 0x8518e7c375789094), [p1]) }
        static func giveawayResultsMixedUnclaimedStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedUnclaimed.Stars_other", pluralHashes: .init(zeroHolder: 0x76b8c096ddfddf13, zero: 0x019731f8e05c2fd7, one: 0x9eff45a289ce6db3, two: 0x37bf40ca73068e05, few: 0x15aab0ea76716a67, many: 0x6893e6f6528fa7e1, other: 0x89e7d6b515b6c171), [p1]) }
        static func giveawayResultsMixedWinners(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedWinners_other", pluralHashes: .init(zeroHolder: 0x9c8a35602c92fd37, zero: 0xf2a07423d2e425fd, one: 0xfc141a1a8713fdf3, two: 0xa350afce1032eee9, few: 0x6e4a2d4caedbe9d7, many: 0x2b9bf5b1147d45c6, other: 0xeabea0c92475573e), [p1]) }
        static func giveawayResultsMixedWinnersStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedWinners.Stars_other", pluralHashes: .init(zeroHolder: 0x18161ff48004dc7a, zero: 0x7a8ac1f97b56ffa8, one: 0x321022e07c884532, two: 0x6a8d70cdc955bb57, few: 0x66189959bedbc52b, many: 0x2acacf0badb8e48c, other: 0x4538d2206fc38709), [p1]) }
        static func giveawayResultsNoWinners(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsNoWinners_other", pluralHashes: .init(zeroHolder: 0x6fad54bc7a96b79a, zero: 0xf73a641bf3372ecb, one: 0x99367f4af515ba82, two: 0x80318423582dcc78, few: 0x0249cc7303a68249, many: 0x8c522a5f6a674fdb, other: 0xabd3deeff0b5e0ef), [p1]) }
        static func giveawayResultsNoWinnersStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsNoWinners.Stars_other", pluralHashes: .init(zeroHolder: 0x160ea18630a7dfa6, zero: 0x0e8e4f14dbaec22e, one: 0x8c42856852903e04, two: 0x3c658a4e6365ca04, few: 0x4340fd67ef5ee3ed, many: 0x98064e06c51b9112, other: 0xa17842f7de9edfdb), [p1]) }
        static func giveawayResultsStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResults.Stars_other", pluralHashes: .init(zeroHolder: 0x5de1d497ca8de447, zero: 0xe6196589dd4450e9, one: 0xb6d2b82b63863b46, two: 0xc4f44b0212a7c678, few: 0xfa2f146c92af660b, many: 0x2f0f50d270690de6, other: 0x7261f0abf8a1816a), [p1]) }
        static var joinedChannel: String { Localization.translate(key: "ChatService.JoinedChannel", hash: 0xf2afdb57f5ea04ec) }
        static var joinedChannelByRequest: String { Localization.translate(key: "ChatService.JoinedChannelByRequest", hash: 0xaa88fea267b4c487) }
        static var joinedGroupByRequest: String { Localization.translate(key: "ChatService.JoinedGroupByRequest", hash: 0x837afd88714eb18e) }
        static var phoneNumberRequest: String { Localization.translate(key: "ChatService.PhoneNumberRequest", hash: 0x7e0fc738e0ae7b58) }
        static func starsPrize(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatService.StarsPrize", hash: 0xc70748eb5df9f1a5, [p1, p2]) }
        static func userJoinedChannelByRequest(_ p1: String) -> String { Localization.translate(key: "ChatService.UserJoinedChannelByRequest", hash: 0x61aa98cd96cb6a41, [p1]) }
        static func userJoinedGroupByRequest(_ p1: String) -> String { Localization.translate(key: "ChatService.UserJoinedGroupByRequest", hash: 0x1d39a7ecf544d180, [p1]) }
        static var youChangedToSameWallpaper: String { Localization.translate(key: "ChatService.YouChangedToSameWallpaper", hash: 0x63ff68491c1a83f0) }
        static var youChangedWallpaper: String { Localization.translate(key: "ChatService.YouChangedWallpaper", hash: 0xd87aa8626905c2e5) }
        static func youChangedWallpaperBoth(_ p1: String) -> String { Localization.translate(key: "ChatService.YouChangedWallpaperBoth", hash: 0x3e004c2890a7e247, [p1]) }
    }

    enum chatTitle {
        static var businessAwayMessages: String { Localization.translate(key: "ChatTitle.Business.AwayMessages", hash: 0x2070fb076bd4e729) }
        static var businessGreetingMessages: String { Localization.translate(key: "ChatTitle.Business.GreetingMessages", hash: 0xf6b1ad578d4face6) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum forward {
        static var toSavedMessages: String { Localization.translate(key: "Forward.ToSavedMessages", hash: 0x95fee0d6f653b070) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum message {
        static var giveawayResult: String { Localization.translate(key: "Message.GiveawayResult", hash: 0x09173670c6d2c2c7) }
        static var giveawayStarted: String { Localization.translate(key: "Message.GiveawayStarted", hash: 0xb2f5d47fdf8c06b8) }
        static func giveawayStartedOther(_ p1: String) -> String { Localization.translate(key: "Message.GiveawayStartedOther", hash: 0x14cacd2ca57a0e68, [p1]) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum notification {
        static func boostMultiple(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.Boost.Multiple", hash: 0xc9a3cf2fdd7069dc, [p1, p2]) }
        static func boostMultipleYou(_ p1: String) -> String { Localization.translate(key: "Notification.Boost.MultipleYou", hash: 0x00bfc9de02da8c94, [p1]) }
        static func boostSingle(_ p1: String) -> String { Localization.translate(key: "Notification.Boost.Single", hash: 0x415917b1e88272bd, [p1]) }
        static var boostSingleYou: String { Localization.translate(key: "Notification.Boost.SingleYou", hash: 0xa36cceb83cdae997) }
        static func boostTimes(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Notification.Boost.Times_other", pluralHashes: .init(zeroHolder: 0x02340ed82dd850cf, zero: 0x10fcc94bae9b764b, one: 0x45321fdf609aefbb, two: 0x0eb69cef888d51e0, few: 0xc96231ff296bb0a3, many: 0x7c735a1bc5dbd042, other: 0x78a1cb7b75151a7c), [p1, p2]) }
        static var groupCallIncoming: String { Localization.translate(key: "Notification.GroupCall.Incoming", hash: 0x45aded7c17ad0c5b) }
        static var groupCallOutgoing: String { Localization.translate(key: "Notification.GroupCall.Outgoing", hash: 0x60a17c7fa10afaf3) }
        static func groupCreatorChangeApplied(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.GroupCreatorChangeApplied", hash: 0x82e327cbc50df309, [p1, p2]) }
        static func groupCreatorChangePending(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.GroupCreatorChangePending", hash: 0xe6619948ded19175, [p1, p2]) }
        static func noPaidMessagesTokenUsed(_ p1: String) -> String { Localization.translate(key: "Notification.NoPaidMessagesTokenUsed", hash: 0x7fe26fab4af6388b, [p1]) }
        static func noPaidMessagesTokenUsedYou(_ p1: String) -> String { Localization.translate(key: "Notification.NoPaidMessagesTokenUsedYou", hash: 0x79fef602c5c8e413, [p1]) }
        static func paidMessagePriceChanged(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessagePriceChanged", hash: 0x0bf749873f180eee, [p1, p2]) }
        static func paidMessagePriceChangedYou(_ p1: String) -> String { Localization.translate(key: "Notification.PaidMessagePriceChangedYou", hash: 0x6cb87b2e3eedc343, [p1]) }
        static func paidMessageRefund(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessageRefund", hash: 0x95632110d90812ad, [p1, p2]) }
        static func paidMessageRefundYou(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessageRefundYou", hash: 0x01cd3637dfd49a6e, [p1, p2]) }
        static func proximityReached1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.ProximityReached_1", hash: 0x1cc9ca24fd7784fd, [p1, p2, p3]) }
        static func proximityReachedYou1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.ProximityReachedYou_1", hash: 0xb1e3582f1528083a, [p1, p2]) }
        static func proximityYouReached1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.ProximityYouReached_1", hash: 0xc99d0d2620c4d1bc, [p1, p2]) }
        static func starsGiftSelfAuctionBought(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Self.AuctionBought", hash: 0x4cb9380843365fd3, [p1]) }
        static func starsGiftSelfBought(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Self.Bought", hash: 0x45be32a720dd25b9, [p1]) }
        static func starsGiftTransfer(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Transfer", hash: 0xd2a3a07ce61c1b8b, [p1]) }
        static var starsGiftTransferYou: String { Localization.translate(key: "Notification.StarsGift.TransferYou", hash: 0xe39af3c0eb50ef0f) }
        static func starsGiftUpgrade(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Upgrade", hash: 0xff7232f5e4719b4a, [p1]) }
        static func starsGiftUpgradeChannel(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Upgrade.Channel", hash: 0x516fc87db4bf97e2, [p1]) }
        static func starsGiftUpgradeFromOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeFromOther", hash: 0x1805dc003b3b672a, [p1, p2, p3]) }
        static func starsGiftUpgradeGeneric(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeGeneric", hash: 0x0ee3f58dce2dd9ef, [p1, p2]) }
        static func starsGiftUpgradePrepaid(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradePrepaid", hash: 0x5c94b44112c0c215, [p1]) }
        static func starsGiftUpgradePrepaidYou(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradePrepaidYou", hash: 0x6f3180291560db39, [p1]) }
        static func starsGiftUpgradeToSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeToSelf", hash: 0x60b2dba0571a8a7a, [p1, p2]) }
        static func starsGiftUpgradeYou(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeYou", hash: 0xc06ec14a35515c1e, [p1]) }
        static func storyReply(_ p1: String) -> String { Localization.translate(key: "Notification.StoryReply", hash: 0x28d01863eb00e563, [p1]) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum secureId {
        static var requestPermissionBankStatement: String { Localization.translate(key: "SecureId.Request.Permission.BankStatement", hash: 0x3d0f9b0fa56dd3c0) }
        static var requestPermissionDriversLicense: String { Localization.translate(key: "SecureId.Request.Permission.DriversLicense", hash: 0x2a1dadc9f5abc581) }
        static var requestPermissionEmail: String { Localization.translate(key: "SecureId.Request.Permission.Email", hash: 0x09f39b690a8b1720) }
        static var requestPermissionIDCard: String { Localization.translate(key: "SecureId.Request.Permission.IDCard", hash: 0xf6c02a534489fe4c) }
        static var requestPermissionInternalPassport: String { Localization.translate(key: "SecureId.Request.Permission.InternalPassport", hash: 0x23353c3ff1b49554) }
        static var requestPermissionPassport: String { Localization.translate(key: "SecureId.Request.Permission.Passport", hash: 0xae1e44f2a006980c) }
        static var requestPermissionPassportRegistration: String { Localization.translate(key: "SecureId.Request.Permission.PassportRegistration", hash: 0xc93f8173ed28b936) }
        static var requestPermissionPersonalDetails: String { Localization.translate(key: "SecureId.Request.Permission.PersonalDetails", hash: 0x837c51e4c04b0e6e) }
        static var requestPermissionPhone: String { Localization.translate(key: "SecureId.Request.Permission.Phone", hash: 0x5b342612539cf1b0) }
        static var requestPermissionResidentialAddress: String { Localization.translate(key: "SecureId.Request.Permission.ResidentialAddress", hash: 0x10952dbc66245899) }
        static var requestPermissionTemporaryRegistration: String { Localization.translate(key: "SecureId.Request.Permission.TemporaryRegistration", hash: 0x14556db0c5943586) }
        static var requestPermissionTenancyAgreement: String { Localization.translate(key: "SecureId.Request.Permission.TenancyAgreement", hash: 0x498bebbb02589c60) }
        static var requestPermissionUtilityBill: String { Localization.translate(key: "SecureId.Request.Permission.UtilityBill", hash: 0xfe99b24699c068f5) }
    }

    enum serviceMessage {
        static var expiredPhoto: String { Localization.translate(key: "ServiceMessage.ExpiredPhoto", hash: 0xabc2f61ee7fa616f) }
        static var expiredVideo: String { Localization.translate(key: "ServiceMessage.ExpiredVideo", hash: 0x2eae4d17c50c864b) }
        static var expiredVideoMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVideoMessage", hash: 0x66f68d694d209a0d) }
        static var expiredVoiceMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVoiceMessage", hash: 0x07ae3bcfff5d6dd9) }
    }

    enum sharedMedia {
        static func mediaCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.MediaCount_other", pluralHashes: .init(zeroHolder: 0x229910fcd7c5345b, zero: 0x67a21fa32cd7890b, one: 0x1aa18d44f09195c0, two: 0x1c6a0694ed38cc30, few: 0x18e683dea6f6b819, many: 0xd45f9fd5d4683355, other: 0xd85957f4d2ddc153), [p1]) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var listScreenAboveWithdrawalLimit: String { Localization.translate(key: "Star.ListScreen.AboveWithdrawalLimit", hash: 0xef01db6432db90b4) }
        static var listScreenAuthorizationExpired: String { Localization.translate(key: "Star.ListScreen.AuthorizationExpired", hash: 0x7f0e234b187fe1bd) }
        static var listScreenBelowWithdrawalMinimum: String { Localization.translate(key: "Star.ListScreen.BelowWithdrawalMinimum", hash: 0xcd1c7e53f16fe738) }
        static func listScreenPasswordChangedRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.PasswordChangedRecently", hash: 0x537a2042e0d9cf6c, [p1]) }
        static func listScreenSignedInRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.SignedInRecently", hash: 0x7cb59fe6876a7a31, [p1]) }
        static var listScreenTwoStepVerificationRequired: String { Localization.translate(key: "Star.ListScreen.TwoStepVerificationRequired", hash: 0x46a891b94f796594) }
        static var listScreenWalletCreating: String { Localization.translate(key: "Star.ListScreen.WalletCreating", hash: 0x2c68fa390de41654) }
    }

    enum starGift {
        static var onchainOfferAwaitingExpiryConfirmation: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingExpiryConfirmation", hash: 0x6fa2d29112825366) }
        static var onchainOfferAwaitingGiftDelivery: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingGiftDelivery", hash: 0x2cf351e94e1cad94) }
        static func onchainOfferBuyerRefund(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.BuyerRefund", hash: 0xbae629fd5e8e325a, [p1]) }
        static func onchainOfferCancellationFee(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.CancellationFee", hash: 0xee284321e49520fe, [p1]) }
        static var onchainOfferCancellationProcessing: String { Localization.translate(key: "StarGift.OnchainOffer.CancellationProcessing", hash: 0x8a484a7827118535) }
        static var onchainOfferErrorAlreadyActive: String { Localization.translate(key: "StarGift.OnchainOffer.Error.AlreadyActive", hash: 0xcd311352f1774647) }
        static var onchainOfferErrorInProgress: String { Localization.translate(key: "StarGift.OnchainOffer.Error.InProgress", hash: 0xc8e2aa811416de1b) }
        static var onchainOfferErrorNotMinted: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotMinted", hash: 0x6bebb16fef915dc8) }
        static var onchainOfferErrorNotOwner: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotOwner", hash: 0x3fbfe5883572d359) }
        static var onchainOfferErrorOnSale: String { Localization.translate(key: "StarGift.OnchainOffer.Error.OnSale", hash: 0xa19b6e88a3a57344) }
        static var onchainOfferErrorPrice: String { Localization.translate(key: "StarGift.OnchainOffer.Error.Price", hash: 0xca6628f51989a226) }
        static var onchainOfferGiftPurchased: String { Localization.translate(key: "StarGift.OnchainOffer.GiftPurchased", hash: 0xb3c220039b3d95f6) }
        static var onchainOfferOfferAccepted: String { Localization.translate(key: "StarGift.OnchainOffer.OfferAccepted", hash: 0xbc9dd8281d55e4cf) }
        static var onchainOfferOfferDeclined: String { Localization.translate(key: "StarGift.OnchainOffer.OfferDeclined", hash: 0xe69454eec7f089c3) }
        static func onchainOfferOfferExpiresIn(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferExpiresIn", hash: 0xe597872ccb8aae34, [p1]) }
        static var onchainOfferOfferWithdrawn: String { Localization.translate(key: "StarGift.OnchainOffer.OfferWithdrawn", hash: 0x713c81fe27c179de) }
    }

    enum textUtils {
        static func addedToCommunity(_ p1: String) -> String { Localization.translate(key: "TextUtils.AddedToCommunity", hash: 0xf435e174e2e05a08, [p1]) }
        static func joinedViaCommunity(_ p1: String) -> String { Localization.translate(key: "TextUtils.JoinedViaCommunity", hash: 0xc82fc1a13f973f3a, [p1]) }
        static var joinedViaCommunityYou: String { Localization.translate(key: "TextUtils.JoinedViaCommunityYou", hash: 0xf0ade0a61bc25751) }
        static func managedBotCreated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "TextUtils.ManagedBotCreated", hash: 0xe559763fe36c9c89, [p1, p2]) }
        static func onchainGiftOffer(_ p1: String) -> String { Localization.translate(key: "TextUtils.OnchainGiftOffer", hash: 0x74ac86fdf7df7b9e, [p1]) }
        static func onchainGiftOfferDetails(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "TextUtils.OnchainGiftOfferDetails", hash: 0x04741ed7e8cf5da7, [p1, p2, p3]) }
        static func pollOptionAppended(_ p1: String, _ p2: String) -> String { Localization.translate(key: "TextUtils.PollOptionAppended", hash: 0xa9b42d25d277ba80, [p1, p2]) }
        static func pollOptionDeleted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "TextUtils.PollOptionDeleted", hash: 0xe3e941ac8670927c, [p1, p2]) }
        static var removedFromCommunity: String { Localization.translate(key: "TextUtils.RemovedFromCommunity", hash: 0x44066a196d83fe9c) }
        static var widget: String { Localization.translate(key: "TextUtils.Widget", hash: 0x52197ce619b6cbbc) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationOfferActionUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferActionUnavailable", hash: 0xab804f2e2b100aa0) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static var integrationTooManyAttempts: String { Localization.translate(key: "WalletUI.Integration.TooManyAttempts", hash: 0x311a6e020258d214) }
    }

    enum welcomeMessage {
        static var title: String { Localization.translate(key: "WelcomeMessage.Title", hash: 0xf977f2e5c58366b6) }
    }
}
