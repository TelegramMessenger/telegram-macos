import Foundation
import TelegramThemeShare
import TelegramIconsTheme

let shareThemeAssets: [TelegramThemeImage: String] = [
    .iconAppUpdate: "Icon_AppUpdate", .iconAuthorHidden: "Icon_AuthorHidden",
    .iconChannelCommentsOverlay: "Icon_ChannelComments_Overlay", .iconChannelViews: "Icon_ChannelViews",
    .iconChatEntertainmentSticker: "Icon_ChatEntertainmentSticker", .iconChatNavigationBack: "Icon_ChatNavigationBack",
    .iconChatSearchCancel: "Icon_ChatSearchCancel", .iconCheck: "Icon_Check",
    .iconDeletedAccount: "Icon_DeletedAccount", .iconEmptySearchResults: "Icon_EmptySearchResults",
    .iconFilterArchive: "Icon_FilterArchive", .iconFilterBots: "Icon_FilterBots",
    .iconFilterChannels: "Icon_FilterChannels", .iconFilterExistingChats: "Icon_Filter_ExistingChats",
    .iconFilterLargeGroups: "Icon_FilterLargeGroups", .iconFilterMuted: "Icon_FilterMuted",
    .iconFilterNewChats: "Icon_Filter_NewChats", .iconFilterNonContacts: "Icon_FilterNonContacts",
    .iconFilterPrivateChats: "Icon_FilterPrivateChats", .iconFilterRead: "Icon_FilterRead",
    .iconLocationPin: "Icon_LocationPin", .iconMessageCheckMark1: "Icon_MessageCheckMark1",
    .iconMessageCheckmark2: "Icon_MessageCheckmark2", .iconPasscodeLogin: "Icon_PasscodeLogin",
    .iconPeerPremium: "Icon_Peer_Premium", .iconPollSelected: "Icon_PollSelected",
    .iconPollSelectedIncorrect: "Icon_PollSelectedIncorrect", .iconPremiumStickerPack: "Icon_Premium_StickerPack",
    .iconQuote: "Icon_Quote", .iconQuoteCollapse: "Icon_Quote_Collapse", .iconQuoteExpand: "Icon_Quote_Expand",
    .iconRepliesChat: "Icon_RepliesChat", .iconSearchClear: "Icon_SearchClear", .iconSearchField: "Icon_SearchField",
    .iconSearchSaved: "Icon_SearchSaved", .iconSelectionUncheck: "Icon_SelectionUncheck",
    .iconSendMessage: "Icon_SendMessage", .iconStarCurrency: "Icon_Star_Currency",
    .iconStarCurrencyBigSize: "Icon_Star_Currency_BigSize", .iconStarOutline: "Icon_Star_Outline",
    .iconStarOutlineBigSize: "Icon_Star_Outline_BigSize", .iconStoryRepost: "Icon_StoryRepost",
    .iconTodoOtherCheck: "Icon_Todo_Other_Check", .iconTonCurrency: "Icon_Ton_Currency", .statusIcon: "StatusIcon",
]

let shareThemeVectors: Set<String> = [
    "Icon_AppUpdate", "Icon_AuthorHidden", "Icon_ChannelComments_Overlay", "Icon_ChannelViews",
    "Icon_ChatEntertainmentSticker", "Icon_ChatNavigationBack", "Icon_ChatSearchCancel", "Icon_Check",
    "Icon_DeletedAccount", "Icon_EmptySearchResults", "Icon_FilterArchive", "Icon_FilterBots", "Icon_FilterChannels",
    "Icon_Filter_ExistingChats", "Icon_FilterLargeGroups", "Icon_FilterMuted", "Icon_Filter_NewChats",
    "Icon_FilterNonContacts", "Icon_FilterPrivateChats", "Icon_FilterRead", "Icon_LocationPin",
    "Icon_MessageCheckMark1", "Icon_MessageCheckmark2", "Icon_PasscodeLogin", "Icon_Peer_Premium", "Icon_PollSelected",
    "Icon_PollSelectedIncorrect", "Icon_Premium_StickerPack", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand",
    "Icon_RepliesChat", "Icon_SearchClear", "Icon_SearchField", "Icon_SearchSaved", "Icon_SelectionUncheck",
    "Icon_SendMessage", "Icon_Star_Currency", "Icon_Star_Currency_BigSize", "Icon_Star_Outline",
    "Icon_Star_Outline_BigSize", "Icon_StoryRepost", "Icon_Todo_Other_Check", "Icon_Ton_Currency", "StatusIcon",
]

let shareEagerThemeImages: [TelegramThemeImage] = [
    .iconLocationPin, .iconPollSelected, .iconPollSelectedIncorrect, .iconStarCurrency, .iconStarCurrencyBigSize,
    .iconStarOutline, .iconStarOutlineBigSize, .iconTodoOtherCheck,
]

let shareIconKeys: [TelegramIconsTheme.Key] = [
    .appUpdate, .chatEntertainmentSticker, .chatNavigationBack, .chatSendMessage, .chatToggleSelected,
    .chatToggleUnselected, .chat_filter_archive_avatar, .chat_filter_bots_avatar, .chat_filter_channels_avatar,
    .chat_filter_existing_chats, .chat_filter_large_groups_avatar, .chat_filter_muted_avatar, .chat_filter_new_chats,
    .chat_filter_non_contacts_avatar, .chat_filter_private_chats_avatar, .chat_filter_read_avatar, .chat_hidden_author,
    .chat_replies_avatar, .deletedAccount, .emptySearch, .modalClose, .passcodeLogin, .searchSaved,
    .transparentBackground,
]
