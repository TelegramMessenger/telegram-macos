import Foundation
import Localization

enum L {
    enum admins {
        static var addAdmin: String { Localization.translate(key: "Admins.AddAdmin", hash: 0x8b5d61d1b8053023) }
        static var admin: String { Localization.translate(key: "Admins.Admin", hash: 0xd0cf02dc816cde57) }
        static var channelAdmins: String { Localization.translate(key: "Admins.ChannelAdmins", hash: 0x47826900a39b1776) }
        static var channelDescription: String { Localization.translate(key: "Admins.ChannelDescription", hash: 0xd170f4f8e2afc7a0) }
        static var groupAdmins: String { Localization.translate(key: "Admins.GroupAdmins", hash: 0x06bde308653de4a3) }
        static var groupDescription: String { Localization.translate(key: "Admins.GroupDescription", hash: 0x7d5a1704bc56642f) }
        static var owner: String { Localization.translate(key: "Admins.Owner", hash: 0x8e567cbbd2f37299) }
    }

    enum chanel {
        static var eventFilterAllAdminsNew: String { Localization.translate(key: "Chanel.EventFilter.AllAdmins.New", hash: 0xb06aed2fef75dd80) }
    }

    enum channel {
        static var addAdminKickedError: String { Localization.translate(key: "Channel.AddAdminKickedError", hash: 0x84f442aac46cab4e) }
        static var addBotAdminRights: String { Localization.translate(key: "Channel.AddBot.AdminRights", hash: 0x987e850ade6bee30) }
        static var addBotButtonAdmin: String { Localization.translate(key: "Channel.AddBot.Button.Admin", hash: 0x8864e39d3ba08e33) }
        static func addBotConfirmInfo(_ p1: String) -> String { Localization.translate(key: "Channel.AddBot.Confirm.Info", hash: 0x016a4031943a8f83, [p1]) }
        static var addBotConfirmOkAdmin: String { Localization.translate(key: "Channel.AddBot.Confirm.Ok.Admin", hash: 0x035e4f697a4ceb43) }
        static var addBotConfirmOkMember: String { Localization.translate(key: "Channel.AddBot.Confirm.Ok.Member", hash: 0x8858c5b0256eb6ad) }
        static var addBotConfirmTitleAdmin: String { Localization.translate(key: "Channel.AddBot.Confirm.Title.Admin", hash: 0x82fcba37a8fef8b4) }
        static var addBotConfirmTitleMember: String { Localization.translate(key: "Channel.AddBot.Confirm.Title.Member", hash: 0x2721cf17aa29613a) }
        static var addBotCustomTitle: String { Localization.translate(key: "Channel.AddBot.CustomTitle", hash: 0x4ead835ad2b25799) }
        static var addBotErrorHaveRights: String { Localization.translate(key: "Channel.AddBotErrorHaveRights", hash: 0xd78d1f5d72e9d34c) }
        static func addBotSuccessAdmin(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AddBot.Success.Admin", hash: 0xe1a404d90a72e7c0, [p1, p2]) }
        static func addBotSuccessMember(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AddBot.Success.Member", hash: 0xd744af67cd2477c6, [p1, p2]) }
        static var addBotTitle: String { Localization.translate(key: "Channel.AddBot.Title", hash: 0x893df8dd6f5a8267) }
        static var addUserKickedError: String { Localization.translate(key: "Channel.AddUserKickedError", hash: 0x39448f4f1aa9ac3c) }
        static var adminAdminAccess: String { Localization.translate(key: "Channel.Admin.AdminAccess", hash: 0xda26ee9cb2396bab) }
        static var adminAdminRestricted: String { Localization.translate(key: "Channel.Admin.AdminRestricted", hash: 0x9e1ebe5c6190aad6) }
        static var adminApproveMembersEnable: String { Localization.translate(key: "Channel.Admin.ApproveMembersEnable", hash: 0xb4a879db5f92efb4) }
        static var adminApproveMembersHeader: String { Localization.translate(key: "Channel.Admin.ApproveMembersHeader", hash: 0xe7092d1608b88e77) }
        static func adminApproveMembersInfo(_ p1: String) -> String { Localization.translate(key: "Channel.Admin.ApproveMembersInfo", hash: 0x2fa3452846733d48, [p1]) }
        static var adminCantEdit: String { Localization.translate(key: "Channel.Admin.CantEdit", hash: 0x67bc9de7d56dabdc) }
        static var adminCantEditRights: String { Localization.translate(key: "Channel.Admin.CantEditRights", hash: 0xb8c9b71489ee1790) }
        static var adminDismiss: String { Localization.translate(key: "Channel.Admin.Dismiss", hash: 0xe26053bd96ad7d35) }
        static func adminLogAllowedNewMembersToSpeak(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.AllowedNewMembersToSpeak", hash: 0xf8441f331d6ca34b, [p1]) }
        static func adminLogAllowedReactionsUpdated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.AllowedReactionsUpdated", hash: 0x4bf45003dedc514c, [p1, p2]) }
        static func adminLogDeletedInviteLink(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.DeletedInviteLink", hash: 0x28a24876f51b8b00, [p1, p2]) }
        static func adminLogEditedInviteLink(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.EditedInviteLink", hash: 0x9118d16cd8821638, [p1, p2]) }
        static func adminLogEndedVoiceChat(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.EndedVoiceChat", hash: 0x500984f301c3dc62, [p1]) }
        static func adminLogJoinedViaInviteLink(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.JoinedViaInviteLink", hash: 0x1e2a8fb921f0ea2a, [p1, p2]) }
        static func adminLogJoinedViaInviteLinkViaFolder(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.JoinedViaInviteLink.ViaFolder", hash: 0x335010965cbda083, [p1, p2]) }
        static func adminLogJoinedViaRequest(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Channel.AdminLog.JoinedViaRequest", hash: 0x58299870c43700f3, [p1, p2, p3]) }
        static func adminLogMessageChangedAutoremoveTimeoutRemove(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.MessageChangedAutoremoveTimeoutRemove", hash: 0x2631d6b4b0d5b974, [p1]) }
        static func adminLogMessageChangedAutoremoveTimeoutSet(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.MessageChangedAutoremoveTimeoutSet", hash: 0xa49352b5ea877139, [p1, p2]) }
        static func adminLogMutedNewMembers(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.MutedNewMembers", hash: 0x190b4a03f9d2b3c3, [p1]) }
        static func adminLogMutedParticipant(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.MutedParticipant", hash: 0x2371c48e514ec319, [p1, p2]) }
        static func adminLogReactionsDisabled(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.ReactionsDisabled", hash: 0x9e93d4ce696703cb, [p1]) }
        static func adminLogReactionsEnabled(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.ReactionsEnabled", hash: 0x15e42ef872b7fd22, [p1]) }
        static func adminLogRevokedInviteLink(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.RevokedInviteLink", hash: 0x1441bda3f10ae93e, [p1, p2]) }
        static func adminLogStartedVoiceChat(_ p1: String) -> String { Localization.translate(key: "Channel.AdminLog.StartedVoiceChat", hash: 0x0b012b665220adcf, [p1]) }
        static func adminLogUnmutedMutedParticipant(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.AdminLog.UnmutedMutedParticipant", hash: 0x1232a9638d40cdf8, [p1, p2]) }
        static var adminProcessJoinRequests: String { Localization.translate(key: "Channel.Admin.ProcessJoinRequests", hash: 0x7944df885e69fb41) }
        static var adminProcessJoinRequestsInfo: String { Localization.translate(key: "Channel.Admin.ProcessJoinRequestsInfo", hash: 0x2596bab1dfe9858a) }
        static var adminRoleAdminDesc: String { Localization.translate(key: "Channel.Admin.Role.Admin.Desc", hash: 0x7181fb052280db57) }
        static var adminRoleHeader: String { Localization.translate(key: "Channel.Admin.Role.Header", hash: 0x4bc30ea26cad1825) }
        static var adminRoleOwnerDesc: String { Localization.translate(key: "Channel.Admin.Role.Owner.Desc", hash: 0x81c7fada5b580fde) }
        static var adminRolePlaceholderAdmin: String { Localization.translate(key: "Channel.Admin.Role.Placeholder.Admin", hash: 0x6fc6120491eab284) }
        static var adminRolePlaceholderOwner: String { Localization.translate(key: "Channel.Admin.Role.Placeholder.Owner", hash: 0xced33ad687118849) }
        static var adminTransferOwnershipChannel: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Channel", hash: 0x4e42ac11d6653585) }
        static func adminTransferOwnershipConfirmChannelText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Channel.Text", hash: 0x63e1ee15c8dab914, [p1, p2]) }
        static var adminTransferOwnershipConfirmChannelTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Channel.Title", hash: 0x7b7cb3e9430fa51f) }
        static func adminTransferOwnershipConfirmGroupText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Group.Text", hash: 0x1f0ae3040e0abfd6, [p1, p2]) }
        static var adminTransferOwnershipConfirmGroupTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Group.Title", hash: 0x68ebad8bb4be1a0d) }
        static var adminTransferOwnershipConfirmOK: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.OK", hash: 0x367fa2b755421e1a) }
        static var adminTransferOwnershipGroup: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Group", hash: 0xca9d413b069062fe) }
        static var adminTransferOwnershipPasswordDesc: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Password.Desc", hash: 0xf5226eba6bdbea37) }
        static var adminTransferOwnershipPasswordTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Password.Title", hash: 0x9a17dc34fcee17ca) }
        static var adminWhatCanAdminDo: String { Localization.translate(key: "Channel.Admin.WhatCanAdminDo", hash: 0x4fbac362c3976e73) }
        static var adminsAddAdminError: String { Localization.translate(key: "Channel.Admins.AddAdminError", hash: 0xb5f7bc16682bc2fa) }
        static var adminsPromoteUnmemberAdminError: String { Localization.translate(key: "Channel.Admins.Promote.UnmemberAdminError", hash: 0x8d26536044a9357a) }
        static func adminsPromotedBy(_ p1: String) -> String { Localization.translate(key: "Channel.Admins.PromotedBy", hash: 0x14ea977962255774, [p1]) }
        static var botDoesntSupportGroups: String { Localization.translate(key: "Channel.BotDoesntSupportGroups", hash: 0x910ecdf6464531b8) }
        static var editAdminDeleteStories: String { Localization.translate(key: "Channel.EditAdmin.DeleteStories", hash: 0xedbf2c7918dc1b50) }
        static var editAdminEditStories: String { Localization.translate(key: "Channel.EditAdmin.EditStories", hash: 0x14cf86e2f7138cff) }
        static var editAdminManageCalls: String { Localization.translate(key: "Channel.EditAdmin.ManageCalls", hash: 0xeaae5af70754d622) }
        static var editAdminManageTopics: String { Localization.translate(key: "Channel.EditAdmin.ManageTopics", hash: 0x9e40c23542eeead0) }
        static var editAdminPermissionAddNewAdmins: String { Localization.translate(key: "Channel.EditAdmin.Permission.AddNewAdmins", hash: 0x4598fa26e36ce59e) }
        static var editAdminPermissionAnonymous: String { Localization.translate(key: "Channel.EditAdmin.PermissionAnonymous", hash: 0xe1bed7eae28fc37e) }
        static var editAdminPermissionBanUsers: String { Localization.translate(key: "Channel.EditAdmin.Permission.BanUsers", hash: 0xf9840351502d129e) }
        static var editAdminPermissionChangeInfo: String { Localization.translate(key: "Channel.EditAdmin.Permission.ChangeInfo", hash: 0xfe37450d82896a88) }
        static var editAdminPermissionDeleteMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.DeleteMessages", hash: 0x34a67205f3e55b54) }
        static var editAdminPermissionEditMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.EditMessages", hash: 0x58d39214f01fd3c9) }
        static var editAdminPermissionInviteMembers: String { Localization.translate(key: "Channel.EditAdmin.PermissionInviteMembers", hash: 0xca85d36236a0f347) }
        static var editAdminPermissionInviteSubscribers: String { Localization.translate(key: "Channel.EditAdmin.PermissionInviteSubscribers", hash: 0x8aaf796b002e07e7) }
        static var editAdminPermissionInviteViaLink: String { Localization.translate(key: "Channel.EditAdmin.PermissionInviteViaLink", hash: 0x62d6f3763bba785d) }
        static var editAdminPermissionManageDirect: String { Localization.translate(key: "Channel.EditAdmin.Permission.ManageDirect", hash: 0x99ea5c516e4a5807) }
        static var editAdminPermissionManageMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.ManageMessages", hash: 0xe2a36a2030d21826) }
        static var editAdminPermissionManageStories: String { Localization.translate(key: "Channel.EditAdmin.Permission.ManageStories", hash: 0x74783bc21916596e) }
        static var editAdminPermissionManageWelcomeMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.ManageWelcomeMessages", hash: 0xc6bd786e8fc02e21) }
        static var editAdminPermissionPinMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.PinMessages", hash: 0x0065324b0e899d57) }
        static var editAdminPermissionPostMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.PostMessages", hash: 0x35d153670f572a76) }
        static var editAdminPermissionSendWelcomeMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendWelcomeMessages", hash: 0x3cf86bcd7434f2b3) }
        static var editAdminPostStories: String { Localization.translate(key: "Channel.EditAdmin.PostStories", hash: 0xb70040ae2d21f241) }
        static var errorAddBlocked: String { Localization.translate(key: "Channel.ErrorAddBlocked", hash: 0x469ebd65dc8836bd) }
        static var errorAddTooMuch: String { Localization.translate(key: "Channel.ErrorAddTooMuch", hash: 0x0a7dfa39acfdd5cf) }
        static var eventFilterAdminsHeader: String { Localization.translate(key: "Channel.EventFilter.AdminsHeader", hash: 0x069dc92895aaff3b) }
        static var eventFilterEventsHeader: String { Localization.translate(key: "Channel.EventFilter.EventsHeader", hash: 0x1ae5be28cfd6c6d1) }
        static var eventFilterFilters: String { Localization.translate(key: "Channel.EventFilter.Filters", hash: 0xf22432956bc824f4) }
        static var eventLogAlertHeader: String { Localization.translate(key: "Channel.EventLog.Alert.Header", hash: 0x0c66f10891fd9ac7) }
        static var eventLogAlertInfo: String { Localization.translate(key: "Channel.EventLog.Alert.Info", hash: 0x9e8e6795cef82c07) }
        static var eventLogEmptyText: String { Localization.translate(key: "Channel.EventLog.EmptyText", hash: 0xb65eb3c38f3f9705) }
        static func eventLogMessageChangedBackgroundEmojiSetNew(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedBackgroundEmojiSet.New", hash: 0xffafde43aca0a46d, [p1]) }
        static func eventLogMessageChangedLinkedChannel(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedLinkedChannel", hash: 0x5f9b0eab7645f30d, [p1, p2]) }
        static func eventLogMessageChangedLinkedGroup(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedLinkedGroup", hash: 0x12f15b93da8896d8, [p1, p2]) }
        static func eventLogMessageChangedNameAndBackground(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedNameAndBackground", hash: 0x50aeab78c97e4ebe, [p1]) }
        static func eventLogMessageChangedNameColorSetNew(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedNameColorSet.New", hash: 0xa284fcf1488897ad, [p1]) }
        static func eventLogMessageChangedUnlinkedChannel(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedUnlinkedChannel", hash: 0xfe1883650c0e437c, [p1, p2]) }
        static func eventLogMessageChangedUnlinkedGroup(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedUnlinkedGroup", hash: 0xf0746e63f34089ca, [p1]) }
        static func eventLogMessageChangedWallpaper(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageChangedWallpaper", hash: 0x44759a3416fc9fa9, [p1]) }
        static func eventLogMessageRankName(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.MessageRankName", hash: 0xe4446ec2921a933d, [p1, p2]) }
        static func eventLogMessageToggleNoForwardsOff(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageToggleNoForwardsOff", hash: 0xaf850d45df1e80ee, [p1]) }
        static func eventLogMessageToggleNoForwardsOn(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.MessageToggleNoForwardsOn", hash: 0xe64d88f29f20d6c7, [p1]) }
        static func eventLogMessageTransferedName1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.MessageTransferedName1", hash: 0x20f42398e29a7ec7, [p1, p2]) }
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
        static func eventLogServiceAboutRemoved(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.AboutRemoved", hash: 0x170ae423209c74c4, [p1]) }
        static func eventLogServiceAboutUpdated(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.AboutUpdated", hash: 0x84cc1239e6b63040, [p1]) }
        static func eventLogServiceAntispamDisabled(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.AntispamDisabled", hash: 0xf55a6af32e54fcbe, [p1]) }
        static func eventLogServiceAntispamEnabled(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.AntispamEnabled", hash: 0x5b4383cbfbb4fd46, [p1]) }
        static func eventLogServiceDisableSignatures(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.DisableSignatures", hash: 0x63d1b654bb6abb9f, [p1]) }
        static func eventLogServiceDisabledSlowMode(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.DisabledSlowMode", hash: 0x6e8acdd091be3b77, [p1]) }
        static func eventLogServiceDisabledTopics(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.DisabledTopics", hash: 0x931ebb944b4b6da7, [p1]) }
        static func eventLogServiceEnableSignatures(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.EnableSignatures", hash: 0x03b6c64a862083be, [p1]) }
        static func eventLogServiceEnabledTopics(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.EnabledTopics", hash: 0x349a3736418db4a6, [p1]) }
        static func eventLogServiceLinkRemoved(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.LinkRemoved", hash: 0xe1edd235901b8b03, [p1]) }
        static func eventLogServiceLinkUpdated(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.LinkUpdated", hash: 0x53a42cfbe3cae975, [p1]) }
        static func eventLogServiceMessageGroupPreHistoryHidden(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.MessageGroupPreHistoryHidden", hash: 0x136918ba55211e04, [p1]) }
        static func eventLogServiceMessageGroupPreHistoryVisible(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.MessageGroupPreHistoryVisible", hash: 0x4764370f5129f8c1, [p1]) }
        static var eventLogServiceMinusTitle: String { Localization.translate(key: "Channel.EventLog.Service.MinusTitle", hash: 0x8f0db2e9996eb6b6) }
        static func eventLogServicePhotoRemoved(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.PhotoRemoved", hash: 0x8deab49d0dd412a6, [p1]) }
        static func eventLogServicePhotoUpdated(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.PhotoUpdated", hash: 0xc8ba2ae9aecf9a85, [p1]) }
        static func eventLogServicePlusTitle(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.PlusTitle", hash: 0x2b7a9daf1f10cc00, [p1]) }
        static func eventLogServiceSetSlowMode1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.Service.SetSlowMode1", hash: 0xbf6d45e8abea6b4d, [p1, p2]) }
        static func eventLogServiceTitleUpdated(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.TitleUpdated", hash: 0x746ea1c3ce63992d, [p1]) }
        static func eventLogServiceTopicCreated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.Service.TopicCreated", hash: 0x9078ef3f776390f4, [p1, p2]) }
        static func eventLogServiceTopicEdited(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.EventLog.Service.TopicEdited", hash: 0x11680553fec1ce56, [p1, p2]) }
        static func eventLogServiceUpdateJoin(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.UpdateJoin", hash: 0xfa6ba0860cc61af3, [p1]) }
        static func eventLogServiceUpdateLeft(_ p1: String) -> String { Localization.translate(key: "Channel.EventLog.Service.UpdateLeft", hash: 0xf4cee2fc5c9763cd, [p1]) }
        static var tooMuchBots: String { Localization.translate(key: "Channel.TooMuchBots", hash: 0x1ae6abf81aacb26d) }
        static var transferOwnerErrorAdminsTooMuch: String { Localization.translate(key: "Channel.TransferOwner.ErrorAdminsTooMuch", hash: 0xa482b89b76b7617a) }
        static var transferOwnerErrorEnable2FA: String { Localization.translate(key: "Channel.TransferOwner.Error.Enable2FA", hash: 0xd440bde38c2116e3) }
        static var transferOwnerErrorPrivacyRestricted: String { Localization.translate(key: "Channel.TransferOwner.ErrorPrivacyRestricted", hash: 0x62025cb57fb60093) }
        static var transferOwnerErrorPublicChannelsTooMuch: String { Localization.translate(key: "Channel.TransferOwner.ErrorPublicChannelsTooMuch", hash: 0xb4d5df2798185e16) }
        static var transferOwnerErrorText: String { Localization.translate(key: "Channel.TransferOwner.Error.Text", hash: 0xf438b17042280383) }
        static var transferOwnerErrorTitle: String { Localization.translate(key: "Channel.TransferOwner.Error.Title", hash: 0x057fab3476d27c90) }
    }

    enum channelAdmins {
        static var aggressiveAntiSpam: String { Localization.translate(key: "ChannelAdmins.AggressiveAntiSpam", hash: 0x269d2a81b96f0e81) }
        static var aggressiveAntiSpamInfo: String { Localization.translate(key: "ChannelAdmins.AggressiveAntiSpam.Info", hash: 0x2840df623af43e20) }
        static var recentActions: String { Localization.translate(key: "ChannelAdmins.RecentActions", hash: 0x694ebf6c787a8c7f) }
    }

    enum channelInfo {
        static var addUserLeftError: String { Localization.translate(key: "ChannelInfo.AddUserLeftError", hash: 0xf8fd91ec45485485) }
    }

    enum chat {
        static var adminBadge: String { Localization.translate(key: "Chat.AdminBadge", hash: 0xdc7b23bbb578b1d6) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var sensitiveContentConfirm: String { Localization.translate(key: "Chat.SensitiveContent.Confirm", hash: 0x1164ed2be26bc52f) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Ok", hash: 0x1394715fc7b34a15) }
        static func serviceVoiceChatFinished(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinished", hash: 0xfefedde035396779, [p1, p2]) }
        static func serviceVoiceChatFinishedYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinishedYou", hash: 0xe80dc4ae78f3438f, [p1]) }
    }

    enum eventLog {
        static func serviceAddedMedia(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.AddedMedia", hash: 0xc454097886fcc8a5, [p1]) }
        static func serviceAnd(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.And", hash: 0x1543913ebe0f895d, [p1, p2]) }
        static func serviceBanned1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.Banned1", hash: 0x03cf2eca399bfa4a, [p1, p2]) }
        static var serviceChangedDefaultsRights: String { Localization.translate(key: "EventLog.Service.ChangedDefaultsRights", hash: 0xd3912e1214aef87e) }
        static func serviceChangedStickerSet(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.ChangedStickerSet", hash: 0x42ccfb829b4cccbf, [p1]) }
        static func serviceDeletedMessage(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.DeletedMessage", hash: 0xfd490f86f4d04c7e, [p1]) }
        static func serviceDeletedMessageMultipleHide(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "EventLog.Service.DeletedMessageMultiple.Hide_other", pluralHashes: .init(zeroHolder: 0xa090496635977263, zero: 0xccf06fd88496feb7, one: 0xb0d16d7f76dcf202, two: 0x778fd0b0c238f3c8, few: 0xa6b1dbaab0cb0ad2, many: 0x4313aa09ac0c0e06, other: 0xe3362c9fa37e3db2), [p1, p2, p3]) }
        static func serviceDeletedMessageMultipleShow(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "EventLog.Service.DeletedMessageMultiple.Show_other", pluralHashes: .init(zeroHolder: 0x0964c2fe107accef, zero: 0xc778c0b42268ac54, one: 0x61364e30ce3dfb57, two: 0x0a3067c7cd32d913, few: 0xa99ba715700ec972, many: 0x734ead38f9366719, other: 0x37b5c646ef01897b), [p1, p2, p3]) }
        static func serviceDemoted1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.Demoted1", hash: 0x38ab9094cb39b7a1, [p1, p2]) }
        static func serviceDemotedChanged1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.Demoted.Changed1", hash: 0xf35c9f2edf62f9d7, [p1, p2]) }
        static func serviceDemotedChangedUntil1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "EventLog.Service.Demoted.Changed.Until1", hash: 0x9f05a751b3f78995, [p1, p2, p3]) }
        static func serviceDemotedUntil1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "EventLog.Service.Demoted.Until1", hash: 0x22d1b909c17363aa, [p1, p2, p3]) }
        static func serviceEditedCaption(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.EditedCaption", hash: 0x78a5a768abd551bc, [p1]) }
        static func serviceEditedMedia(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.EditedMedia", hash: 0x00fcd5b8478378d7, [p1]) }
        static func serviceEditedMessage(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.EditedMessage", hash: 0x3cb42ef432e68d50, [p1]) }
        static func servicePostMessage(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.PostMessage", hash: 0xf7c2697c61de3de9, [p1]) }
        static var servicePreviousDesc: String { Localization.translate(key: "EventLog.Service.PreviousDesc", hash: 0xea08f5f64c1470f4) }
        static var servicePreviousLink: String { Localization.translate(key: "EventLog.Service.PreviousLink", hash: 0xf88592e8caaac458) }
        static var servicePreviousTitle: String { Localization.translate(key: "EventLog.Service.PreviousTitle", hash: 0x6afd9c5ba1791e04) }
        static func servicePromoted1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.Promoted1", hash: 0xd18bec98107d3e45, [p1, p2]) }
        static func servicePromotedChanged1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EventLog.Service.Promoted.Changed1", hash: 0x37b7557268eb494c, [p1, p2]) }
        static func serviceRemovePinned(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.RemovePinned", hash: 0xadb353d2a5e642c4, [p1]) }
        static func serviceRemovedStickerSet(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.RemovedStickerSet", hash: 0xad69759fc491dafb, [p1]) }
        static func serviceShowMore(_ p1: Int) -> String { Localization.translate(key: "EventLog.Service.ShowMore_other", pluralHashes: .init(zeroHolder: 0x908fe68dd30b4262, zero: 0xdf85e88bd22f5a31, one: 0xc389d2a675741a0a, two: 0x3eed4461a9f5bf2b, few: 0xfe3c7c6008876120, many: 0x61b59cad9351de28, other: 0x245df14f34d97c23), [p1]) }
        static func serviceUpdatePinned(_ p1: String) -> String { Localization.translate(key: "EventLog.Service.UpdatePinned", hash: 0xdaf8d89cbb48fb57, [p1]) }
    }

    enum group {
        static var editAdminPermissionChangeInfo: String { Localization.translate(key: "Group.EditAdmin.Permission.ChangeInfo", hash: 0xe1447a573a25d847) }
        static var errorAddBlocked: String { Localization.translate(key: "Group.ErrorAddBlocked", hash: 0xac8dcf5495447861) }
        static var eventLogEmptyText: String { Localization.translate(key: "Group.EventLog.EmptyText", hash: 0xa2c1fe157289397d) }
        static func eventLogServiceAboutRemoved(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.AboutRemoved", hash: 0x7895d709aeea64cf, [p1]) }
        static func eventLogServiceAboutUpdated(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.AboutUpdated", hash: 0xec1d28c37ada3385, [p1]) }
        static func eventLogServiceDisableInvites(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.DisableInvites", hash: 0x432b8685f825afc7, [p1]) }
        static func eventLogServiceEnableInvites(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.EnableInvites", hash: 0x4d26b569c12df003, [p1]) }
        static func eventLogServiceLinkRemoved(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.LinkRemoved", hash: 0xb38a21bfa2c58109, [p1]) }
        static func eventLogServiceLinkUpdated(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.LinkUpdated", hash: 0x70b9a7c3a0b86e47, [p1]) }
        static func eventLogServicePhotoRemoved(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.PhotoRemoved", hash: 0x4797bfd4f3f4dfff, [p1]) }
        static func eventLogServicePhotoUpdated(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.PhotoUpdated", hash: 0x0a39056862cfc9b2, [p1]) }
        static func eventLogServiceTitleUpdated(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.TitleUpdated", hash: 0x7f980182620a64cc, [p1]) }
        static func eventLogServiceUpdateJoin(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.UpdateJoin", hash: 0x74908f53053e5818, [p1]) }
        static func eventLogServiceUpdateLeft(_ p1: String) -> String { Localization.translate(key: "Group.EventLog.Service.UpdateLeft", hash: 0xb8edb15bfe4f4f62, [p1]) }
        static var ownershipTransferErrorLocatedGroupsTooMuch: String { Localization.translate(key: "Group.OwnershipTransfer.ErrorLocatedGroupsTooMuch", hash: 0xefb67897fc89a93c) }
        static var transferOwnerErrorAdminsTooMuch: String { Localization.translate(key: "Group.TransferOwner.ErrorAdminsTooMuch", hash: 0xaad56f7f74fe3b91) }
        static var transferOwnerErrorPrivacyRestricted: String { Localization.translate(key: "Group.TransferOwner.ErrorPrivacyRestricted", hash: 0x4a66db1b66dda5d1) }
    }

    enum groupInfo {
        static var addUserLeftError: String { Localization.translate(key: "GroupInfo.AddUserLeftError", hash: 0xa1a14f720db9ba81) }
    }

    enum invite {
        static var channelsTooMuch: String { Localization.translate(key: "Invite.ChannelsTooMuch", hash: 0x87047723ba8eb0f1) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum peerInfo {
        static var showAuthorProfiles: String { Localization.translate(key: "PeerInfo.ShowAuthorProfiles", hash: 0xaabf4eb949da856b) }
        static var signMessages: String { Localization.translate(key: "PeerInfo.SignMessages", hash: 0xd07dffe5c1ae3cda) }
        static var signMessagesAndShowAuthorDesc: String { Localization.translate(key: "PeerInfo.SignMessagesAndShowAuthor.Desc", hash: 0x854b189859d6d899) }
        static var signMessagesDesc: String { Localization.translate(key: "PeerInfo.SignMessages.Desc", hash: 0x7a696ea0cab00fb3) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum telegram {
        static var channelAdminsViewController: String { Localization.translate(key: "Telegram.ChannelAdminsViewController", hash: 0x71ed7ff854cdb6aa) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonInfo: String { Localization.translate(key: "VoiceOver.Common.Info", hash: 0xa0a7947335b909fa) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
    }
}
