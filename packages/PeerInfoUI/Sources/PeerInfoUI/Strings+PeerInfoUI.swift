import Foundation
import Localization

enum L {
    enum affiliateProgram {
        static var durationLifetime: String { Localization.translate(key: "AffiliateProgram.DurationLifetime", hash: 0xdb41228ff2a03cc1) }
        static var off: String { Localization.translate(key: "AffiliateProgram.Off", hash: 0x1ccb7c728b77a132) }
    }

    enum agent {
        static var pickerControllerActiveProviderChanged: String { Localization.translate(key: "Agent.PickerController.ActiveProviderChanged", hash: 0xf4c75007ef33eccb) }
        static var pickerControllerChooseModel: String { Localization.translate(key: "Agent.PickerController.ChooseModel", hash: 0x59f0eeda89712e1c) }
        static var pickerControllerExpert: String { Localization.translate(key: "Agent.PickerController.Expert", hash: 0x02336b2a21ab3677) }
        static var pickerControllerFast: String { Localization.translate(key: "Agent.PickerController.Fast", hash: 0x6f96521297011e2d) }
        static var pickerControllerLoadMoreModels: String { Localization.translate(key: "Agent.PickerController.LoadMoreModels", hash: 0x6351588313a622df) }
        static var pickerControllerLoadingModels: String { Localization.translate(key: "Agent.PickerController.LoadingModels", hash: 0x6b576534e99b462e) }
        static var pickerControllerMedium: String { Localization.translate(key: "Agent.PickerController.Medium", hash: 0xb2e180a14df3edf3) }
        static var pickerControllerModelUnavailable: String { Localization.translate(key: "Agent.PickerController.ModelUnavailable", hash: 0x966cc1124f311b7c) }
        static var pickerControllerModels: String { Localization.translate(key: "Agent.PickerController.Models", hash: 0xc212dccedb583f03) }
        static var pickerControllerNoModels: String { Localization.translate(key: "Agent.PickerController.NoModels", hash: 0x4e9cf6ed496ae150) }
        static var pickerControllerNoSearchResults: String { Localization.translate(key: "Agent.PickerController.NoSearchResults", hash: 0x878014c60a46ae11) }
        static var pickerControllerProviderNoResponse: String { Localization.translate(key: "Agent.PickerController.ProviderNoResponse", hash: 0xc2a9216483085082) }
        static var pickerControllerProviderUnavailable: String { Localization.translate(key: "Agent.PickerController.ProviderUnavailable", hash: 0xacef231b7a9e90cf) }
        static var pickerControllerReasoning: String { Localization.translate(key: "Agent.PickerController.Reasoning", hash: 0xb87c27d63fd4f820) }
        static var pickerControllerReasoningEffort: String { Localization.translate(key: "Agent.PickerController.ReasoningEffort", hash: 0x39eb590c94f311d3) }
        static var pickerControllerReasoningUnavailable: String { Localization.translate(key: "Agent.PickerController.ReasoningUnavailable", hash: 0x507ba1e50e800d56) }
        static var pickerControllerReasoningUnsupported: String { Localization.translate(key: "Agent.PickerController.ReasoningUnsupported", hash: 0x3f3c8d00907f2ba1) }
        static var pickerControllerReconnectProvider: String { Localization.translate(key: "Agent.PickerController.ReconnectProvider", hash: 0x58a38584081c6966) }
        static var pickerControllerSearchModels: String { Localization.translate(key: "Agent.PickerController.SearchModels", hash: 0xd8a0e76d64512c3f) }
        static var pickerControllerTryAgain: String { Localization.translate(key: "Agent.PickerController.TryAgain", hash: 0x833bf5b4cf326b62) }
        static var pickerControllerUltra: String { Localization.translate(key: "Agent.PickerController.Ultra", hash: 0x85ff30c917d75c7a) }
        static var profileRowAddAPIKey: String { Localization.translate(key: "Agent.ProfileRow.AddAPIKey", hash: 0x77c2c80039d0528f) }
        static var profileRowAddAnotherProvider: String { Localization.translate(key: "Agent.ProfileRow.AddAnotherProvider", hash: 0xb921a75ef54c9739) }
        static var profileRowDeleteProviderHint: String { Localization.translate(key: "Agent.ProfileRow.DeleteProviderHint", hash: 0x09bfd153c633484c) }
        static var profileRowLoadFailed: String { Localization.translate(key: "Agent.ProfileRow.LoadFailed", hash: 0x31afeb244cd97a2d) }
        static var profileRowLoadingProviders: String { Localization.translate(key: "Agent.ProfileRow.LoadingProviders", hash: 0xab8eaebb2844d455) }
        static var profileRowModel: String { Localization.translate(key: "Agent.ProfileRow.Model", hash: 0x7f32131fe3f0dfb2) }
        static var profileRowReasoningEffort: String { Localization.translate(key: "Agent.ProfileRow.ReasoningEffort", hash: 0x3cfbeba7b28f4eb1) }
        static var profileRowSubscriptionRequired: String { Localization.translate(key: "Agent.ProfileRow.SubscriptionRequired", hash: 0x8446476e69051b36) }
        static var providerControllerAPIKey: String { Localization.translate(key: "Agent.ProviderController.APIKey", hash: 0xab09b9399b5d4fe7) }
        static var providerControllerAPIKeyHeader: String { Localization.translate(key: "Agent.ProviderController.APIKeyHeader", hash: 0xa10eea5c6891a5dc) }
        static func providerControllerConnect(_ p1: String) -> String { Localization.translate(key: "Agent.ProviderController.Connect", hash: 0x1d30154a97177312, [p1]) }
        static var providerControllerConnectAPIKey: String { Localization.translate(key: "Agent.ProviderController.ConnectAPIKey", hash: 0xbf07694473c134a8) }
        static var providerControllerConnectFailed: String { Localization.translate(key: "Agent.ProviderController.ConnectFailed", hash: 0x2da1ee87f06853c8) }
        static func providerControllerConnected(_ p1: String) -> String { Localization.translate(key: "Agent.ProviderController.Connected", hash: 0xebf0e847cc36eaf3, [p1]) }
        static var providerControllerConnecting: String { Localization.translate(key: "Agent.ProviderController.Connecting", hash: 0x6e4bc706f1ce27c8) }
        static var providerControllerEnterAPIKey: String { Localization.translate(key: "Agent.ProviderController.EnterAPIKey", hash: 0xfb0d065a3e209651) }
        static func providerControllerGetAPIKey(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Agent.ProviderController.GetAPIKey", hash: 0x80531f66381ddcc7, [p1, p2]) }
        static var providerControllerGetAPIKeySettings: String { Localization.translate(key: "Agent.ProviderController.GetAPIKeySettings", hash: 0xa2b84021e69bb9a2) }
        static var providerControllerInvalidAPIKey: String { Localization.translate(key: "Agent.ProviderController.InvalidAPIKey", hash: 0x0e31ac85db597a95) }
        static var providerControllerLoadFailed: String { Localization.translate(key: "Agent.ProviderController.LoadFailed", hash: 0xd26298cd6f05e438) }
        static var providerControllerLoadingProviders: String { Localization.translate(key: "Agent.ProviderController.LoadingProviders", hash: 0xaa3f6725b725965a) }
        static func providerControllerPasteAPIKey(_ p1: String) -> String { Localization.translate(key: "Agent.ProviderController.PasteAPIKey", hash: 0x1a4db36d9885b948, [p1]) }
        static var providerControllerProviderHeader: String { Localization.translate(key: "Agent.ProviderController.ProviderHeader", hash: 0xf288161dc4e95ec2) }
        static func providerControllerProviderNoResponse(_ p1: String) -> String { Localization.translate(key: "Agent.ProviderController.ProviderNoResponse", hash: 0xb82b854d40ad34a9, [p1]) }
        static func providerControllerReady(_ p1: String) -> String { Localization.translate(key: "Agent.ProviderController.Ready", hash: 0xf97525e316603c71, [p1]) }
        static var providerControllerSelectProvider: String { Localization.translate(key: "Agent.ProviderController.SelectProvider", hash: 0x57dd67116a7f00cb) }
        static var providerControllerStart: String { Localization.translate(key: "Agent.ProviderController.Start", hash: 0x002f8ca44feefc37) }
    }

    enum alert {
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
    }

    enum boost {
        static func badgeLevelPLus(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.LevelPLus", hash: 0x8855040667064fd2, [p1]) }
    }

