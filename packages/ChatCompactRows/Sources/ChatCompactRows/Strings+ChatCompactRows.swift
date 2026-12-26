import Foundation
import Localization

enum L {
    enum channelStats {
        static func sharesCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.SharesCount_other", pluralHashes: .init(zeroHolder: 0x01d8f54a9b7fa583, zero: 0x2c9c8627f90a2d0d, one: 0xd0b6c0bde16082f6, two: 0x578f31824ba56ad0, few: 0xf3a4910d3411bf09, many: 0xb39c038552ec553c, other: 0xc3dc43b9904ee12b), [p1]) }
        static func viewsCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x23e48bbcfedde4e8, zero: 0x326e561924315600, one: 0xd757e10e858ab9f0, two: 0x8e77ffd706aeab2b, few: 0x47900680a637fe23, many: 0xc7f7ef8505693747, other: 0x479cf2acaaa7ad62), [p1]) }
    }

    enum chat {
        static var activityRowItemHideDetails: String { Localization.translate(key: "Chat.ActivityRowItem.HideDetails", hash: 0xad549ce36aaad820) }
        static var activityRowItemInput: String { Localization.translate(key: "Chat.ActivityRowItem.Input", hash: 0xcfeab676a36ab9ff) }
        static var activityRowItemOutput: String { Localization.translate(key: "Chat.ActivityRowItem.Output", hash: 0x75c09904f7d674a0) }
        static var activityRowItemShowWhatThisStepDid: String { Localization.translate(key: "Chat.ActivityRowItem.ShowWhatThisStepDid", hash: 0xf19d6fba5ef8015c) }
        static var adWhatThis: String { Localization.translate(key: "Chat.Ad.WhatThis", hash: 0x3b819da3cce414de) }
        static func bubblesForwardedFromNew(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_New", hash: 0xb8b20d6be605a996, [p1]) }
        static func bubblesForwardedFromWithPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_WithPhoto", hash: 0x861e3653baaf3d71, [p1]) }
        static func bubblesForwardedStory(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedStory", hash: 0x5787effd0a4826c6, [p1]) }
        static var channelBadge: String { Localization.translate(key: "Chat.ChannelBadge", hash: 0x2005c15c2d90dce8) }
        static var contactSendMessage: String { Localization.translate(key: "Chat.Contact.SendMessage", hash: 0x71646e3d2c620af9) }
        static var contextCopyWidgetCode: String { Localization.translate(key: "Chat.Context.CopyWidgetCode", hash: 0xf3456268bef8cefc) }
        static var contextInstallWidget: String { Localization.translate(key: "Chat.Context.InstallWidget", hash: 0xbc82c02b2c27f71f) }
        static var mediaDragAgainToExport: String { Localization.translate(key: "Chat.Media.DragAgainToExport", hash: 0x4dd0e0585c4b02bd) }
        static var messageGiveawayLearnMore: String { Localization.translate(key: "Chat.Message.Giveaway.LearnMore", hash: 0xc1ab4a6aaae5be5d) }
        static func messageGuestChatForUser(_ p1: String) -> String { Localization.translate(key: "Chat.Message.GuestChatForUser", hash: 0x47c198f8bd836523, [p1]) }
        static var messageTodoTitleGroup: String { Localization.translate(key: "Chat.Message.Todo.Title.Group", hash: 0xe329d3c7cdafc218) }
        static var messageTodoTitleSingle: String { Localization.translate(key: "Chat.Message.Todo.Title.Single", hash: 0x7cd78fea8173740b) }
        static func messageTodoTotal(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Message.Todo.Total", hash: 0xfe11f44b99b7031b, [p1, p2]) }
        static var messageVia: String { Localization.translate(key: "Chat.Message.Via", hash: 0x58b8b8b6f2c3fd5c) }
        static func rowItemSharesCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.SharesCount_other", pluralHashes: .init(zeroHolder: 0x58f9e36dc20680ef, zero: 0xef4df1f7da1ae2db, one: 0xa83834906b427d90, two: 0x58068f4471060315, few: 0x16a5086976c3d780, many: 0xfc93a90e0734fb7d, other: 0xf919370ff52bd0e6), [p1]) }
        static func rowItemViewsCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x974522ddf031be55, zero: 0xa741b01aed9b327d, one: 0x786ade5d62a501bf, two: 0x1908cc24d876af5a, few: 0x32ef93ea8c79f1ce, many: 0x528e16ada050c3a2, other: 0x4f62024389804438), [p1]) }
        static var sendReactionRestricted: String { Localization.translate(key: "Chat.SendReactionRestricted", hash: 0x648e771b47f76083) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var serviceGiftView: String { Localization.translate(key: "Chat.Service.Gift.View", hash: 0x392ae5f189c7617e) }
        static var starsGiftButtonUnpack: String { Localization.translate(key: "Chat.StarsGift.Button.Unpack", hash: 0x8c4f5612a0918a0c) }
        static var tooltipHiddenForwardName: String { Localization.translate(key: "Chat.Tooltip.HiddenForwardName", hash: 0xb19ef4a47466b5a0) }
        static var videoProccessingTooltip: String { Localization.translate(key: "Chat.VideoProccessing.Tooltip", hash: 0x692b69d6f67f4fe6) }
        static var viewContact: String { Localization.translate(key: "Chat.ViewContact", hash: 0x2635fdb26b513b55) }
        static var voiceTransribeError: String { Localization.translate(key: "Chat.Voice.Transribe.Error", hash: 0x8e9676d5a2f58301) }
        static func webpageMediaCount1(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.Webpage.MediaCount1", hash: 0x9376edfb9abe5dc5, [p1, p2]) }
        static var widgetInstall: String { Localization.translate(key: "Chat.Widget.Install", hash: 0x4a4025dbdd6542e8) }
    }

    enum chatMessage {
        static var recommendedTitle: String { Localization.translate(key: "ChatMessage.Recommended.Title", hash: 0x2fd16253e9852d11) }
        static var sponsoredTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Title", hash: 0xbd9ba36a8e791013) }
    }

    enum chatService {
        static var giftUsedForCrafting: String { Localization.translate(key: "ChatService.GiftUsedForCrafting", hash: 0x6ba4c91ca25ba72b) }
        static func uploadingWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.UploadingWallpaper", hash: 0x1ed2572b34f05eb2, [p1]) }
    }

    enum checkout {
        static var receiptTitle: String { Localization.translate(key: "Checkout.Receipt.Title", hash: 0xa43d665e1ce925b5) }
    }

    enum groupCall {
        static var inviteNotAvailable: String { Localization.translate(key: "GroupCall.Invite.NotAvailable", hash: 0x780e0c295e6cd093) }
    }

    enum lockdown {
        static var stickerPlaceholderViewBlocked: String { Localization.translate(key: "Lockdown.StickerPlaceholderView.Blocked", hash: 0xf88d3bf489533cee) }
        static func stickerPlaceholderViewBlockedAccessibility(_ p1: String) -> String { Localization.translate(key: "Lockdown.StickerPlaceholderView.BlockedAccessibility", hash: 0xcf2abe8671b9e69c, [p1]) }
        static func stickerPlaceholderViewHiddenAccessibility(_ p1: String) -> String { Localization.translate(key: "Lockdown.StickerPlaceholderView.HiddenAccessibility", hash: 0xaaae5538dedb868d, [p1]) }
        static var stickerPlaceholderViewTapToShow: String { Localization.translate(key: "Lockdown.StickerPlaceholderView.TapToShow", hash: 0xb30af2707bab54f9) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum message {
        static var invoiceLabel: String { Localization.translate(key: "Message.InvoiceLabel", hash: 0x82a9c062c5e0f598) }
        static var replyActionButtonShowReceipt: String { Localization.translate(key: "Message.ReplyActionButtonShowReceipt", hash: 0xe2d841914eec0240) }
    }

    enum messages {
        static var forwardHeader: String { Localization.translate(key: "Messages.ForwardHeader", hash: 0x667d4dfb24e21f10) }
        static var replyLoadingLoading: String { Localization.translate(key: "Messages.ReplyLoading.Loading", hash: 0xcb8b9f3ff575c5b4) }
    }

    enum plugins {
        static var pressEscToExit: String { Localization.translate(key: "Plugins.PressEscToExit", hash: 0xd6f643527424ddf5) }
    }

    enum sticker {
        static var premiumClickInfo: String { Localization.translate(key: "Sticker.Premium.Click.Info", hash: 0xec0a6ef7bde26931) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var chatContact: String { Localization.translate(key: "VoiceOver.Chat.Contact", hash: 0x38c6554f6bdf96a0) }
        static var commonSelect: String { Localization.translate(key: "VoiceOver.Common.Select", hash: 0xcbf0d0cb93fe14de) }
        static var messageContextOpenMessageMenu: String { Localization.translate(key: "VoiceOver.MessageContextOpenMessageMenu", hash: 0xc62bd8c0e57dba35) }
        static var messageContextReply: String { Localization.translate(key: "VoiceOver.MessageContextReply", hash: 0xf5ade79e63ec4084) }
    }
}