    enum botInfo {
        static var launchInfo: String { Localization.translate(key: "BotInfo.LaunchInfo", hash: 0x83f664197ea0db21) }
        static var launchInfoPrivacyUrl: String { Localization.translate(key: "BotInfo.LaunchInfo.PrivacyUrl", hash: 0xf0d9bc0b41174250) }
        static func launchInfoUser(_ p1: String) -> String { Localization.translate(key: "BotInfo.LaunchInfo.User", hash: 0x60547dcc7d8157e4, [p1]) }
        static var openApp: String { Localization.translate(key: "BotInfo.OpenApp", hash: 0xf6a61b008aa9a00a) }
    }

    enum botProfileWidget {
        static var inviteToBot: String { Localization.translate(key: "BotProfileWidget.InviteToBot", hash: 0xfc35e3cfd25a4780) }
        static var openChat: String { Localization.translate(key: "BotProfileWidget.OpenChat", hash: 0x413065b7212a516b) }
        static var privacyPolicy: String { Localization.translate(key: "BotProfileWidget.PrivacyPolicy", hash: 0x3c1e730d069f8af5) }
        static var search: String { Localization.translate(key: "BotProfileWidget.Search", hash: 0x7a565e0cb1022dfe) }
        static var stopBot: String { Localization.translate(key: "BotProfileWidget.StopBot", hash: 0xdbfcce76c8188f61) }
        static var viewInfo: String { Localization.translate(key: "BotProfileWidget.ViewInfo", hash: 0x4bf23067bb4cbff9) }
        static var viewWidget: String { Localization.translate(key: "BotProfileWidget.ViewWidget", hash: 0x27f6c5da60972c24) }
    }

    enum botUsername {
        static var header: String { Localization.translate(key: "BotUsername.Header", hash: 0x3398fa4238852bfc) }
        static var info: String { Localization.translate(key: "BotUsername.Info", hash: 0x906a565cc37432f6) }
        static var listInfo: String { Localization.translate(key: "BotUsername.List.Info", hash: 0xcc5e7fe60dcc6df5) }
        static var listTitle: String { Localization.translate(key: "BotUsername.List.Title", hash: 0xd4f553e2a9c71a04) }
        static var title: String { Localization.translate(key: "BotUsername.Title", hash: 0xbe2d42e21d880fb3) }
    }

    enum botVerification {
        static func added(_ p1: String) -> String { Localization.translate(key: "BotVerification.Added", hash: 0x56f5bbdbf3b9a770, [p1]) }
        static var removeBotText: String { Localization.translate(key: "BotVerification.Remove.Bot.Text", hash: 0x53cf122be81c2bd3) }
        static var removeChannelText: String { Localization.translate(key: "BotVerification.Remove.Channel.Text", hash: 0xa079b94597aca4d5) }
        static var removeGroupText: String { Localization.translate(key: "BotVerification.Remove.Group.Text", hash: 0x77ff860f79d7e5e0) }
        static var removeRemove: String { Localization.translate(key: "BotVerification.Remove.Remove", hash: 0x376c14ecdb66e1a1) }
        static var removeTitle: String { Localization.translate(key: "BotVerification.Remove.Title", hash: 0x589a5e28677f6ecb) }
        static var removeUserText: String { Localization.translate(key: "BotVerification.Remove.User.Text", hash: 0x8b7804285095029e) }
        static func removed(_ p1: String) -> String { Localization.translate(key: "BotVerification.Removed", hash: 0x5eb0b49ac0f6e09d, [p1]) }
        static var verifyBotText: String { Localization.translate(key: "BotVerification.Verify.Bot.Text", hash: 0xa5f87e454b4e87b8) }
        static var verifyBotTitle: String { Localization.translate(key: "BotVerification.Verify.Bot.Title", hash: 0x41b87a9fa72f076f) }
        static var verifyChannelText: String { Localization.translate(key: "BotVerification.Verify.Channel.Text", hash: 0xf9ce962bdec43b03) }
        static var verifyChannelTitle: String { Localization.translate(key: "BotVerification.Verify.Channel.Title", hash: 0x14190d644f3215ea) }
        static var verifyGroupText: String { Localization.translate(key: "BotVerification.Verify.Group.Text", hash: 0xc6646baa3a9b1f5e) }
        static var verifyGroupTitle: String { Localization.translate(key: "BotVerification.Verify.Group.Title", hash: 0x06770a137d1d5618) }
        static var verifyUserText: String { Localization.translate(key: "BotVerification.Verify.User.Text", hash: 0x1700ba014ac40859) }
        static var verifyUserTitle: String { Localization.translate(key: "BotVerification.Verify.User.Title", hash: 0x51036e26229f9a39) }
        static var verifyVerify: String { Localization.translate(key: "BotVerification.Verify.Verify", hash: 0xe9a964bfd927b76b) }
    }

    enum channel {
        static var `private`: String { Localization.translate(key: "Channel.Private", hash: 0xa7af5febc8eb3ec0) }
        static var `public`: String { Localization.translate(key: "Channel.Public", hash: 0x4229841df1627397) }
        static var addBotAsAdmin: String { Localization.translate(key: "Channel.AddBotAsAdmin", hash: 0x8cf7708e77e55fc0) }
        static var addBotErrorHaveRights: String { Localization.translate(key: "Channel.AddBotErrorHaveRights", hash: 0xd78d1f5d72e9d34c) }
        static var descriptionHolderDescrpiton: String { Localization.translate(key: "Channel.DescriptionHolderDescrpiton", hash: 0x9e8d4950e8363ba8) }
        static var errorDontHavePermissions: String { Localization.translate(key: "Channel.Error.DontHavePermissions", hash: 0x7480eaa7660288f8) }
        static func similarPremium(_ p1: Int) -> String { Localization.translate(key: "Channel.Similar.Premium", hash: 0x9b348ed5341329f2, [p1]) }
    }

    enum channelInfo {
        static var fakeWarning: String { Localization.translate(key: "ChannelInfo.FakeWarning", hash: 0xa32ad45c3b2409c4) }
        static var scamWarning: String { Localization.translate(key: "ChannelInfo.ScamWarning", hash: 0xf852e133a5936de0) }
    }

    enum chat {
        static var adminBadge: String { Localization.translate(key: "Chat.AdminBadge", hash: 0xdc7b23bbb578b1d6) }
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static func confirmDeleteForEveryone(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteForEveryone_other", pluralHashes: .init(zeroHolder: 0xa8e47343f27cc811, zero: 0x7d1a3e07ce4553e0, one: 0x4b698cc537827604, two: 0x75dd9a832ec2e2ae, few: 0xea3298222d5774f9, many: 0xc348b45ef6e8d381, other: 0x28846a02e84740b7), [p1]) }
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
        static var confirmDeleteMessagesForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteMessagesForEveryone", hash: 0x5ea76f7ad6fc0a8a) }
        static var confirmDeleteScopeForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForEveryone", hash: 0xd0704555fb66f9cc) }
        static var confirmDeleteScopeForMe: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForMe", hash: 0x6395f13f24918e11) }
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
        static var ownerBadge: String { Localization.translate(key: "Chat.OwnerBadge", hash: 0x7aab114b4d98863f) }
        static func secretChatPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Chat.SecretChat.PremiumRequired", hash: 0xf4b17afc61b597fd, [p1]) }
    }

    enum chatList {
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "ChatList.ArchiveStory.Count_other", pluralHashes: .init(zeroHolder: 0xe46d64d65e554156, zero: 0x408a009cdc397ed4, one: 0xf775a54575a3e18f, two: 0x9a5f9216690b150c, few: 0x88a8b87f4e47d442, many: 0x021dbfbb9347b460, other: 0xeaaa08f0c3324ab8), [p1]) }
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum chatService {
        static var copyProtectionSharingDisabledToast: String { Localization.translate(key: "ChatService.CopyProtection.SharingDisabledToast", hash: 0x5c73cfe4f37a6ac0) }
        static var copyProtectionSharingEnabledToast: String { Localization.translate(key: "ChatService.CopyProtection.SharingEnabledToast", hash: 0x9a372d236c8daed5) }
        static var copyProtectionSharingWillBeDisabled: String { Localization.translate(key: "ChatService.CopyProtection.SharingWillBeDisabled", hash: 0x4fd2c4e66d460d36) }
        static var copyProtectionSharingWillBeEnabled: String { Localization.translate(key: "ChatService.CopyProtection.SharingWillBeEnabled", hash: 0x3c8876bbe3dbab94) }
    }

    enum communityInfo {
        static var community: String { Localization.translate(key: "CommunityInfo.Community", hash: 0x0667c70b2b732c80) }
        static func communityWithChats(_ p1: Int) -> String { Localization.translate(key: "CommunityInfo.CommunityWithChats_other", pluralHashes: .init(zeroHolder: 0x48d3229feb26b5bc, zero: 0xea57182fcad924e9, one: 0xb2ca3a4d74fdff50, two: 0x389b7a85679cc0d0, few: 0x7a039a97027eb212, many: 0x990d15f80a38048d, other: 0xc6e381853e8c879a), [p1]) }
    }

    enum confirm {
        static func addBotToGroup(_ p1: String) -> String { Localization.translate(key: "Confirm.AddBotToGroup", hash: 0xa771a2f4652096fc, [p1]) }
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
        static var menuSearch: String { Localization.translate(key: "Context.Menu.Search", hash: 0x3862edfd22edbf02) }
    }

    enum editAvatar {
        static var customize: String { Localization.translate(key: "EditAvatar.Customize", hash: 0x0f481a1680d02ed1) }
        static var photoOrVideo: String { Localization.translate(key: "EditAvatar.PhotoOrVideo", hash: 0x1675055a9892bac0) }
    }

    enum encryptionKey {
        static func description(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EncryptionKey.Description", hash: 0x4f63696b074a6413, [p1, p2]) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum groupInfo {
        static var addGroupToCommunity: String { Localization.translate(key: "GroupInfo.AddGroupToCommunity", hash: 0xe70a46d1b8a588f3) }
        static var fakeWarning: String { Localization.translate(key: "GroupInfo.FakeWarning", hash: 0x0c327442ad7afeb5) }
        static var remove: String { Localization.translate(key: "GroupInfo.Remove", hash: 0x7ed9e927bc003970) }
        static var removeGroupFromCommunity: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunity", hash: 0x75e30ce78f81d995) }
        static var removeGroupFromCommunityConfirm: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunityConfirm", hash: 0xc441aaa3acecb2be) }
        static var scamWarning: String { Localization.translate(key: "GroupInfo.ScamWarning", hash: 0xec2bbf8e1e93ffa6) }
        static var somethingWentWrong: String { Localization.translate(key: "GroupInfo.SomethingWentWrong", hash: 0x51f933c6e5dcbc10) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum inAppLinks {
        static var confirmOpenExternalHeader: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.Header", hash: 0x2eaf1370d813de4b) }
        static func confirmOpenExternalNew(_ p1: String) -> String { Localization.translate(key: "InAppLinks.Confirm.OpenExternalNew", hash: 0x156b5863556d75c8, [p1]) }
        static var confirmOpenExternalOK: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.OK", hash: 0xbd07a9a13acda299) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedWidgets: String { Localization.translate(key: "Lockdown.Blocked.Widgets", hash: 0x7ff0c1beb0899b59) }
        static var confirmLoadWidgetBotInfo: String { Localization.translate(key: "Lockdown.Confirm.LoadWidgetBotInfo", hash: 0xa8ab049e303132d3) }
        static var widgetRowItemLoadWidget: String { Localization.translate(key: "Lockdown.WidgetRowItem.LoadWidget", hash: 0x344f029cc2edcac2) }
        static var widgetRowItemLoadWidgetTitle: String { Localization.translate(key: "Lockdown.WidgetRowItem.LoadWidgetTitle", hash: 0x4450fa2d599bae94) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum message {
        static var actionsPanelEmptySelected: String { Localization.translate(key: "Message.ActionsPanel.EmptySelected", hash: 0xb2f4d5ed6bae7757) }
        static func actionsPanelSelectedCount(_ p1: Int) -> String { Localization.translate(key: "Message.ActionsPanel.SelectedCount_other", pluralHashes: .init(zeroHolder: 0xcc4b5c0fca5ef775, zero: 0xe581e6545d4c8589, one: 0x3bcf7508e7739480, two: 0xf49a419ddc87550a, few: 0xea1f24a0ad81c973, many: 0x17c85c6345709881, other: 0xa4314a763c8e796e), [p1]) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var save: String { Localization.translate(key: "Modal.Save", hash: 0xa32c29c95383babb) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum newContact {
        static var phoneHidden: String { Localization.translate(key: "NewContact.Phone.Hidden", hash: 0x824f3b9d77832a7c) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var mediaShareMediaSavedMessages: String { Localization.translate(key: "Peer.Media.ShareMedia.SavedMessages", hash: 0x46f7990f72e47335) }
        static func ratingNegativeOther(_ p1: String) -> String { Localization.translate(key: "Peer.Rating.Negative.Other", hash: 0x3d8482f6eab64111, [p1]) }
        static func ratingNegativeSelf(_ p1: String) -> String { Localization.translate(key: "Peer.Rating.Negative.Self", hash: 0x6eb32aff36e47cc6, [p1]) }
        static var ratingPreviewAccept: String { Localization.translate(key: "Peer.RatingPreview.Accept", hash: 0x6a1800a71987b6ff) }
        static var ratingPreviewBadgeAdded: String { Localization.translate(key: "Peer.RatingPreview.Badge.Added", hash: 0xf2b51137299e5b23) }
        static var ratingPreviewBadgeDeducted: String { Localization.translate(key: "Peer.RatingPreview.Badge.Deducted", hash: 0x5da3c0ecf4dc6115) }
        static func ratingPreviewInfoHeader(_ p1: String) -> String { Localization.translate(key: "Peer.RatingPreview.Info.Header", hash: 0x99351135b2849066, [p1]) }
        static var ratingPreviewInfoHeaderYou: String { Localization.translate(key: "Peer.RatingPreview.Info.Header.You", hash: 0xf2eeb853c62986db) }
        static func ratingPreviewInfoPending(_ p1: Int) -> String { Localization.translate(key: "Peer.RatingPreview.Info.Pending_other", pluralHashes: .init(zeroHolder: 0xe0f3efd57eac464d, zero: 0xc85ba37c8898cd1b, one: 0xa5d3ca4de0fbfb2d, two: 0xcbd2fe57ac369101, few: 0x47d4b3d7429c4a80, many: 0xe849623ed3043fe3, other: 0xc0339e655e26af29), [p1]) }
        static func ratingPreviewLevel(_ p1: Int) -> String { Localization.translate(key: "Peer.RatingPreview.Level", hash: 0x25211406878e3fe0, [p1]) }
        static func ratingPreviewNextLevel(_ p1: Int) -> String { Localization.translate(key: "Peer.RatingPreview.NextLevel", hash: 0x7a81fffc99263146, [p1]) }
        static var ratingPreviewRefundsHeader: String { Localization.translate(key: "Peer.RatingPreview.Refunds.Header", hash: 0x2f47ff31882e5ce7) }
        static func ratingPreviewRefundsText(_ p1: String) -> String { Localization.translate(key: "Peer.RatingPreview.Refunds.Text", hash: 0xf5e70324690f6035, [p1]) }
        static var ratingPreviewTelegramHeader: String { Localization.translate(key: "Peer.RatingPreview.Telegram.Header", hash: 0x8662825369a6c236) }
        static func ratingPreviewTelegramText(_ p1: String) -> String { Localization.translate(key: "Peer.RatingPreview.Telegram.Text", hash: 0x296b3e2b5b9ec3b2, [p1]) }
        static var ratingPreviewTitle: String { Localization.translate(key: "Peer.RatingPreview.Title", hash: 0xf3f466c37534e23e) }
        static var ratingPreviewUsersHeader: String { Localization.translate(key: "Peer.RatingPreview.Users.Header", hash: 0x198ebace9beba3da) }
        static func ratingPreviewUsersText(_ p1: String) -> String { Localization.translate(key: "Peer.RatingPreview.Users.Text", hash: 0x4f7a7e3cb61eeffa, [p1]) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
        static var statusShow: String { Localization.translate(key: "Peer.Status.show", hash: 0xcae219299e2eff84) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
        static func statusUsers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Users_other", pluralHashes: .init(zeroHolder: 0x811a2920e1583954, zero: 0x7bb12544f5d8f83d, one: 0x6bd95f2a21246cea, two: 0x6a5d67ab61afc628, few: 0x0e01d80cbe4d6f85, many: 0x32f6f0e83d290d93, other: 0xe6d688726f9828fd), [p1]) }
    }

    enum peerInfo {
        static var about: String { Localization.translate(key: "PeerInfo.about", hash: 0x0c13563f409f47f2) }
        static var aboutPlaceholder: String { Localization.translate(key: "PeerInfo.About.Placeholder", hash: 0xc00cb58af929cbcb) }
        static var actionAcrhivedStories: String { Localization.translate(key: "PeerInfo.Action.AcrhivedStories", hash: 0x49587f7c1ad91532) }
        static var actionAddMembers: String { Localization.translate(key: "PeerInfo.Action.AddMembers", hash: 0x4dee903f92b4dca7) }
        static var actionBoostChannel: String { Localization.translate(key: "PeerInfo.Action.BoostChannel", hash: 0xbe5cc167c0f2fbf1) }
        static var actionBoostGroup: String { Localization.translate(key: "PeerInfo.Action.BoostGroup", hash: 0xcaca45b2f7b54615) }
        static var actionCall: String { Localization.translate(key: "PeerInfo.Action.Call", hash: 0x45db38f42478a7bd) }
        static var actionDeleteGroup: String { Localization.translate(key: "PeerInfo.Action.DeleteGroup", hash: 0x6752206bd690bd3a) }
        static var actionDiscussion: String { Localization.translate(key: "PeerInfo.Action.Discussion", hash: 0x3037660e111fe13e) }
        static var actionJoinChannel: String { Localization.translate(key: "PeerInfo.Action.JoinChannel", hash: 0x4ee66d70e67a6cb9) }
        static var actionLeave: String { Localization.translate(key: "PeerInfo.Action.Leave", hash: 0x3f37ebb40023010d) }
        static var actionLiveStream: String { Localization.translate(key: "PeerInfo.Action.LiveStream", hash: 0x66f10eaaa8bd323b) }
        static var actionMessage: String { Localization.translate(key: "PeerInfo.Action.Message", hash: 0xd2d5a55fc2fdefdb) }
        static var actionMore: String { Localization.translate(key: "PeerInfo.Action.More", hash: 0x872e189131166062) }
        static var actionMute: String { Localization.translate(key: "PeerInfo.Action.Mute", hash: 0x17b4afc55bc7025e) }
        static var actionOpenChannel: String { Localization.translate(key: "PeerInfo.Action.OpenChannel", hash: 0x6fb5e2cc5389fece) }
        static var actionReport: String { Localization.translate(key: "PeerInfo.Action.Report", hash: 0x4ccc3418a5b6a793) }
        static var actionSecretChat: String { Localization.translate(key: "PeerInfo.Action.SecretChat", hash: 0x22cd2430d9244d82) }
        static var actionSendGift: String { Localization.translate(key: "PeerInfo.Action.SendGift", hash: 0xf2163400c6435eb1) }
        static var actionShare: String { Localization.translate(key: "PeerInfo.Action.Share", hash: 0x9c4c7f5ef46fb0ab) }
        static var actionStatistics: String { Localization.translate(key: "PeerInfo.Action.Statistics", hash: 0x9099859b2edef9dc) }
        static var actionUnmute: String { Localization.translate(key: "PeerInfo.Action.Unmute", hash: 0xfdc18424fda72706) }
        static var actionVideoCall: String { Localization.translate(key: "PeerInfo.Action.VideoCall", hash: 0xafef5bf637d6e07a) }
        static var actionVoiceChat: String { Localization.translate(key: "PeerInfo.Action.VoiceChat", hash: 0xf0e41f5d00f21c60) }
        static var addContact: String { Localization.translate(key: "PeerInfo.AddContact", hash: 0x0db7304988396fa7) }
        static var addMember: String { Localization.translate(key: "PeerInfo.AddMember", hash: 0x395434fa9de35fe2) }
        static var administrators: String { Localization.translate(key: "PeerInfo.Administrators", hash: 0x92515fe47fd7ccdd) }
        static var anonymousPhone: String { Localization.translate(key: "PeerInfo.AnonymousPhone", hash: 0x9794f1e45c2b38dd) }
        static var autoTranslateMessages: String { Localization.translate(key: "PeerInfo.AutoTranslateMessages", hash: 0x458967cecbcc5538) }
        static func balanceViewAccessibility(_ p1: String) -> String { Localization.translate(key: "PeerInfo.BalanceView.Accessibility", hash: 0x73768388c70e517b, [p1]) }
        static var balanceViewTitle: String { Localization.translate(key: "PeerInfo.BalanceView.Title", hash: 0x77024281ae2d6c42) }
        static var bio: String { Localization.translate(key: "PeerInfo.bio", hash: 0xf3a60914dc08bf4e) }
        static var birthday: String { Localization.translate(key: "PeerInfo.birthday", hash: 0x92f5c7f277388715) }
        static var birthdaySuggested: String { Localization.translate(key: "PeerInfo.BirthdaySuggested", hash: 0xfd057ff6f6c9eafa) }
        static var blackList: String { Localization.translate(key: "PeerInfo.BlackList", hash: 0x74c5335ec43ac0c7) }
        static var blockHeader: String { Localization.translate(key: "PeerInfo.Block.Header", hash: 0x398c1bf8b1741add) }
        static var blockOK: String { Localization.translate(key: "PeerInfo.Block.OK", hash: 0xa7d7e7ce8a2f84c0) }
        static func blockText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Block.Text", hash: 0x6f87fff58bf21adf, [p1]) }
        static var blockUser: String { Localization.translate(key: "PeerInfo.BlockUser", hash: 0x14bed85752394735) }
        static var botAddTo: String { Localization.translate(key: "PeerInfo.BotAddTo", hash: 0x171291120ae17f36) }
        static var botAddToGroup: String { Localization.translate(key: "PeerInfo.Bot.AddToGroup", hash: 0xfeb891a31b0d7230) }
        static var botAddToInfo: String { Localization.translate(key: "PeerInfo.BotAddTo.Info", hash: 0x7e4ccb6867167e8c) }
        static var botAffiliate: String { Localization.translate(key: "PeerInfo.BotAffiliate", hash: 0xab1a3484122270bd) }
        static var botEditBalance: String { Localization.translate(key: "PeerInfo.BotEdit.Balance", hash: 0x5a6b87e8a127f384) }
        static var botEditCommands: String { Localization.translate(key: "PeerInfo.BotEdit.Commands", hash: 0xe22d3b63c14b4091) }
        static var botEditInfo: String { Localization.translate(key: "PeerInfo.BotEdit.Info", hash: 0x82276c31793850c6) }
        static var botEditIntro: String { Localization.translate(key: "PeerInfo.BotEdit.Intro", hash: 0xd6db902706f6c0ad) }
        static var botEditSettings: String { Localization.translate(key: "PeerInfo.BotEdit.Settings", hash: 0x1c3dddcbbf72d8b3) }
        static var botEditStarsBalanceNew: String { Localization.translate(key: "PeerInfo.BotEdit.StarsBalance_New", hash: 0xf4f9f12eaab7d246) }
        static func botEditStarsCount(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.BotEdit.StarsCount_other", pluralHashes: .init(zeroHolder: 0xa0f807a1f3144dc8, zero: 0xf562f6fb890e3e20, one: 0xd21c7381c1933418, two: 0x2aa6560ca64b655b, few: 0xd1e0cb29efa97452, many: 0xbfd56f9edf689ddd, other: 0xd47be6c210beb9e3), [p1]) }
        static var botEditTonBalance: String { Localization.translate(key: "PeerInfo.BotEdit.TonBalance", hash: 0x0d10ee3e4b9b0eb0) }
        static var botEditUsername: String { Localization.translate(key: "PeerInfo.BotEdit.Username", hash: 0xf4b171599a6d3d30) }
        static var botHelp: String { Localization.translate(key: "PeerInfo.Bot.Help", hash: 0xc3abb8eab63ca036) }
        static var botPermissionsGeo: String { Localization.translate(key: "PeerInfo.BotPermissions.Geo", hash: 0x5e24878a718dc92a) }
        static var botPermissionsHeader: String { Localization.translate(key: "PeerInfo.BotPermissions.Header", hash: 0x641693a6c39d3dfd) }
        static var botPermissionsStatus: String { Localization.translate(key: "PeerInfo.BotPermissions.Status", hash: 0xe13021f3926596a9) }
        static var botPrivacy: String { Localization.translate(key: "PeerInfo.Bot.Privacy", hash: 0xe0a318714e70cc3c) }
        static var botSettings: String { Localization.translate(key: "PeerInfo.Bot.Settings", hash: 0x6175eb30d325ce19) }
        static var botShare: String { Localization.translate(key: "PeerInfo.Bot.Share", hash: 0xba7c3751ddeecd20) }
        static var businessHours: String { Localization.translate(key: "PeerInfo.Business.Hours", hash: 0x2fb1720185b11be5) }
        static var businessHoursClosed: String { Localization.translate(key: "PeerInfo.Business.Hours.Closed", hash: 0xacf9ab7e0298d90b) }
        static var businessHoursCurrentClosed: String { Localization.translate(key: "PeerInfo.Business.Hours.Current.Closed", hash: 0x3ea89f77c5fa98b7) }
        static var businessHoursCurrentOpen: String { Localization.translate(key: "PeerInfo.Business.Hours.Current.Open", hash: 0x216afb41e9b6fd62) }
        static func businessHoursCurrentOpenIn(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Business.Hours.Current.OpenIn", hash: 0x620531684dba13fb, [p1]) }
        static func businessHoursCurrentOpenInHours(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Business.Hours.Current.OpenInHours_other", pluralHashes: .init(zeroHolder: 0xe44750cc6fc96f0b, zero: 0xcffbe74d851adaea, one: 0x47c68f6597d70bf8, two: 0x6e02913da4d4a704, few: 0xdc3b936e01c3ddfe, many: 0x6d695352f1084736, other: 0x3eb879e57381e8d9), [p1]) }
        static func businessHoursCurrentOpenInMinutes(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Business.Hours.Current.OpenInMinutes_other", pluralHashes: .init(zeroHolder: 0xe060c374af328c84, zero: 0x7268e4c0092ad4b5, one: 0x14a2cd5547a3dbd3, two: 0x0e899fd803096fe0, few: 0xf11fd1b0a35dbc7d, many: 0xad94a3ecb01019ce, other: 0xa5eccc3f11e4b1de), [p1]) }
        static var businessHoursLocal: String { Localization.translate(key: "PeerInfo.Business.Hours.local", hash: 0xe95209f7628f0b0e) }
        static var businessHoursMy: String { Localization.translate(key: "PeerInfo.Business.Hours.my", hash: 0x4f67f477bca6490e) }
        static var businessHoursOpens24Hours: String { Localization.translate(key: "PeerInfo.Business.Hours.Opens24Hours", hash: 0x1a18373e345349f0) }
        static var businessLocation: String { Localization.translate(key: "PeerInfo.Business.Location", hash: 0xea6330f0c6ea8d16) }
        static var channelAppearance: String { Localization.translate(key: "PeerInfo.ChannelAppearance", hash: 0x94ada3632c77a4ae) }
        static var channelReported: String { Localization.translate(key: "PeerInfo.ChannelReported", hash: 0xc20cb85143e7eed1) }
        static var channelTitlePleceholder: String { Localization.translate(key: "PeerInfo.ChannelTitle.Pleceholder", hash: 0xdb6f461d93680e1f) }
        static var channelType: String { Localization.translate(key: "PeerInfo.ChannelType", hash: 0x936858b1ecc51c93) }
        static var confirmAdd: String { Localization.translate(key: "PeerInfo.Confirm.Add", hash: 0xc91ae2a10d5d4134) }
        static func confirmAddMember(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMember", hash: 0x13fcef4ece8c5f9b, [p1]) }
        static func confirmAddMembers1(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMembers1_other", pluralHashes: .init(zeroHolder: 0x999aea324aa3a044, zero: 0x4a9a101c27b8c5ba, one: 0x0ef2dc8644343cbd, two: 0xacf036c3dec63bd9, few: 0xce6e687164bce8dc, many: 0x6975e32caf26181e, other: 0xb2d64c1d94bdf7d6), [p1]) }
        static var confirmDeleteContact: String { Localization.translate(key: "PeerInfo.Confirm.DeleteContact", hash: 0x41091452c92ff23d) }
        static var confirmSecretChatHeader: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.Header", hash: 0x374feb354ceb8d6a) }
        static var confirmSecretChatOK: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.OK", hash: 0x6d53d6bbcfe3dbbe) }
        static func confirmStartSecretChat(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.StartSecretChat", hash: 0x0a94a177e88739b4, [p1]) }
        static var contextOpenPhoto: String { Localization.translate(key: "PeerInfo.Context.OpenPhoto", hash: 0x3e7076d6e63f8b7a) }
        static var copyProtectionDisableSharing: String { Localization.translate(key: "PeerInfo.CopyProtection.DisableSharing", hash: 0xe4ab64b9817cbd15) }
        static var copyProtectionEnableSharing: String { Localization.translate(key: "PeerInfo.CopyProtection.EnableSharing", hash: 0xa0cf36a82d0f5f1c) }
        static var copyProtectionEnableSharingConfirmHeader: String { Localization.translate(key: "PeerInfo.CopyProtection.EnableSharing.Confirm.Header", hash: 0xfe697f735673c143) }
        static var copyProtectionEnableSharingConfirmOK: String { Localization.translate(key: "PeerInfo.CopyProtection.EnableSharing.Confirm.OK", hash: 0x7d2076bceb0b5f97) }
        static func copyProtectionEnableSharingConfirmText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.CopyProtection.EnableSharing.Confirm.Text", hash: 0x05a4d95740ae8cb4, [p1]) }
        static var copyProtectionRequiresPremium: String { Localization.translate(key: "PeerInfo.CopyProtection.RequiresPremium", hash: 0xd261f1eb7c8f8653) }
        static var deleteChannel: String { Localization.translate(key: "PeerInfo.DeleteChannel", hash: 0x4315f8f77b462dea) }
        static var deleteContact: String { Localization.translate(key: "PeerInfo.DeleteContact", hash: 0xf17a26aedeffebef) }
        static var deleteGroup: String { Localization.translate(key: "PeerInfo.DeleteGroup", hash: 0x06a6846c0aa4da45) }
        static var descriptionPlaceholder: String { Localization.translate(key: "PeerInfo.Description.Placeholder", hash: 0xd213d583629913f9) }
        static var directMessagesOff: String { Localization.translate(key: "PeerInfo.DirectMessages.Off", hash: 0x4bfea732d99d6584) }
        static var directMessagesOn: String { Localization.translate(key: "PeerInfo.DirectMessages.On", hash: 0x408d764df6a1083e) }
        static var directMessagesText: String { Localization.translate(key: "PeerInfo.DirectMessages.Text", hash: 0xfc7ca67ca2b3a3b3) }
        static var discussion: String { Localization.translate(key: "PeerInfo.Discussion", hash: 0xdf58fdf4fb6203a5) }
        static var discussionAdd: String { Localization.translate(key: "PeerInfo.Discussion.Add", hash: 0x746a5ceac2d0294f) }
        static var discussionDesc: String { Localization.translate(key: "PeerInfo.Discussion.Desc", hash: 0x92ee8e9c6ae8d087) }
        static var encryptionKey: String { Localization.translate(key: "PeerInfo.EncryptionKey", hash: 0xc821c14c07ab11ce) }
        static var fake: String { Localization.translate(key: "PeerInfo.fake", hash: 0xe402128faeb01e3c) }
        static var fakeWarning: String { Localization.translate(key: "PeerInfo.FakeWarning", hash: 0x28deeed0ffb39950) }
        static var firstNamePlaceholder: String { Localization.translate(key: "PeerInfo.FirstName.Placeholder", hash: 0x6ea5e6dd0c2bad75) }
        static var forum: String { Localization.translate(key: "PeerInfo.Forum", hash: 0x33ed14c703ced18e) }
        static var forumInfo: String { Localization.translate(key: "PeerInfo.Forum.Info", hash: 0xbf5f4f26d848d1c1) }
        static var groupAutoDeleteMessages: String { Localization.translate(key: "PeerInfo.Group.AutoDeleteMessages", hash: 0x9f13483127ab624e) }
        static var groupTimerNever: String { Localization.translate(key: "PeerInfo.Group.Timer.Never", hash: 0xb14a451276158d82) }
        static var groupTitlePleceholder: String { Localization.translate(key: "PeerInfo.GroupTitle.Pleceholder", hash: 0x5e005bdd21fb0267) }
        static var groupType: String { Localization.translate(key: "PeerInfo.GroupType", hash: 0x9d82b2098bcfc0dd) }
        static var groupTypePrivate: String { Localization.translate(key: "PeerInfo.GroupType.Private", hash: 0x21e46ddd22457be0) }
        static var groupTypePublic: String { Localization.translate(key: "PeerInfo.GroupType.Public", hash: 0x347fa7135e0de02f) }
        static var headItemAI: String { Localization.translate(key: "PeerInfo.HeadItem.AI", hash: 0xb0304565113cd0c9) }
        static var headItemSendMoney: String { Localization.translate(key: "PeerInfo.HeadItem.SendMoney", hash: 0x4abcb3b098020305) }
        static var info: String { Localization.translate(key: "PeerInfo.info", hash: 0x03c89ac94840f60f) }
        static var inviteLinks: String { Localization.translate(key: "PeerInfo.InviteLinks", hash: 0x7522bbfd81e62526) }
        static var lastNamePlaceholder: String { Localization.translate(key: "PeerInfo.LastName.Placeholder", hash: 0x745e69d2038e6bf8) }
        static var leaveChannel: String { Localization.translate(key: "PeerInfo.LeaveChannel", hash: 0xba94dd6a1e40561a) }
        static var linkedChannel: String { Localization.translate(key: "PeerInfo.LinkedChannel", hash: 0x6d0213ccb854faef) }
        static var members: String { Localization.translate(key: "PeerInfo.Members", hash: 0x93f6b71e1e5b9521) }
        static var membersRequest: String { Localization.translate(key: "PeerInfo.MembersRequest", hash: 0xc7ed25ffd11bb733) }
        static var notesCopy: String { Localization.translate(key: "PeerInfo.NotesCopy", hash: 0x3c07c6622a7ee402) }
        static var notesDescription: String { Localization.translate(key: "PeerInfo.NotesDescription", hash: 0x206fff5e0332d0f9) }
        static var notesLabel: String { Localization.translate(key: "PeerInfo.NotesLabel", hash: 0x689e83720651bf76) }
        static var notesPlaceholder: String { Localization.translate(key: "PeerInfo.NotesPlaceholder", hash: 0x1b03a6adba30ecfd) }
        static var permissions: String { Localization.translate(key: "PeerInfo.Permissions", hash: 0x7e86c2751312b04d) }
        static var personalChannelTitle: String { Localization.translate(key: "PeerInfo.PersonalChannel.Title", hash: 0xc8e5576c6977d7f0) }
        static var phone: String { Localization.translate(key: "PeerInfo.Phone", hash: 0x1e7859deaaeded37) }
        static var phoneAnonymousInfo: String { Localization.translate(key: "PeerInfo.Phone.AnonymousInfo", hash: 0x5a727a98db4d2c69) }
        static var preHistory: String { Localization.translate(key: "PeerInfo.PreHistory", hash: 0x3f25d432268062c6) }
        static var preHistoryHidden: String { Localization.translate(key: "PeerInfo.PreHistory.Hidden", hash: 0x56601ef49b30ae0d) }
        static var preHistoryVisible: String { Localization.translate(key: "PeerInfo.PreHistory.Visible", hash: 0xd98c7f4cea2ec9c8) }
        static var premiumTooltip: String { Localization.translate(key: "PeerInfo.Premium.Tooltip", hash: 0xa7fa3feea1fe7741) }
        static var reactions: String { Localization.translate(key: "PeerInfo.Reactions", hash: 0xd7fe11dd0155f4e1) }
        static var reactionsAll: String { Localization.translate(key: "PeerInfo.Reactions.All", hash: 0xe8be47c6dc13a4a4) }
        static var reactionsDisabled: String { Localization.translate(key: "PeerInfo.Reactions.Disabled", hash: 0x1d36f4e49916dbe0) }
        static func reactionsPart(_ p1: String, _ p2: String) -> String { Localization.translate(key: "PeerInfo.Reactions.Part", hash: 0xb6b5abe61436ee43, [p1, p2]) }
        static var recentActions: String { Localization.translate(key: "PeerInfo.RecentActions", hash: 0xbb2acdc34b84885e) }
        static var removedUsers: String { Localization.translate(key: "PeerInfo.RemovedUsers", hash: 0xeaab587566881be8) }
        static var reportBot: String { Localization.translate(key: "PeerInfo.ReportBot", hash: 0xcb9cc973c966ce84) }
        static var reportReaction: String { Localization.translate(key: "PeerInfo.ReportReaction", hash: 0x24a49840d9b43c24) }
        static var reportReactionSuccess: String { Localization.translate(key: "PeerInfo.ReportReaction.Success", hash: 0x8821f120412ecd55) }
        static var restartBot: String { Localization.translate(key: "PeerInfo.RestartBot", hash: 0x89cffc84391ebdc3) }
        static var scam: String { Localization.translate(key: "PeerInfo.scam", hash: 0x7c644f4d07434e5a) }
        static var scamWarning: String { Localization.translate(key: "PeerInfo.ScamWarning", hash: 0x16254ceceedd5eae) }
        static var setAboutDescription: String { Localization.translate(key: "PeerInfo.SetAboutDescription", hash: 0x4982a73b60d104e5) }
        static var setGroupStickersSet: String { Localization.translate(key: "PeerInfo.SetGroupStickersSet", hash: 0x6b92f6f1d3e5aad9) }
        static var sharedMedia: String { Localization.translate(key: "PeerInfo.SharedMedia", hash: 0x9dc1a1ba0b060d0c) }
        static var sharelink: String { Localization.translate(key: "PeerInfo.sharelink", hash: 0x12ce06069c77283b) }
        static var showMore: String { Localization.translate(key: "PeerInfo.ShowMore", hash: 0xfad4f7ac0e9ad3eb) }
        static var showMoreText: String { Localization.translate(key: "PeerInfo.ShowMoreText", hash: 0xa047beffb428237e) }
        static var statAndBoosts: String { Localization.translate(key: "PeerInfo.StatAndBoosts", hash: 0x27da1be9bfafa854) }
        static var stopBot: String { Localization.translate(key: "PeerInfo.StopBot", hash: 0xad567aa237f29287) }
        static var subscribers: String { Localization.translate(key: "PeerInfo.Subscribers", hash: 0xcbd96088177ac2e0) }
        static var suggestBirthday: String { Localization.translate(key: "PeerInfo.SuggestBirthday", hash: 0x83ea10a15aff7cfe) }
        static var topicsLimitedDiscussionGroups: String { Localization.translate(key: "PeerInfo.TopicsLimitedDiscussionGroups", hash: 0x10dc6aeb58d27184) }
        static func topicsLimitedParticipantCountText(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.TopicsLimitedParticipantCountText_other", pluralHashes: .init(zeroHolder: 0x1f4e9853c26d6444, zero: 0x4123b197b63d2216, one: 0x8fd7a17659311b19, two: 0xe1bcec3bd46fb7da, few: 0x8bd9b2ee63f0e241, many: 0x1c4d9ecbbe086ce9, other: 0xf1a483bf945e16ef), [p1]) }
        static var translate: String { Localization.translate(key: "PeerInfo.Translate", hash: 0xc8b050163826da9d) }
        static var unblockUser: String { Localization.translate(key: "PeerInfo.UnblockUser", hash: 0xb410a534081cdc3f) }
        static func unofficialClientText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.UnofficialClient.Text", hash: 0xa1e4d5f516c4bacc, [p1]) }
        static var username: String { Localization.translate(key: "PeerInfo.username", hash: 0x00cc00dfc300e098) }
        static func usernamesList(_ p1: String, _ p2: String) -> String { Localization.translate(key: "PeerInfo.Usernames.List", hash: 0x314b4f0e05e83c03, [p1, p2]) }
        static var verificationInfoChannel: String { Localization.translate(key: "PeerInfo.VerificationInfo.Channel", hash: 0x6edfa28dbeae5529) }
        static var verificationInfoGroup: String { Localization.translate(key: "PeerInfo.VerificationInfo.Group", hash: 0xfa4967e780413ff5) }
        static var verifiedTooltip: String { Localization.translate(key: "PeerInfo.Verified.Tooltip", hash: 0x94912c72cf6c76c0) }
        static var verifyAccounts: String { Localization.translate(key: "PeerInfo.VerifyAccounts", hash: 0x7d0c64e0218d94e4) }
    }

    enum peerMedia {
        static var polls: String { Localization.translate(key: "PeerMedia.Polls", hash: 0xf3df3a3295a85c63) }
        static var sharedMedia: String { Localization.translate(key: "PeerMedia.SharedMedia", hash: 0x5537ada672b195e4) }
        static var similarChannels: String { Localization.translate(key: "PeerMedia.SimilarChannels", hash: 0x4d6dda7bb2c14c2a) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "PeerMedia.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x688b650515cb6537, zero: 0x5705094a2124deaf, one: 0x51d0fd76138b348a, two: 0x98433dfc8caf2f4c, few: 0xdd152e5cf5977c1f, many: 0x2e8130b1184f7db7, other: 0x62aa9931f166852a), [p1]) }
    }

    enum peerRating {
        static var previewNegative: String { Localization.translate(key: "PeerRating.Preview.Negative", hash: 0x24b40c57291009d8) }
    }

    enum preHistory {
        static func confirmUnlink(_ p1: String) -> String { Localization.translate(key: "PreHistory.Confirm.Unlink", hash: 0xa2245f327c3cf285, [p1]) }
    }

    enum preHistorySettings {
        static var descriptionGroupHidden: String { Localization.translate(key: "PreHistorySettings.Description.Group.Hidden", hash: 0xc88fb1b4c9000369) }
        static var descriptionHidden: String { Localization.translate(key: "PreHistorySettings.Description.Hidden", hash: 0x1d4fcf44dd9dde78) }
        static var descriptionVisible: String { Localization.translate(key: "PreHistorySettings.Description.Visible", hash: 0x673a222c6a55c3b1) }
        static var header: String { Localization.translate(key: "PreHistorySettings.Header", hash: 0x30c7c51f9567deb2) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum profileTab {
        static var contextMenuSetAsMain: String { Localization.translate(key: "ProfileTab.ContextMenu.SetAsMain", hash: 0xa0d8310c64b9157d) }
    }

    enum report {
        static func complicatedPeerTitle(_ p1: String) -> String { Localization.translate(key: "Report.Complicated.Peer.Title", hash: 0xb4e0882c79e7ea53, [p1]) }
    }

    enum selectPeers {
        static var titleSearchMembers: String { Localization.translate(key: "SelectPeers.Title.SearchMembers", hash: 0xd8090c2198fed639) }
        static var titleSelectGroupOrChannel: String { Localization.translate(key: "SelectPeers.Title.SelectGroupOrChannel", hash: 0x42ff6bf080f04bff) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum sharedMedia {
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.ArchiveStoryCount_other", pluralHashes: .init(zeroHolder: 0x8080689798a67c0f, zero: 0x4296ef7b0d1d4b13, one: 0x1c1786209246297f, two: 0x42479f43d63090c0, few: 0xe615c0c5ee7bd165, many: 0x01fccc5463d1fa84, other: 0xd5d15636bef65795), [p1]) }
        static func botPreviewCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.BotPreviewCount_other", pluralHashes: .init(zeroHolder: 0xd3197423b8f166e5, zero: 0xf30ac2c2f6f2e941, one: 0x10b14cecca3f4416, two: 0x1f912c94eeae688f, few: 0x9c943c025c4e0191, many: 0xdcb49377823eee06, other: 0x679d36edf4af5b64), [p1]) }
        static func commonGroupsCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.CommonGroupsCount_other", pluralHashes: .init(zeroHolder: 0x174767d9427728c1, zero: 0x79d441a96718d776, one: 0x077f9ae3fb98d281, two: 0x4ba6a664202284cd, few: 0x0f91d7f8f07b069f, many: 0x6f3ef0c9c1fc14f2, other: 0x1cd81b2683ae97f5), [p1]) }
        static func fileCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.FileCount_other", pluralHashes: .init(zeroHolder: 0xe8ad6ba06fcce2a1, zero: 0xf9b5337f0c201441, one: 0xee16ae8387caab17, two: 0xf0108c571ab7bbbf, few: 0x9ae4c63a90f4fba3, many: 0x87f40e595f55891e, other: 0xb2b773b6468e95f4), [p1]) }
        static func gifCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.GifCount_other", pluralHashes: .init(zeroHolder: 0x95a98b69d3602e17, zero: 0x6ac382552c680f04, one: 0x2d0fc7ee890fd822, two: 0x040f7a1b062449e9, few: 0x81069fadedf7f40b, many: 0x1898b1074d3afc02, other: 0xd256379cd9b54c0e), [p1]) }
        static func linkCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.LinkCount_other", pluralHashes: .init(zeroHolder: 0xf746ac8a736cbcf7, zero: 0x506bd29ade785452, one: 0x265725b293d0f015, two: 0x7f2dc6c6c6129010, few: 0x12196431000861b5, many: 0x85a66e26ed84271f, other: 0x839e0b686b81a6b8), [p1]) }
        static func mediaCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.MediaCount_other", pluralHashes: .init(zeroHolder: 0x229910fcd7c5345b, zero: 0x67a21fa32cd7890b, one: 0x1aa18d44f09195c0, two: 0x1c6a0694ed38cc30, few: 0x18e683dea6f6b819, many: 0xd45f9fd5d4683355, other: 0xd85957f4d2ddc153), [p1]) }
        static func musicCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.MusicCount_other", pluralHashes: .init(zeroHolder: 0x0b6d4f9213f671c7, zero: 0xb0f6e025b8cc1818, one: 0xee8b9f4b768fb254, two: 0x7a4e598f64ce4bd4, few: 0xcd469f0aa41ea6cf, many: 0xd0073007754e44ee, other: 0xa8f0c21bfadded54), [p1]) }
        static func savedCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.SavedCount_other", pluralHashes: .init(zeroHolder: 0x0dbf4e79c6fad62e, zero: 0x511dd68c88f01b46, one: 0x494386f45b5cac5a, two: 0xfa84436362475030, few: 0x9b0002c462bf8d1e, many: 0x57c14df3d3fc7b4f, other: 0xd3ebe50957bdabfe), [p1]) }
        static func savedMessagesCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.SavedMessagesCount_other", pluralHashes: .init(zeroHolder: 0x0db512f5b66e8b4c, zero: 0x1aa4382cfe92a529, one: 0x8f21c8c28b71c11a, two: 0xbc89a35979c55314, few: 0xb0fec12c857fc1ea, many: 0x40c5a0d23a653ed7, other: 0xf9f5460676fc8962), [p1]) }
        static func similarBotsCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.SimilarBotsCount_other", pluralHashes: .init(zeroHolder: 0x8b40badb5291842d, zero: 0x3a6d510fca083e7d, one: 0x0c258463f9444d96, two: 0xe3d1c858c84a78f1, few: 0x3eddffa2bcc6826d, many: 0xfd8cd51fa180d77d, other: 0x6304d8e42af11327), [p1]) }
        static func similarCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.SimilarCount_other", pluralHashes: .init(zeroHolder: 0x92bb24f6cc201d1c, zero: 0xec192205311f6c50, one: 0xb1ceddf96a274d3a, two: 0x643a41f207de69f6, few: 0x7c0d9b57c6205503, many: 0xa0a8e2a774780e08, other: 0x800857d7dbaa2bf6), [p1]) }
        static func starGifts(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.StarGifts_other", pluralHashes: .init(zeroHolder: 0xa64094cf0972577e, zero: 0xe12a34b43c35b72c, one: 0xeff16430067ce2bc, two: 0x4dce3e4d4b890d48, few: 0xde9a34420f715dd8, many: 0x4caa06f8c668234c, other: 0x14a04300d603e224), [p1]) }
        static func storyCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.StoryCount_other", pluralHashes: .init(zeroHolder: 0xcfcda821bfdecb4b, zero: 0x0f5a9173fd2a8dd9, one: 0x821d2ee999860e10, two: 0xce5f0d6cebe3b334, few: 0xa32d6844a9367fc7, many: 0xb0347a383f194e23, other: 0x87888151f86d55c0), [p1]) }
        static func voiceCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.VoiceCount_other", pluralHashes: .init(zeroHolder: 0x303c514007397e64, zero: 0xdfe9217c056688c5, one: 0x292f710c755f0d8d, two: 0x44424f9b14c3367d, few: 0x2f3f517fc93b9bf8, many: 0x6ffef389a5e0f53a, other: 0x2741e91686f847e2), [p1]) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum storyMedia {
        static var contextArchive: String { Localization.translate(key: "StoryMedia.Context.Archive", hash: 0x7e0d94593bef5fcd) }
        static var titleMyStories: String { Localization.translate(key: "StoryMedia.Title.MyStories", hash: 0xa11ee7fa68b09450) }
    }

    enum supergroup {
        static var deleteRestrictionBanUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser", hash: 0x7691f50721cef064) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionDeleteMessage: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage", hash: 0xd2279f3437df8193) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
        static var deleteRestrictionTitle: String { Localization.translate(key: "Supergroup.DeleteRestriction.Title", hash: 0xbccef01175f617fc) }
    }

    enum telegram {
        static var secretChatKeyViewController: String { Localization.translate(key: "Telegram.SecretChatKeyViewController", hash: 0xc75c414887fd8969) }
    }

    enum text {
        static var copy: String { Localization.translate(key: "Text.Copy", hash: 0x20da3902280f6905) }
        static var copyLabelAbout: String { Localization.translate(key: "Text.CopyLabel_About", hash: 0xea6612deac26fd68) }
        static var copyLabelBio: String { Localization.translate(key: "Text.CopyLabel_Bio", hash: 0xfd8aeebe111ca482) }
        static var copyLabelPhoneNumber: String { Localization.translate(key: "Text.CopyLabel_PhoneNumber", hash: 0xbfc6e63c115ca980) }
        static var copyLabelShareLink: String { Localization.translate(key: "Text.CopyLabel_ShareLink", hash: 0xe78b71eca3e6109e) }
        static var copyLabelUsername: String { Localization.translate(key: "Text.CopyLabel_Username", hash: 0xa92d3f386b4c5dcd) }
        static var copyText: String { Localization.translate(key: "Text.CopyText", hash: 0x965b32076d873ab7) }
    }

    enum timer {
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum toast {
        static var muted: String { Localization.translate(key: "Toast.Muted", hash: 0xb656af71a34ac597) }
        static var unmuted: String { Localization.translate(key: "Toast.Unmuted", hash: 0xbf64dea3f1fb8b4a) }
    }

    enum unscoped {
        static var bullet: String { Localization.translate(key: "bullet", hash: 0xc20177218d1f4d87) }
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum userInfo {
        static var addBotToCommunity: String { Localization.translate(key: "UserInfo.AddBotToCommunity", hash: 0x91be079fbb7450a0) }
        static var addBotToCommunityInfo: String { Localization.translate(key: "UserInfo.AddBotToCommunityInfo", hash: 0xffcdc99d51b0d257) }
        static var entriesAddAPIKey: String { Localization.translate(key: "UserInfo.Entries.AddAPIKey", hash: 0x573dfee8b03b5334) }
        static var entriesChatbotSetup: String { Localization.translate(key: "UserInfo.Entries.ChatbotSetup", hash: 0xd1dcef7b72fbcc93) }
        static var entriesCurrentBotOwner: String { Localization.translate(key: "UserInfo.Entries.CurrentBotOwner", hash: 0x282ac02606bae305) }
        static var entriesInviteToBot: String { Localization.translate(key: "UserInfo.Entries.InviteToBot", hash: 0xfc2bf72c6ae57864) }
        static var entriesInvitedBy: String { Localization.translate(key: "UserInfo.Entries.InvitedBy", hash: 0xd7b59dd03f00ffc3) }
        static var entriesProviderUpdateFailed: String { Localization.translate(key: "UserInfo.Entries.ProviderUpdateFailed", hash: 0x8ca07b976b72d8d6) }
        static var entriesUnavailable: String { Localization.translate(key: "UserInfo.Entries.Unavailable", hash: 0xd9c2f96627b2532c) }
        static var managedBotCreatedBy: String { Localization.translate(key: "UserInfo.ManagedBotCreatedBy", hash: 0x9db24175af518a8e) }
        static var removeBotFromCommunity: String { Localization.translate(key: "UserInfo.RemoveBotFromCommunity", hash: 0x613a82cc0d6b1e2d) }
        static var removeBotFromCommunityButton: String { Localization.translate(key: "UserInfo.RemoveBotFromCommunityButton", hash: 0xfbcc2195950edad5) }
        static var resetPhoto: String { Localization.translate(key: "UserInfo.ResetPhoto", hash: 0x79579df7bec12433) }
        static func resetPhotoConfirm(_ p1: String) -> String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm", hash: 0xc91d3238d7e75846, [p1]) }
        static var resetPhotoConfirmOK: String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm.OK", hash: 0xdec11b3aa08636ac) }
        static var setByYou: String { Localization.translate(key: "UserInfo.SetByYou", hash: 0xe4a4048b3489bf87) }
        static func setPhoto(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto", hash: 0xf528a11413320134, [p1]) }
        static func setPhotoBlockInfo(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.BlockInfo", hash: 0x0a3a20aa1ac80293, [p1]) }
        static func setPhotoConfirm(_ p1: String, _ p2: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.Confirm", hash: 0x3d49f93115ed7edc, [p1, p2]) }
        static var setPhotoConfirmOK: String { Localization.translate(key: "UserInfo.SetPhoto.Confirm.OK", hash: 0x92468223bb4d276d) }
        static func setPhotoInfo(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.Info", hash: 0x8b76a101fc0367b6, [p1]) }
        static var setPhotoTitle: String { Localization.translate(key: "UserInfo.SetPhoto.Title", hash: 0x0bd30340000a6223) }
        static func setPhotoTooltip(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.Tooltip", hash: 0x054c3e4699e3a61d, [p1]) }
        static func suggestConfirm(_ p1: String) -> String { Localization.translate(key: "UserInfo.Suggest.Confirm", hash: 0x3e8df44fdefab8e4, [p1]) }
        static var suggestConfirmOK: String { Localization.translate(key: "UserInfo.Suggest.Confirm.OK", hash: 0x69de42a6f4c4939e) }
        static func suggestPhoto(_ p1: String) -> String { Localization.translate(key: "UserInfo.SuggestPhoto", hash: 0xbf7648f99e184a18, [p1]) }
        static var suggestTitle: String { Localization.translate(key: "UserInfo.Suggest.Title", hash: 0x3add991ace80940a) }
        static func suggestTooltip(_ p1: String) -> String { Localization.translate(key: "UserInfo.Suggest.Tooltip", hash: 0xccc3732bad97c1bd, [p1]) }
    }

    enum username {
        static var active: String { Localization.translate(key: "Username.Active", hash: 0xf63059bebc40c162) }
        static var notActive: String { Localization.translate(key: "Username.NotActive", hash: 0x1fcb4751ae52cef1) }
    }

    enum videoAvatar {
        static var chooseDescChannel: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Channel", hash: 0x3dd31c089f981f98) }
        static var chooseDescGroup: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Group", hash: 0xea25b87d3e1299e4) }
    }

    enum voiceOver {
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonForward: String { Localization.translate(key: "VoiceOver.Common.Forward", hash: 0x0491a3126afa26de) }
        static var commonGift: String { Localization.translate(key: "VoiceOver.Common.Gift", hash: 0x24df779dbcbe762a) }
        static var commonLive: String { Localization.translate(key: "VoiceOver.Common.Live", hash: 0x8c13b45f974e0662) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
        static var commonRemove: String { Localization.translate(key: "VoiceOver.Common.Remove", hash: 0x172e8d144f9c0052) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }

    enum weekday {
        static var friday: String { Localization.translate(key: "Weekday.Friday", hash: 0xa69762fadcb869b5) }
        static var monday: String { Localization.translate(key: "Weekday.Monday", hash: 0x0d01fcc9801f6790) }
        static var saturday: String { Localization.translate(key: "Weekday.Saturday", hash: 0x0fef8229ce352c3f) }
        static var sunday: String { Localization.translate(key: "Weekday.Sunday", hash: 0x441a13ec71fc1f5b) }
        static var thursday: String { Localization.translate(key: "Weekday.Thursday", hash: 0x162da1c4191b806d) }
        static var tuesday: String { Localization.translate(key: "Weekday.Tuesday", hash: 0x69c69d49de469804) }
        static var wednesday: String { Localization.translate(key: "Weekday.Wednesday", hash: 0xe4765550ee2c0d9c) }
    }

    enum welcomeMessage {
        static var title: String { Localization.translate(key: "WelcomeMessage.Title", hash: 0xf977f2e5c58366b6) }
    }
}
