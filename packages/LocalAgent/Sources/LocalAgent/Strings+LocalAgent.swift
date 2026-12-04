import Foundation
import Localization

enum L {
    enum account {
        static var actionsAnd: String { Localization.translate(key: "Account.Actions.And", hash: 0x34ef36d81404bd2a) }
        static func actionsBio(_ p1: String) -> String { Localization.translate(key: "Account.Actions.Bio", hash: 0x6d6a96c40453a18c, [p1]) }
        static var actionsBioRejected: String { Localization.translate(key: "Account.Actions.BioRejected", hash: 0x7cd5a71360d925b7) }
        static func actionsBirthday(_ p1: String) -> String { Localization.translate(key: "Account.Actions.Birthday", hash: 0xa592f44953522ab6, [p1]) }
        static var actionsBirthdayRejected: String { Localization.translate(key: "Account.Actions.BirthdayRejected", hash: 0x6b5ef3b907b0b3f2) }
        static var actionsBirthdayRemovalRejected: String { Localization.translate(key: "Account.Actions.BirthdayRemovalRejected", hash: 0x8681349dafc2143f) }
        static var actionsBirthdayRemoved: String { Localization.translate(key: "Account.Actions.BirthdayRemoved", hash: 0xdad8e4c21475c8f5) }
        static var actionsChange: String { Localization.translate(key: "Account.Actions.Change", hash: 0x2397edff9ae33e8b) }
        static var actionsChangeNotifications: String { Localization.translate(key: "Account.Actions.ChangeNotifications", hash: 0x41c29f856a630b5f) }
        static var actionsChangePhoto: String { Localization.translate(key: "Account.Actions.ChangePhoto", hash: 0x0f5587501195092b) }
        static var actionsChangePrivacy: String { Localization.translate(key: "Account.Actions.ChangePrivacy", hash: 0xdea4b2b33c0f0d01) }
        static func actionsChangePrivacyAudience(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.ChangePrivacyAudience", hash: 0xd8ac3d7bf881add7, [p1, p2]) }
        static func actionsChangeProfile(_ p1: String) -> String { Localization.translate(key: "Account.Actions.ChangeProfile", hash: 0x074f8cb2b160b9e4, [p1]) }
        static var actionsCheckGiftCode: String { Localization.translate(key: "Account.Actions.CheckGiftCode", hash: 0x15e88e60905463ee) }
        static func actionsContactAlerts(_ p1: String) -> String { Localization.translate(key: "Account.Actions.ContactAlerts", hash: 0x18f89311f3f33484, [p1]) }
        static var actionsCountMessages: String { Localization.translate(key: "Account.Actions.CountMessages", hash: 0x0bb67daf5937b031) }
        static func actionsCountMessagesInChat(_ p1: String) -> String { Localization.translate(key: "Account.Actions.CountMessagesInChat", hash: 0x68fef978bbf40ef6, [p1]) }
        static func actionsCountMessagesWithUser(_ p1: String) -> String { Localization.translate(key: "Account.Actions.CountMessagesWithUser", hash: 0x6cdc33476746fdf2, [p1]) }
        static var actionsEditProfile: String { Localization.translate(key: "Account.Actions.EditProfile", hash: 0xe5dc8f9ab3a1f84b) }
        static func actionsExportStarsOwnText(_ p1: String) -> String { Localization.translate(key: "Account.Actions.ExportStarsOwnText", hash: 0xfc52d927a4e45eea, [p1]) }
        static func actionsExportStarsText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.ExportStarsText", hash: 0xf9078a950fb7b0b5, [p1, p2]) }
        static var actionsExportStarsTitle: String { Localization.translate(key: "Account.Actions.ExportStarsTitle", hash: 0x1fa993f9c2d5e624) }
        static func actionsExportTonOwnText(_ p1: String) -> String { Localization.translate(key: "Account.Actions.ExportTonOwnText", hash: 0xd8ec3e850d613f79, [p1]) }
        static func actionsExportTonText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.ExportTonText", hash: 0x98207afd8657bfc1, [p1, p2]) }
        static var actionsExportTonTitle: String { Localization.translate(key: "Account.Actions.ExportTonTitle", hash: 0xbbfd775049f2db3f) }
        static func actionsFirstName(_ p1: String) -> String { Localization.translate(key: "Account.Actions.FirstName", hash: 0xbbd37320b56b3a80, [p1]) }
        static var actionsHide: String { Localization.translate(key: "Account.Actions.Hide", hash: 0xef1cbd8bd31459df) }
        static func actionsLastName(_ p1: String) -> String { Localization.translate(key: "Account.Actions.LastName", hash: 0x3349aa2cdcb35b9f, [p1]) }
        static func actionsLookUpOnFragment(_ p1: String) -> String { Localization.translate(key: "Account.Actions.LookUpOnFragment", hash: 0x5155a01ef4b3f2ca, [p1]) }
        static func actionsNotificationChanges(_ p1: String) -> String { Localization.translate(key: "Account.Actions.NotificationChanges", hash: 0x7c544f9f0f6ee672, [p1]) }
        static func actionsNotifications(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.Notifications", hash: 0x545e750b228fb79e, [p1, p2]) }
        static var actionsNotificationsLoadFailed: String { Localization.translate(key: "Account.Actions.NotificationsLoadFailed", hash: 0x40b648ff8fe4a688) }
        static var actionsPhotoRejected: String { Localization.translate(key: "Account.Actions.PhotoRejected", hash: 0x7ea425885ccbe93f) }
        static func actionsPreviews(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.Previews", hash: 0x761edcefbfe45b4b, [p1, p2]) }
        static var actionsPrivacySaveFailed: String { Localization.translate(key: "Account.Actions.PrivacySaveFailed", hash: 0x3d3bf72e3dcc2d06) }
        static var actionsPrivacySettingsLoadFailed: String { Localization.translate(key: "Account.Actions.PrivacySettingsLoadFailed", hash: 0x13e1f15caa9263cc) }
        static var actionsPrivacySettingsLoadRetry: String { Localization.translate(key: "Account.Actions.PrivacySettingsLoadRetry", hash: 0x9bfbe697af32fd43) }
        static var actionsProfileLoadFailed: String { Localization.translate(key: "Account.Actions.ProfileLoadFailed", hash: 0x015feda772adb1e2) }
        static var actionsSave: String { Localization.translate(key: "Account.Actions.Save", hash: 0xafd6ba9a68e29c4a) }
        static func actionsSeeAccountInfo(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeeAccountInfo", hash: 0x80791c9b1d194033, [p1]) }
        static func actionsSeeAudienceStats(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeeAudienceStats", hash: 0x0bd3dca3e11633e6, [p1]) }
        static var actionsSeeDevices: String { Localization.translate(key: "Account.Actions.SeeDevices", hash: 0xd0ca5ebf1aa59f52) }
        static func actionsSeeGiveaway(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeeGiveaway", hash: 0xad3c61906e6ad6f8, [p1]) }
        static func actionsSeeMembership(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.SeeMembership", hash: 0x7ddacbb9b9790739, [p1, p2]) }
        static var actionsSeeNotifications: String { Localization.translate(key: "Account.Actions.SeeNotifications", hash: 0x6200be81322e53d8) }
        static func actionsSeePostShares(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeePostShares", hash: 0x1658f79c50d10672, [p1]) }
        static func actionsSeePostSigner(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeePostSigner", hash: 0x1b5190f75f2f0870, [p1]) }
        static var actionsSeePrivacy: String { Localization.translate(key: "Account.Actions.SeePrivacy", hash: 0x33ad29817262b4de) }
        static var actionsSeeProfile: String { Localization.translate(key: "Account.Actions.SeeProfile", hash: 0x78d38376c1489ca0) }
        static var actionsSeeSecuritySummary: String { Localization.translate(key: "Account.Actions.SeeSecuritySummary", hash: 0x229e5ce1b7c8ea6e) }
        static var actionsSeeStarsBalance: String { Localization.translate(key: "Account.Actions.SeeStarsBalance", hash: 0xffc989fa99a1daf9) }
        static var actionsSeeStarsTransactions: String { Localization.translate(key: "Account.Actions.SeeStarsTransactions", hash: 0x26ed3a783efbdf40) }
        static func actionsSeeStarsTransactionsOf(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeeStarsTransactionsOf", hash: 0xdadd3c2ec1449630, [p1]) }
        static func actionsSeeStoryShares(_ p1: String) -> String { Localization.translate(key: "Account.Actions.SeeStoryShares", hash: 0x5c2dd4d4a4f65d0e, [p1]) }
        static var actionsSessionsLoadFailed: String { Localization.translate(key: "Account.Actions.SessionsLoadFailed", hash: 0x08a4e0c1dcba7b22) }
        static func actionsSetPhoto(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Account.Actions.SetPhoto", hash: 0xecedcaf934a8abd0, [p1, p2]) }
        static var actionsShow: String { Localization.translate(key: "Account.Actions.Show", hash: 0xc0c2f00bb7c47130) }
        static var actionsStarsBalanceLoadFailed: String { Localization.translate(key: "Account.Actions.StarsBalanceLoadFailed", hash: 0x85dc9964431ed7b6) }
        static var actionsStarsHistoryLoadFailed: String { Localization.translate(key: "Account.Actions.StarsHistoryLoadFailed", hash: 0x1c794309592eeb73) }
        static var actionsTurnOff: String { Localization.translate(key: "Account.Actions.TurnOff", hash: 0x9238ac2ea726c251) }
        static var actionsTurnOn: String { Localization.translate(key: "Account.Actions.TurnOn", hash: 0x12e6a845426700a7) }
        static var actionsUnknownPrivacySetting: String { Localization.translate(key: "Account.Actions.UnknownPrivacySetting", hash: 0x9252d89b9d31b4c7) }
        static var actionsYourContacts: String { Localization.translate(key: "Account.Actions.YourContacts", hash: 0xcb744fc2dcc249e8) }
    }

    enum admin {
        static var actionsAdminRightsRequired: String { Localization.translate(key: "Admin.Actions.AdminRightsRequired", hash: 0x89f2d6b4378c7ce4) }
        static var actionsChange: String { Localization.translate(key: "Admin.Actions.Change", hash: 0xa109eba97639f1ab) }
        static var actionsChangeSettings: String { Localization.translate(key: "Admin.Actions.ChangeSettings", hash: 0xede9b3e7dcdc70e7) }
        static var actionsHistoryHidden: String { Localization.translate(key: "Admin.Actions.HistoryHidden", hash: 0x1fa1f0c7b185ebad) }
        static var actionsHistoryVisibilityChangeFailed: String { Localization.translate(key: "Admin.Actions.HistoryVisibilityChangeFailed", hash: 0x367b6a3f84bc7922) }
        static var actionsHistoryVisible: String { Localization.translate(key: "Admin.Actions.HistoryVisible", hash: 0x95e2e8aa458096ee) }
        static var actionsPostSignaturesChangeFailed: String { Localization.translate(key: "Admin.Actions.PostSignaturesChangeFailed", hash: 0x5991b93fe504bfa0) }
        static var actionsPostsSigned: String { Localization.translate(key: "Admin.Actions.PostsSigned", hash: 0x497af102a808d66e) }
        static var actionsPostsUnsigned: String { Localization.translate(key: "Admin.Actions.PostsUnsigned", hash: 0x9ad05f16bab155ce) }
        static func actionsRecentActionsLoadFailed(_ p1: String) -> String { Localization.translate(key: "Admin.Actions.RecentActionsLoadFailed", hash: 0x48c1da832ae5ae20, [p1]) }
        static func actionsSettingsChanges(_ p1: String) -> String { Localization.translate(key: "Admin.Actions.SettingsChanges", hash: 0x31487e413d0e66f5, [p1]) }
    }

    enum affiliate {
        static var actionsChatUnavailable: String { Localization.translate(key: "Affiliate.Actions.ChatUnavailable", hash: 0xf999c7bb9f4c43b2) }
        static var actionsJoin: String { Localization.translate(key: "Affiliate.Actions.Join", hash: 0x59cfda4efbd36893) }
        static func actionsJoinConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Affiliate.Actions.JoinConfirmation", hash: 0x2f5a1b1f79651e83, [p1, p2]) }
        static var actionsJoinProgram: String { Localization.translate(key: "Affiliate.Actions.JoinProgram", hash: 0xc88cca685206d3de) }
        static var actionsJoinedProgramsNote: String { Localization.translate(key: "Affiliate.Actions.JoinedProgramsNote", hash: 0xe87901d9218184b3) }
        static var actionsLeave: String { Localization.translate(key: "Affiliate.Actions.Leave", hash: 0x33ced79156a1f19f) }
        static func actionsLeaveConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Affiliate.Actions.LeaveConfirmation", hash: 0x14eeffa204870454, [p1, p2]) }
        static var actionsLeaveProgram: String { Localization.translate(key: "Affiliate.Actions.LeaveProgram", hash: 0xf6d5f6c92a8bc57f) }
        static var actionsLinkMissing: String { Localization.translate(key: "Affiliate.Actions.LinkMissing", hash: 0xa0b6ef0fc2b097c5) }
        static var actionsNoProgramsNote: String { Localization.translate(key: "Affiliate.Actions.NoProgramsNote", hash: 0xe9f2a51c4f61d14b) }
        static func actionsProgramUnavailable(_ p1: String) -> String { Localization.translate(key: "Affiliate.Actions.ProgramUnavailable", hash: 0xd91f1699e8fd2586, [p1]) }
        static var actionsProgramsLoadFailed: String { Localization.translate(key: "Affiliate.Actions.ProgramsLoadFailed", hash: 0x7433ffa72354d490) }
        static var actionsRemovalPending: String { Localization.translate(key: "Affiliate.Actions.RemovalPending", hash: 0x461e0d17d6110539) }
        static var actionsRequestTimedOut: String { Localization.translate(key: "Affiliate.Actions.RequestTimedOut", hash: 0x370162d1a7650a1a) }
        static func actionsSeeJoined(_ p1: String) -> String { Localization.translate(key: "Affiliate.Actions.SeeJoined", hash: 0x61cee0434bde5647, [p1]) }
        static func actionsSeeSuggested(_ p1: String) -> String { Localization.translate(key: "Affiliate.Actions.SeeSuggested", hash: 0x4598978e45d4cfa7, [p1]) }
        static var actionsSuggestedProgramsNote: String { Localization.translate(key: "Affiliate.Actions.SuggestedProgramsNote", hash: 0xa92f1ca7fa9ad8b9) }
    }

    enum aiAssistant {
        static var activityRunsDidNotFinish: String { Localization.translate(key: "AIAssistant.ActivityRuns.DidNotFinish", hash: 0x04336d3504e5743b) }
        static var activityRunsDone: String { Localization.translate(key: "AIAssistant.ActivityRuns.Done", hash: 0xc67fce0a5afe8137) }
        static var activityRunsStopped: String { Localization.translate(key: "AIAssistant.ActivityRuns.Stopped", hash: 0xb2e6d7b608a96536) }
        static var activityRunsWorkingNow: String { Localization.translate(key: "AIAssistant.ActivityRuns.WorkingNow", hash: 0x29110be86a4359e0) }
        static var chatContentsAssistant: String { Localization.translate(key: "AIAssistant.ChatContents.Assistant", hash: 0x2fde88a4a06a86b4) }
        static var conversationsGeneral: String { Localization.translate(key: "AIAssistant.Conversations.General", hash: 0x5da63d83bf1f27a6) }
        static var conversationsNewChat: String { Localization.translate(key: "AIAssistant.Conversations.NewChat", hash: 0xb8c702b731cd8745) }
        static var conversationsTemporaryChat: String { Localization.translate(key: "AIAssistant.Conversations.TemporaryChat", hash: 0xb637abf5c59e3ef2) }
        static var historyChecklist: String { Localization.translate(key: "AIAssistant.History.Checklist", hash: 0xb5ebb6e3cbc79107) }
        static func historyChecklistTitle(_ p1: String) -> String { Localization.translate(key: "AIAssistant.History.ChecklistTitle", hash: 0x6a7a107ee140b6fe, [p1]) }
        static var historyConversationCompacted: String { Localization.translate(key: "AIAssistant.History.ConversationCompacted", hash: 0x8b1951591a2b7f72) }
        static var historyDone: String { Localization.translate(key: "AIAssistant.History.Done", hash: 0xa5b23778f4d2e489) }
        static var historyLocation: String { Localization.translate(key: "AIAssistant.History.Location", hash: 0x4a4a63cc2caefca7) }
        static func historyMessageFrom(_ p1: String) -> String { Localization.translate(key: "AIAssistant.History.MessageFrom", hash: 0xd2cd7ee4b74129ed, [p1]) }
        static func historyMoreNames(_ p1: String, _ p2: String, _ p3: Int) -> String { Localization.translate(key: "AIAssistant.History.MoreNames_other", pluralHashes: .init(zeroHolder: 0x868a4112b6dffad3, zero: 0x50f7007ba33fa286, one: 0xb65c78049b05d674, two: 0x3e767e8bc7d369af, few: 0x6774eb5b658c2a20, many: 0xb96c3fdd7d50eaff, other: 0x96f18c30253be63f), [p1, p2, p3]) }
        static var historyPhoto: String { Localization.translate(key: "AIAssistant.History.Photo", hash: 0xb6ac20a269fc3b0c) }
        static func historyStepsCount(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.History.StepsCount_other", pluralHashes: .init(zeroHolder: 0x81e4656b348da22e, zero: 0x9839de6ad657ec43, one: 0xe580c5981c15890f, two: 0xdffa838398519b32, few: 0x25c0911359d98381, many: 0xf80675fcc86a3fa2, other: 0x5b82dd65a54e30f6), [p1]) }
        static var historyStopped: String { Localization.translate(key: "AIAssistant.History.Stopped", hash: 0xae6a25537b7ee869) }
        static var historyStoppedWithError: String { Localization.translate(key: "AIAssistant.History.StoppedWithError", hash: 0x0405ec8b03d82965) }
        static func historyThreeNames(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AIAssistant.History.ThreeNames", hash: 0x7f65074c6a59951c, [p1, p2, p3]) }
        static func historyTwoNames(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.History.TwoNames", hash: 0x1bdd5e9f342fae3c, [p1, p2]) }
        static var historyVideo: String { Localization.translate(key: "AIAssistant.History.Video", hash: 0xc34c8392e1866edf) }
        static var historyVoiceMessage: String { Localization.translate(key: "AIAssistant.History.VoiceMessage", hash: 0x001aa06c921b9d21) }
        static var historyWidget: String { Localization.translate(key: "AIAssistant.History.Widget", hash: 0x55f75b74ed235b45) }
        static var historyWorking: String { Localization.translate(key: "AIAssistant.History.Working", hash: 0x461510726b2f02f8) }
        static var pastedTextAccessibilityLabel: String { Localization.translate(key: "AIAssistant.PastedText.AccessibilityLabel", hash: 0x71a0c06908da76a6) }
        static func pastedTextCharactersCount(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.PastedText.CharactersCount_other", pluralHashes: .init(zeroHolder: 0xd08a8c1de857c9cc, zero: 0x3ae68eed4762be96, one: 0xab358229f9a65d49, two: 0x2523e50a5e005863, few: 0x848b392f922f23fc, many: 0x6d91fd8139ee7e1d, other: 0xb0139836b7cfae5f), [p1]) }
        static func pastedTextLinesCount(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.PastedText.LinesCount_other", pluralHashes: .init(zeroHolder: 0x40e1e339cdff12db, zero: 0xd67c4a9e1f1c3588, one: 0xc664668a516d1f74, two: 0x53941054c38fb538, few: 0x804111cea81e4c36, many: 0x654b540f6d53d178, other: 0x153e2eac05bfa1e6), [p1]) }
        static var pastedTextPasted: String { Localization.translate(key: "AIAssistant.PastedText.Pasted", hash: 0x717ebd5091507895) }
        static func pastedTextThousandsCharactersCount(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "AIAssistant.PastedText.ThousandsCharactersCount_other", pluralHashes: .init(zeroHolder: 0xf342b095e3bc6db3, zero: 0x87aeea254f671116, one: 0xc8c8495b6e3d3feb, two: 0x70433fc3e42c1151, few: 0xb752ec821b91728f, many: 0x7f5603734dd50e33, other: 0xb53815e699299a3d), [p1, p2]) }
        static var planChangePlanPrefix: String { Localization.translate(key: "AIAssistant.Plan.ChangePlanPrefix", hash: 0xe7ae1c38caeb02c7) }
        static var planDefaultTitle: String { Localization.translate(key: "AIAssistant.Plan.DefaultTitle", hash: 0x80e7e06f9daae9f2) }
        static var planExecutionRefusal: String { Localization.translate(key: "AIAssistant.Plan.ExecutionRefusal", hash: 0x84cdc499fe6b39d0) }
        static var protectedChatPlaceholder: String { Localization.translate(key: "AIAssistant.ProtectedChat.Placeholder", hash: 0x3b841de792969c56) }
        static var serviceChooseModel: String { Localization.translate(key: "AIAssistant.Service.ChooseModel", hash: 0x45b3eb989ab8cf8c) }
        static var serviceChooseModelStatus: String { Localization.translate(key: "AIAssistant.Service.ChooseModelStatus", hash: 0x33dedc9439f85256) }
        static var serviceConnecting: String { Localization.translate(key: "AIAssistant.Service.Connecting", hash: 0x4be04404e0fcdad2) }
        static var serviceConnectingStatus: String { Localization.translate(key: "AIAssistant.Service.ConnectingStatus", hash: 0x62bf27db24dcc858) }
        static var serviceInstallingPlugin: String { Localization.translate(key: "AIAssistant.Service.InstallingPlugin", hash: 0x7d03f16073b5c8ef) }
        static var serviceNotConnected: String { Localization.translate(key: "AIAssistant.Service.NotConnected", hash: 0x689dcb8d22ad657b) }
        static var serviceNotConnectedStatus: String { Localization.translate(key: "AIAssistant.Service.NotConnectedStatus", hash: 0xb2a21f90bb2fbe5b) }
        static var serviceNotRunning: String { Localization.translate(key: "AIAssistant.Service.NotRunning", hash: 0xea8e19500d5178db) }
        static var serviceOff: String { Localization.translate(key: "AIAssistant.Service.Off", hash: 0xad4d202e16b4e43e) }
        static var serviceOffline: String { Localization.translate(key: "AIAssistant.Service.Offline", hash: 0xcc25a7cb185e015f) }
        static var serviceOfflineStatus: String { Localization.translate(key: "AIAssistant.Service.OfflineStatus", hash: 0xd3184cc210faf389) }
        static var serviceOnline: String { Localization.translate(key: "AIAssistant.Service.Online", hash: 0x0df952995d6cb9fe) }
        static var serviceOnlineStatus: String { Localization.translate(key: "AIAssistant.Service.OnlineStatus", hash: 0x5b642c1f22d5c8ee) }
        static var serviceSettingUp: String { Localization.translate(key: "AIAssistant.Service.SettingUp", hash: 0xd46cfccbe51845c2) }
        static func serviceSettingUpDetail(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Service.SettingUpDetail", hash: 0x057c9004c89b4f06, [p1]) }
        static var serviceSignInAgain: String { Localization.translate(key: "AIAssistant.Service.SignInAgain", hash: 0x89ec8e16f75d86d7) }
        static var serviceSignInAgainStatus: String { Localization.translate(key: "AIAssistant.Service.SignInAgainStatus", hash: 0xa07e120ca09679c9) }
        static var serviceSomethingWentWrong: String { Localization.translate(key: "AIAssistant.Service.SomethingWentWrong", hash: 0x304743dbff9d6e30) }
        static var serviceStopped: String { Localization.translate(key: "AIAssistant.Service.Stopped", hash: 0x4b837c8a95c9515f) }
        static var serviceWaitingForApproval: String { Localization.translate(key: "AIAssistant.Service.WaitingForApproval", hash: 0x8140b5b9dcc02681) }
        static var setupStageAgentStopped: String { Localization.translate(key: "AIAssistant.SetupStage.AgentStopped", hash: 0xc4428dd608528a45) }
        static var setupStageAgentStoppedInfo: String { Localization.translate(key: "AIAssistant.SetupStage.AgentStoppedInfo", hash: 0x9b42b3f29e604d96) }
        static var setupStageApproveConnection: String { Localization.translate(key: "AIAssistant.SetupStage.ApproveConnection", hash: 0x30e2462e74ea8ced) }
        static var setupStageApproveConnectionInfo: String { Localization.translate(key: "AIAssistant.SetupStage.ApproveConnectionInfo", hash: 0x227b9a80b589f024) }
        static func setupStageCheckModelAddress(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.CheckModelAddress", hash: 0xaa775150875b8f12, [p1]) }
        static var setupStageChooseModel: String { Localization.translate(key: "AIAssistant.SetupStage.ChooseModel", hash: 0x857923ca5bf3800d) }
        static var setupStageChooseModelAction: String { Localization.translate(key: "AIAssistant.SetupStage.ChooseModelAction", hash: 0xd813ab0cfd462279) }
        static var setupStageChooseModelInfo: String { Localization.translate(key: "AIAssistant.SetupStage.ChooseModelInfo", hash: 0x9727efcbdb3ea02f) }
        static var setupStageConnect: String { Localization.translate(key: "AIAssistant.SetupStage.Connect", hash: 0x40231136865328fd) }
        static var setupStageConnectDictator: String { Localization.translate(key: "AIAssistant.SetupStage.ConnectDictator", hash: 0x35031604c1ad74e5) }
        static var setupStageConnectInfo: String { Localization.translate(key: "AIAssistant.SetupStage.ConnectInfo", hash: 0x2cefc1594875881a) }
        static var setupStageDetailProgress: String { Localization.translate(key: "AIAssistant.SetupStage.DetailProgress", hash: 0x2a6560fbb4f101f6) }
        static var setupStageFirstSetupInfo: String { Localization.translate(key: "AIAssistant.SetupStage.FirstSetupInfo", hash: 0xee68a00c7949d63f) }
        static func setupStageInstallingNamedPlugin(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.InstallingNamedPlugin", hash: 0xd0da98a987dcccf3, [p1]) }
        static var setupStageInstallingPlugin: String { Localization.translate(key: "AIAssistant.SetupStage.InstallingPlugin", hash: 0x2ca70103b2edb904) }
        static var setupStageInstallingPluginInfo: String { Localization.translate(key: "AIAssistant.SetupStage.InstallingPluginInfo", hash: 0x94a16b0a9b860519) }
        static func setupStageLoadModel(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.LoadModel", hash: 0x1e014918f9d6bbb8, [p1]) }
        static var setupStageLocalModel: String { Localization.translate(key: "AIAssistant.SetupStage.LocalModel", hash: 0xf5b707ab7950a7ca) }
        static func setupStageModelNotLoadedInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.ModelNotLoadedInfo", hash: 0x1397998ed3a79671, [p1]) }
        static func setupStageModelNotRunning(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.ModelNotRunning", hash: 0x2ab428af5b9ae08e, [p1]) }
        static func setupStageModelUnavailable(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.ModelUnavailable", hash: 0xa707d0ec97613006, [p1]) }
        static func setupStageNoModels(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.NoModels", hash: 0xd50b08d26bcfaf68, [p1]) }
        static var setupStageNotRunning: String { Localization.translate(key: "AIAssistant.SetupStage.NotRunning", hash: 0xf9c7bd8cd03814aa) }
        static var setupStageNotRunningInfo: String { Localization.translate(key: "AIAssistant.SetupStage.NotRunningInfo", hash: 0xedf9f893e236f1a0) }
        static var setupStageOpenDictator: String { Localization.translate(key: "AIAssistant.SetupStage.OpenDictator", hash: 0x8d538508fd8d2c55) }
        static var setupStageSetUp: String { Localization.translate(key: "AIAssistant.SetupStage.SetUp", hash: 0xb54dbf25f5642563) }
        static var setupStageSetUpComputer: String { Localization.translate(key: "AIAssistant.SetupStage.SetUpComputer", hash: 0x43b73ec15805f76c) }
        static var setupStageSetUpComputerInfo: String { Localization.translate(key: "AIAssistant.SetupStage.SetUpComputerInfo", hash: 0x1a04a79177babcb6) }
        static var setupStageSettingUpComputer: String { Localization.translate(key: "AIAssistant.SetupStage.SettingUpComputer", hash: 0xfecddab8b26effae) }
        static var setupStageSetupFailed: String { Localization.translate(key: "AIAssistant.SetupStage.SetupFailed", hash: 0x16ca5f6cca45537c) }
        static var setupStageSetupFailedInfo: String { Localization.translate(key: "AIAssistant.SetupStage.SetupFailedInfo", hash: 0xe51c5d8e15c7f7e3) }
        static var setupStageSignIn: String { Localization.translate(key: "AIAssistant.SetupStage.SignIn", hash: 0x6e277d513f9aa80a) }
        static var setupStageSignInAgain: String { Localization.translate(key: "AIAssistant.SetupStage.SignInAgain", hash: 0xdd93b2f77e886944) }
        static var setupStageSignInAgainInfo: String { Localization.translate(key: "AIAssistant.SetupStage.SignInAgainInfo", hash: 0x99affdaa4e7a4a64) }
        static func setupStageStartModelInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SetupStage.StartModelInfo", hash: 0x5669bc8cd6e55fc5, [p1]) }
        static var setupStageStartingAgent: String { Localization.translate(key: "AIAssistant.SetupStage.StartingAgent", hash: 0x639f6c04722ac2d0) }
        static var setupStageStartingAgentInfo: String { Localization.translate(key: "AIAssistant.SetupStage.StartingAgentInfo", hash: 0x03798ff16dfec5f5) }
        static var setupStageUnreachable: String { Localization.translate(key: "AIAssistant.SetupStage.Unreachable", hash: 0x4a5c2d7b45709e87) }
        static var setupStageUnreachableInfo: String { Localization.translate(key: "AIAssistant.SetupStage.UnreachableInfo", hash: 0x3b9ff1efc5225d38) }
    }

    enum aiShortcut {
        static var `continue`: String { Localization.translate(key: "AIShortcut.Continue", hash: 0x102ede8ecfd90e39) }
        static var addStep: String { Localization.translate(key: "AIShortcut.AddStep", hash: 0x79a8df4e7cc06d88) }
        static var askNeedsPrompt: String { Localization.translate(key: "AIShortcut.AskNeedsPrompt", hash: 0x1f57dca732258c64) }
        static var chipMenuRemovedFromAllChats: String { Localization.translate(key: "AIShortcut.ChipMenu.RemovedFromAllChats", hash: 0x9b3163c83738cde6) }
        static var chipMenuRemovedFromLibrary: String { Localization.translate(key: "AIShortcut.ChipMenu.RemovedFromLibrary", hash: 0x154a56f789184253) }
        static var expectedStep: String { Localization.translate(key: "AIShortcut.ExpectedStep", hash: 0x0c02e9ef0784202a) }
        static var fast: String { Localization.translate(key: "AIShortcut.Fast", hash: 0x9954f295d2a8161b) }
        static var inThisChat: String { Localization.translate(key: "AIShortcut.InThisChat", hash: 0x4e34f3d0f8ccbfa4) }
        static var inputNeedsName: String { Localization.translate(key: "AIShortcut.InputNeedsName", hash: 0x1c201d2232388f25) }
        static func invalidParameters(_ p1: String) -> String { Localization.translate(key: "AIShortcut.InvalidParameters", hash: 0x6c53155df49b86bf, [p1]) }
        static func line(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "AIShortcut.Line_other", pluralHashes: .init(zeroHolder: 0xe125062fdee83743, zero: 0xe0c9257df274d364, one: 0x8a524af0a406013d, two: 0x9fc0296870293912, few: 0x173a58d4007c5f74, many: 0x264bcf4f39b9fa96, other: 0x2c4e5c281ee2f99b), [p1, p2]) }
        static func maximumSteps(_ p1: Int) -> String { Localization.translate(key: "AIShortcut.MaximumSteps_other", pluralHashes: .init(zeroHolder: 0x88f8c6483c39593c, zero: 0x0ba43bf4edc3bfa7, one: 0xa2fc353aa08626f6, two: 0x126cc0d23908294a, few: 0xfd77c62044c8dcdf, many: 0x7fd2fb0c8fac505c, other: 0x38807d622230acae), [p1]) }
        static func missingParameter(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AIShortcut.MissingParameter", hash: 0x771ddba4ae63073c, [p1, p2, p3]) }
        static var noAI: String { Localization.translate(key: "AIShortcut.NoAI", hash: 0xca100524b3a45ae8) }
        static var nothingToWorkWith: String { Localization.translate(key: "AIShortcut.NothingToWorkWith", hash: 0x767aeaedeaad2f34) }
        static var runNeedsAction: String { Localization.translate(key: "AIShortcut.RunNeedsAction", hash: 0x3de8f7af60e593a8) }
        static var runnerAgentDidNotAnswer: String { Localization.translate(key: "AIShortcut.Runner.AgentDidNotAnswer", hash: 0xea9a8231c80cd591) }
        static func runnerInvalidParameters(_ p1: String) -> String { Localization.translate(key: "AIShortcut.Runner.InvalidParameters", hash: 0x198995542daab74d, [p1]) }
        static var runnerModelDidNotAnswer: String { Localization.translate(key: "AIShortcut.Runner.ModelDidNotAnswer", hash: 0x7d9ed37454ada3d8) }
        static var runnerNoChat: String { Localization.translate(key: "AIShortcut.Runner.NoChat", hash: 0xf5794ffb73098513) }
        static var runnerNothingToSend: String { Localization.translate(key: "AIShortcut.Runner.NothingToSend", hash: 0x5216a644fe6474bc) }
        static var runnerRequiresChat: String { Localization.translate(key: "AIShortcut.Runner.RequiresChat", hash: 0x14a68461e33829c5) }
        static var sayNeedsText: String { Localization.translate(key: "AIShortcut.SayNeedsText", hash: 0xc5dd7ba7c48d6b49) }
        static var sendNeedsText: String { Localization.translate(key: "AIShortcut.SendNeedsText", hash: 0x91cac33c1f15ad56) }
        static var setNeedsValue: String { Localization.translate(key: "AIShortcut.SetNeedsValue", hash: 0xcda2583ef45f96e9) }
        static func steps(_ p1: Int) -> String { Localization.translate(key: "AIShortcut.Steps_other", pluralHashes: .init(zeroHolder: 0xef6b2c71c943c69d, zero: 0x7281895d9c44acf8, one: 0x9a822b2a93276310, two: 0x858ea967dc4cefed, few: 0x53f0f48c1b09c992, many: 0x1e446fa2614f4042, other: 0x21c3e6d1f4e84b58), [p1]) }
        static var suggesterActionItems: String { Localization.translate(key: "AIShortcut.Suggester.ActionItems", hash: 0x8d6cfbb3cf6f5616) }
        static var suggesterAgain: String { Localization.translate(key: "AIShortcut.Suggester.Again", hash: 0x578184d6d50b2d40) }
        static func suggesterBriefReply(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIShortcut.Suggester.BriefReply", hash: 0xc9199ec7462952bc, [p1, p2]) }
        static var suggesterDraftReply: String { Localization.translate(key: "AIShortcut.Suggester.DraftReply", hash: 0x0ed0b750d4a08fd6) }
        static var suggesterFactCheck: String { Localization.translate(key: "AIShortcut.Suggester.FactCheck", hash: 0x4ffd32086b198d63) }
        static var suggesterLinksAndFiles: String { Localization.translate(key: "AIShortcut.Suggester.LinksAndFiles", hash: 0x4ed3f248317b6a72) }
        static var suggesterSummary: String { Localization.translate(key: "AIShortcut.Suggester.Summary", hash: 0xce7fd546f0beee5b) }
        static var suggesterTranslate: String { Localization.translate(key: "AIShortcut.Suggester.Translate", hash: 0x8d093745b30931b5) }
        static var suggesterWhatDidIMiss: String { Localization.translate(key: "AIShortcut.Suggester.WhatDidIMiss", hash: 0x5b3a34c41d41b8db) }
        static func undefinedVariable(_ p1: String) -> String { Localization.translate(key: "AIShortcut.UndefinedVariable", hash: 0x25208cfc6202d63a, [p1]) }
        static func unknownAction(_ p1: String) -> String { Localization.translate(key: "AIShortcut.UnknownAction", hash: 0x65486afb980a1cae, [p1]) }
        static func unknownParameter(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AIShortcut.UnknownParameter", hash: 0x0aaf7701a1be9f96, [p1, p2, p3]) }
        static func unknownStep(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIShortcut.UnknownStep", hash: 0xac33cc1d1f805565, [p1, p2]) }
        static var writeNeedsPrompt: String { Localization.translate(key: "AIShortcut.WriteNeedsPrompt", hash: 0xa8e68d9fb7a9464d) }
    }

    enum appIcon {
        static var actionsChange: String { Localization.translate(key: "AppIcon.Actions.Change", hash: 0x6df9abbff43d0b5d) }
        static var actionsChangeIcon: String { Localization.translate(key: "AppIcon.Actions.ChangeIcon", hash: 0xebb2cebbe0bc54d6) }
        static func actionsIconConfirmation(_ p1: String) -> String { Localization.translate(key: "AppIcon.Actions.IconConfirmation", hash: 0xe5fd1be89ebd4d05, [p1]) }
    }

    enum appIconActions {
        static var changeFailed: String { Localization.translate(key: "AppIconActions.ChangeFailed", hash: 0xe3c99d7dc842b8f3) }
        static var changeIconNote: String { Localization.translate(key: "AppIconActions.ChangeIconNote", hash: 0xa27546881299feda) }
        static var iconsLoadFailed: String { Localization.translate(key: "AppIconActions.IconsLoadFailed", hash: 0x919975af122f68a5) }
        static func premiumRequired(_ p1: String) -> String { Localization.translate(key: "AppIconActions.PremiumRequired", hash: 0x8f588d1fa5a9a566, [p1]) }
    }

    enum appSettings {
        static var actionsChange: String { Localization.translate(key: "AppSettings.Actions.Change", hash: 0xe5c18b2ca96b5a39) }
        static var actionsChangeSettings: String { Localization.translate(key: "AppSettings.Actions.ChangeSettings", hash: 0x1e84125cc7e8edc2) }
        static var actionsSeeSettings: String { Localization.translate(key: "AppSettings.Actions.SeeSettings", hash: 0x53799f9708a59aa7) }
        static var actionsSettingsChanges: String { Localization.translate(key: "AppSettings.Actions.SettingsChanges", hash: 0x6cfe0b496d9675f6) }
    }

    enum appSettingsActions {
        static func settingChangeFailed(_ p1: String) -> String { Localization.translate(key: "AppSettingsActions.SettingChangeFailed", hash: 0x15548a6041bf68cc, [p1]) }
        static func settingMissing(_ p1: String) -> String { Localization.translate(key: "AppSettingsActions.SettingMissing", hash: 0x483563249243188c, [p1]) }
        static var settingsNotAvailable: String { Localization.translate(key: "AppSettingsActions.SettingsNotAvailable", hash: 0xb07ece0df1360a83) }
        static var settingsUnavailable: String { Localization.translate(key: "AppSettingsActions.SettingsUnavailable", hash: 0x670207bb0235cad8) }
    }

    enum appearance {
        static var actionsChange: String { Localization.translate(key: "Appearance.Actions.Change", hash: 0xe25268107e0b92b9) }
        static var actionsChangeAppearance: String { Localization.translate(key: "Appearance.Actions.ChangeAppearance", hash: 0x9d90970f9c0deeab) }
        static var actionsChangeChatTheme: String { Localization.translate(key: "Appearance.Actions.ChangeChatTheme", hash: 0x9c907996c58f951a) }
        static var actionsChangeEmojiStatus: String { Localization.translate(key: "Appearance.Actions.ChangeEmojiStatus", hash: 0x46b360954f04d7b1) }
        static var actionsChangeLanguage: String { Localization.translate(key: "Appearance.Actions.ChangeLanguage", hash: 0x1ffb7dadee2acf43) }
        static var actionsChangeWallpaper: String { Localization.translate(key: "Appearance.Actions.ChangeWallpaper", hash: 0x3475d6a1b70439cf) }
        static func actionsChangeWallpaperFor(_ p1: String) -> String { Localization.translate(key: "Appearance.Actions.ChangeWallpaperFor", hash: 0x8967d01a308e87f4, [p1]) }
        static func actionsChatThemeConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Appearance.Actions.ChatThemeConfirmation", hash: 0x16a9bff868ca990c, [p1, p2]) }
        static var actionsClearEmojiStatus: String { Localization.translate(key: "Appearance.Actions.ClearEmojiStatus", hash: 0x9968127a6e8816e2) }
        static var actionsForBoth: String { Localization.translate(key: "Appearance.Actions.ForBoth", hash: 0x93ff98e7551e68ea) }
        static func actionsLanguageConfirmation(_ p1: String) -> String { Localization.translate(key: "Appearance.Actions.LanguageConfirmation", hash: 0xd8cd5356c96ffdc1, [p1]) }
        static var actionsRemoveTheme: String { Localization.translate(key: "Appearance.Actions.RemoveTheme", hash: 0x6cd38492fa29c10b) }
        static var actionsRemoveWallpaper: String { Localization.translate(key: "Appearance.Actions.RemoveWallpaper", hash: 0xaf9163bebf7dd504) }
        static var actionsSeeAppearance: String { Localization.translate(key: "Appearance.Actions.SeeAppearance", hash: 0x2da23a6f68300c90) }
        static var actionsSeeChatThemes: String { Localization.translate(key: "Appearance.Actions.SeeChatThemes", hash: 0x229e96165ae03921) }
        static var actionsSeeLanguage: String { Localization.translate(key: "Appearance.Actions.SeeLanguage", hash: 0xdf24ddddadce00cc) }
        static var actionsSeeWallpapers: String { Localization.translate(key: "Appearance.Actions.SeeWallpapers", hash: 0xde21e311540d8de0) }
        static func actionsSetTheme(_ p1: String) -> String { Localization.translate(key: "Appearance.Actions.SetTheme", hash: 0x99805bfdc3245377, [p1]) }
        static var actionsSwitch: String { Localization.translate(key: "Appearance.Actions.Switch", hash: 0x90a2288a17141739) }
        static func actionsWallpaperConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Appearance.Actions.WallpaperConfirmation", hash: 0xab127b8f00a7ee11, [p1, p2]) }
        static var confirmRemoveOK: String { Localization.translate(key: "Appearance.Confirm.RemoveOK", hash: 0x5aea9878ed6790c6) }
        static var confirmRemoveText: String { Localization.translate(key: "Appearance.Confirm.RemoveText", hash: 0x9332b0aba750169d) }
        static var confirmRemoveTitle: String { Localization.translate(key: "Appearance.Confirm.RemoveTitle", hash: 0x17d25a035d418523) }
    }

    enum appearanceActions {
        static var appearanceChangeUnavailable: String { Localization.translate(key: "AppearanceActions.AppearanceChangeUnavailable", hash: 0xf45af7646d51a8e3) }
        static var appearanceUnavailable: String { Localization.translate(key: "AppearanceActions.AppearanceUnavailable", hash: 0x1587a1f4060b4044) }
        static var changeFailed: String { Localization.translate(key: "AppearanceActions.ChangeFailed", hash: 0xee218f7eaa18f8dd) }
        static func chatThemeMissing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AppearanceActions.ChatThemeMissing", hash: 0x9ff47b4e040f4fee, [p1, p2]) }
        static func customEmojiMissing(_ p1: Int) -> String { Localization.translate(key: "AppearanceActions.CustomEmojiMissing", hash: 0x0fc1352c69018df7, [p1]) }
        static func emojiNotInSet(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AppearanceActions.EmojiNotInSet", hash: 0xf8bfd79d495447d0, [p1, p2, p3]) }
        static var emojiSetLoadFailed: String { Localization.translate(key: "AppearanceActions.EmojiSetLoadFailed", hash: 0x24e7d71adb0928cc) }
        static func emojiSetMissing(_ p1: String) -> String { Localization.translate(key: "AppearanceActions.EmojiSetMissing", hash: 0x203031f2b0544f48, [p1]) }
        static var emojiStatusPremiumRequired: String { Localization.translate(key: "AppearanceActions.EmojiStatusPremiumRequired", hash: 0x670b1875e261a171) }
        static var languageDownloadFailed: String { Localization.translate(key: "AppearanceActions.LanguageDownloadFailed", hash: 0xe36cdb33a3b7d1ea) }
        static var languagesLoadFailed: String { Localization.translate(key: "AppearanceActions.LanguagesLoadFailed", hash: 0xb8ae3e49548c498c) }
        static func officialLanguageMissing(_ p1: String) -> String { Localization.translate(key: "AppearanceActions.OfficialLanguageMissing", hash: 0x89ed3ac7d981c9b8, [p1]) }
        static func stickerSetNotEmoji(_ p1: String) -> String { Localization.translate(key: "AppearanceActions.StickerSetNotEmoji", hash: 0x55569ebac86f65ad, [p1]) }
        static var themesLoadFailed: String { Localization.translate(key: "AppearanceActions.ThemesLoadFailed", hash: 0x59436286da897e81) }
        static var wallpaperBoostsRequired: String { Localization.translate(key: "AppearanceActions.WallpaperBoostsRequired", hash: 0xdd10d78f72aa5d97) }
        static var wallpaperChangeWait: String { Localization.translate(key: "AppearanceActions.WallpaperChangeWait", hash: 0x21fa3468441664cc) }
        static func wallpaperMissing(_ p1: String) -> String { Localization.translate(key: "AppearanceActions.WallpaperMissing", hash: 0x61cf09fad043ce24, [p1]) }
        static var wallpapersLoadFailed: String { Localization.translate(key: "AppearanceActions.WallpapersLoadFailed", hash: 0x954af24e890e1fed) }
    }

    enum appearanceExtrasActions {
        static func accentMissing(_ p1: Int) -> String { Localization.translate(key: "AppearanceExtrasActions.AccentMissing", hash: 0x57911295f58c92f7, [p1]) }
        static var accentUnavailable: String { Localization.translate(key: "AppearanceExtrasActions.AccentUnavailable", hash: 0x5a34390f36c7e007) }
        static var changeFailed: String { Localization.translate(key: "AppearanceExtrasActions.ChangeFailed", hash: 0xf9d7a9c1fc49a774) }
        static var nightScheduleUnavailable: String { Localization.translate(key: "AppearanceExtrasActions.NightScheduleUnavailable", hash: 0xebb0546419516faa) }
    }

    enum archiveSettingsActions {
        static var archiveNonContacts: String { Localization.translate(key: "ArchiveSettingsActions.ArchiveNonContacts", hash: 0x39b06233b82fdf80) }
        static var change: String { Localization.translate(key: "ArchiveSettingsActions.Change", hash: 0x25d1cb0c74824602) }
        static var changeArchiveSettings: String { Localization.translate(key: "ArchiveSettingsActions.ChangeArchiveSettings", hash: 0xdf8c02829810f881) }
        static var changeTimedOut: String { Localization.translate(key: "ArchiveSettingsActions.ChangeTimedOut", hash: 0x28b491ef1ff20054) }
        static var keepFoldersArchived: String { Localization.translate(key: "ArchiveSettingsActions.KeepFoldersArchived", hash: 0xb21d3e53dce66577) }
        static var keepUnmutedArchived: String { Localization.translate(key: "ArchiveSettingsActions.KeepUnmutedArchived", hash: 0x49528a6341e22eec) }
        static var requestedChanges: String { Localization.translate(key: "ArchiveSettingsActions.RequestedChanges", hash: 0x127b7b31ec0b74fd) }
        static var settingsLoadFailed: String { Localization.translate(key: "ArchiveSettingsActions.SettingsLoadFailed", hash: 0xa730555eed9e9eb1) }
        static var stopArchivingNonContacts: String { Localization.translate(key: "ArchiveSettingsActions.StopArchivingNonContacts", hash: 0x1b3ab4996ea5a2ab) }
        static var unarchiveFolders: String { Localization.translate(key: "ArchiveSettingsActions.UnarchiveFolders", hash: 0xe64be22a7ee53e55) }
        static var unarchiveUnmuted: String { Localization.translate(key: "ArchiveSettingsActions.UnarchiveUnmuted", hash: 0xdcf8ac543be0ec66) }
    }

    enum botsActions {
        static var answerTimedOut: String { Localization.translate(key: "BotsActions.AnswerTimedOut", hash: 0xae641def72f0a7c8) }
        static var commandsLoadFailed: String { Localization.translate(key: "BotsActions.CommandsLoadFailed", hash: 0x696f3ee47ff35691) }
        static func inlineBotUnavailable(_ p1: String) -> String { Localization.translate(key: "BotsActions.InlineBotUnavailable", hash: 0x7aab9b9653c030c0, [p1]) }
        static func inlineQuery(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BotsActions.InlineQuery", hash: 0xfc6ac3b0de7673fe, [p1, p2]) }
        static var inlineResultGone: String { Localization.translate(key: "BotsActions.InlineResultGone", hash: 0x2782dc808a4d36e3) }
        static var noButtons: String { Localization.translate(key: "BotsActions.NoButtons", hash: 0x3ae61f84ebba647c) }
        static var passwordRequired: String { Localization.translate(key: "BotsActions.PasswordRequired", hash: 0x30b3988a3f1d7851) }
        static var press: String { Localization.translate(key: "BotsActions.Press", hash: 0xc79d8af43886eeb4) }
        static var pressAButton: String { Localization.translate(key: "BotsActions.PressAButton", hash: 0x8a49c68b07e012bd) }
        static func pressButton(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BotsActions.PressButton", hash: 0x1a23b31050fdeccb, [p1, p2]) }
        static func seeCommands(_ p1: String) -> String { Localization.translate(key: "BotsActions.SeeCommands", hash: 0xda4f8d0dd5978eb5, [p1]) }
        static var send: String { Localization.translate(key: "BotsActions.Send", hash: 0x4549c3eadd9bb276) }
        static var sendAsYou: String { Localization.translate(key: "BotsActions.SendAsYou", hash: 0x624e344af35fc6df) }
        static func sendInlineResult(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "BotsActions.SendInlineResult", hash: 0x679990060fe9034a, [p1, p2, p3]) }
        static var start: String { Localization.translate(key: "BotsActions.Start", hash: 0x72979aa9eb85908d) }
        static func startBot(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BotsActions.StartBot", hash: 0x32425d49bf762cb3, [p1, p2]) }
        static func startFailed(_ p1: String) -> String { Localization.translate(key: "BotsActions.StartFailed", hash: 0x74506aeb9ef0c520, [p1]) }
        static func startPayload(_ p1: String) -> String { Localization.translate(key: "BotsActions.StartPayload", hash: 0xa7e34c217a4e2d8d, [p1]) }
        static var startTheBot: String { Localization.translate(key: "BotsActions.StartTheBot", hash: 0x1d90524ad952bb4e) }
        static func userOnlyButton(_ p1: String) -> String { Localization.translate(key: "BotsActions.UserOnlyButton", hash: 0xf5758a28564e6206, [p1]) }
    }

    enum businessActions {
        static var answerFailed: String { Localization.translate(key: "BusinessActions.AnswerFailed", hash: 0xae0fd8829f0553de) }
        static var awayMessage: String { Localization.translate(key: "BusinessActions.AwayMessage", hash: 0xa090f436fc2e172d) }
        static var awayMessageSaveFailed: String { Localization.translate(key: "BusinessActions.AwayMessageSaveFailed", hash: 0x40ebf945b2daa8da) }
        static var change: String { Localization.translate(key: "BusinessActions.Change", hash: 0x9365e01d1bd51ceb) }
        static var changeAChatLink: String { Localization.translate(key: "BusinessActions.ChangeAChatLink", hash: 0x8b7985b5164fdae4) }
        static var changeBusinessLocation: String { Localization.translate(key: "BusinessActions.ChangeBusinessLocation", hash: 0xc81df8c660dcb60e) }
        static func changeChatLink(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BusinessActions.ChangeChatLink", hash: 0xa91676983223644a, [p1, p2]) }
        static var changeOpeningHours: String { Localization.translate(key: "BusinessActions.ChangeOpeningHours", hash: 0x89e97ce5191c9caa) }
        static var changeTheBusinessIntro: String { Localization.translate(key: "BusinessActions.ChangeTheBusinessIntro", hash: 0xa5f47beb629dffe4) }
        static var chatLinkDeleteFailed: String { Localization.translate(key: "BusinessActions.ChatLinkDeleteFailed", hash: 0x4ceced276c86cfaa) }
        static var chatLinkSaveFailed: String { Localization.translate(key: "BusinessActions.ChatLinkSaveFailed", hash: 0x6f298e6abde7dffc) }
        static var chatLinksLimitReached: String { Localization.translate(key: "BusinessActions.ChatLinksLimitReached", hash: 0x1b5edc9739dcc911) }
        static var chatLinksLoadFailed: String { Localization.translate(key: "BusinessActions.ChatLinksLoadFailed", hash: 0x064d00cb1e7529d1) }
        static var chatbotDisconnectFailed: String { Localization.translate(key: "BusinessActions.ChatbotDisconnectFailed", hash: 0xfbf6086e48b35602) }
        static var create: String { Localization.translate(key: "BusinessActions.Create", hash: 0x0d7a5549a6a9512a) }
        static var createAChatLink: String { Localization.translate(key: "BusinessActions.CreateAChatLink", hash: 0x086cbe75f9ee53ab) }
        static var createAQuickReply: String { Localization.translate(key: "BusinessActions.CreateAQuickReply", hash: 0x7ae715a52a56d5db) }
        static func createChatLink(_ p1: String) -> String { Localization.translate(key: "BusinessActions.CreateChatLink", hash: 0xcdf2f3643ad0b71d, [p1]) }
        static var delete: String { Localization.translate(key: "BusinessActions.Delete", hash: 0x76fc58e8792d179f) }
        static var deleteAChatLink: String { Localization.translate(key: "BusinessActions.DeleteAChatLink", hash: 0x6c855d89370e9962) }
        static var deleteAQuickReply: String { Localization.translate(key: "BusinessActions.DeleteAQuickReply", hash: 0xdb8d0d2041c7acdf) }
        static func deleteChatLink(_ p1: String) -> String { Localization.translate(key: "BusinessActions.DeleteChatLink", hash: 0x6b41d67a02a88d17, [p1]) }
        static func deleteQuickReply(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "BusinessActions.DeleteQuickReply_other", pluralHashes: .init(zeroHolder: 0x17603cdfd06ecced, zero: 0x40709c1a59d0a2ff, one: 0xbd761ad348836772, two: 0xe8ef1d2e4c73f690, few: 0xe860b16f7746db82, many: 0xa668b58fa64e3158, other: 0xc38258c7b94d922b), [p1, p2]) }
        static func disableAutoMessageTitle(_ p1: String) -> String { Localization.translate(key: "BusinessActions.DisableAutoMessageTitle", hash: 0xd1fc51284b69e439, [p1]) }
        static var disconnect: String { Localization.translate(key: "BusinessActions.Disconnect", hash: 0xad07b8d81892937a) }
        static var disconnectChatbot: String { Localization.translate(key: "BusinessActions.DisconnectChatbot", hash: 0x13641476ddb1a441) }
        static var disconnectTheChatbot: String { Localization.translate(key: "BusinessActions.DisconnectTheChatbot", hash: 0x22590954f4a1ecc0) }
        static func enableAutoMessage(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "BusinessActions.EnableAutoMessage", hash: 0x033e7f70c8a1579b, [p1, p2, p3, p4]) }
        static func enableAutoMessageTitle(_ p1: String) -> String { Localization.translate(key: "BusinessActions.EnableAutoMessageTitle", hash: 0xb96356dfa5e9abbb, [p1]) }
        static var greeting: String { Localization.translate(key: "BusinessActions.Greeting", hash: 0x365160af6b4d994b) }
        static var greetingSaveFailed: String { Localization.translate(key: "BusinessActions.GreetingSaveFailed", hash: 0xbf11e94ac06c3b55) }
        static var introSaveFailed: String { Localization.translate(key: "BusinessActions.IntroSaveFailed", hash: 0xca242426497edd35) }
        static var locationSaveFailed: String { Localization.translate(key: "BusinessActions.LocationSaveFailed", hash: 0x771b911782e826fa) }
        static var openingHoursSaveFailed: String { Localization.translate(key: "BusinessActions.OpeningHoursSaveFailed", hash: 0x2f0e76568037c8a4) }
        static var quickRepliesLoadFailed: String { Localization.translate(key: "BusinessActions.QuickRepliesLoadFailed", hash: 0x10ba871b6fa4ab62) }
        static var quickReplyDeleteFailed: String { Localization.translate(key: "BusinessActions.QuickReplyDeleteFailed", hash: 0x364cc9e83f4906ce) }
        static func quickReplyNotConfirmed(_ p1: String) -> String { Localization.translate(key: "BusinessActions.QuickReplyNotConfirmed", hash: 0x6295ef488f473543, [p1]) }
        static func quickReplyReplaceFailed(_ p1: String) -> String { Localization.translate(key: "BusinessActions.QuickReplyReplaceFailed", hash: 0x2ac47582f3f376b1, [p1]) }
        static var quickReplySaveFailed: String { Localization.translate(key: "BusinessActions.QuickReplySaveFailed", hash: 0x74a89e972c77b5b1) }
        static var quickReplySendFailed: String { Localization.translate(key: "BusinessActions.QuickReplySendFailed", hash: 0xf8e2707e7b91f60a) }
        static var removeBusinessLocation: String { Localization.translate(key: "BusinessActions.RemoveBusinessLocation", hash: 0x9ef294b0c258ea2d) }
        static var removeIntro: String { Localization.translate(key: "BusinessActions.RemoveIntro", hash: 0xa0f2db45912b0e41) }
        static func replaceQuickReply(_ p1: String) -> String { Localization.translate(key: "BusinessActions.ReplaceQuickReply", hash: 0xcd491598033c44dd, [p1]) }
        static func saveQuickReply(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BusinessActions.SaveQuickReply", hash: 0x59e4f61e258e5251, [p1, p2]) }
        static var seeYourQuickReplies: String { Localization.translate(key: "BusinessActions.SeeYourQuickReplies", hash: 0x20e05acc803da003) }
        static var seeYourTelegramBusinessSettings: String { Localization.translate(key: "BusinessActions.SeeYourTelegramBusinessSettings", hash: 0x664e1eb999be1e37) }
        static var send: String { Localization.translate(key: "BusinessActions.Send", hash: 0xd9463b4369bdba2a) }
        static var sendAsYou: String { Localization.translate(key: "BusinessActions.SendAsYou", hash: 0x06eaf31cb08f638d) }
        static func sendQuickReply(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "BusinessActions.SendQuickReply_other", pluralHashes: .init(zeroHolder: 0xda98a210fdb382ce, zero: 0x4dd7d43d8b579c63, one: 0x3ba8b45f3513774f, two: 0x14645769dae4d271, few: 0x0b77383ff5e705ba, many: 0x6be017531a412a75, other: 0xccef45d64abe3df9), [p1, p2, p3]) }
        static func setBusinessHours(_ p1: String) -> String { Localization.translate(key: "BusinessActions.SetBusinessHours", hash: 0x59af4711e840e8d1, [p1]) }
        static func setIntro(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BusinessActions.SetIntro", hash: 0xf5543e352e7c37d6, [p1, p2]) }
        static var settingsLoadFailed: String { Localization.translate(key: "BusinessActions.SettingsLoadFailed", hash: 0x5045920f4e3a8b1b) }
        static func showBusinessLocation(_ p1: String) -> String { Localization.translate(key: "BusinessActions.ShowBusinessLocation", hash: 0x9c794e819f0b23ab, [p1]) }
        static func stopAutoMessage(_ p1: String) -> String { Localization.translate(key: "BusinessActions.StopAutoMessage", hash: 0xb0531259773674ee, [p1]) }
        static var turnOff: String { Localization.translate(key: "BusinessActions.TurnOff", hash: 0x2f4ac7e18c6887c8) }
        static var turnOn: String { Localization.translate(key: "BusinessActions.TurnOn", hash: 0xce1b37c6302c98cd) }
    }

    enum callControlActions {
        static var callEnded: String { Localization.translate(key: "CallControlActions.CallEnded", hash: 0x020fab6dc5ef0625) }
        static var changeHowYouTakePartInTheVoiceChat: String { Localization.translate(key: "CallControlActions.ChangeHowYouTakePartInTheVoiceChat", hash: 0x6691e617850ce0c3) }
        static var changeTheCallInProgress: String { Localization.translate(key: "CallControlActions.ChangeTheCallInProgress", hash: 0x10f8afcb767b7499) }
        static var endTheCallInProgress: String { Localization.translate(key: "CallControlActions.EndTheCallInProgress", hash: 0x15b27bc522584eb2) }
        static var leaveTheVoiceChat: String { Localization.translate(key: "CallControlActions.LeaveTheVoiceChat", hash: 0x78d79e3b38393418) }
        static var mutedByAdmin: String { Localization.translate(key: "CallControlActions.MutedByAdmin", hash: 0xbf4ff85273c775cb) }
        static var noCall: String { Localization.translate(key: "CallControlActions.NoCall", hash: 0x2a8288b5d873d710) }
        static var noVoiceChat: String { Localization.translate(key: "CallControlActions.NoVoiceChat", hash: 0xc8ed530034395336) }
        static var seeTheCallInProgress: String { Localization.translate(key: "CallControlActions.SeeTheCallInProgress", hash: 0x234459501ed100ba) }
        static var seeTheVoiceChatYouAreIn: String { Localization.translate(key: "CallControlActions.SeeTheVoiceChatYouAreIn", hash: 0x4240586098d01441) }
        static var voiceChatLeft: String { Localization.translate(key: "CallControlActions.VoiceChatLeft", hash: 0xcbf85bb0865aa516) }
    }

    enum callHistoryActions {
        static var clearCallHistory: String { Localization.translate(key: "CallHistoryActions.ClearCallHistory", hash: 0x971dac9ea7d84aee) }
        static var clearFailed: String { Localization.translate(key: "CallHistoryActions.ClearFailed", hash: 0xf3b66f4fa9be05ed) }
        static var clearTimedOut: String { Localization.translate(key: "CallHistoryActions.ClearTimedOut", hash: 0xd6e519603c6db38d) }
        static var delete: String { Localization.translate(key: "CallHistoryActions.Delete", hash: 0xcf24bc6e70fba3b8) }
        static var deleteForEveryone: String { Localization.translate(key: "CallHistoryActions.DeleteForEveryone", hash: 0x531d18af443a2fdf) }
        static var deleteForYou: String { Localization.translate(key: "CallHistoryActions.DeleteForYou", hash: 0x2ffbb876dfc85d4e) }
    }

    enum channelMessagesActions {
        static var answerFailed: String { Localization.translate(key: "ChannelMessagesActions.AnswerFailed", hash: 0x04f938d9165365fe) }
        static var atTheChosenTime: String { Localization.translate(key: "ChannelMessagesActions.AtTheChosenTime", hash: 0x1a291ef412d494f7) }
        static var boost: String { Localization.translate(key: "ChannelMessagesActions.Boost", hash: 0x3e06bbb577703ac8) }
        static var boostApplyFailed: String { Localization.translate(key: "ChannelMessagesActions.BoostApplyFailed", hash: 0x967462457d8c4dd6) }
        static func boostUnavailable(_ p1: String) -> String { Localization.translate(key: "ChannelMessagesActions.BoostUnavailable", hash: 0x4992c5917e2a1d4c, [p1]) }
        static var boostsLoadFailed: String { Localization.translate(key: "ChannelMessagesActions.BoostsLoadFailed", hash: 0x4fd7f291f055c538) }
        static var change: String { Localization.translate(key: "ChannelMessagesActions.Change", hash: 0x7fe4133bd188553b) }
        static var changeDirectMessages: String { Localization.translate(key: "ChannelMessagesActions.ChangeDirectMessages", hash: 0x7ca44a38c534b356) }
        static var channelUnavailable: String { Localization.translate(key: "ChannelMessagesActions.ChannelUnavailable", hash: 0x8c41bdceeb0a706e) }
        static var chatUnavailable: String { Localization.translate(key: "ChannelMessagesActions.ChatUnavailable", hash: 0x7461af096fd29520) }
        static var decline: String { Localization.translate(key: "ChannelMessagesActions.Decline", hash: 0x96c2f7d221ac0003) }
        static var declineSuggestedPost: String { Localization.translate(key: "ChannelMessagesActions.DeclineSuggestedPost", hash: 0x5e212886785ceabd) }
        static func declineSuggestedPostConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelMessagesActions.DeclineSuggestedPostConfirmation", hash: 0xf5a194abb9d2a044, [p1, p2]) }
        static func directMessagesReadFailed(_ p1: String) -> String { Localization.translate(key: "ChannelMessagesActions.DirectMessagesReadFailed", hash: 0x9f98ebf49e5d45e9, [p1]) }
        static func disableDirectMessages(_ p1: String) -> String { Localization.translate(key: "ChannelMessagesActions.DisableDirectMessages", hash: 0x5c7040b5e53a61db, [p1]) }
        static func enableDirectMessages(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelMessagesActions.EnableDirectMessages", hash: 0xba7de3bf2ccc8bd3, [p1, p2]) }
        static var forFree: String { Localization.translate(key: "ChannelMessagesActions.ForFree", hash: 0x92a217fe8cf25839) }
        static func forStarsAMessage(_ p1: Int) -> String { Localization.translate(key: "ChannelMessagesActions.ForStarsAMessage_other", pluralHashes: .init(zeroHolder: 0x69e93c2ea72a2f02, zero: 0x0171e1e085cef6e3, one: 0x6adbd59d184fd453, two: 0xd700720ea7d03f83, few: 0x22682de12f3fc1c9, many: 0xf09df582544fd8af, other: 0x123a4ba1207fba2f), [p1]) }
        static var giveBoosts: String { Localization.translate(key: "ChannelMessagesActions.GiveBoosts", hash: 0x73be2aacf1535be5) }
        static func giveBoostsOther(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ChannelMessagesActions.GiveBoosts_other", pluralHashes: .init(zeroHolder: 0x1d7d7fc8d0e59d32, zero: 0xb207727bd68b9e75, one: 0xb702634406c945dd, two: 0x3da2d94804907a7c, few: 0xb998cc46a74b4863, many: 0x8c5e4de6c2af3410, other: 0xb5e0bb2822bc6bed), [p1, p2]) }
        static func movingThemFrom(_ p1: String) -> String { Localization.translate(key: "ChannelMessagesActions.MovingThemFrom", hash: 0x0733b0c781d86202, [p1]) }
        static var noBoosts: String { Localization.translate(key: "ChannelMessagesActions.NoBoosts", hash: 0x4a5c2c868056c21c) }
        static var noDirectMessages: String { Localization.translate(key: "ChannelMessagesActions.NoDirectMessages", hash: 0xa6fc710af7f6f8ef) }
        static var publish: String { Localization.translate(key: "ChannelMessagesActions.Publish", hash: 0x5b197779b15a3605) }
        static var publishSuggestedPost: String { Localization.translate(key: "ChannelMessagesActions.PublishSuggestedPost", hash: 0xd35925ef89723d91) }
        static func publishSuggestedPostConfirmation(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "ChannelMessagesActions.PublishSuggestedPostConfirmation", hash: 0x1adcfdfef73ba143, [p1, p2, p3, p4]) }
        static var settingSaveFailed: String { Localization.translate(key: "ChannelMessagesActions.SettingSaveFailed", hash: 0x2af4e0eb83a94713) }
        static func suggestedPostsUnavailable(_ p1: String) -> String { Localization.translate(key: "ChannelMessagesActions.SuggestedPostsUnavailable", hash: 0x42da4f9886233679, [p1]) }
    }

    enum chatCleanupActions {
        static var aList: String { Localization.translate(key: "ChatCleanupActions.AList", hash: 0x3deb1778296a54f8) }
        static var answerTimedOut: String { Localization.translate(key: "ChatCleanupActions.AnswerTimedOut", hash: 0x12a02e70ac8eb132) }
        static var changeFailed: String { Localization.translate(key: "ChatCleanupActions.ChangeFailed", hash: 0xd84b8db4c58232cf) }
        static var changeTopics: String { Localization.translate(key: "ChatCleanupActions.ChangeTopics", hash: 0x28c3459a6362ff2e) }
        static func changeTopicsLayout(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatCleanupActions.ChangeTopicsLayout", hash: 0xffe442a91928cafe, [p1, p2]) }
        static var chatUnavailable: String { Localization.translate(key: "ChatCleanupActions.ChatUnavailable", hash: 0xbdac817f9dc8a9de) }
        static func disableTopics(_ p1: String) -> String { Localization.translate(key: "ChatCleanupActions.DisableTopics", hash: 0xb5949b2f589a2470, [p1]) }
        static func enableTopics(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatCleanupActions.EnableTopics", hash: 0xded22c65f704ddbf, [p1, p2]) }
        static var inactiveChatsNote: String { Localization.translate(key: "ChatCleanupActions.InactiveChatsNote", hash: 0x847c6bf95194e735) }
        static var listLoadFailed: String { Localization.translate(key: "ChatCleanupActions.ListLoadFailed", hash: 0x3f87949730ac884c) }
        static var oldestActivityNote: String { Localization.translate(key: "ChatCleanupActions.OldestActivityNote", hash: 0x33ab43d57fac633b) }
        static var save: String { Localization.translate(key: "ChatCleanupActions.Save", hash: 0x1546e0d51efcae87) }
        static var seeInactiveChats: String { Localization.translate(key: "ChatCleanupActions.SeeInactiveChats", hash: 0x165ba0062ae8c482) }
        static var tabs: String { Localization.translate(key: "ChatCleanupActions.Tabs", hash: 0x32d6667f914bd5d2) }
        static func topicsUnavailable(_ p1: String) -> String { Localization.translate(key: "ChatCleanupActions.TopicsUnavailable", hash: 0x83edfdeaec7c5eec, [p1]) }
        static var turnOff: String { Localization.translate(key: "ChatCleanupActions.TurnOff", hash: 0x9ac561b7fabbe4bd) }
        static var turnOffTopics: String { Localization.translate(key: "ChatCleanupActions.TurnOffTopics", hash: 0x284463bb1fb23d89) }
        static var turnOnTopics: String { Localization.translate(key: "ChatCleanupActions.TurnOnTopics", hash: 0x512fa05ffa9b2e45) }
    }

    enum chatExportHtmlActions {
        static var exportAction: String { Localization.translate(key: "ChatExportHtmlActions.ExportAction", hash: 0x7f1c169fe261ba14) }
        static var exportChatTitle: String { Localization.translate(key: "ChatExportHtmlActions.ExportChatTitle", hash: 0xeab8fc42bd3b8b1d) }
        static func exportHistory(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatExportHtmlActions.ExportHistory", hash: 0x46d0808bd25067d1, [p1, p2]) }
        static func exportLastMessages(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatExportHtmlActions.ExportLastMessages_other", pluralHashes: .init(zeroHolder: 0x4ed5a3c70ba6765b, zero: 0x5625093baff95446, one: 0x7a50b7bffa21f286, two: 0xf93f84567d65a682, few: 0xec6675f309faa1d0, many: 0x88cf2f06ec4222a1, other: 0x21327bbc81f803bc), [p1, p2, p3]) }
        static var exportStartedNote: String { Localization.translate(key: "ChatExportHtmlActions.ExportStartedNote", hash: 0x80bc5a66e7faede2) }
        static var exportUnavailable: String { Localization.translate(key: "ChatExportHtmlActions.ExportUnavailable", hash: 0xc9bd580bdd3d56b8) }
        static func withMedia(_ p1: Int) -> String { Localization.translate(key: "ChatExportHtmlActions.WithMedia", hash: 0x052c25fa07c60005, [p1]) }
        static var withoutMedia: String { Localization.translate(key: "ChatExportHtmlActions.WithoutMedia", hash: 0xa5b75902f71f58c7) }
    }

    enum chatFocusActions {
        static func noMessagesAroundDate(_ p1: String) -> String { Localization.translate(key: "ChatFocusActions.NoMessagesAroundDate", hash: 0xd9ac8c94506c9f7e, [p1]) }
    }

    enum chatImport {
        static func actionsAdminRequired(_ p1: String) -> String { Localization.translate(key: "ChatImport.Actions.AdminRequired", hash: 0xdb91873181c0d492, [p1]) }
        static var actionsAnswerTimedOut: String { Localization.translate(key: "ChatImport.Actions.AnswerTimedOut", hash: 0x602638efdf39fef1) }
        static func actionsBlocked(_ p1: String) -> String { Localization.translate(key: "ChatImport.Actions.Blocked", hash: 0xcd1781bca98adc37, [p1]) }
        static var actionsChatUnavailable: String { Localization.translate(key: "ChatImport.Actions.ChatUnavailable", hash: 0x566e46bb8fd9cf97) }
        static var actionsImportDenied: String { Localization.translate(key: "ChatImport.Actions.ImportDenied", hash: 0x62c144626c5f0942) }
        static var actionsImportFailed: String { Localization.translate(key: "ChatImport.Actions.ImportFailed", hash: 0xb7bd1aa04a54af2f) }
        static var actionsImportRateLimit: String { Localization.translate(key: "ChatImport.Actions.ImportRateLimit", hash: 0x02b5a14b14ca669a) }
        static var actionsImportTimedOut: String { Localization.translate(key: "ChatImport.Actions.ImportTimedOut", hash: 0x1c5f2d100018d178) }
        static func actionsImportUnavailable(_ p1: String) -> String { Localization.translate(key: "ChatImport.Actions.ImportUnavailable", hash: 0xacb1f905621b7afb, [p1]) }
        static var actionsMutualContactsRequired: String { Localization.translate(key: "ChatImport.Actions.MutualContactsRequired", hash: 0x625499063e547417) }
        static var actionsStageExportFailed: String { Localization.translate(key: "ChatImport.Actions.StageExportFailed", hash: 0x836ef7cbf2044731) }
        static var actionsUnrecognizedExport: String { Localization.translate(key: "ChatImport.Actions.UnrecognizedExport", hash: 0xd0da2494681e4ae5) }
    }

    enum chatImportActions {
        static var exportedChat: String { Localization.translate(key: "ChatImportActions.ExportedChat", hash: 0x47a8611d2bcd925e) }
        static var importAction: String { Localization.translate(key: "ChatImportActions.ImportAction", hash: 0xb3fce60753c2b583) }
        static var importChatTitle: String { Localization.translate(key: "ChatImportActions.ImportChatTitle", hash: 0xed0b563a50f8ba74) }
        static func importHistory(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "ChatImportActions.ImportHistory_other", pluralHashes: .init(zeroHolder: 0x3af6330becca3cb2, zero: 0x391daee8bcf7dde9, one: 0x59494399a3a37b65, two: 0xe11bd4928c290904, few: 0xf122a062cac50725, many: 0x1532c00054b20302, other: 0x6b3ce096060c714c), [p1, p2, p3]) }
    }

    enum chatSettings {
        static var actionsAdminRequired: String { Localization.translate(key: "ChatSettings.Actions.AdminRequired", hash: 0x4c31ece2f2e52a9e) }
        static var actionsAnswerTimedOut: String { Localization.translate(key: "ChatSettings.Actions.AnswerTimedOut", hash: 0x0d87457c359ba9e9) }
        static var actionsBoostsRequired: String { Localization.translate(key: "ChatSettings.Actions.BoostsRequired", hash: 0x8e2fececd2de7386) }
        static var actionsChangeFailed: String { Localization.translate(key: "ChatSettings.Actions.ChangeFailed", hash: 0x8795f12a810df613) }
        static var actionsChatUnavailable: String { Localization.translate(key: "ChatSettings.Actions.ChatUnavailable", hash: 0x3e8ee21dde392cb2) }
        static var actionsCreatorRequired: String { Localization.translate(key: "ChatSettings.Actions.CreatorRequired", hash: 0xf61ea78ffa369a6a) }
        static func actionsForwardingConsentRequired(_ p1: String) -> String { Localization.translate(key: "ChatSettings.Actions.ForwardingConsentRequired", hash: 0x3193665577b5c67d, [p1]) }
        static var actionsHistoryHidden: String { Localization.translate(key: "ChatSettings.Actions.HistoryHidden", hash: 0xb11c5465e3cebe06) }
        static var actionsLinkFailed: String { Localization.translate(key: "ChatSettings.Actions.LinkFailed", hash: 0x6089f956ca2934d6) }
        static var actionsNoteSaveFailed: String { Localization.translate(key: "ChatSettings.Actions.NoteSaveFailed", hash: 0x0d9d501f5d2d04b4) }
        static var actionsPersonUnavailable: String { Localization.translate(key: "ChatSettings.Actions.PersonUnavailable", hash: 0xccc643dc5d4fac38) }
        static var actionsPremiumRequiredToHideAds: String { Localization.translate(key: "ChatSettings.Actions.PremiumRequiredToHideAds", hash: 0xf54939e834d20212) }
        static var actionsPublicGroupUsernameRequired: String { Localization.translate(key: "ChatSettings.Actions.PublicGroupUsernameRequired", hash: 0x3dcd2654015b9542) }
        static var actionsReactionsChangeFailed: String { Localization.translate(key: "ChatSettings.Actions.ReactionsChangeFailed", hash: 0x6a833066ed82e82c) }
        static func actionsSettingsLoadFailed(_ p1: String) -> String { Localization.translate(key: "ChatSettings.Actions.SettingsLoadFailed", hash: 0xb838dc95465fcb04, [p1]) }
        static var actionsSimilarBotsLoadFailed: String { Localization.translate(key: "ChatSettings.Actions.SimilarBotsLoadFailed", hash: 0x973378457509eef0) }
        static var actionsTimedOut: String { Localization.translate(key: "ChatSettings.Actions.TimedOut", hash: 0xbb8dcc6f1c26086a) }
        static var actionsTooManyLinkedChannels: String { Localization.translate(key: "ChatSettings.Actions.TooManyLinkedChannels", hash: 0x901b0feb933c331a) }
        static var actionsTooManyMemberships: String { Localization.translate(key: "ChatSettings.Actions.TooManyMemberships", hash: 0x81410da7f1faec4b) }
        static func actionsUnknownSetting(_ p1: String) -> String { Localization.translate(key: "ChatSettings.Actions.UnknownSetting", hash: 0x1294c2043ce3f58f, [p1]) }
        static var actionsVoiceChatStartFailed: String { Localization.translate(key: "ChatSettings.Actions.VoiceChatStartFailed", hash: 0xba008bd25f3ff371) }
    }

    enum chatSettingsActions {
        static var changeAction: String { Localization.translate(key: "ChatSettingsActions.ChangeAction", hash: 0xae3930d1708e4113) }
        static var changeChatSettingsTitle: String { Localization.translate(key: "ChatSettingsActions.ChangeChatSettingsTitle", hash: 0xcf193d9f5e66271c) }
        static func changeSettings(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.ChangeSettings", hash: 0xcc3f837ce06a78f4, [p1]) }
        static func clearNoteAbout(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.ClearNoteAbout", hash: 0x3630af66105ecb4d, [p1]) }
        static var convertAction: String { Localization.translate(key: "ChatSettingsActions.ConvertAction", hash: 0xcd48d1c96482fea5) }
        static var convertSupergroupTitle: String { Localization.translate(key: "ChatSettingsActions.ConvertSupergroupTitle", hash: 0xaafd629c888f0d6d) }
        static func convertToSupergroup(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.ConvertToSupergroup", hash: 0xadabec1d782503aa, [p1]) }
        static var hideSponsoredMessagesChannels: String { Localization.translate(key: "ChatSettingsActions.HideSponsoredMessagesChannels", hash: 0xac13b812aacb46fe) }
        static func lookUpBotsSimilar(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.LookUpBotsSimilar", hash: 0x4440699026c92620, [p1]) }
        static func savePrivateNoteAbout(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.SavePrivateNoteAbout", hash: 0x9b472477a6e87888, [p1]) }
        static var scheduleAction: String { Localization.translate(key: "ChatSettingsActions.ScheduleAction", hash: 0x3ad1b8104b4e879e) }
        static func scheduleLiveStream(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatSettingsActions.ScheduleLiveStream", hash: 0x96ff7867807226a5, [p1, p2]) }
        static func scheduleVoiceChat(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatSettingsActions.ScheduleVoiceChat", hash: 0x601b2637c02dd4d3, [p1, p2]) }
        static func showSavedMessages(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.ShowSavedMessages", hash: 0xe4de466f342ef4e6, [p1]) }
        static var showSponsoredMessagesChannels: String { Localization.translate(key: "ChatSettingsActions.ShowSponsoredMessagesChannels", hash: 0x8d584e5eb4730aaf) }
        static var startAction: String { Localization.translate(key: "ChatSettingsActions.StartAction", hash: 0xf172de7cd6808d90) }
        static func startLiveStreamNow(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.StartLiveStreamNow", hash: 0xf0cfdc3fd7f70421, [p1]) }
        static var startLiveStreamTitle: String { Localization.translate(key: "ChatSettingsActions.StartLiveStreamTitle", hash: 0xda8b0d34fd5e1be9) }
        static func startVoiceChatNow(_ p1: String) -> String { Localization.translate(key: "ChatSettingsActions.StartVoiceChatNow", hash: 0x9e2ba2fd4f9ab210, [p1]) }
        static var startVoiceChatTitle: String { Localization.translate(key: "ChatSettingsActions.StartVoiceChatTitle", hash: 0xb3da0764f2d04a90) }
    }

    enum chatTools {
        static var actionsAddPollOptionFailed: String { Localization.translate(key: "ChatTools.Actions.AddPollOptionFailed", hash: 0x2803eeef083e14a2) }
        static var actionsAddStickerFailed: String { Localization.translate(key: "ChatTools.Actions.AddStickerFailed", hash: 0x9aea260bebec492e) }
        static var actionsAnswerTimedOut: String { Localization.translate(key: "ChatTools.Actions.AnswerTimedOut", hash: 0xfd3b4211b57bfa5d) }
        static var actionsChatUnavailable: String { Localization.translate(key: "ChatTools.Actions.ChatUnavailable", hash: 0xcd8d0d5435e82c02) }
        static var actionsDeleteTimedOut: String { Localization.translate(key: "ChatTools.Actions.DeleteTimedOut", hash: 0xbfd453cd02701ad4) }
        static var actionsDeleteTopicFailed: String { Localization.translate(key: "ChatTools.Actions.DeleteTopicFailed", hash: 0xafe4ed67386b2508) }
        static var actionsMarkReadFailed: String { Localization.translate(key: "ChatTools.Actions.MarkReadFailed", hash: 0x2f1aa2c5dd4eac0f) }
        static func actionsMoveMessageFailed(_ p1: Int) -> String { Localization.translate(key: "ChatTools.Actions.MoveMessageFailed", hash: 0x0dd5d40fc8b98b0d, [p1]) }
        static var actionsNoGifOrSticker: String { Localization.translate(key: "ChatTools.Actions.NoGifOrSticker", hash: 0x7593ed6857508431) }
        static var actionsNotGif: String { Localization.translate(key: "ChatTools.Actions.NotGif", hash: 0xbb0c5cebfec28cfe) }
        static var actionsNotSticker: String { Localization.translate(key: "ChatTools.Actions.NotSticker", hash: 0x861d634db0d79d7f) }
        static var actionsPinChangeFailed: String { Localization.translate(key: "ChatTools.Actions.PinChangeFailed", hash: 0x7f51b94e62c8167b) }
        static func actionsPinnedTopicLimit(_ p1: Int) -> String { Localization.translate(key: "ChatTools.Actions.PinnedTopicLimit_other", pluralHashes: .init(zeroHolder: 0xfcb78ed54489557e, zero: 0xdbeebc4ac8f7f1bb, one: 0x83d7ac23abcbeaac, two: 0x2f5e250bfbb153ec, few: 0xb5084d54dc076747, many: 0x1dd4be7a9e629215, other: 0x6f666ef3457eac7f), [p1]) }
        static var actionsPollGone: String { Localization.translate(key: "ChatTools.Actions.PollGone", hash: 0xb191295d18773000) }
        static var actionsPollOptionGone: String { Localization.translate(key: "ChatTools.Actions.PollOptionGone", hash: 0x80c53c46fca6ee7f) }
        static var actionsPollResultsHidden: String { Localization.translate(key: "ChatTools.Actions.PollResultsHidden", hash: 0x94f09f62de6ead11) }
        static var actionsRemovePollOptionFailed: String { Localization.translate(key: "ChatTools.Actions.RemovePollOptionFailed", hash: 0x2a1cf910b332aab6) }
        static var actionsRemoveTimedOut: String { Localization.translate(key: "ChatTools.Actions.RemoveTimedOut", hash: 0x4aec507e073289b5) }
        static var actionsRescheduleTimedOut: String { Localization.translate(key: "ChatTools.Actions.RescheduleTimedOut", hash: 0xd020b53abc256c54) }
        static var actionsSaveTimedOut: String { Localization.translate(key: "ChatTools.Actions.SaveTimedOut", hash: 0x0a36ddb0b10f1202) }
        static func actionsScheduledMessageMissing(_ p1: Int) -> String { Localization.translate(key: "ChatTools.Actions.ScheduledMessageMissing", hash: 0xa640acea15288ed8, [p1]) }
        static var actionsSendAsChangeFailed: String { Localization.translate(key: "ChatTools.Actions.SendAsChangeFailed", hash: 0xae23d94b949da5be) }
        static func actionsSendAsSelfOnly(_ p1: String) -> String { Localization.translate(key: "ChatTools.Actions.SendAsSelfOnly", hash: 0x9a8532d005d4bf86, [p1]) }
        static func actionsTopicMissing(_ p1: Int) -> String { Localization.translate(key: "ChatTools.Actions.TopicMissing", hash: 0xf2738d3a7183fceb, [p1]) }
        static var actionsTopicsUnavailable: String { Localization.translate(key: "ChatTools.Actions.TopicsUnavailable", hash: 0xfce646f823f0316a) }
    }

    enum chatToolsActions {
        static func add(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatToolsActions.Add", hash: 0xe8ee2d250e3e826a, [p1, p2, p3]) }
        static var addAction: String { Localization.translate(key: "ChatToolsActions.AddAction", hash: 0xf8f2e31a448bcc35) }
        static var addOptionTitle: String { Localization.translate(key: "ChatToolsActions.AddOptionTitle", hash: 0x110cd9499f7eace0) }
        static func addPoll(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.AddPoll", hash: 0x48b5b0fa2eee3290, [p1, p2]) }
        static func botTitle(_ p1: String) -> String { Localization.translate(key: "ChatToolsActions.BotTitle", hash: 0xb51bb78b7f5967d6, [p1]) }
        static func changeBusinessBot(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatToolsActions.ChangeBusinessBot", hash: 0x3d44a3f87a044a57, [p1, p2, p3]) }
        static func changeSendAs(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.ChangeSendAs", hash: 0x6eae37eb290a4bb0, [p1, p2]) }
        static func closeAddContactReportBar(_ p1: String) -> String { Localization.translate(key: "ChatToolsActions.CloseAddContactReportBar", hash: 0xbe8436112a3b166d, [p1]) }
        static var deleteAction: String { Localization.translate(key: "ChatToolsActions.DeleteAction", hash: 0x402a0120dc7656ea) }
        static var deleteAll: String { Localization.translate(key: "ChatToolsActions.DeleteAll", hash: 0xe96aa01d93a52428) }
        static var deleteAllTheirMessagesTitle: String { Localization.translate(key: "ChatToolsActions.DeleteAllTheirMessagesTitle", hash: 0xc18ad3815ea54504) }
        static func deleteMemberMessages(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.DeleteMemberMessages", hash: 0xa09b13f590436672, [p1, p2]) }
        static func deleteTopicAllMessagesEveryone(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.DeleteTopicAllMessagesEveryone", hash: 0x397f80de12ba9582, [p1, p2]) }
        static var deleteTopicTitle: String { Localization.translate(key: "ChatToolsActions.DeleteTopicTitle", hash: 0xf2b6ec7a7b829572) }
        static func markTopicRead(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.MarkTopicRead", hash: 0x1fd058e08d0530c2, [p1, p2]) }
        static func remove(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.Remove", hash: 0xf834ce716bfdea28, [p1, p2]) }
        static var removeAction: String { Localization.translate(key: "ChatToolsActions.RemoveAction", hash: 0xc22b039d423cbea6) }
        static var removeBotThisChatTitle: String { Localization.translate(key: "ChatToolsActions.RemoveBotThisChatTitle", hash: 0xa6792b3a08a84c96) }
        static func removeBusinessBot(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.RemoveBusinessBot", hash: 0x3b8b5cceefe7a510, [p1, p2]) }
        static var removeOptionTitle: String { Localization.translate(key: "ChatToolsActions.RemoveOptionTitle", hash: 0xa84a2eca3623c43d) }
        static func removePoll(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatToolsActions.RemovePoll", hash: 0x51b0873b9a1a809e, [p1, p2]) }
        static func sendTitle(_ p1: String) -> String { Localization.translate(key: "ChatToolsActions.SendTitle", hash: 0xc1529c06c58a554a, [p1]) }
        static var switchAction: String { Localization.translate(key: "ChatToolsActions.SwitchAction", hash: 0x15da43fd55618186) }
        static func topic(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatToolsActions.Topic", hash: 0x9dc8feace615a4e2, [p1, p2, p3]) }
    }

    enum chatTranslation {
        static var actionsApply: String { Localization.translate(key: "ChatTranslation.Actions.Apply", hash: 0xe9f0394441f0432b) }
        static var actionsChangeTimedOut: String { Localization.translate(key: "ChatTranslation.Actions.ChangeTimedOut", hash: 0xec506f81573ce0d4) }
        static var actionsChatLanguageNotDetected: String { Localization.translate(key: "ChatTranslation.Actions.ChatLanguageNotDetected", hash: 0x678dd6bf23300ee9) }
        static func actionsLanguageNotDetected(_ p1: String) -> String { Localization.translate(key: "ChatTranslation.Actions.LanguageNotDetected", hash: 0x5419c06f48a3b419, [p1]) }
        static var actionsPremiumRequired: String { Localization.translate(key: "ChatTranslation.Actions.PremiumRequired", hash: 0xba7873f02ea87d52) }
        static var actionsTranslateChat: String { Localization.translate(key: "ChatTranslation.Actions.TranslateChat", hash: 0xfbe3b9475a2268b7) }
        static var actionsTranslationUnavailable: String { Localization.translate(key: "ChatTranslation.Actions.TranslationUnavailable", hash: 0x0a4b4b8ca793ba87) }
        static func actionsWantsChanges(_ p1: String) -> String { Localization.translate(key: "ChatTranslation.Actions.WantsChanges", hash: 0xa5c41ac385c0dcd3, [p1]) }
    }

    enum chats {
        static var actionsContactsLoadFailed: String { Localization.translate(key: "Chats.Actions.ContactsLoadFailed", hash: 0xf1db2832d91f0ec8) }
        static var actionsFolderChatsLoadFailed: String { Localization.translate(key: "Chats.Actions.FolderChatsLoadFailed", hash: 0x7e28a6a0f70e43a5) }
        static var actionsFoldersLoadFailed: String { Localization.translate(key: "Chats.Actions.FoldersLoadFailed", hash: 0x9e7852efe032b61f) }
        static var actionsMembersUnavailable: String { Localization.translate(key: "Chats.Actions.MembersUnavailable", hash: 0x9ec5b9499be4de8f) }
        static var actionsSearchFailed: String { Localization.translate(key: "Chats.Actions.SearchFailed", hash: 0x20459f367cb71a81) }
    }

    enum chatsActions {
        static func `open`(_ p1: String) -> String { Localization.translate(key: "ChatsActions.Open", hash: 0xf015dd382d5c885b, [p1]) }
        static var agentRequest: String { Localization.translate(key: "ChatsActions.AgentRequest", hash: 0x4671da1cba16fbf1) }
        static var archiveVerb: String { Localization.translate(key: "ChatsActions.ArchiveVerb", hash: 0xf3d85c08b35cb341) }
        static func changeFolder(_ p1: String) -> String { Localization.translate(key: "ChatsActions.ChangeFolder", hash: 0x9621744119a242ac, [p1]) }
        static func chatList(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatsActions.ChatList", hash: 0x88938b64ef40d52f, [p1, p2]) }
        static func createFolder(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "ChatsActions.CreateFolder_other", pluralHashes: .init(zeroHolder: 0xfb50e2d3642b9113, zero: 0xe304b1cee1b7c944, one: 0x6d3681180c4995c3, two: 0xb74c7f4b5752fdee, few: 0xc4cf20c2a407bd36, many: 0xd5ae199925d3dbca, other: 0x31898ac78020050b), [p1, p2]) }
        static var deleteAction: String { Localization.translate(key: "ChatsActions.DeleteAction", hash: 0x3c5154c117ffdc3f) }
        static func deleteFolderChatsStayChatList(_ p1: String) -> String { Localization.translate(key: "ChatsActions.DeleteFolderChatsStayChatList", hash: 0xecb4a8386602e0ec, [p1]) }
        static var deleteFolderTitle: String { Localization.translate(key: "ChatsActions.DeleteFolderTitle", hash: 0x9b9c3fd4dcecfccd) }
        static func details(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatsActions.Details", hash: 0x8f52240d64fb622b, [p1, p2]) }
        static func join(_ p1: String) -> String { Localization.translate(key: "ChatsActions.Join", hash: 0xa3253189f0eae2fd, [p1]) }
        static var joinAction: String { Localization.translate(key: "ChatsActions.JoinAction", hash: 0xb696a3f630225968) }
        static var joinChatInviteLink: String { Localization.translate(key: "ChatsActions.JoinChatInviteLink", hash: 0xd9d3b20d7c2b1b9f) }
        static var joinTitle: String { Localization.translate(key: "ChatsActions.JoinTitle", hash: 0x84ed5688b5330504) }
        static var leaveAction: String { Localization.translate(key: "ChatsActions.LeaveAction", hash: 0x50f4866b09028c23) }
        static var leaveTitle: String { Localization.translate(key: "ChatsActions.LeaveTitle", hash: 0x13e08133505a090b) }
        static func markRead(_ p1: String) -> String { Localization.translate(key: "ChatsActions.MarkRead", hash: 0x3025f87d8d76b84f, [p1]) }
        static var muteVerb: String { Localization.translate(key: "ChatsActions.MuteVerb", hash: 0xb4b83905c0310260) }
        static var openAction: String { Localization.translate(key: "ChatsActions.OpenAction", hash: 0xbd8281c31cf17063) }
        static func openInvoiceCheckoutOnScreen(_ p1: String) -> String { Localization.translate(key: "ChatsActions.OpenInvoiceCheckoutOnScreen", hash: 0x2cc911d6a132910c, [p1]) }
        static var pinVerb: String { Localization.translate(key: "ChatsActions.PinVerb", hash: 0x55d0923332fff023) }
        static var readUnreadChats: String { Localization.translate(key: "ChatsActions.ReadUnreadChats", hash: 0xf9e48b3b59815379) }
        static var readUnreadCount: String { Localization.translate(key: "ChatsActions.ReadUnreadCount", hash: 0x42465777f3fb2e3e) }
        static func searchChats(_ p1: String) -> String { Localization.translate(key: "ChatsActions.SearchChats", hash: 0x2df64076c0b9a663, [p1]) }
        static func searchTelegramPublicChatsMatching(_ p1: String) -> String { Localization.translate(key: "ChatsActions.SearchTelegramPublicChatsMatching", hash: 0x937cfe2b7b4d0cfa, [p1]) }
        static var seeArchivedChats: String { Localization.translate(key: "ChatsActions.SeeArchivedChats", hash: 0xe5f3145ab6cc60d1) }
        static var seeChatFolders: String { Localization.translate(key: "ChatsActions.SeeChatFolders", hash: 0x7d981b080d44ad41) }
        static var seeChatList: String { Localization.translate(key: "ChatsActions.SeeChatList", hash: 0x7ad082b0be73b58c) }
        static func seeChatsFolder(_ p1: String) -> String { Localization.translate(key: "ChatsActions.SeeChatsFolder", hash: 0x66729ea731aab355, [p1]) }
        static var seeContacts: String { Localization.translate(key: "ChatsActions.SeeContacts", hash: 0xb927237a7b75a251) }
        static func seeDetails(_ p1: String) -> String { Localization.translate(key: "ChatsActions.SeeDetails", hash: 0x321409c6589dfdbd, [p1]) }
        static func seeMembers(_ p1: String) -> String { Localization.translate(key: "ChatsActions.SeeMembers", hash: 0x73e60a94e5f53483, [p1]) }
        static var unarchiveVerb: String { Localization.translate(key: "ChatsActions.UnarchiveVerb", hash: 0x4d4fc390f6b803ae) }
        static var unmuteVerb: String { Localization.translate(key: "ChatsActions.UnmuteVerb", hash: 0x03a3a490b24bcc33) }
        static var unpinVerb: String { Localization.translate(key: "ChatsActions.UnpinVerb", hash: 0x72e561c0ba5c7116) }
        static func youLeave(_ p1: String) -> String { Localization.translate(key: "ChatsActions.YouLeave", hash: 0xafd5a6e7929362ac, [p1]) }
    }

    enum closeFriends {
        static func actionsAddFriends(_ p1: String) -> String { Localization.translate(key: "CloseFriends.Actions.AddFriends", hash: 0x59b1f40bf792f0b6, [p1]) }
        static var actionsChange: String { Localization.translate(key: "CloseFriends.Actions.Change", hash: 0xa4a1ec4f3db2fe80) }
        static var actionsChangeCloseFriends: String { Localization.translate(key: "CloseFriends.Actions.ChangeCloseFriends", hash: 0x6e299c74c4f102b4) }
        static func actionsChangeFriends(_ p1: String) -> String { Localization.translate(key: "CloseFriends.Actions.ChangeFriends", hash: 0x824de8ed880c7080, [p1]) }
        static var actionsLoadFailed: String { Localization.translate(key: "CloseFriends.Actions.LoadFailed", hash: 0xc0c280a09fc32026) }
        static func actionsPersonRequired(_ p1: String) -> String { Localization.translate(key: "CloseFriends.Actions.PersonRequired", hash: 0x00a9f768e0e787c4, [p1]) }
        static func actionsRemoveFriends(_ p1: String) -> String { Localization.translate(key: "CloseFriends.Actions.RemoveFriends", hash: 0x352404c1c5b08f36, [p1]) }
        static var actionsUpdateFailed: String { Localization.translate(key: "CloseFriends.Actions.UpdateFailed", hash: 0x149102457b7123f5) }
    }

    enum comments {
        static var actionsCommentsLoadFailed: String { Localization.translate(key: "Comments.Actions.CommentsLoadFailed", hash: 0x63a2ea5fde5a1090) }
        static func actionsDiscussionLoadFailed(_ p1: String) -> String { Localization.translate(key: "Comments.Actions.DiscussionLoadFailed", hash: 0xf55779779bab031b, [p1]) }
        static func actionsMessageMissing(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Comments.Actions.MessageMissing", hash: 0x9d6930a64f5d734f, [p1, p2]) }
        static func actionsNoComments(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Comments.Actions.NoComments", hash: 0xcb59bdecd1a0406d, [p1, p2]) }
        static var actionsOlderCommentsNotLoaded: String { Localization.translate(key: "Comments.Actions.OlderCommentsNotLoaded", hash: 0x8c40eb2e8d2a86e5) }
        static func actionsReadComments(_ p1: String) -> String { Localization.translate(key: "Comments.Actions.ReadComments", hash: 0xeb441c59db5e9762, [p1]) }
        static var actionsSend: String { Localization.translate(key: "Comments.Actions.Send", hash: 0x4d02621e2d74c49a) }
        static var actionsSendAsYou: String { Localization.translate(key: "Comments.Actions.SendAsYou", hash: 0xbfcec3ea7917675f) }
        static func actionsSendDiceConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Comments.Actions.SendDiceConfirmation", hash: 0x80daf1b3ce1db9f8, [p1, p2]) }
    }

    enum communities {
        static var actionsAdd: String { Localization.translate(key: "Communities.Actions.Add", hash: 0xb4008aa3b02f549e) }
        static func actionsAddChatConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Communities.Actions.AddChatConfirmation", hash: 0xe44d1fdfc257fc63, [p1, p2]) }
        static var actionsAddToCommunity: String { Localization.translate(key: "Communities.Actions.AddToCommunity", hash: 0x411226f23b9dfff7) }
        static var actionsCollapse: String { Localization.translate(key: "Communities.Actions.Collapse", hash: 0x6bcc1a442d840909) }
        static var actionsCollapseCommunity: String { Localization.translate(key: "Communities.Actions.CollapseCommunity", hash: 0x3c1913543294c576) }
        static func actionsCollapseConfirmation(_ p1: String) -> String { Localization.translate(key: "Communities.Actions.CollapseConfirmation", hash: 0x21f391eeea4f86a5, [p1]) }
        static var actionsCreate: String { Localization.translate(key: "Communities.Actions.Create", hash: 0x30c37491f58f9e61) }
        static var actionsCreateCommunity: String { Localization.translate(key: "Communities.Actions.CreateCommunity", hash: 0x75e94b2487066d23) }
        static func actionsCreateConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Communities.Actions.CreateConfirmation", hash: 0x7de7c32d8a39cc04, [p1, p2, p3]) }
        static var actionsExpand: String { Localization.translate(key: "Communities.Actions.Expand", hash: 0x9eb86edb851d329a) }
        static var actionsExpandCommunity: String { Localization.translate(key: "Communities.Actions.ExpandCommunity", hash: 0xbb6f93869b9386ad) }
        static func actionsExpandConfirmation(_ p1: String) -> String { Localization.translate(key: "Communities.Actions.ExpandConfirmation", hash: 0xc66cc360cf25b5d8, [p1]) }
        static var actionsRemove: String { Localization.translate(key: "Communities.Actions.Remove", hash: 0xd197105093f69a2b) }
        static func actionsRemoveChatConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Communities.Actions.RemoveChatConfirmation", hash: 0x4e448ff271877d1d, [p1, p2]) }
        static var actionsRemoveFromCommunity: String { Localization.translate(key: "Communities.Actions.RemoveFromCommunity", hash: 0x0382757775ee2fbb) }
        static func actionsViewChats(_ p1: String) -> String { Localization.translate(key: "Communities.Actions.ViewChats", hash: 0x4f1b5eee5e2c6e88, [p1]) }
        static var actionsViewCommunities: String { Localization.translate(key: "Communities.Actions.ViewCommunities", hash: 0xf958c28fc069fb82) }
        static var actionsVisibleToMembers: String { Localization.translate(key: "Communities.Actions.VisibleToMembers", hash: 0xf62d6b3d5a23e6c2) }
    }

    enum communitiesActions {
        static var addRequested: String { Localization.translate(key: "CommunitiesActions.AddRequested", hash: 0x18749adb5dd0235d) }
        static var adminRequired: String { Localization.translate(key: "CommunitiesActions.AdminRequired", hash: 0x30dffcd33978d0b1) }
        static var changeFailed: String { Localization.translate(key: "CommunitiesActions.ChangeFailed", hash: 0xeca6beea3d3b8422) }
        static func chatAdminRequired(_ p1: String) -> String { Localization.translate(key: "CommunitiesActions.ChatAdminRequired", hash: 0xc654699c60eac5d9, [p1]) }
        static var chatLimitReached: String { Localization.translate(key: "CommunitiesActions.ChatLimitReached", hash: 0x92679af7eff01c8a) }
        static var chatUnavailable: String { Localization.translate(key: "CommunitiesActions.ChatUnavailable", hash: 0xf77118ce83bf0e99) }
        static var chatsLoadFailed: String { Localization.translate(key: "CommunitiesActions.ChatsLoadFailed", hash: 0xe6e7750b32603264) }
        static var communityUnavailable: String { Localization.translate(key: "CommunitiesActions.CommunityUnavailable", hash: 0xc4433b9640253128) }
        static var createFailed: String { Localization.translate(key: "CommunitiesActions.CreateFailed", hash: 0xd9b01435bec87a77) }
        static var loadFailed: String { Localization.translate(key: "CommunitiesActions.LoadFailed", hash: 0xfec10b93adc5b694) }
        static var requestTimedOut: String { Localization.translate(key: "CommunitiesActions.RequestTimedOut", hash: 0x924106ba07af3907) }
        static var updateFailed: String { Localization.translate(key: "CommunitiesActions.UpdateFailed", hash: 0x41f13f77986817d4) }
    }

    enum communityRequests {
        static var actionsAdd: String { Localization.translate(key: "CommunityRequests.Actions.Add", hash: 0xfa0beaba45e560ab) }
        static var actionsAddChatToCommunity: String { Localization.translate(key: "CommunityRequests.Actions.AddChatToCommunity", hash: 0xf25526f81601564c) }
        static func actionsApproveConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CommunityRequests.Actions.ApproveConfirmation", hash: 0x25df1f0fc5e31f2a, [p1, p2, p3]) }
        static var actionsAsked: String { Localization.translate(key: "CommunityRequests.Actions.Asked", hash: 0xce9500f1f69da7cf) }
        static var actionsDecline: String { Localization.translate(key: "CommunityRequests.Actions.Decline", hash: 0xd56120774d7458a9) }
        static func actionsDeclineConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "CommunityRequests.Actions.DeclineConfirmation", hash: 0x041ac52ebabfe5b7, [p1, p2]) }
        static var actionsDeclineRequest: String { Localization.translate(key: "CommunityRequests.Actions.DeclineRequest", hash: 0xca4281f3cddc975d) }
        static var actionsRequested: String { Localization.translate(key: "CommunityRequests.Actions.Requested", hash: 0x1d06d08ccb2ea0db) }
        static func actionsViewRequests(_ p1: String) -> String { Localization.translate(key: "CommunityRequests.Actions.ViewRequests", hash: 0x3d4baa1a4e460edb, [p1]) }
    }

    enum communityRequestsActions {
        static func adminRequired(_ p1: String) -> String { Localization.translate(key: "CommunityRequestsActions.AdminRequired", hash: 0x4c9cff4e9cd473b0, [p1]) }
        static var changeFailed: String { Localization.translate(key: "CommunityRequestsActions.ChangeFailed", hash: 0x7599e28560aa06d7) }
        static func chatLimitReached(_ p1: String) -> String { Localization.translate(key: "CommunityRequestsActions.ChatLimitReached", hash: 0x339a19e9a2a73b3f, [p1]) }
        static var emptyRequests: String { Localization.translate(key: "CommunityRequestsActions.EmptyRequests", hash: 0xffcc11aa31bf605f) }
        static func loadFailed(_ p1: String) -> String { Localization.translate(key: "CommunityRequestsActions.LoadFailed", hash: 0x8d3654223149a16c, [p1]) }
        static var requestFailed: String { Localization.translate(key: "CommunityRequestsActions.RequestFailed", hash: 0xbf757d9bc2b7b07e) }
        static var reviewRequestsNote: String { Localization.translate(key: "CommunityRequestsActions.ReviewRequestsNote", hash: 0x5c2983ccf3e76053) }
        static var reviewUnavailable: String { Localization.translate(key: "CommunityRequestsActions.ReviewUnavailable", hash: 0x311faeb76eb4306c) }
    }

    enum contacts {
        static var actionsAdd: String { Localization.translate(key: "Contacts.Actions.Add", hash: 0xaa6b59321fe5098e) }
        static func actionsAddConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Contacts.Actions.AddConfirmation", hash: 0x17928e1700b9f53a, [p1, p2, p3]) }
        static var actionsAddContact: String { Localization.translate(key: "Contacts.Actions.AddContact", hash: 0x0d3abcde00e8a224) }
        static var actionsBlock: String { Localization.translate(key: "Contacts.Actions.Block", hash: 0x9a9e71832ad44fc0) }
        static func actionsBlockConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Contacts.Actions.BlockConfirmation", hash: 0xec9615167a9623d4, [p1, p2]) }
        static var actionsBlockTitle: String { Localization.translate(key: "Contacts.Actions.BlockTitle", hash: 0xd78ddb87d38b0398) }
        static var actionsBlockVerb: String { Localization.translate(key: "Contacts.Actions.BlockVerb", hash: 0x08d6c3cbb2b9fa9c) }
        static var actionsDelete: String { Localization.translate(key: "Contacts.Actions.Delete", hash: 0x3520e81a957b3779) }
        static func actionsDeleteConfirmation(_ p1: String) -> String { Localization.translate(key: "Contacts.Actions.DeleteConfirmation", hash: 0xa12296ddff4a475f, [p1]) }
        static var actionsDeleteContact: String { Localization.translate(key: "Contacts.Actions.DeleteContact", hash: 0x626ef218e7091ac0) }
        static var actionsSeeWhoYouBlocked: String { Localization.translate(key: "Contacts.Actions.SeeWhoYouBlocked", hash: 0xd5f146610abb1824) }
        static var actionsSend: String { Localization.translate(key: "Contacts.Actions.Send", hash: 0x5c34decd6741b6de) }
        static var actionsShareAContact: String { Localization.translate(key: "Contacts.Actions.ShareAContact", hash: 0xf8151c0f3b26568e) }
        static func actionsShareConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Contacts.Actions.ShareConfirmation", hash: 0x5c335aa8fe12f999, [p1, p2]) }
        static var actionsUnblock: String { Localization.translate(key: "Contacts.Actions.Unblock", hash: 0x6c9224aa574afe68) }
        static var actionsUnblockTitle: String { Localization.translate(key: "Contacts.Actions.UnblockTitle", hash: 0x26f49246ce2193d2) }
        static var actionsUnblockVerb: String { Localization.translate(key: "Contacts.Actions.UnblockVerb", hash: 0x6e559f6f7ff72d22) }
    }

    enum contactsActions {
        static var addRefused: String { Localization.translate(key: "ContactsActions.AddRefused", hash: 0xdbfe1deb9a4e628d) }
        static var blockedListLoadFailed: String { Localization.translate(key: "ContactsActions.BlockedListLoadFailed", hash: 0xd40e9b11c09b9876) }
        static func phoneUnavailable(_ p1: String) -> String { Localization.translate(key: "ContactsActions.PhoneUnavailable", hash: 0x4baeb860a9b44a48, [p1]) }
        static var sendFailed: String { Localization.translate(key: "ContactsActions.SendFailed", hash: 0xc495dd8e38d070c1) }
        static var unknownUser: String { Localization.translate(key: "ContactsActions.UnknownUser", hash: 0x34cb40cbb77ad2cd) }
    }

    enum customEmojiSend {
        static var actionsSend: String { Localization.translate(key: "CustomEmojiSend.Actions.Send", hash: 0x16516829575150c4) }
        static func actionsSendConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CustomEmojiSend.Actions.SendConfirmation", hash: 0x82cafda3df24633c, [p1, p2, p3]) }
        static var actionsSendCustomEmoji: String { Localization.translate(key: "CustomEmojiSend.Actions.SendCustomEmoji", hash: 0xc452fb28fccc4b08) }
    }

    enum customEmojiSendActions {
        static func premiumRequired(_ p1: String) -> String { Localization.translate(key: "CustomEmojiSendActions.PremiumRequired", hash: 0xeecfccb31a5d6ce6, [p1]) }
        static var sendFailed: String { Localization.translate(key: "CustomEmojiSendActions.SendFailed", hash: 0xb734493ffea770cf) }
        static var sendUnavailable: String { Localization.translate(key: "CustomEmojiSendActions.SendUnavailable", hash: 0x247c7e756a228235) }
        static var setLoadFailed: String { Localization.translate(key: "CustomEmojiSendActions.SetLoadFailed", hash: 0xdf795d63d7bd525e) }
    }

    enum defaultAutoDelete {
        static var actionsChange: String { Localization.translate(key: "DefaultAutoDelete.Actions.Change", hash: 0x8fc33fb886239e5e) }
        static var actionsChangeAutoDelete: String { Localization.translate(key: "DefaultAutoDelete.Actions.ChangeAutoDelete", hash: 0x4bf70ccec369bcf9) }
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "DefaultAutoDelete.Actions.ChangeConfirmation", hash: 0xb27867648e37068e, [p1]) }
        static var actionsDisableTimer: String { Localization.translate(key: "DefaultAutoDelete.Actions.DisableTimer", hash: 0x837bc700c74bd074) }
        static func actionsEnableTimer(_ p1: String) -> String { Localization.translate(key: "DefaultAutoDelete.Actions.EnableTimer", hash: 0x2781c8020381b371, [p1]) }
    }

    enum defaultAutoDeleteActions {
        static var changeFailed: String { Localization.translate(key: "DefaultAutoDeleteActions.ChangeFailed", hash: 0xa2df6e5e74b95977) }
        static var loadFailed: String { Localization.translate(key: "DefaultAutoDeleteActions.LoadFailed", hash: 0x69f39cf9a426ca1d) }
        static var newChatsNote: String { Localization.translate(key: "DefaultAutoDeleteActions.NewChatsNote", hash: 0x942fb2bf9775f774) }
    }

    enum dictator {
        static func installAnotherAppNamedIsAlreadyThere(_ p1: String) -> String { Localization.translate(key: "Dictator.Install.AnotherAppNamedIsAlreadyThere", hash: 0x20cd006a82deb0dd, [p1]) }
        static func installDictatorCouldNotBePutInApplications(_ p1: String) -> String { Localization.translate(key: "Dictator.Install.DictatorCouldNotBePutInApplications", hash: 0x3edbc531cd55d0d7, [p1]) }
        static var installDownloadCouldNotBeUnpacked: String { Localization.translate(key: "Dictator.Install.DownloadCouldNotBeUnpacked", hash: 0xe6717fdff7ff1147) }
        static var installDownloadHasNoAppInside: String { Localization.translate(key: "Dictator.Install.DownloadHasNoAppInside", hash: 0xc7ee503ba13fa8b1) }
        static func installDownloadIsNotSignedByTelegram(_ p1: String) -> String { Localization.translate(key: "Dictator.Install.DownloadIsNotSignedByTelegram", hash: 0xf22f147e971eba03, [p1]) }
        static var installDownloadIsNotTheDictatorBuildThatWas: String { Localization.translate(key: "Dictator.Install.DownloadIsNotTheDictatorBuildThatWas", hash: 0xfe19ef66382f31ef) }
        static var installerDictatorCouldNotBeDownloaded: String { Localization.translate(key: "Dictator.Installer.DictatorCouldNotBeDownloaded", hash: 0xc05d0b8541c911e0) }
        static func installerDictatorCouldNotBeMovedToTheTrash(_ p1: String) -> String { Localization.translate(key: "Dictator.Installer.DictatorCouldNotBeMovedToTheTrash", hash: 0x6934a6da54df2e62, [p1]) }
        static var installerDictatorCouldNotBeMovedToTheTrashIn: String { Localization.translate(key: "Dictator.Installer.DictatorCouldNotBeMovedToTheTrashIn", hash: 0x610f329103dbdd6c) }
        static var installerDictatorDidNotQuitQuitItFromItsMenu: String { Localization.translate(key: "Dictator.Installer.DictatorDidNotQuitQuitItFromItsMenu", hash: 0x668832338b3149cc) }
        static var installerDictatorDidNotQuitSoItWasNotUpdated: String { Localization.translate(key: "Dictator.Installer.DictatorDidNotQuitSoItWasNotUpdated", hash: 0xebebc937115c1610) }
        static var installerDictatorIsNotInstalled: String { Localization.translate(key: "Dictator.Installer.DictatorIsNotInstalled", hash: 0x3475cfec86141e22) }
        static var installerDownloadMadeNoProgressForMinutes: String { Localization.translate(key: "Dictator.Installer.DownloadMadeNoProgressForMinutes", hash: 0x91c74584324e4388) }
        static var installerInstallingTookTooLong: String { Localization.translate(key: "Dictator.Installer.InstallingTookTooLong", hash: 0xdb303191a66cdbd0) }
        static var installerListOfDictatorBuildsCouldNotBeLoaded: String { Localization.translate(key: "Dictator.Installer.ListOfDictatorBuildsCouldNotBeLoaded", hash: 0x48eca41bc19086b7) }
        static func installerLocalBuild(_ p1: String) -> String { Localization.translate(key: "Dictator.Installer.LocalBuild", hash: 0x073b7268bead3068, [p1]) }
        static var installerNoDictatorBuildForThisMacWasFound: String { Localization.translate(key: "Dictator.Installer.NoDictatorBuildForThisMacWasFound", hash: 0x34465b77308169bc) }
        static var installerTheReleaseCouldNotBeOpened: String { Localization.translate(key: "Dictator.Installer.TheReleaseCouldNotBeOpened", hash: 0x8b6d5d730408f671) }
        static func installerVersionBuild(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Dictator.Installer.VersionBuild", hash: 0xd3cf7c2ab720c926, [p1, p2]) }
    }

    enum doNotTranslate {
        static var actionsChange: String { Localization.translate(key: "DoNotTranslate.Actions.Change", hash: 0xf57acb7d76ae412a) }
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "DoNotTranslate.Actions.ChangeConfirmation", hash: 0xf2d8bf4e1ecfbb6a, [p1]) }
        static var actionsChangeTranslation: String { Localization.translate(key: "DoNotTranslate.Actions.ChangeTranslation", hash: 0x90c33ba398b623de) }
        static func actionsOfferTranslationAgain(_ p1: String) -> String { Localization.translate(key: "DoNotTranslate.Actions.OfferTranslationAgain", hash: 0x688ef8bfa4eeb736, [p1]) }
        static func actionsStopOfferingTranslation(_ p1: String) -> String { Localization.translate(key: "DoNotTranslate.Actions.StopOfferingTranslation", hash: 0x333f081874f2a5dd, [p1]) }
    }

    enum doNotTranslateActions {
        static var changeFailed: String { Localization.translate(key: "DoNotTranslateActions.ChangeFailed", hash: 0xcc8e7a36c7ae6edf) }
        static var excludedLanguagesNote: String { Localization.translate(key: "DoNotTranslateActions.ExcludedLanguagesNote", hash: 0x795735c87d86dff5) }
        static var loadFailed: String { Localization.translate(key: "DoNotTranslateActions.LoadFailed", hash: 0x3f2e7bd6818edaf2) }
    }

    enum downloadStart {
        static func actionsDownloadFile(_ p1: String) -> String { Localization.translate(key: "DownloadStart.Actions.DownloadFile", hash: 0xebd01d917850cc59, [p1]) }
        static func actionsRevealFile(_ p1: String) -> String { Localization.translate(key: "DownloadStart.Actions.RevealFile", hash: 0x93a8ec2d35405182, [p1]) }
    }

    enum downloadStartActions {
        static var alreadyDownloadedNote: String { Localization.translate(key: "DownloadStartActions.AlreadyDownloadedNote", hash: 0x53e1940d8c5cfa78) }
        static var downloadingNote: String { Localization.translate(key: "DownloadStartActions.DownloadingNote", hash: 0x832b916e455d7818) }
        static var finderUnavailable: String { Localization.translate(key: "DownloadStartActions.FinderUnavailable", hash: 0x5f4e4430534e9ef7) }
        static var notDownloaded: String { Localization.translate(key: "DownloadStartActions.NotDownloaded", hash: 0x5eb08a8119b73e78) }
        static var startUnavailable: String { Localization.translate(key: "DownloadStartActions.StartUnavailable", hash: 0x978056157de4223d) }
    }

    enum downloads {
        static func actionsADownload(_ p1: String) -> String { Localization.translate(key: "Downloads.Actions.ADownload", hash: 0x121fb0902c3074f9, [p1]) }
        static var actionsCancelADownload: String { Localization.translate(key: "Downloads.Actions.CancelADownload", hash: 0x61185131d2662246) }
        static var actionsViewDownloads: String { Localization.translate(key: "Downloads.Actions.ViewDownloads", hash: 0x1dc3e57b9dfaeaa6) }
    }

    enum downloadsActions {
        static var changeUnavailable: String { Localization.translate(key: "DownloadsActions.ChangeUnavailable", hash: 0x4dc667656aa9d572) }
        static func downloadNotInProgress(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "DownloadsActions.DownloadNotInProgress", hash: 0x875e3b37225534f1, [p1, p2]) }
        static var finishedDownloadsNote: String { Localization.translate(key: "DownloadsActions.FinishedDownloadsNote", hash: 0x2c01667c05031e12) }
        static var listLoadFailed: String { Localization.translate(key: "DownloadsActions.ListLoadFailed", hash: 0xd51351f5cc7167ae) }
    }

    enum draft {
        static func actionsReadDraft(_ p1: String) -> String { Localization.translate(key: "Draft.Actions.ReadDraft", hash: 0xa82f835e9e2694ca, [p1]) }
    }

    enum draftActions {
        static func editingNote(_ p1: Int) -> String { Localization.translate(key: "DraftActions.EditingNote", hash: 0x1deef7f9cca5056e, [p1]) }
        static func readUnavailable(_ p1: String) -> String { Localization.translate(key: "DraftActions.ReadUnavailable", hash: 0xd5cffded76cf057c, [p1]) }
        static var unsentDraftNote: String { Localization.translate(key: "DraftActions.UnsentDraftNote", hash: 0x53db15dd7808e03b) }
    }

    enum featuredAndReceipt {
        static var actionsEmoji: String { Localization.translate(key: "FeaturedAndReceipt.Actions.Emoji", hash: 0xea84698339ac889d) }
        static func actionsReadPaymentReceipt(_ p1: String) -> String { Localization.translate(key: "FeaturedAndReceipt.Actions.ReadPaymentReceipt", hash: 0x3d78933a1073d9d4, [p1]) }
        static func actionsReceiptNotFound(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "FeaturedAndReceipt.Actions.ReceiptNotFound", hash: 0x9b9a12b9b41048c0, [p1, p2]) }
        static var actionsSticker: String { Localization.translate(key: "FeaturedAndReceipt.Actions.Sticker", hash: 0x9ecc408bcc25a44b) }
        static var actionsTrendingSetsLoadFailed: String { Localization.translate(key: "FeaturedAndReceipt.Actions.TrendingSetsLoadFailed", hash: 0x840d41fb4e845ba6) }
        static func actionsViewTrendingSets(_ p1: String) -> String { Localization.translate(key: "FeaturedAndReceipt.Actions.ViewTrendingSets", hash: 0xe79c07db6b2102b6, [p1]) }
    }

    enum featuredAndReceiptActions {
        static var installSetNote: String { Localization.translate(key: "FeaturedAndReceiptActions.InstallSetNote", hash: 0xd43a9af33760e49a) }
    }

    enum folderLinkAndStickers {
        static var actionsAddFolder: String { Localization.translate(key: "FolderLinkAndStickers.Actions.AddFolder", hash: 0x80974d31abf86267) }
        static func actionsAddFolderConfirmation(_ p1: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.AddFolderConfirmation", hash: 0x07857b7056741e3b, [p1]) }
        static var actionsAddFolderFailed: String { Localization.translate(key: "FolderLinkAndStickers.Actions.AddFolderFailed", hash: 0xf7ffd38c099379ae) }
        static var actionsAddFolderTimedOut: String { Localization.translate(key: "FolderLinkAndStickers.Actions.AddFolderTimedOut", hash: 0x969c334ffda644aa) }
        static func actionsAddFolderTitle(_ p1: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.AddFolderTitle", hash: 0xb5072a6152e88352, [p1]) }
        static var actionsChange: String { Localization.translate(key: "FolderLinkAndStickers.Actions.Change", hash: 0x6464c2419fe3227a) }
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.ChangeConfirmation", hash: 0xe89fc4147b49a256, [p1]) }
        static var actionsChangeGroupStickersTitle: String { Localization.translate(key: "FolderLinkAndStickers.Actions.ChangeGroupStickersTitle", hash: 0xd8490e47ce01da34) }
        static var actionsChangeStickerSetFailed: String { Localization.translate(key: "FolderLinkAndStickers.Actions.ChangeStickerSetFailed", hash: 0x7b672b5d6c994eae) }
        static var actionsChangeStickerSetTimedOut: String { Localization.translate(key: "FolderLinkAndStickers.Actions.ChangeStickerSetTimedOut", hash: 0x7fc48a011e741498) }
        static var actionsFolderLinkUnavailable: String { Localization.translate(key: "FolderLinkAndStickers.Actions.FolderLinkUnavailable", hash: 0x428fd7c76dd65729) }
        static func actionsRemoveGroupStickers(_ p1: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.RemoveGroupStickers", hash: 0x64bea4c390190d61, [p1]) }
        static func actionsSetGroupStickers(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.SetGroupStickers", hash: 0xe9a4e99103907c41, [p1, p2]) }
        static func actionsStickerSetNotFound(_ p1: String) -> String { Localization.translate(key: "FolderLinkAndStickers.Actions.StickerSetNotFound", hash: 0x1aad5f79032179ed, [p1]) }
    }

    enum folderLinkAndStickersActions {
        static var alreadyJoined: String { Localization.translate(key: "FolderLinkAndStickersActions.AlreadyJoined", hash: 0x4f9a38fd7fc61e2d) }
        static func joinMissingChats(_ p1: Int) -> String { Localization.translate(key: "FolderLinkAndStickersActions.JoinMissingChats_other", pluralHashes: .init(zeroHolder: 0xe78d10b26dd768aa, zero: 0xbbda28a8b33abfba, one: 0x88305b48e29e64f9, two: 0xdeb7e50fdbcc731d, few: 0x27283cb3bfe58b42, many: 0x3a03496f74c247d5, other: 0x79c37531fb796f27), [p1]) }
    }

    enum folderLinks {
        static func actionsChatLimitReached(_ p1: Int) -> String { Localization.translate(key: "FolderLinks.Actions.ChatLimitReached_other", pluralHashes: .init(zeroHolder: 0x0367b8072be736f6, zero: 0x81babdec752bf8a5, one: 0x834b4776aa8316ff, two: 0xe67682a79b54cb77, few: 0xc2490a9355c4f865, many: 0x9b454c474c98fafa, other: 0x3a83674d48121bb1), [p1]) }
        static func actionsChatsLoadFailed(_ p1: String) -> String { Localization.translate(key: "FolderLinks.Actions.ChatsLoadFailed", hash: 0xf4a4a21ff82c5e09, [p1]) }
        static var actionsChatsNotShareable: String { Localization.translate(key: "FolderLinks.Actions.ChatsNotShareable", hash: 0x987bbd126878c674) }
        static var actionsCreateLink: String { Localization.translate(key: "FolderLinks.Actions.CreateLink", hash: 0xd66fd022cc8cbf2f) }
        static func actionsCreateLinkConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FolderLinks.Actions.CreateLinkConfirmation", hash: 0xa3bb8725c21d0cdf, [p1, p2]) }
        static var actionsDelete: String { Localization.translate(key: "FolderLinks.Actions.Delete", hash: 0xf7c80d6f46447fb7) }
        static var actionsDeleteFolderLinkTitle: String { Localization.translate(key: "FolderLinks.Actions.DeleteFolderLinkTitle", hash: 0x58fd5c875aeb395f) }
        static func actionsDeleteLinkConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FolderLinks.Actions.DeleteLinkConfirmation", hash: 0x957b42f7d3d040be, [p1, p2]) }
        static var actionsDeleteLinkFailed: String { Localization.translate(key: "FolderLinks.Actions.DeleteLinkFailed", hash: 0x0336ec75259cf0ce) }
        static var actionsDeleteLinkTimedOut: String { Localization.translate(key: "FolderLinks.Actions.DeleteLinkTimedOut", hash: 0xd03e8e8563d8554a) }
        static var actionsLinkNotFound: String { Localization.translate(key: "FolderLinks.Actions.LinkNotFound", hash: 0x7ac3d3a35e6ad342) }
        static func actionsLinksLoadFailed(_ p1: String) -> String { Localization.translate(key: "FolderLinks.Actions.LinksLoadFailed", hash: 0xecec2cda04f23fe8, [p1]) }
        static func actionsNoShareableChats(_ p1: String) -> String { Localization.translate(key: "FolderLinks.Actions.NoShareableChats", hash: 0x27eab943fd357682, [p1]) }
        static var actionsShareFolderFailed: String { Localization.translate(key: "FolderLinks.Actions.ShareFolderFailed", hash: 0x4646f347052bbae5) }
        static var actionsShareFolderTitle: String { Localization.translate(key: "FolderLinks.Actions.ShareFolderTitle", hash: 0xcd3760937e53f2bf) }
        static func actionsSharedFoldersLimitReached(_ p1: Int) -> String { Localization.translate(key: "FolderLinks.Actions.SharedFoldersLimitReached_other", pluralHashes: .init(zeroHolder: 0xa79d020fbb259611, zero: 0x4b90034a7f1c55e8, one: 0xa52247e54125a8d8, two: 0xa7d91ac6814a13b2, few: 0x7302b07daca743e3, many: 0xcb8f78bea2499d08, other: 0xd9f2e9d4ce9782c6), [p1]) }
    }

    enum folderOrder {
        static var actionsChange: String { Localization.translate(key: "FolderOrder.Actions.Change", hash: 0x2f4382c43be3c012) }
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "FolderOrder.Actions.ChangeConfirmation", hash: 0x9442b1400e189ea1, [p1]) }
        static var actionsChangeFolderTagsFailed: String { Localization.translate(key: "FolderOrder.Actions.ChangeFolderTagsFailed", hash: 0xd3758031a50a9411) }
        static var actionsChangeFolderTagsTitle: String { Localization.translate(key: "FolderOrder.Actions.ChangeFolderTagsTitle", hash: 0x7f4ffeb0ce424f97) }
        static var actionsFolderTagsPremiumRequired: String { Localization.translate(key: "FolderOrder.Actions.FolderTagsPremiumRequired", hash: 0x34fbd85578e2e9d5) }
        static var actionsFoldersLoadFailed: String { Localization.translate(key: "FolderOrder.Actions.FoldersLoadFailed", hash: 0x59a6607e730f3e1d) }
        static var actionsHideFolderTags: String { Localization.translate(key: "FolderOrder.Actions.HideFolderTags", hash: 0x2c3cf5cb4d1e93fc) }
        static var actionsReorder: String { Localization.translate(key: "FolderOrder.Actions.Reorder", hash: 0xb299fd54b8e32909) }
        static func actionsReorderFoldersConfirmation(_ p1: String) -> String { Localization.translate(key: "FolderOrder.Actions.ReorderFoldersConfirmation", hash: 0xbee5b27a7a0716c6, [p1]) }
        static var actionsReorderFoldersFailed: String { Localization.translate(key: "FolderOrder.Actions.ReorderFoldersFailed", hash: 0xd19beebfa3dad02b) }
        static var actionsReorderFoldersTitle: String { Localization.translate(key: "FolderOrder.Actions.ReorderFoldersTitle", hash: 0x873b7214644e375a) }
        static var actionsSettingsLoadFailed: String { Localization.translate(key: "FolderOrder.Actions.SettingsLoadFailed", hash: 0xdefc40cf936fab53) }
        static var actionsShowFolderTags: String { Localization.translate(key: "FolderOrder.Actions.ShowFolderTags", hash: 0xaeb8c95ceb79f952) }
    }

    enum frequentContacts {
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "FrequentContacts.Actions.ChangeConfirmation", hash: 0x69494ea20ee4d5da, [p1]) }
        static var actionsChangeFrequentContactsFailed: String { Localization.translate(key: "FrequentContacts.Actions.ChangeFrequentContactsFailed", hash: 0x8ca553e0294139f0) }
        static func actionsContactNotFrequent(_ p1: String) -> String { Localization.translate(key: "FrequentContacts.Actions.ContactNotFrequent", hash: 0xe3f0b3c73003a003, [p1]) }
        static var actionsDisableFrequentContacts: String { Localization.translate(key: "FrequentContacts.Actions.DisableFrequentContacts", hash: 0x133137532b90d2ae) }
        static var actionsEnableFrequentContacts: String { Localization.translate(key: "FrequentContacts.Actions.EnableFrequentContacts", hash: 0xc152f175a6bd6078) }
        static var actionsFrequentContacts: String { Localization.translate(key: "FrequentContacts.Actions.FrequentContacts", hash: 0x4900de20756d9386) }
        static var actionsFrequentContactsLoadFailed: String { Localization.translate(key: "FrequentContacts.Actions.FrequentContactsLoadFailed", hash: 0xa0df3ca49444fe24) }
        static var actionsRemove: String { Localization.translate(key: "FrequentContacts.Actions.Remove", hash: 0xcda6a421775b7ab6) }
        static func actionsRemoveContactConfirmation(_ p1: String) -> String { Localization.translate(key: "FrequentContacts.Actions.RemoveContactConfirmation", hash: 0xbf81fa3c819f0cba, [p1]) }
        static func actionsRemoveContactFailed(_ p1: String) -> String { Localization.translate(key: "FrequentContacts.Actions.RemoveContactFailed", hash: 0xb4fc54598333fd8c, [p1]) }
        static var actionsTurnOff: String { Localization.translate(key: "FrequentContacts.Actions.TurnOff", hash: 0xa9b8a9972016a920) }
        static var actionsTurnOn: String { Localization.translate(key: "FrequentContacts.Actions.TurnOn", hash: 0x018057a5792e3634) }
    }

    enum gifts {
        static var actionsAnd: String { Localization.translate(key: "Gifts.Actions.And", hash: 0xb80c42109e96c7df) }
        static var actionsArrangeGiftsTitle: String { Localization.translate(key: "Gifts.Actions.ArrangeGiftsTitle", hash: 0x601499181aa46a47) }
        static var actionsChange: String { Localization.translate(key: "Gifts.Actions.Change", hash: 0x9a3d8d145704a307) }
        static func actionsChangeConfirmation(_ p1: String) -> String { Localization.translate(key: "Gifts.Actions.ChangeConfirmation", hash: 0x2cdf666d0275e42a, [p1]) }
        static var actionsChangeGiftTimedOut: String { Localization.translate(key: "Gifts.Actions.ChangeGiftTimedOut", hash: 0x616f2904c3d226b5) }
        static var actionsGiftsLoadFailed: String { Localization.translate(key: "Gifts.Actions.GiftsLoadFailed", hash: 0xfb186fc025541a7c) }
        static func actionsHideGift(_ p1: Int) -> String { Localization.translate(key: "Gifts.Actions.HideGift", hash: 0x04e15ff1079fbe6c, [p1]) }
        static var actionsOwnGiftsLoadFailed: String { Localization.translate(key: "Gifts.Actions.OwnGiftsLoadFailed", hash: 0x403edb34d862b1e0) }
        static func actionsPinGift(_ p1: Int) -> String { Localization.translate(key: "Gifts.Actions.PinGift", hash: 0x40ac680fd6bd7781, [p1]) }
        static func actionsShowGift(_ p1: Int) -> String { Localization.translate(key: "Gifts.Actions.ShowGift", hash: 0x86d9721e7da7a5cd, [p1]) }
        static func actionsUnpinGift(_ p1: Int) -> String { Localization.translate(key: "Gifts.Actions.UnpinGift", hash: 0x2e8bb441c9fd7173, [p1]) }
        static func actionsViewProfileGifts(_ p1: String) -> String { Localization.translate(key: "Gifts.Actions.ViewProfileGifts", hash: 0x77b347026252737f, [p1]) }
    }

    enum giftsActions {
        static func giftNotFound(_ p1: Int) -> String { Localization.translate(key: "GiftsActions.GiftNotFound", hash: 0x38af03ab1928654b, [p1]) }
    }

    enum globalPrivacy {
        static var actionsAndRefuse: String { Localization.translate(key: "GlobalPrivacy.Actions.AndRefuse", hash: 0x0bbed2a5c3122787) }
        static var actionsChange: String { Localization.translate(key: "GlobalPrivacy.Actions.Change", hash: 0xb50d987ab4934617) }
        static var actionsChangeWhichGiftsYouAcceptTitle: String { Localization.translate(key: "GlobalPrivacy.Actions.ChangeWhichGiftsYouAcceptTitle", hash: 0x6b2345f53e97cee8) }
        static var actionsChangeWhoCanMessageYouTitle: String { Localization.translate(key: "GlobalPrivacy.Actions.ChangeWhoCanMessageYouTitle", hash: 0x38318c97afb5f8b1) }
        static var actionsFreeMessagesConfirmation: String { Localization.translate(key: "GlobalPrivacy.Actions.FreeMessagesConfirmation", hash: 0xf826d4fa17679fc5) }
        static func actionsGiftPrivacyConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "GlobalPrivacy.Actions.GiftPrivacyConfirmation", hash: 0xc9b7056e1ef90c75, [p1, p2, p3]) }
        static var actionsGiftPrivacyPremiumRequired: String { Localization.translate(key: "GlobalPrivacy.Actions.GiftPrivacyPremiumRequired", hash: 0xbd55da8c30627e15) }
        static var actionsGiftPrivacyUnavailable: String { Localization.translate(key: "GlobalPrivacy.Actions.GiftPrivacyUnavailable", hash: 0x8e95599da88ae881) }
        static var actionsHidden: String { Localization.translate(key: "GlobalPrivacy.Actions.Hidden", hash: 0xe169db49525e0d39) }
        static var actionsLimitMessagesConfirmation: String { Localization.translate(key: "GlobalPrivacy.Actions.LimitMessagesConfirmation", hash: 0x75e5f37819f121d7) }
        static var actionsMessagePrivacyPremiumRequired: String { Localization.translate(key: "GlobalPrivacy.Actions.MessagePrivacyPremiumRequired", hash: 0x9d5125e09a8f6725) }
        static var actionsMessagePrivacyUnavailable: String { Localization.translate(key: "GlobalPrivacy.Actions.MessagePrivacyUnavailable", hash: 0x2a8db76c311222cd) }
        static var actionsNoGifts: String { Localization.translate(key: "GlobalPrivacy.Actions.NoGifts", hash: 0x161f5434f4d9eda3) }
        static func actionsPaidMessagesConfirmation(_ p1: Int) -> String { Localization.translate(key: "GlobalPrivacy.Actions.PaidMessagesConfirmation_other", pluralHashes: .init(zeroHolder: 0xe5acb2cf95b6f7f7, zero: 0xe4ccff92cda9c7c3, one: 0xa26d7b5a049d8ac0, two: 0x1e160c7eb5b00f3b, few: 0x5b02a501c280745f, many: 0xb91750bb88a1abb4, other: 0xbf3060921e2265e6), [p1]) }
        static var actionsPaidMessagesUnavailable: String { Localization.translate(key: "GlobalPrivacy.Actions.PaidMessagesUnavailable", hash: 0x816e5be6a1a46e94) }
        static var actionsPrivacySettingsLoadFailed: String { Localization.translate(key: "GlobalPrivacy.Actions.PrivacySettingsLoadFailed", hash: 0x17a170820f24a36b) }
        static var actionsRequestTimedOut: String { Localization.translate(key: "GlobalPrivacy.Actions.RequestTimedOut", hash: 0x6129b9942581e968) }
        static var actionsShown: String { Localization.translate(key: "GlobalPrivacy.Actions.Shown", hash: 0x4f606fd6561e6da5) }
    }

    enum globalPrivacyActions {
        static var contactsAndPremium: String { Localization.translate(key: "GlobalPrivacyActions.ContactsAndPremium", hash: 0xca8a533f6c1a5719) }
        static var everybody: String { Localization.translate(key: "GlobalPrivacyActions.Everybody", hash: 0xc5df89d805c868e8) }
        static var giftButtonHidden: String { Localization.translate(key: "GlobalPrivacyActions.GiftButtonHidden", hash: 0xfd2aae2f491605e9) }
        static var giftButtonShown: String { Localization.translate(key: "GlobalPrivacyActions.GiftButtonShown", hash: 0xa31eca01d5bc36fb) }
        static func giftsSummary(_ p1: String, _ p2: String) -> String { Localization.translate(key: "GlobalPrivacyActions.GiftsSummary", hash: 0x95c3f9d0717174f5, [p1, p2]) }
        static func paidMessages(_ p1: Int) -> String { Localization.translate(key: "GlobalPrivacyActions.PaidMessages_other", pluralHashes: .init(zeroHolder: 0xa065aef390828487, zero: 0x243d3af233ddcec2, one: 0xb09adb5a264229a8, two: 0xe07f203547897ce2, few: 0x9a124e0fdaf9fbd6, many: 0x04770bb15ebcede7, other: 0x53d4335cc3ab8b0b), [p1]) }
    }

    enum groups {
        static var actionsAdd: String { Localization.translate(key: "Groups.Actions.Add", hash: 0xa895e7425d85f491) }
        static var actionsAddAdminFailed: String { Localization.translate(key: "Groups.Actions.AddAdminFailed", hash: 0xbff46f243f835c09) }
        static var actionsAddMemberFailed: String { Localization.translate(key: "Groups.Actions.AddMemberFailed", hash: 0x5af3a1b24d0ac7e5) }
        static func actionsAddMembersConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.AddMembersConfirmation", hash: 0xcde03b6b0462974d, [p1, p2]) }
        static var actionsAddMembersTitle: String { Localization.translate(key: "Groups.Actions.AddMembersTitle", hash: 0x2e880346624c610d) }
        static func actionsAdminRank(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.AdminRank", hash: 0xc42a974a8c4b3aa9, [p1]) }
        static var actionsAllowAllPermissions: String { Localization.translate(key: "Groups.Actions.AllowAllPermissions", hash: 0xb16dc1657570626e) }
        static var actionsAnd: String { Localization.translate(key: "Groups.Actions.And", hash: 0xfb31505e885d9370) }
        static var actionsBan: String { Localization.translate(key: "Groups.Actions.Ban", hash: 0x2702354d483abb0e) }
        static func actionsBanMemberConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Groups.Actions.BanMemberConfirmation", hash: 0x7b76ff150d25fa2d, [p1, p2, p3]) }
        static var actionsBanMemberTitle: String { Localization.translate(key: "Groups.Actions.BanMemberTitle", hash: 0xb8016b9b0e41e101) }
        static var actionsChange: String { Localization.translate(key: "Groups.Actions.Change", hash: 0x1ba28932fbc734e3) }
        static func actionsChangeConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Groups.Actions.ChangeConfirmation", hash: 0x7f2bbad533c42360, [p1, p2, p3]) }
        static var actionsChangeGroupAdminFailed: String { Localization.translate(key: "Groups.Actions.ChangeGroupAdminFailed", hash: 0x420d88440131d1b9) }
        static func actionsChangePermissionsConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.ChangePermissionsConfirmation", hash: 0xe34ab480dc1b59b9, [p1, p2]) }
        static var actionsChangePermissionsTitle: String { Localization.translate(key: "Groups.Actions.ChangePermissionsTitle", hash: 0x8012f71a09c97603) }
        static func actionsChangeTopicStateFailed(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.ChangeTopicStateFailed", hash: 0x44ed0b381b4b68af, [p1]) }
        static func actionsChannelUsernameUnavailable(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.ChannelUsernameUnavailable", hash: 0xb0b5d7a2764b8908, [p1, p2]) }
        static var actionsClose: String { Localization.translate(key: "Groups.Actions.Close", hash: 0x8c5272f790353ac7) }
        static var actionsCreate: String { Localization.translate(key: "Groups.Actions.Create", hash: 0xf639cd746c558f43) }
        static var actionsCreateAChannelTitle: String { Localization.translate(key: "Groups.Actions.CreateAChannelTitle", hash: 0x9dbe507f2209379b) }
        static var actionsCreateAGroupTitle: String { Localization.translate(key: "Groups.Actions.CreateAGroupTitle", hash: 0xcded5b4b7092512c) }
        static var actionsCreateATopicTitle: String { Localization.translate(key: "Groups.Actions.CreateATopicTitle", hash: 0x4e72d4d754756b2c) }
        static func actionsCreateChannelConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Groups.Actions.CreateChannelConfirmation", hash: 0x1d43a38ece41b1cf, [p1, p2, p3]) }
        static var actionsCreateChannelFailed: String { Localization.translate(key: "Groups.Actions.CreateChannelFailed", hash: 0xdcbb553e426a47de) }
        static func actionsCreateGroupConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Groups.Actions.CreateGroupConfirmation", hash: 0x4e32d3670e33231c, [p1, p2, p3]) }
        static var actionsCreateGroupFailed: String { Localization.translate(key: "Groups.Actions.CreateGroupFailed", hash: 0xe469f19f9721db32) }
        static func actionsCreateInviteLink(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.CreateInviteLink", hash: 0xaf3c336f4e9bb4ab, [p1]) }
        static var actionsCreateInviteLinkFailed: String { Localization.translate(key: "Groups.Actions.CreateInviteLinkFailed", hash: 0x306626085a8deb3d) }
        static func actionsCreateTopicConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.CreateTopicConfirmation", hash: 0x8d9386fe044add51, [p1, p2]) }
        static var actionsCreateTopicFailed: String { Localization.translate(key: "Groups.Actions.CreateTopicFailed", hash: 0xec74e18275155d48) }
        static var actionsDelete: String { Localization.translate(key: "Groups.Actions.Delete", hash: 0xf94f480c53f5584c) }
        static func actionsDeleteChatConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.DeleteChatConfirmation", hash: 0xd6f9ef03e525222f, [p1, p2]) }
        static func actionsDeleteChatFailed(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.DeleteChatFailed", hash: 0x62cec033df684f4c, [p1]) }
        static var actionsDeleteChatTitle: String { Localization.translate(key: "Groups.Actions.DeleteChatTitle", hash: 0x5b3c50a0c8396cc3) }
        static func actionsDeleteRequiresOwner(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.DeleteRequiresOwner", hash: 0x8289383f2db065e9, [p1]) }
        static func actionsDenyPermissions(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.DenyPermissions", hash: 0xcf191b460ec40dd6, [p1]) }
        static var actionsEditChatTitle: String { Localization.translate(key: "Groups.Actions.EditChatTitle", hash: 0xdd867d805788fe91) }
        static var actionsEditDescriptionFailed: String { Localization.translate(key: "Groups.Actions.EditDescriptionFailed", hash: 0x595f0f3e226a930c) }
        static var actionsEditTitleFailed: String { Localization.translate(key: "Groups.Actions.EditTitleFailed", hash: 0xa5851d3dc284bc45) }
        static func actionsEditTopic(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.EditTopic", hash: 0x7b0d67715ecd68a5, [p1]) }
        static func actionsEditedDescription(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.EditedDescription", hash: 0xa302365fab73b323, [p1]) }
        static func actionsEditedTitle(_ p1: String) -> String { Localization.translate(key: "Groups.Actions.EditedTitle", hash: 0xe16d2b83656c99eb, [p1]) }
        static var actionsForEveryone: String { Localization.translate(key: "Groups.Actions.ForEveryone", hash: 0xeb0c2e7ea6c03c3a) }
        static var actionsForum: String { Localization.translate(key: "Groups.Actions.Forum", hash: 0x5f3969ab593f27be) }
        static var actionsFromYourChatList: String { Localization.translate(key: "Groups.Actions.FromYourChatList", hash: 0x69e84b9c6a5d70c3) }
        static var actionsGroup: String { Localization.translate(key: "Groups.Actions.Group", hash: 0x6a9972490efb467b) }
        static var actionsInviteMemberFirst: String { Localization.translate(key: "Groups.Actions.InviteMemberFirst", hash: 0x356261563cd3919e) }
        static var actionsLift: String { Localization.translate(key: "Groups.Actions.Lift", hash: 0x38e9aad6469bb5d4) }
        static func actionsLiftRestrictionsConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.LiftRestrictionsConfirmation", hash: 0xf35d26e5ea273491, [p1, p2]) }
        static var actionsLiftRestrictionsTitle: String { Localization.translate(key: "Groups.Actions.LiftRestrictionsTitle", hash: 0x25839cd8d6a0069c) }
        static var actionsMakeAdmin: String { Localization.translate(key: "Groups.Actions.MakeAdmin", hash: 0xc5a947bb982ac741) }
        static func actionsMakeAdminConfirmation(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Groups.Actions.MakeAdminConfirmation", hash: 0x2374a48d224a45af, [p1, p2, p3, p4]) }
        static var actionsMakeAdminTitle: String { Localization.translate(key: "Groups.Actions.MakeAdminTitle", hash: 0xbdeb19ceeb0104b1) }
        static var actionsPrivate: String { Localization.translate(key: "Groups.Actions.Private", hash: 0xdfc290b5b48dffc2) }
        static var actionsPublic: String { Localization.translate(key: "Groups.Actions.Public", hash: 0x51cb9eff8b99f2c9) }
        static var actionsRemove: String { Localization.translate(key: "Groups.Actions.Remove", hash: 0x4d7ee12a6d260688) }
        static func actionsRemoveAdminConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.RemoveAdminConfirmation", hash: 0x5be05ca5920d4376, [p1, p2]) }
        static var actionsRemoveAdminTitle: String { Localization.translate(key: "Groups.Actions.RemoveAdminTitle", hash: 0x109a773251261a5b) }
        static func actionsRemoveMemberConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Groups.Actions.RemoveMemberConfirmation", hash: 0xe18d70dcbb80f672, [p1, p2]) }
        static var actionsRemoveMemberTitle: String { Localization.translate(key: "Groups.Actions.RemoveMemberTitle", hash: 0xfc0f4e3e3cf9f085) }
        static var actionsRenameTopicFailed: String { Localization.translate(key: "Groups.Actions.RenameTopicFailed", hash: 0x06f8d152d36075fc) }
        static var actionsReopen: String { Localization.translate(key: "Groups.Actions.Reopen", hash: 0x77a416ad16f62a65) }
        static var actionsRestrict: String { Localization.translate(key: "Groups.Actions.Restrict", hash: 0x404f46f9186a6788) }
        static func actionsRestrictMemberConfirmation(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Groups.Actions.RestrictMemberConfirmation", hash: 0x3b80d832a99eed25, [p1, p2, p3, p4]) }
        static var actionsRestrictMemberFailed: String { Localization.translate(key: "Groups.Actions.RestrictMemberFailed", hash: 0x84f5153856c08395) }
        static var actionsRestrictMemberTitle: String { Localization.translate(key: "Groups.Actions.RestrictMemberTitle", hash: 0xf08c1a2bb5b17c0f) }
        static var actionsRestrictionsRequireSupergroup: String { Localization.translate(key: "Groups.Actions.RestrictionsRequireSupergroup", hash: 0x452218c22c860e99) }
        static var actionsSave: String { Localization.translate(key: "Groups.Actions.Save", hash: 0x25f1339cb6e4447e) }
        static func actionsSetSlowMode(_ p1: Int) -> String { Localization.translate(key: "Groups.Actions.SetSlowMode_other", pluralHashes: .init(zeroHolder: 0x8ae5bd9f97f5f49f, zero: 0xda1ec9d988b1e32c, one: 0xa55057af4e94893c, two: 0x6bf12fedaac1f6f8, few: 0x7d04ed7e9bfe70aa, many: 0x2651bf2fba3d709d, other: 0xc6cb209a0989e169), [p1]) }
        static var actionsSetSlowModeFailed: String { Localization.translate(key: "Groups.Actions.SetSlowModeFailed", hash: 0xd8fe474c59bda8e6) }
        static var actionsSlowModeRequiresSupergroup: String { Localization.translate(key: "Groups.Actions.SlowModeRequiresSupergroup", hash: 0x8fca5bb84a71a611) }
        static var actionsTooManyAdmins: String { Localization.translate(key: "Groups.Actions.TooManyAdmins", hash: 0xad385cb85d46735d) }
        static var actionsTooManyChats: String { Localization.translate(key: "Groups.Actions.TooManyChats", hash: 0xe492156e178b3656) }
        static var actionsTurnSlowModeOff: String { Localization.translate(key: "Groups.Actions.TurnSlowModeOff", hash: 0x006c371f4ae28629) }
        static var actionsWith: String { Localization.translate(key: "Groups.Actions.With", hash: 0x5962ecc58c9a74ba) }
    }

    enum housekeeping {
        static func actionsAutoDeleteAfter(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.AutoDeleteAfter", hash: 0x4a0f694ad8834cce, [p1]) }
        static func actionsAutoDeleteConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Housekeeping.Actions.AutoDeleteConfirmation", hash: 0x9d510b8219cdd63c, [p1, p2]) }
        static var actionsAutoDeletePermissionDenied: String { Localization.translate(key: "Housekeeping.Actions.AutoDeletePermissionDenied", hash: 0x2f7de4dd290bfde4) }
        static var actionsCancelMessages: String { Localization.translate(key: "Housekeeping.Actions.CancelMessages", hash: 0x223bcb21d75c2cbd) }
        static func actionsCancelScheduled(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Housekeeping.Actions.CancelScheduled_other", pluralHashes: .init(zeroHolder: 0x3b43dbaa7f7566d1, zero: 0xbb920c712062fb62, one: 0xf07d8517237f04d2, two: 0x0986e317a0ae48d7, few: 0x9f33aac50821775a, many: 0x16cd8eb8c3fab476, other: 0xc91f54eb3498c0e7), [p1, p2]) }
        static var actionsCancelScheduledMessagesTitle: String { Localization.translate(key: "Housekeeping.Actions.CancelScheduledMessagesTitle", hash: 0x1e8ecf6ba49d296c) }
        static var actionsChange: String { Localization.translate(key: "Housekeeping.Actions.Change", hash: 0xfe1d42930dce4908) }
        static var actionsChangeAutoDeleteTitle: String { Localization.translate(key: "Housekeeping.Actions.ChangeAutoDeleteTitle", hash: 0xf54d4fef818be943) }
        static var actionsClear: String { Localization.translate(key: "Housekeeping.Actions.Clear", hash: 0x9ceac396a3df9e7f) }
        static func actionsClearHistoryConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Housekeeping.Actions.ClearHistoryConfirmation", hash: 0x94a07669b5b6b9e1, [p1, p2]) }
        static var actionsClearHistoryTitle: String { Localization.translate(key: "Housekeeping.Actions.ClearHistoryTitle", hash: 0x844e91174c2bfc74) }
        static var actionsEveryChat: String { Localization.translate(key: "Housekeeping.Actions.EveryChat", hash: 0xc3192c99e4303d7b) }
        static func actionsEveryChatIn(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.EveryChatIn", hash: 0xacb72fba10588a4d, [p1]) }
        static var actionsForEveryone: String { Localization.translate(key: "Housekeeping.Actions.ForEveryone", hash: 0x369502eb42701f97) }
        static var actionsForYou: String { Localization.translate(key: "Housekeeping.Actions.ForYou", hash: 0xd1b17fadf2be00e8) }
        static var actionsMarkAllAsReadTitle: String { Localization.translate(key: "Housekeeping.Actions.MarkAllAsReadTitle", hash: 0x86abc69b6d30e96c) }
        static var actionsMarkAsRead: String { Localization.translate(key: "Housekeeping.Actions.MarkAsRead", hash: 0x7445c5723982fc80) }
        static func actionsMarkAsReadConfirmation(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.MarkAsReadConfirmation", hash: 0x7f5f6fac9cfdc6a2, [p1]) }
        static func actionsMarkAsUnread(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.MarkAsUnread", hash: 0x5010d0b54505c73a, [p1]) }
        static var actionsReschedule: String { Localization.translate(key: "Housekeeping.Actions.Reschedule", hash: 0x1ce1fc4d2700bd02) }
        static func actionsRescheduleConfirmation(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Housekeeping.Actions.RescheduleConfirmation_other", pluralHashes: .init(zeroHolder: 0x6db3b643161312a7, zero: 0xc13afacc5bc2a783, one: 0xcbf2abc339f17871, two: 0x067cd766d2d4e14c, few: 0x9878f7ae819a6967, many: 0x089161edb1458ac5, other: 0xb2a130515c309a80), [p1, p2, p3]) }
        static var actionsRescheduleTitle: String { Localization.translate(key: "Housekeeping.Actions.RescheduleTitle", hash: 0x74a368f223c25111) }
        static var actionsScheduledMessagesLoadFailed: String { Localization.translate(key: "Housekeeping.Actions.ScheduledMessagesLoadFailed", hash: 0xc709ba279617ddfe) }
        static var actionsSend: String { Localization.translate(key: "Housekeeping.Actions.Send", hash: 0xaa433e843ce109f1) }
        static var actionsSendNowTitle: String { Localization.translate(key: "Housekeeping.Actions.SendNowTitle", hash: 0xb0ad6f765cf55091) }
        static func actionsSendScheduled(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Housekeeping.Actions.SendScheduled_other", pluralHashes: .init(zeroHolder: 0xf62832e215197050, zero: 0xda92a0c306bd2485, one: 0x07e3d4e4e0939c03, two: 0x5600c43ce6c447fc, few: 0x905af11fb5e556ef, many: 0x32b8f47e40273dab, other: 0xd92027b6bdc2cbd5), [p1, p2]) }
        static var actionsTurnOffAutoDelete: String { Localization.translate(key: "Housekeeping.Actions.TurnOffAutoDelete", hash: 0x84617d359d95bb11) }
        static var actionsUnpinAll: String { Localization.translate(key: "Housekeeping.Actions.UnpinAll", hash: 0x8cfeb44be9ed038d) }
        static func actionsUnpinAllConfirmation(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.UnpinAllConfirmation", hash: 0x701a195989a3bcb6, [p1]) }
        static var actionsUnpinAllMessagesTitle: String { Localization.translate(key: "Housekeeping.Actions.UnpinAllMessagesTitle", hash: 0x3e2c382d72ade52d) }
        static var actionsUnpinPermissionDenied: String { Localization.translate(key: "Housekeeping.Actions.UnpinPermissionDenied", hash: 0x5631f94cef60ab6c) }
        static func actionsViewScheduledMessages(_ p1: String) -> String { Localization.translate(key: "Housekeeping.Actions.ViewScheduledMessages", hash: 0xd8a5fceaf014c372, [p1]) }
    }

    enum insights {
        static func actionsBoostsUnavailable(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.BoostsUnavailable", hash: 0xb4f7f29eef8f8823, [p1]) }
        static var actionsCallsLoadFailed: String { Localization.translate(key: "Insights.Actions.CallsLoadFailed", hash: 0x918c514fc8b64860) }
        static func actionsChatStatisticsUnavailable(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.ChatStatisticsUnavailable", hash: 0x5a1b8b3245da3801, [p1]) }
        static var actionsChatStatisticsUnsupported: String { Localization.translate(key: "Insights.Actions.ChatStatisticsUnsupported", hash: 0xcca81b7dbc313fbf) }
        static var actionsJoin: String { Localization.translate(key: "Insights.Actions.Join", hash: 0x93abd7a7b82cc39a) }
        static var actionsJoinTheVoiceChatTitle: String { Localization.translate(key: "Insights.Actions.JoinTheVoiceChatTitle", hash: 0x301a63b9e3b21d7d) }
        static func actionsJoinVoiceChatConfirmation(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.JoinVoiceChatConfirmation", hash: 0x67e666be1064584b, [p1]) }
        static func actionsNoActiveVoiceChat(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.NoActiveVoiceChat", hash: 0x00a06981cfa16ecf, [p1]) }
        static func actionsPostNotFound(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Insights.Actions.PostNotFound", hash: 0xcd0a4db42b668a23, [p1, p2]) }
        static var actionsPostStatisticsUnavailable: String { Localization.translate(key: "Insights.Actions.PostStatisticsUnavailable", hash: 0x3c81369a90ec35f5) }
        static var actionsPostStatisticsUnsupported: String { Localization.translate(key: "Insights.Actions.PostStatisticsUnsupported", hash: 0x09b3432faa6daf62) }
        static var actionsStatisticsLoadFailed: String { Localization.translate(key: "Insights.Actions.StatisticsLoadFailed", hash: 0x1eb85ed616f18b78) }
        static func actionsViewBoosts(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.ViewBoosts", hash: 0x0ac12d5b702cdb53, [p1]) }
        static func actionsViewChatStatistics(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.ViewChatStatistics", hash: 0x6a45bc10f5ba2e7b, [p1]) }
        static func actionsViewPostStatistics(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.ViewPostStatistics", hash: 0x3d471bfc2f1c33ae, [p1]) }
        static var actionsViewRecentCalls: String { Localization.translate(key: "Insights.Actions.ViewRecentCalls", hash: 0xd388dae96a8e1470) }
        static func actionsViewVoiceChat(_ p1: String) -> String { Localization.translate(key: "Insights.Actions.ViewVoiceChat", hash: 0x97ff49257fb9877a, [p1]) }
    }

    enum inviteLinks {
        static var actionsChatUnavailable: String { Localization.translate(key: "InviteLinks.Actions.ChatUnavailable", hash: 0x3386ba2e2387c61c) }
        static var actionsDelete: String { Localization.translate(key: "InviteLinks.Actions.Delete", hash: 0x7570494227080555) }
        static func actionsDeleteAllRevokedLinksConfirmation(_ p1: String) -> String { Localization.translate(key: "InviteLinks.Actions.DeleteAllRevokedLinksConfirmation", hash: 0x3ed514680b46f4a8, [p1]) }
        static var actionsDeleteInviteLinkTitle: String { Localization.translate(key: "InviteLinks.Actions.DeleteInviteLinkTitle", hash: 0x3b0e7ab3cb583bfe) }
        static var actionsDeleteLinkFailed: String { Localization.translate(key: "InviteLinks.Actions.DeleteLinkFailed", hash: 0x9be49f01833a33ac) }
        static var actionsDeleteLinkTimedOut: String { Localization.translate(key: "InviteLinks.Actions.DeleteLinkTimedOut", hash: 0x6c79685e794ff3d4) }
        static var actionsDeleteLinksTimedOut: String { Localization.translate(key: "InviteLinks.Actions.DeleteLinksTimedOut", hash: 0xad5e29c6220d6a7a) }
        static func actionsDeleteRevokedLinkConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InviteLinks.Actions.DeleteRevokedLinkConfirmation", hash: 0xa93b71e072414ca5, [p1, p2]) }
        static func actionsEditInviteLinkConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "InviteLinks.Actions.EditInviteLinkConfirmation", hash: 0x79e7211aa38c8870, [p1, p2, p3]) }
        static var actionsEditInviteLinkTitle: String { Localization.translate(key: "InviteLinks.Actions.EditInviteLinkTitle", hash: 0x62e9dea39e6cf7b3) }
        static var actionsEditLinkFailed: String { Localization.translate(key: "InviteLinks.Actions.EditLinkFailed", hash: 0x151d6abcdd099c52) }
        static func actionsInviteLinksLoadFailed(_ p1: String) -> String { Localization.translate(key: "InviteLinks.Actions.InviteLinksLoadFailed", hash: 0xc80a1b2259b2dcad, [p1]) }
        static var actionsJoinedMembersLoadFailed: String { Localization.translate(key: "InviteLinks.Actions.JoinedMembersLoadFailed", hash: 0x920260b63f6ed199) }
        static func actionsReplacePrimaryLinkConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InviteLinks.Actions.ReplacePrimaryLinkConfirmation", hash: 0x136385e588f53b8f, [p1, p2]) }
        static var actionsRequestTimedOut: String { Localization.translate(key: "InviteLinks.Actions.RequestTimedOut", hash: 0x0f23d9131ff1236c) }
        static var actionsRevoke: String { Localization.translate(key: "InviteLinks.Actions.Revoke", hash: 0xb12f3d20a844bb05) }
        static var actionsRevokeInviteLinkTitle: String { Localization.translate(key: "InviteLinks.Actions.RevokeInviteLinkTitle", hash: 0x19c2f017d03f3e24) }
        static func actionsRevokeLinkConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InviteLinks.Actions.RevokeLinkConfirmation", hash: 0x3b6dad6720220015, [p1, p2]) }
        static var actionsRevokeLinkFailed: String { Localization.translate(key: "InviteLinks.Actions.RevokeLinkFailed", hash: 0xa79948ec2012c3e2) }
        static var actionsSave: String { Localization.translate(key: "InviteLinks.Actions.Save", hash: 0x091cb7e65ba8e151) }
        static func actionsViewInviteLinks(_ p1: String) -> String { Localization.translate(key: "InviteLinks.Actions.ViewInviteLinks", hash: 0xe70307c6d0234b02, [p1]) }
        static func actionsViewJoinedMembers(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InviteLinks.Actions.ViewJoinedMembers", hash: 0x16ffff4ba1dc1552, [p1, p2]) }
    }

    enum joinRequests {
        static var actionsApprove: String { Localization.translate(key: "JoinRequests.Actions.Approve", hash: 0xda574bd5b0089a1a) }
        static func actionsApproveEveryone(_ p1: String) -> String { Localization.translate(key: "JoinRequests.Actions.ApproveEveryone", hash: 0x1cf7f303e64c6e42, [p1]) }
        static var actionsApproveJoinRequestTitle: String { Localization.translate(key: "JoinRequests.Actions.ApproveJoinRequestTitle", hash: 0x7db75fb1db83042d) }
        static func actionsApprovePerson(_ p1: String, _ p2: String) -> String { Localization.translate(key: "JoinRequests.Actions.ApprovePerson", hash: 0x34bc2253e992d1da, [p1, p2]) }
        static var actionsChangeNotConfirmed: String { Localization.translate(key: "JoinRequests.Actions.ChangeNotConfirmed", hash: 0x29af1a200058e859) }
        static var actionsDecline: String { Localization.translate(key: "JoinRequests.Actions.Decline", hash: 0x80966409134883d3) }
        static func actionsDeclineEveryone(_ p1: String) -> String { Localization.translate(key: "JoinRequests.Actions.DeclineEveryone", hash: 0xe128ea5250d82cd4, [p1]) }
        static var actionsDeclineJoinRequestTitle: String { Localization.translate(key: "JoinRequests.Actions.DeclineJoinRequestTitle", hash: 0x3bce15044451c73b) }
        static func actionsDeclinePerson(_ p1: String, _ p2: String) -> String { Localization.translate(key: "JoinRequests.Actions.DeclinePerson", hash: 0x8975ec5e9e7c8f1a, [p1, p2]) }
        static var actionsJoinRequestsLoadFailed: String { Localization.translate(key: "JoinRequests.Actions.JoinRequestsLoadFailed", hash: 0xbe317ddbfa29c8b1) }
        static func actionsJoinRequestsUnavailable(_ p1: String) -> String { Localization.translate(key: "JoinRequests.Actions.JoinRequestsUnavailable", hash: 0xdc7e7b5a1072ac11, [p1]) }
        static var actionsNoPendingRequest: String { Localization.translate(key: "JoinRequests.Actions.NoPendingRequest", hash: 0x7a49c38fe14d75f3) }
        static func actionsUserRequestNotFound(_ p1: String, _ p2: String) -> String { Localization.translate(key: "JoinRequests.Actions.UserRequestNotFound", hash: 0xcf5ea8f62e49c42e, [p1, p2]) }
    }

    enum lists {
        static var actionsAddTasksFailed: String { Localization.translate(key: "Lists.Actions.AddTasksFailed", hash: 0x73675e15b12437d4) }
        static var actionsAddTasksPermissionDenied: String { Localization.translate(key: "Lists.Actions.AddTasksPermissionDenied", hash: 0x133dea9a45623d36) }
        static var actionsClose: String { Localization.translate(key: "Lists.Actions.Close", hash: 0xc843c324e1a96bc1) }
        static func actionsClosePollConfirmation(_ p1: String) -> String { Localization.translate(key: "Lists.Actions.ClosePollConfirmation", hash: 0xda5a5e28571844c0, [p1]) }
        static var actionsClosePollPermissionDenied: String { Localization.translate(key: "Lists.Actions.ClosePollPermissionDenied", hash: 0x27954144cdb34b85) }
        static var actionsClosePollTimedOut: String { Localization.translate(key: "Lists.Actions.ClosePollTimedOut", hash: 0x4e07c5737d055971) }
        static var actionsCloseThePollTitle: String { Localization.translate(key: "Lists.Actions.CloseThePollTitle", hash: 0x049aeb6ff95289f8) }
        static var actionsCompleteTasksFailed: String { Localization.translate(key: "Lists.Actions.CompleteTasksFailed", hash: 0x526106e132341ef5) }
        static var actionsCompleteTasksPermissionDenied: String { Localization.translate(key: "Lists.Actions.CompleteTasksPermissionDenied", hash: 0xd49eca89962f18ff) }
        static func actionsNameTagConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Lists.Actions.NameTagConfirmation", hash: 0x655e1449c5513873, [p1, p2]) }
        static var actionsNameTagTimedOut: String { Localization.translate(key: "Lists.Actions.NameTagTimedOut", hash: 0xcd3ac22830a7cd1b) }
        static var actionsNameTheTagTitle: String { Localization.translate(key: "Lists.Actions.NameTheTagTitle", hash: 0xd2657e44a474bf8b) }
        static func actionsNotAChecklist(_ p1: Int) -> String { Localization.translate(key: "Lists.Actions.NotAChecklist", hash: 0x877ef0a295db825b, [p1]) }
        static var actionsNotAPoll: String { Localization.translate(key: "Lists.Actions.NotAPoll", hash: 0x6d155e384e9fd2ec) }
        static var actionsPollAlreadyClosed: String { Localization.translate(key: "Lists.Actions.PollAlreadyClosed", hash: 0x619d0b877c8206f5) }
        static func actionsRemoveTagNameConfirmation(_ p1: String) -> String { Localization.translate(key: "Lists.Actions.RemoveTagNameConfirmation", hash: 0xa9e66bb8e3b50c08, [p1]) }
        static var actionsSave: String { Localization.translate(key: "Lists.Actions.Save", hash: 0x758ab7964470ea92) }
        static var actionsSend: String { Localization.translate(key: "Lists.Actions.Send", hash: 0x0fa2230a24203aeb) }
        static var actionsSendAsYouTitle: String { Localization.translate(key: "Lists.Actions.SendAsYouTitle", hash: 0xf6098abb58696132) }
        static func actionsSendChecklistConfirmation(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Lists.Actions.SendChecklistConfirmation_other", pluralHashes: .init(zeroHolder: 0x52550e2a80822d50, zero: 0xa22e538fa71dcc61, one: 0x5781aea681037d33, two: 0x5c4ddd2baaf708d4, few: 0xe28b4c8d076ac501, many: 0x7fc80a417cb2fff5, other: 0x0a22b9774fe99e1b), [p1, p2, p3]) }
        static var actionsSendChecklistFailed: String { Localization.translate(key: "Lists.Actions.SendChecklistFailed", hash: 0xae8e68fbc70f90aa) }
        static var actionsTagsLoadFailed: String { Localization.translate(key: "Lists.Actions.TagsLoadFailed", hash: 0x218b576a085df9fa) }
        static var actionsTagsLoadFailedRetry: String { Localization.translate(key: "Lists.Actions.TagsLoadFailedRetry", hash: 0xbb3b53cbc44a577c) }
        static var actionsUpdate: String { Localization.translate(key: "Lists.Actions.Update", hash: 0xbe8511bf0e69a289) }
        static func actionsUpdateChecklistConfirmation(_ p1: String) -> String { Localization.translate(key: "Lists.Actions.UpdateChecklistConfirmation", hash: 0x6d35bdf01b67bf93, [p1]) }
        static var actionsUpdateTheChecklistTitle: String { Localization.translate(key: "Lists.Actions.UpdateTheChecklistTitle", hash: 0xced23007c4f31071) }
        static var actionsViewSavedTags: String { Localization.translate(key: "Lists.Actions.ViewSavedTags", hash: 0x8206b40adc42f8cd) }
    }

    enum listsAndLimits {
        static var actionsClear: String { Localization.translate(key: "ListsAndLimits.Actions.Clear", hash: 0x01e61f42e549448d) }
        static var actionsClearRecentSearchesConfirmation: String { Localization.translate(key: "ListsAndLimits.Actions.ClearRecentSearchesConfirmation", hash: 0xe4b66bd84b57909a) }
        static var actionsClearRecentSearchesFailed: String { Localization.translate(key: "ListsAndLimits.Actions.ClearRecentSearchesFailed", hash: 0x0e2fef8605839f30) }
        static var actionsClearRecentSearchesTitle: String { Localization.translate(key: "ListsAndLimits.Actions.ClearRecentSearchesTitle", hash: 0xd456fd2a242e93f0) }
        static var actionsLimitsLoadFailed: String { Localization.translate(key: "ListsAndLimits.Actions.LimitsLoadFailed", hash: 0xced22dd7e2412719) }
        static var actionsNotificationExceptionsLoadFailed: String { Localization.translate(key: "ListsAndLimits.Actions.NotificationExceptionsLoadFailed", hash: 0x22f002ff6f1ee209) }
        static var actionsRecentSearchesLoadFailed: String { Localization.translate(key: "ListsAndLimits.Actions.RecentSearchesLoadFailed", hash: 0x301b4b94bb0bbc49) }
        static func actionsRemovedMembersPermissionDenied(_ p1: String) -> String { Localization.translate(key: "ListsAndLimits.Actions.RemovedMembersPermissionDenied", hash: 0x7bac45764e101ba3, [p1]) }
        static var actionsViewLimits: String { Localization.translate(key: "ListsAndLimits.Actions.ViewLimits", hash: 0x7c65548fbf9e1c85) }
        static var actionsViewNotificationExceptions: String { Localization.translate(key: "ListsAndLimits.Actions.ViewNotificationExceptions", hash: 0xf3e196dfe258fe6c) }
        static var actionsViewRecentSearches: String { Localization.translate(key: "ListsAndLimits.Actions.ViewRecentSearches", hash: 0x0f09d23f056d34ec) }
        static func actionsViewRemovedMembers(_ p1: String) -> String { Localization.translate(key: "ListsAndLimits.Actions.ViewRemovedMembers", hash: 0xe28b823af11bb0a2, [p1]) }
    }

    enum listsAndLimitsActions {
        static var notificationExceptionsNote: String { Localization.translate(key: "ListsAndLimitsActions.NotificationExceptionsNote", hash: 0x19422d07a49618ac) }
        static var removedMembersNote: String { Localization.translate(key: "ListsAndLimitsActions.RemovedMembersNote", hash: 0x38546318e9d655b9) }
        static var uploadLimitNote: String { Localization.translate(key: "ListsAndLimitsActions.UploadLimitNote", hash: 0xb892c004da3219b4) }
    }

    enum liveLocation {
        static var actionsAgentUpdatesPosition: String { Localization.translate(key: "LiveLocation.Actions.AgentUpdatesPosition", hash: 0x217348270c35f6c1) }
        static var actionsChatUnavailable: String { Localization.translate(key: "LiveLocation.Actions.ChatUnavailable", hash: 0x6ead74876b9df13d) }
        static var actionsFollowsMac: String { Localization.translate(key: "LiveLocation.Actions.FollowsMac", hash: 0xff9537df480311cc) }
        static var actionsLiveLocationsLoadFailed: String { Localization.translate(key: "LiveLocation.Actions.LiveLocationsLoadFailed", hash: 0xe611176c1face54c) }
        static var actionsMacLocationUnavailable: String { Localization.translate(key: "LiveLocation.Actions.MacLocationUnavailable", hash: 0xb85a2eaac9911c58) }
        static func actionsMoveLiveLocation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "LiveLocation.Actions.MoveLiveLocation", hash: 0x039781668b5723a8, [p1, p2, p3]) }
        static func actionsNoSharedLocation(_ p1: String) -> String { Localization.translate(key: "LiveLocation.Actions.NoSharedLocation", hash: 0x50373d7ece3bcd73, [p1]) }
        static var actionsRequestTimedOut: String { Localization.translate(key: "LiveLocation.Actions.RequestTimedOut", hash: 0xd2cb07fee941272c) }
        static var actionsSendLocationFailed: String { Localization.translate(key: "LiveLocation.Actions.SendLocationFailed", hash: 0xd7ebce57d411c45b) }
        static var actionsShare: String { Localization.translate(key: "LiveLocation.Actions.Share", hash: 0x1a6427696920a64e) }
        static var actionsShareLiveLocationTitle: String { Localization.translate(key: "LiveLocation.Actions.ShareLiveLocationTitle", hash: 0x4cb85f4ba1a7ed40) }
        static func actionsShareLocationConfirmation(_ p1: String, _ p2: String, _ p3: String, _ p4: String, _ p5: String) -> String { Localization.translate(key: "LiveLocation.Actions.ShareLocationConfirmation", hash: 0x2faa33684acf3c0e, [p1, p2, p3, p4, p5]) }
        static var actionsStop: String { Localization.translate(key: "LiveLocation.Actions.Stop", hash: 0xa179301b272165d1) }
        static func actionsStopLocationConfirmation(_ p1: String) -> String { Localization.translate(key: "LiveLocation.Actions.StopLocationConfirmation", hash: 0x1e2776d8fcf4c08e, [p1]) }
        static var actionsStopSharingTitle: String { Localization.translate(key: "LiveLocation.Actions.StopSharingTitle", hash: 0x05489931bc968b2f) }
        static func actionsViewLiveLocations(_ p1: String) -> String { Localization.translate(key: "LiveLocation.Actions.ViewLiveLocations", hash: 0x9435f25ca973e641, [p1]) }
    }

    enum liveLocationActions {
        static var nobodySharing: String { Localization.translate(key: "LiveLocationActions.NobodySharing", hash: 0xbb38b4e79b79e35d) }
        static var sharingNote: String { Localization.translate(key: "LiveLocationActions.SharingNote", hash: 0x4087387dad2a8381) }
    }

    enum localAgent {
        static func actionDispatcherParams(_ p1: String) -> String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.", hash: 0x48977965db40af16, [p1]) }
        static var actionDispatcherParamsAddYouToGroups: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.AddYouToGroups", hash: 0xbce5ac89e90b742c) }
        static var actionDispatcherParamsAgentRequest: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.AgentRequest", hash: 0xefa990a36fb951fe) }
        static var actionDispatcherParamsAllow: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.Allow", hash: 0xab920e6cc139a526) }
        static var actionDispatcherParamsCallYou: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.CallYou", hash: 0xa87c2a94d917e99a) }
        static var actionDispatcherParamsFoldersDidnTLoadTryAgain: String { Localization.translate(key: "LocalAgent.ActionDispatcherParams.FoldersDidnTLoadTryAgain", hash: 0xf90ee3efbb1a991a) }
        static var actionDispatcherParamsLinkToYourAccountWhenForwardingYourMessages: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.LinkToYourAccountWhenForwardingYourMessages", hash: 0xe9920ee4eacea7af) }
        static var actionDispatcherParamsSeeYourBio: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SeeYourBio", hash: 0xe39c278ebf5b0b43) }
        static var actionDispatcherParamsSeeYourBirthday: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SeeYourBirthday", hash: 0x8085dc3bb725fbca) }
        static var actionDispatcherParamsSeeYourLastSeenTime: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SeeYourLastSeenTime", hash: 0xc34ef06217ec3ac7) }
        static var actionDispatcherParamsSeeYourPhoneNumber: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SeeYourPhoneNumber", hash: 0x42b28eaf57e4307e) }
        static var actionDispatcherParamsSeeYourProfilePhoto: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SeeYourProfilePhoto", hash: 0x342c01fed7a36e69) }
        static var actionDispatcherParamsSendYouVoiceMessages: String { Localization.translate(key: "LocalAgent.ActionDispatcher.Params.SendYouVoiceMessages", hash: 0x6cd3d712327fff4d) }
        static var actionDispatcherParamsShownToTheUserInThisChatAsADraft: String { Localization.translate(key: "LocalAgent.ActionDispatcherParams.ShownToTheUserInThisChatAsADraft", hash: 0xaba626b0df0f91f3) }
        static var actionServiceDraftCannotBeSentFromHereOpen: String { Localization.translate(key: "LocalAgent.ActionService.DraftCannotBeSentFromHereOpen", hash: 0x4d4c9943f6615892) }
        static var actionServiceTelegramCanTCheckForDictatorUpdatesRightNow: String { Localization.translate(key: "LocalAgent.ActionService.TelegramCanTCheckForDictatorUpdatesRightNow", hash: 0xe2460274de66c271) }
        static var actionServiceTelegramIsSwitchingAccountsTryAgain: String { Localization.translate(key: "LocalAgent.ActionService.TelegramIsSwitchingAccountsTryAgain", hash: 0x378a5b47c104fca4) }
        static var actionServiceTheAIAssistantChatIsnTReady: String { Localization.translate(key: "LocalAgent.ActionService.TheAIAssistantChatIsnTReady", hash: 0x030b1f16007677e3) }
        static var actionServiceThisConversationSTelegramAccountIsLoggedOutItMust: String { Localization.translate(key: "LocalAgent.ActionService.ThisConversationSTelegramAccountIsLoggedOutItMust", hash: 0xd9c949041fc8cc7c) }
        static var actionsAgentRequest: String { Localization.translate(key: "LocalAgent.Actions.AgentRequest", hash: 0x34791102abe7501a) }
        static var actionsAllow: String { Localization.translate(key: "LocalAgent.Actions.Allow", hash: 0x828ddb60b6c18797) }
        static func actionsIsNeverAvailableToTheAgentSecretChatsAnd(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.IsNeverAvailableToTheAgentSecretChatsAnd", hash: 0xf66354b1276d7993, [p1]) }
        static func actionsLockdownActionDisabled(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.LockdownActionDisabled", hash: 0x3f8eb7fbe99f8534, [p1]) }
        static func actionsNoChatMatches(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.NoChatMatches", hash: 0x044c14a99f6d8e47, [p1]) }
        static func actionsNotAllowedByTheUserSTelegramPermissions(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.NotAllowedByTheUserSTelegramPermissions", hash: 0x4889b137de698d77, [p1]) }
        static func actionsShowsSomethingOnScreenAndThisConversationSTelegramAccount(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.ShowsSomethingOnScreenAndThisConversationSTelegramAccount", hash: 0x12e1833950f61d8c, [p1]) }
        static var actionsTelegramIsLockedUnlockTelegramAndMakeANew: String { Localization.translate(key: "LocalAgent.Actions.TelegramIsLockedUnlockTelegramAndMakeANew", hash: 0x072a48b16a708f8a) }
        static func actionsTheUserBlockedTheAgentFrom(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Actions.TheUserBlockedTheAgentFrom", hash: 0xbaa18d25a3b7a587, [p1]) }
        static var actionsTheUserDeclinedThisRequest: String { Localization.translate(key: "LocalAgent.Actions.TheUserDeclinedThisRequest", hash: 0x97286894220b22a5) }
        static var actionsTheUserDidnTAnswerInTime: String { Localization.translate(key: "LocalAgent.Actions.TheUserDidnTAnswerInTime", hash: 0x0d413a587e4aafab) }
        static var actionsTheUserTurnedOffTelegramActionsForTheAgent: String { Localization.translate(key: "LocalAgent.Actions.TheUserTurnedOffTelegramActionsForTheAgent", hash: 0xfff7da3cb508516e) }
        static var actionsThisNeedsTheUserSConfirmationAndThisRequest: String { Localization.translate(key: "LocalAgent.Actions.ThisNeedsTheUserSConfirmationAndThisRequest", hash: 0x0189494470f98b9b) }
        static func clientCouldNotReachTheLocalAgent(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Client.CouldNotReachTheLocalAgent", hash: 0x2a26c482dc592725, [p1]) }
        static func clientLocalAgentFailed(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Client.LocalAgentFailed", hash: 0x47f1afffd7db9697, [p1]) }
        static var clientLocalAgentIsNotRunningOpenDictatorOn: String { Localization.translate(key: "LocalAgent.Client.LocalAgentIsNotRunningOpenDictatorOn", hash: 0x2b93ec11f933b9bb) }
        static var clientStopped: String { Localization.translate(key: "LocalAgent.Client.Stopped", hash: 0x9f863d2f7304e28d) }
        static var clientTheGroupTurnEndedBeforeEveryAgentFinished: String { Localization.translate(key: "LocalAgent.Client.TheGroupTurnEndedBeforeEveryAgentFinished", hash: 0x6535756776101b2f) }
        static var engineActionsALocation: String { Localization.translate(key: "LocalAgent.EngineActions.ALocation", hash: 0x6df4d527e8696f65) }
        static var engineActionsCall: String { Localization.translate(key: "LocalAgent.EngineActions.Call", hash: 0xdf193d6a600c0e89) }
        static var engineActionsCall2: String { Localization.translate(key: "LocalAgent.EngineActions.Call2", hash: 0x13cc3bf138e025f2) }
        static var engineActionsChange: String { Localization.translate(key: "LocalAgent.EngineActions.Change", hash: 0x1107b8e3a953673e) }
        static var engineActionsChangeUsername: String { Localization.translate(key: "LocalAgent.EngineActions.ChangeUsername", hash: 0x2c92a2d1dc941eaf) }
        static func engineActionsDays(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.Days_other", pluralHashes: .init(zeroHolder: 0x4daf25c5a44716cd, zero: 0x1990ac4d6e351a54, one: 0x2384fe9f2fa4db5b, two: 0x91689d6f9f62c061, few: 0xe9942b9eab7bcd79, many: 0x8bc16f4caeb6279d, other: 0xa8a3ae60b7d1a406), [p1]) }
        static func engineActionsDidnTResolveToAChatItMayNotExist(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.DidnTResolveToAChatItMayNotExist", hash: 0xd695f94781f74ede, [p1]) }
        static func engineActionsDidnTResolveToAChatOrBotItMay(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.DidnTResolveToAChatOrBotItMay", hash: 0xc5be1f18ebdbadf5, [p1]) }
        static func engineActionsDownloadAFileFrom(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.DownloadAFileFrom", hash: 0x2fe64c9126d4839d, [p1]) }
        static func engineActionsHasNoTopicsItIsnTAForum(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.HasNoTopicsItIsnTAForum", hash: 0x8517e79d06298618, [p1]) }
        static func engineActionsHours(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.Hours_other", pluralHashes: .init(zeroHolder: 0xb9aa879c0064f87c, zero: 0x068b10daaf0cb82d, one: 0x7d541146a02ab1d4, two: 0xe767f983fa5d772d, few: 0xe743bf5313ecfd0e, many: 0xfa9c97ab7fad7083, other: 0xfaa3dbcff210162a), [p1]) }
        static func engineActionsMessageDidnTLoadFromTelegramTryAgain(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.MessageDidnTLoadFromTelegramTryAgain", hash: 0xab29f1b00a95116a, [p1]) }
        static func engineActionsMessageIsnTInItWasDeletedOrThisAccount(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.MessageIsnTInItWasDeletedOrThisAccount", hash: 0x5bfc125270cc7d73, [p1, p2]) }
        static func engineActionsMissingMessage(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.MissingMessage", hash: 0x5adb5441c68fa2e2, [p1, p2]) }
        static func engineActionsMissingMessages(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.MissingMessages_other", pluralHashes: .init(zeroHolder: 0x26f82f2df9963c18, zero: 0x4978b676e4c933fa, one: 0x9847608d19d485ce, two: 0x992e1f01f20dcdcc, few: 0xf8f0c9f005e2d7f3, many: 0x2546461cddb3264b, other: 0x4006347de1cbab8d), [p1, p2]) }
        static func engineActionsMonths(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.Months_other", pluralHashes: .init(zeroHolder: 0x154fc98efab190e3, zero: 0xaafd9629124110eb, one: 0x02a73c8523916e77, two: 0xdeefbac0b415e282, few: 0xd47b31d5aa999d7d, many: 0x8dc6222c496ed6e4, other: 0x3800f80bd16f8732), [p1]) }
        static var engineActionsNoLinkPrivateChatsAndBasicGroupsHaveNoMessage: String { Localization.translate(key: "LocalAgent.EngineActions.NoLinkPrivateChatsAndBasicGroupsHaveNoMessage", hash: 0x6a053f9bccb0724b) }
        static var engineActionsNothingIsSentUntilYouTapSend: String { Localization.translate(key: "LocalAgent.EngineActions.NothingIsSentUntilYouTapSend", hash: 0xa670f0d3257f371b) }
        static var engineActionsOpenATelegramLink: String { Localization.translate(key: "LocalAgent.EngineActions.OpenATelegramLink", hash: 0x123423ae16c30a3f) }
        static func engineActionsOpenInTelegram(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.OpenInTelegram", hash: 0xcbd9dd79046cb3d4, [p1]) }
        static var engineActionsPhotoAbove: String { Localization.translate(key: "LocalAgent.EngineActions.PhotoAbove", hash: 0x3a8374736b6bc1e3) }
        static var engineActionsPoll: String { Localization.translate(key: "LocalAgent.EngineActions.Poll", hash: 0x4ab9f6bc1d5f0845) }
        static var engineActionsQuiz: String { Localization.translate(key: "LocalAgent.EngineActions.Quiz", hash: 0x4e86554ea260e5ea) }
        static func engineActionsReadMessages(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.ReadMessages_other", pluralHashes: .init(zeroHolder: 0x19e809ccdc50b247, zero: 0xc820a328fe9a8e10, one: 0x2ac619c35206af1c, two: 0xf80b69bd2a0c215c, few: 0x27cac2f36632a044, many: 0x971a009859a2bbf1, other: 0xb36da434e0b3a526), [p1, p2]) }
        static func engineActionsReadMessagesAroundAMessageIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.ReadMessagesAroundAMessageIn", hash: 0x09cdda2a8fa45ab5, [p1]) }
        static func engineActionsRemoveTheUsernameOf(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.RemoveTheUsernameOf", hash: 0x57785445475efd16, [p1]) }
        static func engineActionsRetractYourVoteIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.RetractYourVoteIn", hash: 0x65138da829b32a47, [p1]) }
        static func engineActionsSeconds(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.Seconds_other", pluralHashes: .init(zeroHolder: 0x17921802804f057f, zero: 0xc7bd5037613214f8, one: 0xf8aea57207c66e10, two: 0xbca51ec816b149c7, few: 0x623d5e7cc1603d49, many: 0x3b7defa51cbcdc57, other: 0x5251545b63887a7a), [p1]) }
        static func engineActionsSeeTheGroupsYouShareWith(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SeeTheGroupsYouShareWith", hash: 0x89d7b920f2e5d04f, [p1]) }
        static func engineActionsSeeTheTopicsOf(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SeeTheTopicsOf", hash: 0xa328d1e05ea8107b, [p1]) }
        static func engineActionsSeeWhoReactedToAMessageIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SeeWhoReactedToAMessageIn", hash: 0x8e6f72d4ec5fa7c4, [p1]) }
        static func engineActionsSeeWhoReadAMessageIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SeeWhoReadAMessageIn", hash: 0x8d89661ee7eb4812, [p1]) }
        static var engineActionsSend: String { Localization.translate(key: "LocalAgent.EngineActions.Send", hash: 0xe83477359ebafd82) }
        static var engineActionsSendALocation: String { Localization.translate(key: "LocalAgent.EngineActions.SendALocation", hash: 0xa2f61343963fa2ba) }
        static var engineActionsSendAPoll: String { Localization.translate(key: "LocalAgent.EngineActions.SendAPoll", hash: 0x49bcdc8b41bb4bbf) }
        static var engineActionsSendASticker: String { Localization.translate(key: "LocalAgent.EngineActions.SendASticker", hash: 0x918c04feb1adc654) }
        static func engineActionsSendAStickerTo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SendAStickerTo", hash: 0x3b701b0ca7dc7604, [p1, p2]) }
        static func engineActionsSendATo(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SendATo", hash: 0x7e307ed515989f5f, [p1, p2, p3, p4]) }
        static func engineActionsSendLocation(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SendLocation", hash: 0xe40b2fc746894478, [p1, p2, p3, p4]) }
        static func engineActionsSendTo(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SendTo", hash: 0xc12f75fcf9a62624, [p1]) }
        static func engineActionsSendTo2(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SendTo2", hash: 0xb66b8a0594016cae, [p1, p2, p3]) }
        static var engineActionsSentToTelegramCurrentScreenShowsWhatOpened: String { Localization.translate(key: "LocalAgent.EngineActions.SentToTelegramCurrentScreenShowsWhatOpened", hash: 0x6920736f7a456f08) }
        static func engineActionsSetTheUsernameOfTo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.SetTheUsernameOfTo", hash: 0x46da5913bfe7df9f, [p1, p2]) }
        static func engineActionsShownAbove(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.ShownAbove", hash: 0x1cc437c984e9d6d2, [p1, p2]) }
        static func engineActionsStartACallWith(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.StartACallWith", hash: 0xb6bc50ba5d3d179e, [p1, p2]) }
        static var engineActionsTelegramCouldnTOpenTheLink: String { Localization.translate(key: "LocalAgent.EngineActions.TelegramCouldnTOpenTheLink", hash: 0x524dd39798b737b5) }
        static var engineActionsTelegramTookTheLinkButNothingNewAppearedOnScreen: String { Localization.translate(key: "LocalAgent.EngineActions.TelegramTookTheLinkButNothingNewAppearedOnScreen", hash: 0x26277662c67c786f) }
        static func engineActionsThatMessageWasnTFoundIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.ThatMessageWasnTFoundIn", hash: 0x6b95cacd378532d9, [p1]) }
        static var engineActionsTheGroupsInCommonDidnTLoadTryAgain: String { Localization.translate(key: "LocalAgent.EngineActions.TheGroupsInCommonDidnTLoadTryAgain", hash: 0xa16aa7414e5eb2a5) }
        static var engineActionsTheMessagesDidnTLoadTryAgain: String { Localization.translate(key: "LocalAgent.EngineActions.TheMessagesDidnTLoadTryAgain", hash: 0xa85fab956154af42) }
        static var engineActionsThoseMessagesHaveNoTextToTranslate: String { Localization.translate(key: "LocalAgent.EngineActions.ThoseMessagesHaveNoTextToTranslate", hash: 0x3900f2be9b832483) }
        static var engineActionsTranslateAText: String { Localization.translate(key: "LocalAgent.EngineActions.TranslateAText", hash: 0xb6183bbd35c0a7b9) }
        static func engineActionsTranslateMessagesIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.TranslateMessagesIn", hash: 0x84d8c9ac57aaa0e4, [p1]) }
        static var engineActionsTranslationDidnTAnswerTryAgain: String { Localization.translate(key: "LocalAgent.EngineActions.TranslationDidnTAnswerTryAgain", hash: 0x4a533335e3504db0) }
        static var engineActionsVideo: String { Localization.translate(key: "LocalAgent.EngineActions.Video", hash: 0x56b0bad16c5bb7aa) }
        static var engineActionsVideoCall: String { Localization.translate(key: "LocalAgent.EngineActions.VideoCall", hash: 0x38ee996eef628b50) }
        static var engineActionsVoice: String { Localization.translate(key: "LocalAgent.EngineActions.Voice", hash: 0x8350a9965f119992) }
        static func engineActionsVoteInAPollIn(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.VoteInAPollIn", hash: 0xa0b0c70804fd1d57, [p1]) }
        static func engineActionsWeeks(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.EngineActions.Weeks_other", pluralHashes: .init(zeroHolder: 0xacf498f14cfb172e, zero: 0x277ba67fb807f666, one: 0x09320c748be03aa8, two: 0x505bca9f2fda316f, few: 0x746a893355a9be08, many: 0xfca002d1f6e26991, other: 0x6fbf59804ef14bba), [p1]) }
        static func engineActionsWithThisCaption(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineActions.WithThisCaption", hash: 0x1eb2ac8c486204e3, [p1]) }
        static var engineServiceAddMemberRefused: String { Localization.translate(key: "LocalAgent.EngineService.AddMemberRefused", hash: 0xc674a7baea262459) }
        static var engineServiceBotCannotJoin: String { Localization.translate(key: "LocalAgent.EngineService.BotCannotJoin", hash: 0x14ab31e2e55dfe28) }
        static var engineServiceChatFull: String { Localization.translate(key: "LocalAgent.EngineService.ChatFull", hash: 0xd17ee11ab1633577) }
        static var engineServiceDownloadIncomplete: String { Localization.translate(key: "LocalAgent.EngineService.DownloadIncomplete", hash: 0xa2414b293d56f8d7) }
        static var engineServiceFileTooLarge: String { Localization.translate(key: "LocalAgent.EngineService.FileTooLarge", hash: 0xe3902eb28bb95bff) }
        static func engineServiceFileTooLargeToDownload(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineService.FileTooLargeToDownload", hash: 0xd919d940956db1be, [p1]) }
        static var engineServiceInvalidInvite: String { Localization.translate(key: "LocalAgent.EngineService.InvalidInvite", hash: 0xe43935c5d5016ab9) }
        static var engineServiceInviteNeedsConfirmation: String { Localization.translate(key: "LocalAgent.EngineService.InviteNeedsConfirmation", hash: 0x1348a319e7058cd3) }
        static var engineServiceInviteNotLoaded: String { Localization.translate(key: "LocalAgent.EngineService.InviteNotLoaded", hash: 0xa7afab33760c2ba5) }
        static var engineServiceInviteRefused: String { Localization.translate(key: "LocalAgent.EngineService.InviteRefused", hash: 0x675393be3f7df1d8) }
        static var engineServiceMemberTooManyChats: String { Localization.translate(key: "LocalAgent.EngineService.MemberTooManyChats", hash: 0x51b803deee9baed8) }
        static var engineServiceMessageNotFound: String { Localization.translate(key: "LocalAgent.EngineService.MessageNotFound", hash: 0x2bc541067b9313cf) }
        static func engineServiceNoMatchingSticker(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineService.NoMatchingSticker", hash: 0x289adeabe487adbc, [p1]) }
        static var engineServiceNoMedia: String { Localization.translate(key: "LocalAgent.EngineService.NoMedia", hash: 0x5b18a0f0fb4e1554) }
        static var engineServiceNoReadReceipts: String { Localization.translate(key: "LocalAgent.EngineService.NoReadReceipts", hash: 0xfc1f180156374b88) }
        static var engineServiceNotPoll: String { Localization.translate(key: "LocalAgent.EngineService.NotPoll", hash: 0xa5cdcbbaaf8237ac) }
        static var engineServicePrivacyPreventsAdding: String { Localization.translate(key: "LocalAgent.EngineService.PrivacyPreventsAdding", hash: 0x19910ee334108aa9) }
        static var engineServiceReactionsNotLoaded: String { Localization.translate(key: "LocalAgent.EngineService.ReactionsNotLoaded", hash: 0x799584d1f08bb96b) }
        static var engineServiceTooManyBots: String { Localization.translate(key: "LocalAgent.EngineService.TooManyBots", hash: 0x71da9fb4ab9deb68) }
        static var engineServiceTooManyChats: String { Localization.translate(key: "LocalAgent.EngineService.TooManyChats", hash: 0x7e695df1c52ae416) }
        static var engineServiceUnbanFirst: String { Localization.translate(key: "LocalAgent.EngineService.UnbanFirst", hash: 0x5136b3e0bffac625) }
        static func engineServiceUsernameForSale(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineService.UsernameForSale", hash: 0x6609c480b6d8b342, [p1]) }
        static func engineServiceUsernameInvalid(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineService.UsernameInvalid", hash: 0x3936735ecb3a0dd5, [p1]) }
        static var engineServiceUsernameRefused: String { Localization.translate(key: "LocalAgent.EngineService.UsernameRefused", hash: 0xdf83d13196a75d13) }
        static func engineServiceUsernameTaken(_ p1: String) -> String { Localization.translate(key: "LocalAgent.EngineService.UsernameTaken", hash: 0x514e1d15f689884d, [p1]) }
        static var engineServiceVoteRefused: String { Localization.translate(key: "LocalAgent.EngineService.VoteRefused", hash: 0xe9c89f1a92de0db4) }
        static var harnessModelsDaily: String { Localization.translate(key: "LocalAgent.HarnessModels.Daily", hash: 0xb97bd34536766b43) }
        static func harnessModelsEveryDays(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryDays_other", pluralHashes: .init(zeroHolder: 0x6405d2ec3c5d7497, zero: 0xe142187897514a3a, one: 0x5fdd35df126bc1d8, two: 0x991106b251e298cb, few: 0x730ab1607cc31588, many: 0x18341ac2fe1e2cca, other: 0xe296dad332728b13), [p1]) }
        static func harnessModelsEveryHours(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryHours_other", pluralHashes: .init(zeroHolder: 0xd1d632e33485b1e2, zero: 0xbca3f0e724ed843c, one: 0x3cd4d357172e9774, two: 0x900aebf442448426, few: 0x05a44c0f6fdefd94, many: 0x5ea7c83f7a4195b6, other: 0xda3fd7aa6d9f20ba), [p1]) }
        static func harnessModelsEveryMinutes(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryMinutes_other", pluralHashes: .init(zeroHolder: 0x3a43da952ea3dcbc, zero: 0x0c9a961c0aa4729c, one: 0xa538e1e2a8bf8ae6, two: 0xfab7ac1fd3b89e61, few: 0xc20f0236177d4ff4, many: 0x7995681b4225f519, other: 0x7b8e7659f9d3d2c4), [p1]) }
        static var harnessModelsPaused: String { Localization.translate(key: "LocalAgent.HarnessModels.Paused", hash: 0x9251e329182099ab) }
        static var loopLoop: String { Localization.translate(key: "LocalAgent.Loop.Loop", hash: 0x2402097547bc8944) }
        static var scriptingChat: String { Localization.translate(key: "LocalAgent.Scripting.Chat", hash: 0xb683747bbbe8d8a1) }
        static var scriptingNoUnreadChats: String { Localization.translate(key: "LocalAgent.Scripting.NoUnreadChats", hash: 0xcc1287a6fcf9ad80) }
        static var statusDefault: String { Localization.translate(key: "LocalAgent.Status.Default", hash: 0x1a880d97fe247b65) }
        static var statusExtraHigh: String { Localization.translate(key: "LocalAgent.Status.ExtraHigh", hash: 0xf79d6316c9da85f0) }
        static var statusHigh: String { Localization.translate(key: "LocalAgent.Status.High", hash: 0x21f29631e8bb0f0f) }
        static var statusHighDescription: String { Localization.translate(key: "LocalAgent.Status.HighDescription", hash: 0x6a3ba4fe8a2083a7) }
        static var statusLow: String { Localization.translate(key: "LocalAgent.Status.Low", hash: 0xec11fe6fdc20f0f3) }
        static var statusLowDescription: String { Localization.translate(key: "LocalAgent.Status.LowDescription", hash: 0xfeef217990956567) }
        static var statusMax: String { Localization.translate(key: "LocalAgent.Status.Max", hash: 0x09c483e769b75617) }
        static var statusMedium: String { Localization.translate(key: "LocalAgent.Status.Medium", hash: 0xfd70c527df059c85) }
        static var statusMediumDescription: String { Localization.translate(key: "LocalAgent.Status.MediumDescription", hash: 0x0cc914b129f1b8a1) }
        static var statusMinimal: String { Localization.translate(key: "LocalAgent.Status.Minimal", hash: 0xc5e02a9a54b76e61) }
        static var statusNone: String { Localization.translate(key: "LocalAgent.Status.None", hash: 0x659b60c66d209725) }
        static var statusUpdateAvailable: String { Localization.translate(key: "LocalAgent.Status.UpdateAvailable", hash: 0x2bc65c489a91d7a0) }
        static var statusUpdateFailed: String { Localization.translate(key: "LocalAgent.Status.UpdateFailed", hash: 0x01e33e7c510c4c0a) }
        static var statusUpdateReady: String { Localization.translate(key: "LocalAgent.Status.UpdateReady", hash: 0xaca25dd2455b28b0) }
        static var statusUpdating: String { Localization.translate(key: "LocalAgent.Status.Updating", hash: 0xca4172c129880a62) }
    }

    enum localWebWidget {
        static var fallback: String { Localization.translate(key: "LocalWebWidget.Fallback", hash: 0x3f2a20e9a80eefd9) }
        static var refusal: String { Localization.translate(key: "LocalWebWidget.Refusal", hash: 0x78b26d9894be1d3b) }
    }

    enum lockdown {
        static func fileActionsAssistantReadInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.FileActions.AssistantReadInfo", hash: 0xd91918320b144d13, [p1]) }
        static var fileActionsDownload: String { Localization.translate(key: "Lockdown.FileActions.Download", hash: 0x4e637a14bd721157) }
        static var fileActionsDownloadRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.DownloadRiskyFileTitle", hash: 0x47a476a6aad626b8) }
    }

    enum loomActions {
        static var apply: String { Localization.translate(key: "LoomActions.Apply", hash: 0xba0d6f4b69779ea2) }
        static var changeComponentsInfo: String { Localization.translate(key: "LoomActions.ChangeComponentsInfo", hash: 0x23fef8c87bafbabb) }
        static var changeInterface: String { Localization.translate(key: "LoomActions.ChangeInterface", hash: 0xd3335654bf2912e1) }
        static func changeScreenInfo(_ p1: String) -> String { Localization.translate(key: "LoomActions.ChangeScreenInfo", hash: 0x8d0b56c03ad6cd24, [p1]) }
        static func changeScreenOutsideInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomActions.ChangeScreenOutsideInfo", hash: 0x4dcf1f0e27fd42f3, [p1, p2]) }
        static func revertScreenInfo(_ p1: String) -> String { Localization.translate(key: "LoomActions.RevertScreenInfo", hash: 0x3828a975eaa81b82, [p1]) }
        static var unavailable: String { Localization.translate(key: "LoomActions.Unavailable", hash: 0x3aa27486353710a3) }
    }

    enum macLocationActions {
        static var locationTimedOut: String { Localization.translate(key: "MacLocationActions.LocationTimedOut", hash: 0x570c3395f5e0b795) }
        static var locationUnavailable: String { Localization.translate(key: "MacLocationActions.LocationUnavailable", hash: 0x01d4ac724cf5fd02) }
        static var share: String { Localization.translate(key: "MacLocationActions.Share", hash: 0xae5b0f0a5ab1a4d3) }
        static var shareLocationConfirmation: String { Localization.translate(key: "MacLocationActions.ShareLocationConfirmation", hash: 0x579df839d5145d9f) }
        static var shareYourLocationWithTheAgentQuestion: String { Localization.translate(key: "MacLocationActions.ShareYourLocationWithTheAgentQuestion", hash: 0xfe9105a7de828d69) }
    }

    enum memberTagActions {
        static func adminRequired(_ p1: String) -> String { Localization.translate(key: "MemberTagActions.AdminRequired", hash: 0x781629f5f02a5615, [p1]) }
        static func changeDisallowed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MemberTagActions.ChangeDisallowed", hash: 0x9923e60ecad11e41, [p1, p2]) }
        static var changeFailed: String { Localization.translate(key: "MemberTagActions.ChangeFailed", hash: 0x8676d7aef54368ea) }
        static var changeUnavailable: String { Localization.translate(key: "MemberTagActions.ChangeUnavailable", hash: 0xb16710ba9deb10f2) }
        static func notGroup(_ p1: String) -> String { Localization.translate(key: "MemberTagActions.NotGroup", hash: 0xb84e43cf330f3e30, [p1]) }
        static func notMember(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MemberTagActions.NotMember", hash: 0xb671117f8c5a32f7, [p1, p2]) }
        static func ownerRequired(_ p1: String) -> String { Localization.translate(key: "MemberTagActions.OwnerRequired", hash: 0x48d42b267d400bd1, [p1]) }
        static var remove: String { Localization.translate(key: "MemberTagActions.Remove", hash: 0x9d6d61927fd8ca5d) }
        static func removeTagConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MemberTagActions.RemoveTagConfirmation", hash: 0xdc2ab20867ddfea9, [p1, p2]) }
        static var removeTagQuestion: String { Localization.translate(key: "MemberTagActions.RemoveTagQuestion", hash: 0x362c8530325ef45f) }
        static var requestFailed: String { Localization.translate(key: "MemberTagActions.RequestFailed", hash: 0xf1db8602dd6622a0) }
        static var setTag: String { Localization.translate(key: "MemberTagActions.SetTag", hash: 0x6b5bc43b40b6f7ce) }
        static func setTagConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "MemberTagActions.SetTagConfirmation", hash: 0xe96b4f96a982a583, [p1, p2, p3]) }
        static var setTagQuestion: String { Localization.translate(key: "MemberTagActions.SetTagQuestion", hash: 0x82389b7cfd4757ee) }
    }

    enum messagesActions {
        static var agentRequest: String { Localization.translate(key: "MessagesActions.AgentRequest", hash: 0x5cf372845e3bcae1) }
        static var allow: String { Localization.translate(key: "MessagesActions.Allow", hash: 0xc00ec65c15d87e42) }
        static var clear: String { Localization.translate(key: "MessagesActions.Clear", hash: 0x37477ab247f76cb4) }
        static func clearDraftConfirmation(_ p1: String) -> String { Localization.translate(key: "MessagesActions.ClearDraftConfirmation", hash: 0x48af88f1475959a1, [p1]) }
        static var dayBehindUnsent: String { Localization.translate(key: "MessagesActions.DayBehindUnsent", hash: 0xed71fb195fe5ec6e) }
        static var dayNotFound: String { Localization.translate(key: "MessagesActions.DayNotFound", hash: 0x8b1d3e27e9694af9) }
        static var dayTooFar: String { Localization.translate(key: "MessagesActions.DayTooFar", hash: 0x5439907e667a6871) }
        static var delete: String { Localization.translate(key: "MessagesActions.Delete", hash: 0x42d6217e4187133a) }
        static func deleteConfirmation(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "MessagesActions.DeleteConfirmation_other", pluralHashes: .init(zeroHolder: 0xf0db5c741ec25604, zero: 0x18dc52f692119ea1, one: 0xd0f430039d4276d4, two: 0x30da66a87fb61a88, few: 0x32b2ca02b506af18, many: 0xe02e6fa435840ab7, other: 0xb22fe18a044a1590), [p1, p2, p3]) }
        static var deleteMessagesQuestion: String { Localization.translate(key: "MessagesActions.DeleteMessagesQuestion", hash: 0x437d52b5c7ac9fb7) }
        static var edit: String { Localization.translate(key: "MessagesActions.Edit", hash: 0xb43ff5d53c62c24e) }
        static func editConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MessagesActions.EditConfirmation", hash: 0x073b015faabcf4b7, [p1, p2]) }
        static var editYourMessageQuestion: String { Localization.translate(key: "MessagesActions.EditYourMessageQuestion", hash: 0xc57f0e904ad8c198) }
        static var forEveryone: String { Localization.translate(key: "MessagesActions.ForEveryone", hash: 0xd80dd4300f77d450) }
        static var forYou: String { Localization.translate(key: "MessagesActions.ForYou", hash: 0x1388cda513c3bc62) }
        static var forward: String { Localization.translate(key: "MessagesActions.Forward", hash: 0x1d86cbf2ac2407cf) }
        static func forwardConfirmation(_ p1: Int, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "MessagesActions.ForwardConfirmation_other", pluralHashes: .init(zeroHolder: 0x0a155c0d1019a0cb, zero: 0x498eb90d97ff2e04, one: 0x95c31a6bfccf4357, two: 0x6b93e1c39521caeb, few: 0x4c9e6d1020febe70, many: 0x6923e20a2b83dfee, other: 0x1771a02640edb165), [p1, p2, p3, p4]) }
        static var forwardMessagesQuestion: String { Localization.translate(key: "MessagesActions.ForwardMessagesQuestion", hash: 0xe332ad251f6f21ee) }
        static var pin: String { Localization.translate(key: "MessagesActions.Pin", hash: 0xe9a0836351731c93) }
        static func pinConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MessagesActions.PinConfirmation", hash: 0x1740346178a91235, [p1, p2]) }
        static func reactToAMessageIn(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MessagesActions.ReactToAMessageIn", hash: 0xc03b5b91a9355aa5, [p1, p2]) }
        static func readTheFirstMessagesIn(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "MessagesActions.ReadTheFirstMessagesIn_other", pluralHashes: .init(zeroHolder: 0xc37ecfb154c3eccd, zero: 0xc58521e98682891e, one: 0x4d345a3481a68dd8, two: 0xb31366bd51dd7d19, few: 0x46f0b9160ca343f1, many: 0x95adcf6538532ff1, other: 0xe98a8454870c3d91), [p1, p2]) }
        static func readTheLastMessagesIn(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "MessagesActions.ReadTheLastMessagesIn_other", pluralHashes: .init(zeroHolder: 0x1587739ec9570379, zero: 0x01bae1c779465f8c, one: 0xbc90beb2f4957e10, two: 0x569fafdfe3062bee, few: 0xe53ecefe3a0ee9c0, many: 0x6c816ba752429546, other: 0x612bc4f18ecfbf53), [p1, p2]) }
        static func removeYourReactionIn(_ p1: String) -> String { Localization.translate(key: "MessagesActions.RemoveYourReactionIn", hash: 0x186127ddab112816, [p1]) }
        static var schedule: String { Localization.translate(key: "MessagesActions.Schedule", hash: 0x4924597bd23da93b) }
        static var scheduleAsYouQuestion: String { Localization.translate(key: "MessagesActions.ScheduleAsYouQuestion", hash: 0xaa9aaf8fd169ee97) }
        static var searchYourMessages: String { Localization.translate(key: "MessagesActions.SearchYourMessages", hash: 0xbac5f12cb98c4a00) }
        static func searchYourMessagesFor(_ p1: String) -> String { Localization.translate(key: "MessagesActions.SearchYourMessagesFor", hash: 0x9636db83ec7dddab, [p1]) }
        static var send: String { Localization.translate(key: "MessagesActions.Send", hash: 0x4f0003cd2579919c) }
        static var sendAsYouQuestion: String { Localization.translate(key: "MessagesActions.SendAsYouQuestion", hash: 0x623f50cd7b8965e6) }
        static func sendConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "MessagesActions.SendConfirmation", hash: 0xcd9036bc46ce66b7, [p1, p2, p3]) }
        static func setDraftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MessagesActions.SetDraftConfirmation", hash: 0x4decf838205b05a5, [p1, p2]) }
        static var unpin: String { Localization.translate(key: "MessagesActions.Unpin", hash: 0x3357a8d0989e52ea) }
        static func whenIsNextOnline(_ p1: String) -> String { Localization.translate(key: "MessagesActions.WhenIsNextOnline", hash: 0x7baad7622a8d1e36, [p1]) }
    }

    enum miniAppActions {
        static var andSubmitIt: String { Localization.translate(key: "MiniAppActions.AndSubmitIt", hash: 0xc3353846564d5b92) }
        static var click: String { Localization.translate(key: "MiniAppActions.Click", hash: 0x328a0d8ac5f2060a) }
        static func clickConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MiniAppActions.ClickConfirmation", hash: 0x3e3587fb1bf40f6d, [p1, p2]) }
        static var clickInMiniAppQuestion: String { Localization.translate(key: "MiniAppActions.ClickInMiniAppQuestion", hash: 0x9627239a7c5cae21) }
        static var close: String { Localization.translate(key: "MiniAppActions.Close", hash: 0xac981cd199d7aa9d) }
        static func closeConfirmation(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.CloseConfirmation", hash: 0x15ec55d765561d22, [p1]) }
        static var closeMiniAppQuestion: String { Localization.translate(key: "MiniAppActions.CloseMiniAppQuestion", hash: 0xaab6de1c13eeddd7) }
        static func closeUnavailable(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.CloseUnavailable", hash: 0x3a434bbc475ab5ea, [p1]) }
        static func closedOrLoading(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.ClosedOrLoading", hash: 0xa0a5164fecb0c55c, [p1]) }
        static var controlUnavailable: String { Localization.translate(key: "MiniAppActions.ControlUnavailable", hash: 0x681fd1ec764be383) }
        static func instantViewReadOnly(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.InstantViewReadOnly", hash: 0xb8db851298447803, [p1]) }
        static func noControlButton(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MiniAppActions.NoControlButton", hash: 0xb10a9291c3ffa750, [p1, p2]) }
        static func noMainButton(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.NoMainButton", hash: 0xb715a1b93541caba, [p1]) }
        static func noSecondaryButton(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.NoSecondaryButton", hash: 0x39435f5508642423, [p1]) }
        static var noneOpen: String { Localization.translate(key: "MiniAppActions.NoneOpen", hash: 0x8e6630ea753b67f3) }
        static var press: String { Localization.translate(key: "MiniAppActions.Press", hash: 0x847d77920451d1f1) }
        static func pressConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MiniAppActions.PressConfirmation", hash: 0x74a5ec8b64a17b16, [p1, p2]) }
        static var pressMiniAppButtonQuestion: String { Localization.translate(key: "MiniAppActions.PressMiniAppButtonQuestion", hash: 0x801be55d4a057cd2) }
        static func readTheMiniApp(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.ReadTheMiniApp", hash: 0xb894d1a6f2ae6c98, [p1]) }
        static var requestTimedOut: String { Localization.translate(key: "MiniAppActions.RequestTimedOut", hash: 0x8f8818e833a667d9) }
        static var run: String { Localization.translate(key: "MiniAppActions.Run", hash: 0xb7b06f1734af820b) }
        static func runCodeConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MiniAppActions.RunCodeConfirmation", hash: 0xe444c77e850717f3, [p1, p2]) }
        static var runCodeInMiniAppQuestion: String { Localization.translate(key: "MiniAppActions.RunCodeInMiniAppQuestion", hash: 0xcebdfaa94655e552) }
        static func scrollTheMiniApp(_ p1: String) -> String { Localization.translate(key: "MiniAppActions.ScrollTheMiniApp", hash: 0x8b83e415e05c2be0, [p1]) }
        static var seeWhichMiniAppsAreOpen: String { Localization.translate(key: "MiniAppActions.SeeWhichMiniAppsAreOpen", hash: 0x54f737e4470de3a1) }
        static var type: String { Localization.translate(key: "MiniAppActions.Type", hash: 0x92d90d1cfdc8ad16) }
        static func typeConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "MiniAppActions.TypeConfirmation", hash: 0xc309e387b83e2ea7, [p1, p2, p3]) }
        static var typeInMiniAppQuestion: String { Localization.translate(key: "MiniAppActions.TypeInMiniAppQuestion", hash: 0xd8b5ffc9426f7155) }
    }

    enum myBotsActions {
        static var botUnavailable: String { Localization.translate(key: "MyBotsActions.BotUnavailable", hash: 0xcda685a469f49903) }
        static var change: String { Localization.translate(key: "MyBotsActions.Change", hash: 0x9522d6470762f06a) }
        static func changeBotConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MyBotsActions.ChangeBotConfirmation", hash: 0x756d2d4d918aa4af, [p1, p2]) }
        static var changeFailed: String { Localization.translate(key: "MyBotsActions.ChangeFailed", hash: 0x7d96c8287471911f) }
        static var changeYourBotQuestion: String { Localization.translate(key: "MyBotsActions.ChangeYourBotQuestion", hash: 0xe8e565f4b9982dc7) }
        static var loadFailed: String { Localization.translate(key: "MyBotsActions.LoadFailed", hash: 0x211a9f9564270eb5) }
        static var requestTimedOut: String { Localization.translate(key: "MyBotsActions.RequestTimedOut", hash: 0x684ec60ef5b04bd0) }
    }

    enum nameColorActions {
        static var change: String { Localization.translate(key: "NameColorActions.Change", hash: 0x4a758878e75ca62b) }
        static func changeColorsConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "NameColorActions.ChangeColorsConfirmation", hash: 0x71e4d8965fb02a07, [p1, p2, p3]) }
        static var changeColorsQuestion: String { Localization.translate(key: "NameColorActions.ChangeColorsQuestion", hash: 0xb57547d3044d3fc4) }
        static var channelBoostColorsNote: String { Localization.translate(key: "NameColorActions.ChannelBoostColorsNote", hash: 0x5e8f231a810da932) }
        static var chatUnavailable: String { Localization.translate(key: "NameColorActions.ChatUnavailable", hash: 0x42a2724c79fd94e9) }
        static var colorsChangeFailed: String { Localization.translate(key: "NameColorActions.ColorsChangeFailed", hash: 0x97c8d4c41765cf1a) }
        static var colorsLoadFailed: String { Localization.translate(key: "NameColorActions.ColorsLoadFailed", hash: 0xcfe1d08ce77c2841) }
        static func moreBoostsRequired(_ p1: String) -> String { Localization.translate(key: "NameColorActions.MoreBoostsRequired", hash: 0x19ecf1144eacad75, [p1]) }
        static var noNameColor: String { Localization.translate(key: "NameColorActions.NoNameColor", hash: 0x08bf7d2b515a270a) }
        static var premiumColorsChangeFailed: String { Localization.translate(key: "NameColorActions.PremiumColorsChangeFailed", hash: 0x8754f867615c16bb) }
        static var premiumColorsNote: String { Localization.translate(key: "NameColorActions.PremiumColorsNote", hash: 0x5a1f29e37ec6ca7a) }
        static var requestTimedOut: String { Localization.translate(key: "NameColorActions.RequestTimedOut", hash: 0x767ee02f6ee78d39) }
    }

    enum navigationActions {
        static var archivedChats: String { Localization.translate(key: "NavigationActions.ArchivedChats", hash: 0x4d717c3cd2ff6de2) }
        static var chatListUnavailable: String { Localization.translate(key: "NavigationActions.ChatListUnavailable", hash: 0x3cb6c6109c623f0f) }
        static var chatSearchUnavailable: String { Localization.translate(key: "NavigationActions.ChatSearchUnavailable", hash: 0xd4f573d3598c4185) }
        static func openSearch(_ p1: String) -> String { Localization.translate(key: "NavigationActions.OpenSearch", hash: 0xd0fc0ec2a9b98a9e, [p1]) }
        static func searchForOnYourScreen(_ p1: String, _ p2: String) -> String { Localization.translate(key: "NavigationActions.SearchForOnYourScreen", hash: 0x972548e48a9871d8, [p1, p2]) }
        static var searchUnavailable: String { Localization.translate(key: "NavigationActions.SearchUnavailable", hash: 0xf24809f90db4ccb1) }
        static var seeWhichTelegramVersionIsRunning: String { Localization.translate(key: "NavigationActions.SeeWhichTelegramVersionIsRunning", hash: 0x88fe28dbf0f72933) }
        static func showTheFolder(_ p1: String) -> String { Localization.translate(key: "NavigationActions.ShowTheFolder", hash: 0xd27a221db3f65f29, [p1]) }
        static var showYourArchivedChats: String { Localization.translate(key: "NavigationActions.ShowYourArchivedChats", hash: 0x3aaddc0a715db0c7) }
        static var versionUnavailable: String { Localization.translate(key: "NavigationActions.VersionUnavailable", hash: 0xa6e11c95b82350f1) }
    }

    enum networkUsageActions {
        static var reset: String { Localization.translate(key: "NetworkUsageActions.Reset", hash: 0x225a1e1386a7141a) }
        static var resetCountersConfirmation: String { Localization.translate(key: "NetworkUsageActions.ResetCountersConfirmation", hash: 0xc7ae35899784a45a) }
        static var resetNetworkUsageQuestion: String { Localization.translate(key: "NetworkUsageActions.ResetNetworkUsageQuestion", hash: 0x28cdd3f656db3649) }
        static var resetTimedOut: String { Localization.translate(key: "NetworkUsageActions.ResetTimedOut", hash: 0x8e8b04a88fab5c55) }
        static var usageLoadFailed: String { Localization.translate(key: "NetworkUsageActions.UsageLoadFailed", hash: 0x5ab2d38f8223a439) }
    }

    enum newsActions {
        static var freeSearchesExhausted: String { Localization.translate(key: "NewsActions.FreeSearchesExhausted", hash: 0xc257488a0d0b34d1) }
        static var newsSearchTimedOut: String { Localization.translate(key: "NewsActions.NewsSearchTimedOut", hash: 0x328bac71d49300e8) }
        static var postSearchTimedOut: String { Localization.translate(key: "NewsActions.PostSearchTimedOut", hash: 0xcde1a716659e6ea4) }
        static var readYourNewsFeed: String { Localization.translate(key: "NewsActions.ReadYourNewsFeed", hash: 0x137309c515bff5b2) }
        static var searchFallbackNote: String { Localization.translate(key: "NewsActions.SearchFallbackNote", hash: 0xb859fa0dc8f4895a) }
        static func searchNewsFor(_ p1: String) -> String { Localization.translate(key: "NewsActions.SearchNewsFor", hash: 0x4e4cb876c5d2232b, [p1]) }
        static func searchPublicChannelPostsFor(_ p1: String) -> String { Localization.translate(key: "NewsActions.SearchPublicChannelPostsFor", hash: 0xb2a54f1f32fa46f1, [p1]) }
        static var serverNewsLoadFailed: String { Localization.translate(key: "NewsActions.ServerNewsLoadFailed", hash: 0xc49c2a9f449ad47a) }
    }

    enum newsFeedbackActions {
        static var change: String { Localization.translate(key: "NewsFeedbackActions.Change", hash: 0x1f598425072d1d69) }
        static var changeNewsTopicsQuestion: String { Localization.translate(key: "NewsFeedbackActions.ChangeNewsTopicsQuestion", hash: 0x7d5faf2809996c08) }
        static var chooseTopicsNote: String { Localization.translate(key: "NewsFeedbackActions.ChooseTopicsNote", hash: 0x99fe3891b27b7cf4) }
        static var clearTopicsConfirmation: String { Localization.translate(key: "NewsFeedbackActions.ClearTopicsConfirmation", hash: 0x041e9410aba44716) }
        static var feedbackUnavailable: String { Localization.translate(key: "NewsFeedbackActions.FeedbackUnavailable", hash: 0x3f0f80d4bc8a4dc2) }
        static var requestFailed: String { Localization.translate(key: "NewsFeedbackActions.RequestFailed", hash: 0xc2fbaf754b3f6f9c) }
        static var seeYourNewsTopics: String { Localization.translate(key: "NewsFeedbackActions.SeeYourNewsTopics", hash: 0xb8c67ec13a04f5af) }
        static var serverNewsNeedsPremium: String { Localization.translate(key: "NewsFeedbackActions.ServerNewsNeedsPremium", hash: 0x2df6bba912d957f5) }
        static var serverNewsUnavailable: String { Localization.translate(key: "NewsFeedbackActions.ServerNewsUnavailable", hash: 0xeb4e489c996b2f0b) }
        static func setTopicsConfirmation(_ p1: String) -> String { Localization.translate(key: "NewsFeedbackActions.SetTopicsConfirmation", hash: 0xd55628ea817d144b, [p1]) }
        static func showYouFewerPostsLikeThisOne(_ p1: String) -> String { Localization.translate(key: "NewsFeedbackActions.ShowYouFewerPostsLikeThisOne", hash: 0xc0343d496593d7f8, [p1]) }
        static func showYouMorePostsLikeThisOne(_ p1: String) -> String { Localization.translate(key: "NewsFeedbackActions.ShowYouMorePostsLikeThisOne", hash: 0x227aec91e9c7b962, [p1]) }
        static var topicsLoadFailed: String { Localization.translate(key: "NewsFeedbackActions.TopicsLoadFailed", hash: 0xd9dc5749335e21aa) }
        static var topicsUnavailable: String { Localization.translate(key: "NewsFeedbackActions.TopicsUnavailable", hash: 0xd5813bcc1ed1ff4b) }
    }

    enum personalChannel {
        static var actionsRemove: String { Localization.translate(key: "PersonalChannel.Actions.Remove", hash: 0xbe4f4312470a8e42) }
        static var actionsRemoveThePersonalChannel: String { Localization.translate(key: "PersonalChannel.Actions.RemoveThePersonalChannel", hash: 0x2841b564169c07c5) }
        static var actionsShow: String { Localization.translate(key: "PersonalChannel.Actions.Show", hash: 0x6b1f3102a8b60287) }
        static var actionsShowAChannelOnYourProfile: String { Localization.translate(key: "PersonalChannel.Actions.ShowAChannelOnYourProfile", hash: 0x7b281ddbf51e92e5) }
        static func actionsShowChannelInfo(_ p1: String) -> String { Localization.translate(key: "PersonalChannel.Actions.ShowChannelInfo", hash: 0x9a01514178ab0357, [p1]) }
        static var actionsTheAgentWantsToRemoveTheChannelShownOn: String { Localization.translate(key: "PersonalChannel.Actions.TheAgentWantsToRemoveTheChannelShownOn", hash: 0x7f8f91455ead91ed) }
    }

    enum personalChannelActions {
        static var channelUnavailable: String { Localization.translate(key: "PersonalChannelActions.ChannelUnavailable", hash: 0x96ea3390a0534d10) }
        static var channelsLoadFailed: String { Localization.translate(key: "PersonalChannelActions.ChannelsLoadFailed", hash: 0x8e1c686435a5cd91) }
        static var requestTimedOut: String { Localization.translate(key: "PersonalChannelActions.RequestTimedOut", hash: 0xeb11eefe65d364e0) }
    }

    enum player {
        static var actionsControlPlayer: String { Localization.translate(key: "Player.Actions.ControlPlayer", hash: 0xbe15e7972beb404a) }
        static var actionsSeePlayback: String { Localization.translate(key: "Player.Actions.SeePlayback", hash: 0x41ea80aaac578514) }
    }

    enum playerActions {
        static var hiddenChatNote: String { Localization.translate(key: "PlayerActions.HiddenChatNote", hash: 0x0deefc60ee213c7a) }
        static var noNextTrack: String { Localization.translate(key: "PlayerActions.NoNextTrack", hash: 0x451b608540390e9a) }
        static var noPreviousTrack: String { Localization.translate(key: "PlayerActions.NoPreviousTrack", hash: 0x2edc93503471705c) }
        static var nothingPlaying: String { Localization.translate(key: "PlayerActions.NothingPlaying", hash: 0xe96ef19e3810e053) }
        static var playerClosed: String { Localization.translate(key: "PlayerActions.PlayerClosed", hash: 0x57b1140852cbb120) }
        static var startPlaybackFirst: String { Localization.translate(key: "PlayerActions.StartPlaybackFirst", hash: 0x80e4294bcaaf6b48) }
        static var trackLengthUnknown: String { Localization.translate(key: "PlayerActions.TrackLengthUnknown", hash: 0x8dfbce2aa04c503e) }
    }

    enum privacyExceptions {
        static var actionsAlwaysLet: String { Localization.translate(key: "PrivacyExceptions.Actions.AlwaysLet", hash: 0xcbe6ef6f0b90889f) }
        static var actionsChange: String { Localization.translate(key: "PrivacyExceptions.Actions.Change", hash: 0xc10fcbdcdcc46276) }
        static var actionsChangeExceptionsInfo: String { Localization.translate(key: "PrivacyExceptions.Actions.ChangeExceptionsInfo", hash: 0x88c759711da43089) }
        static func actionsChangeExceptionsInfoChangeWhoCan(_ p1: String) -> String { Localization.translate(key: "PrivacyExceptions.Actions.ChangeExceptionsInfoChangeWhoCan", hash: 0xef127d516f85f774, [p1]) }
        static var actionsChangePrivacyExceptions: String { Localization.translate(key: "PrivacyExceptions.Actions.ChangePrivacyExceptions", hash: 0xfa9e9d21e63188bb) }
        static var actionsDropTheExceptionFor: String { Localization.translate(key: "PrivacyExceptions.Actions.DropTheExceptionFor", hash: 0x5c666ae2156ca39a) }
        static var actionsNeverLet: String { Localization.translate(key: "PrivacyExceptions.Actions.NeverLet", hash: 0x17ee221ec2d4d567) }
        static func actionsPrivacyAction(_ p1: String) -> String { Localization.translate(key: "PrivacyExceptions.Actions.PrivacyAction", hash: 0x1fad5aba39209d3c, [p1]) }
    }

    enum privacyExceptionsActions {
        static func everybodyAlreadyAllowed(_ p1: String) -> String { Localization.translate(key: "PrivacyExceptionsActions.EverybodyAlreadyAllowed", hash: 0xe5f7aaf439d932b1, [p1]) }
        static func invalidException(_ p1: String) -> String { Localization.translate(key: "PrivacyExceptionsActions.InvalidException", hash: 0x1e51d0ff4e899195, [p1]) }
        static func nobodyAlreadyDenied(_ p1: String) -> String { Localization.translate(key: "PrivacyExceptionsActions.NobodyAlreadyDenied", hash: 0xee11ebc0249c0163, [p1]) }
        static var privacyLoadFailed: String { Localization.translate(key: "PrivacyExceptionsActions.PrivacyLoadFailed", hash: 0x5c2ac75d42292895) }
        static var privacyUnavailable: String { Localization.translate(key: "PrivacyExceptionsActions.PrivacyUnavailable", hash: 0x3a034128a2777de8) }
        static var saveFailed: String { Localization.translate(key: "PrivacyExceptionsActions.SaveFailed", hash: 0x10f0920d8a259300) }
    }

    enum profileExtras {
        static var actionsAdd: String { Localization.translate(key: "ProfileExtras.Actions.Add", hash: 0xda117e6513d63603) }
        static var actionsAddFactCheck: String { Localization.translate(key: "ProfileExtras.Actions.AddFactCheck", hash: 0x723534d9387e4148) }
        static func actionsAddFactCheckInfo(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ProfileExtras.Actions.AddFactCheckInfo", hash: 0xebd3e5136a4f50e2, [p1, p2, p3]) }
        static var actionsChange: String { Localization.translate(key: "ProfileExtras.Actions.Change", hash: 0xa969b3d50415aa6a) }
        static func actionsChangeFirstTabInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ProfileExtras.Actions.ChangeFirstTabInfo", hash: 0xbcb16701e368a7de, [p1, p2]) }
        static var actionsChangeTheFirstTab: String { Localization.translate(key: "ProfileExtras.Actions.ChangeTheFirstTab", hash: 0xac7b5eb8edc4dcf1) }
        static var actionsRemove: String { Localization.translate(key: "ProfileExtras.Actions.Remove", hash: 0xa698c225231ebb3a) }
        static var actionsRemoveFactCheck: String { Localization.translate(key: "ProfileExtras.Actions.RemoveFactCheck", hash: 0x15cdf4c5cfcd472d) }
        static func actionsRemoveFactCheckInfo(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ProfileExtras.Actions.RemoveFactCheckInfo", hash: 0x80df4e8730c78c33, [p1, p2]) }
        static var actionsReport: String { Localization.translate(key: "ProfileExtras.Actions.Report", hash: 0x38b2638575066294) }
        static func actionsReportAntiSpamInfo(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ProfileExtras.Actions.ReportAntiSpamInfo", hash: 0x51868755b92a3935, [p1, p2]) }
        static var actionsReportAntiSpamMistake: String { Localization.translate(key: "ProfileExtras.Actions.ReportAntiSpamMistake", hash: 0x3b7c96c663d376b5) }
        static func actionsSeeWhatEarned(_ p1: String) -> String { Localization.translate(key: "ProfileExtras.Actions.SeeWhatEarned", hash: 0xdd21282a24ab78d9, [p1]) }
        static var actionsSeeYourContactsBirthdays: String { Localization.translate(key: "ProfileExtras.Actions.SeeYourContactsBirthdays", hash: 0x7ebdcc94ec218821) }
        static var actionsSuggest: String { Localization.translate(key: "ProfileExtras.Actions.Suggest", hash: 0xf6d13647e4004c77) }
        static var actionsSuggestABirthday: String { Localization.translate(key: "ProfileExtras.Actions.SuggestABirthday", hash: 0xcaf94df654a2e931) }
        static func actionsSuggestBirthdayInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ProfileExtras.Actions.SuggestBirthdayInfo", hash: 0x352ce7d904e207fd, [p1, p2]) }
    }

    enum profileExtrasActions {
        static var antiSpamReportFailed: String { Localization.translate(key: "ProfileExtrasActions.AntiSpamReportFailed", hash: 0xc4cffc30b0cb8dc7) }
        static var birthdaysLoadFailed: String { Localization.translate(key: "ProfileExtrasActions.BirthdaysLoadFailed", hash: 0xd3b6c3fd372f55d0) }
        static var chatUnavailable: String { Localization.translate(key: "ProfileExtrasActions.ChatUnavailable", hash: 0xece73f08b3a7aa2a) }
        static var earningsLoadFailed: String { Localization.translate(key: "ProfileExtrasActions.EarningsLoadFailed", hash: 0x93f0020a26e28697) }
        static func noEarnings(_ p1: String) -> String { Localization.translate(key: "ProfileExtrasActions.NoEarnings", hash: 0x25d2a52a9151c80c, [p1]) }
        static var officialFactCheckersOnly: String { Localization.translate(key: "ProfileExtrasActions.OfficialFactCheckersOnly", hash: 0x666747c70c671e37) }
        static var profileLoadFailed: String { Localization.translate(key: "ProfileExtrasActions.ProfileLoadFailed", hash: 0x78d219feb4c6332a) }
        static var requestTimedOut: String { Localization.translate(key: "ProfileExtrasActions.RequestTimedOut", hash: 0xfcf15e565e1afd87) }
        static var suggestionFailed: String { Localization.translate(key: "ProfileExtrasActions.SuggestionFailed", hash: 0x2392d42571df3cdc) }
        static func unknownTab(_ p1: String) -> String { Localization.translate(key: "ProfileExtrasActions.UnknownTab", hash: 0xd5acbb9837c36b8d, [p1]) }
        static var withdrawalsNote: String { Localization.translate(key: "ProfileExtrasActions.WithdrawalsNote", hash: 0x06ab412245f2ed30) }
    }

    enum profileMusic {
        static var actionsAdd: String { Localization.translate(key: "ProfileMusic.Actions.Add", hash: 0x3ecc24421f558133) }
        static func actionsAddMusicInfo(_ p1: String) -> String { Localization.translate(key: "ProfileMusic.Actions.AddMusicInfo", hash: 0x231f89eb2ad76583, [p1]) }
        static var actionsAddMusicToYourProfile: String { Localization.translate(key: "ProfileMusic.Actions.AddMusicToYourProfile", hash: 0x4e79349817c57896) }
        static var actionsRemove: String { Localization.translate(key: "ProfileMusic.Actions.Remove", hash: 0x9a263c744e4d9868) }
        static var actionsRemoveMusicFromYourProfile: String { Localization.translate(key: "ProfileMusic.Actions.RemoveMusicFromYourProfile", hash: 0x39f50c7cbeee5c59) }
        static var actionsRemoveMusicInfo: String { Localization.translate(key: "ProfileMusic.Actions.RemoveMusicInfo", hash: 0xfe32f6831eff84b2) }
    }

    enum profileMusicActions {
        static var addTrackFailed: String { Localization.translate(key: "ProfileMusicActions.AddTrackFailed", hash: 0x05ac99a2497a1b76) }
        static var musicLoadFailed: String { Localization.translate(key: "ProfileMusicActions.MusicLoadFailed", hash: 0x8823038e149b66fc) }
        static var requestTimedOut: String { Localization.translate(key: "ProfileMusicActions.RequestTimedOut", hash: 0xce447ccc1749f752) }
    }

    enum profileOpen {
        static var actionsAgentRequest: String { Localization.translate(key: "ProfileOpen.Actions.AgentRequest", hash: 0x2131695ea9b175a6) }
        static var actionsOpen: String { Localization.translate(key: "ProfileOpen.Actions.Open", hash: 0x4914e8ca89691631) }
        static func actionsOpenProfileInfo(_ p1: String) -> String { Localization.translate(key: "ProfileOpen.Actions.OpenProfileInfo", hash: 0x359a0d41cb49fbaa, [p1]) }
    }

    enum profilePhotos {
        static var actionsChange: String { Localization.translate(key: "ProfilePhotos.Actions.Change", hash: 0x811a4eacad629822) }
        static func actionsChangePhotoInfo(_ p1: String) -> String { Localization.translate(key: "ProfilePhotos.Actions.ChangePhotoInfo", hash: 0x3995ea7adfa74009, [p1]) }
        static var actionsChangeYourProfilePhoto: String { Localization.translate(key: "ProfilePhotos.Actions.ChangeYourProfilePhoto", hash: 0xfd656bcceb9e7430) }
        static var actionsDelete: String { Localization.translate(key: "ProfilePhotos.Actions.Delete", hash: 0x694e436f5e44b44d) }
        static var actionsDeleteAProfilePhoto: String { Localization.translate(key: "ProfilePhotos.Actions.DeleteAProfilePhoto", hash: 0x3152cad232f536fe) }
        static func actionsDeletePhotoInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ProfilePhotos.Actions.DeletePhotoInfo", hash: 0x2b6cc20764682a6e, [p1, p2]) }
        static var actionsYourCurrentOne: String { Localization.translate(key: "ProfilePhotos.Actions.YourCurrentOne", hash: 0xe9aad03a67de1001) }
    }

    enum profilePhotosActions {
        static var changeTimedOut: String { Localization.translate(key: "ProfilePhotosActions.ChangeTimedOut", hash: 0x63f6971996fdfca7) }
        static var deleteTimedOut: String { Localization.translate(key: "ProfilePhotosActions.DeleteTimedOut", hash: 0x4c73e31c619283ab) }
        static var photoGone: String { Localization.translate(key: "ProfilePhotosActions.PhotoGone", hash: 0x71b3f15c6f5c068a) }
        static var photosLoadFailed: String { Localization.translate(key: "ProfilePhotosActions.PhotosLoadFailed", hash: 0x09771c4d3a366d2f) }
    }

    enum qrCode {
        static func actionsCaption(_ p1: String) -> String { Localization.translate(key: "QRCode.Actions.Caption", hash: 0x4b9e0a18d02b61f7, [p1]) }
        static var actionsNothingIsSentUntilYouTapSend: String { Localization.translate(key: "QRCode.Actions.NothingIsSentUntilYouTapSend", hash: 0x42b751190b3dc2fa) }
        static var actionsSend: String { Localization.translate(key: "QRCode.Actions.Send", hash: 0x512523568266bbae) }
        static var actionsSendAQRCode: String { Localization.translate(key: "QRCode.Actions.SendAQRCode", hash: 0x65b86d67ab83ff46) }
        static func actionsSendQRCodeInfo(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "QRCode.Actions.SendQRCodeInfo", hash: 0xcae7c2f28715a892, [p1, p2, p3]) }
    }

    enum qrCodeActions {
        static var createFailed: String { Localization.translate(key: "QRCodeActions.CreateFailed", hash: 0x0e128bb97ae0819b) }
    }

    enum quickReaction {
        static var actionsChange: String { Localization.translate(key: "QuickReaction.Actions.Change", hash: 0x559484d9a80919d5) }
        static func actionsChangeQuickReactionInfo(_ p1: String) -> String { Localization.translate(key: "QuickReaction.Actions.ChangeQuickReactionInfo", hash: 0x3bb274ac42eeaa28, [p1]) }
        static var actionsChangeTheQuickReaction: String { Localization.translate(key: "QuickReaction.Actions.ChangeTheQuickReaction", hash: 0xf07306be134d6d43) }
    }

    enum quickReactionActions {
        static var changeTimedOut: String { Localization.translate(key: "QuickReactionActions.ChangeTimedOut", hash: 0xbabd21d61969d098) }
        static var reactionsLoadFailed: String { Localization.translate(key: "QuickReactionActions.ReactionsLoadFailed", hash: 0x689d4f3eed59e55f) }
    }

    enum reactionNotifications {
        static var actionsAnd: String { Localization.translate(key: "ReactionNotifications.Actions.And", hash: 0x942a1e35893b4c0b) }
        static var actionsChange: String { Localization.translate(key: "ReactionNotifications.Actions.Change", hash: 0xa9110786dc911002) }
        static func actionsChangeNotificationsInfo(_ p1: String) -> String { Localization.translate(key: "ReactionNotifications.Actions.ChangeNotificationsInfo", hash: 0x9267d96d6f45e0e9, [p1]) }
        static var actionsChangeReactionNotifications: String { Localization.translate(key: "ReactionNotifications.Actions.ChangeReactionNotifications", hash: 0xdbf364641e20c4ca) }
        static func actionsReactionsToYourMessagesFrom(_ p1: String) -> String { Localization.translate(key: "ReactionNotifications.Actions.ReactionsToYourMessagesFrom", hash: 0x9f3f887a2c24d86c, [p1]) }
        static func actionsReactionsToYourStoriesFrom(_ p1: String) -> String { Localization.translate(key: "ReactionNotifications.Actions.ReactionsToYourStoriesFrom", hash: 0x8702920af5663569, [p1]) }
    }

    enum reactionNotificationsActions {
        static var changeTimedOut: String { Localization.translate(key: "ReactionNotificationsActions.ChangeTimedOut", hash: 0x735b965da7908930) }
    }

    enum reading {
        static var actionsExport: String { Localization.translate(key: "Reading.Actions.Export", hash: 0xe3f2e9f3c46f6aad) }
        static func actionsExportChatInfo(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Reading.Actions.ExportChatInfo_other", pluralHashes: .init(zeroHolder: 0x6b6ab0a933dc6e8d, zero: 0xf2cb9f6b6ce820d8, one: 0x7faffe895ab29855, two: 0x3adee9fd655a8383, few: 0x4796b24cd4c3e7c3, many: 0x520a16699208e9db, other: 0x5dd329e745f3c3ac), [p1, p2, p3]) }
        static var actionsExportTheChat: String { Localization.translate(key: "Reading.Actions.ExportTheChat", hash: 0x149f2b142bcd14cb) }
        static func actionsFindChannelsSimilarTo(_ p1: String) -> String { Localization.translate(key: "Reading.Actions.FindChannelsSimilarTo", hash: 0x572148afcef629ef, [p1]) }
        static func actionsSummarizeAMessageInWithTelegram(_ p1: String) -> String { Localization.translate(key: "Reading.Actions.SummarizeAMessageInWithTelegram", hash: 0x34b90696045bad33, [p1]) }
        static func actionsTranscribeAVoiceMessageIn(_ p1: String) -> String { Localization.translate(key: "Reading.Actions.TranscribeAVoiceMessageIn", hash: 0x821289282190da08, [p1]) }
    }

    enum readingActions {
        static func exportTimedOut(_ p1: Int) -> String { Localization.translate(key: "ReadingActions.ExportTimedOut_other", pluralHashes: .init(zeroHolder: 0xd9ebcdc62f037d21, zero: 0x2d833868cb9fce74, one: 0xc08e4daab90354dd, two: 0xe58825eb4456b0e8, few: 0x67170900f969d1fc, many: 0x88a14ae6f0bd1f49, other: 0x29ba08ac47c0f17b), [p1]) }
        static func incompleteExport(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ReadingActions.IncompleteExport_other", pluralHashes: .init(zeroHolder: 0x4c0018ca0673e62c, zero: 0x222b4955689eef7f, one: 0x89fe1daf553bdea8, two: 0xc98352f030810f34, few: 0x69d83ad1a85e1a62, many: 0xf56fea0b9ec8bee9, other: 0x2e67c16ffe34ff5b), [p1, p2]) }
        static func messageNotFound(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ReadingActions.MessageNotFound", hash: 0x9a8c3f4ca8c59c12, [p1, p2]) }
        static func noMessagesToExport(_ p1: String) -> String { Localization.translate(key: "ReadingActions.NoMessagesToExport", hash: 0x49b29b1f778ad727, [p1]) }
        static func noSimilarChannels(_ p1: String) -> String { Localization.translate(key: "ReadingActions.NoSimilarChannels", hash: 0xb3c65829603e805d, [p1]) }
        static func notVoiceOrVideo(_ p1: Int) -> String { Localization.translate(key: "ReadingActions.NotVoiceOrVideo", hash: 0x6cf3033cf1ca6591, [p1]) }
        static func saveFailed(_ p1: String) -> String { Localization.translate(key: "ReadingActions.SaveFailed", hash: 0x6a80e0767388983c, [p1]) }
        static var summaryEmpty: String { Localization.translate(key: "ReadingActions.SummaryEmpty", hash: 0x4ce100ea6989b8fc) }
        static var summaryLimitExceeded: String { Localization.translate(key: "ReadingActions.SummaryLimitExceeded", hash: 0x71151112665f03aa) }
        static var summaryTimedOut: String { Localization.translate(key: "ReadingActions.SummaryTimedOut", hash: 0xd78c9b71a370a69c) }
        static var summaryUnavailable: String { Localization.translate(key: "ReadingActions.SummaryUnavailable", hash: 0xb73954c72d1fb882) }
        static var transcriptPending: String { Localization.translate(key: "ReadingActions.TranscriptPending", hash: 0xb388b20302de6b42) }
        static var transcriptionFailed: String { Localization.translate(key: "ReadingActions.TranscriptionFailed", hash: 0xb09354b425e8c594) }
        static var transcriptionTooLong: String { Localization.translate(key: "ReadingActions.TranscriptionTooLong", hash: 0x45ab2f69b00c8470) }
        static var transcriptionUnavailable: String { Localization.translate(key: "ReadingActions.TranscriptionUnavailable", hash: 0xa6d70cd9f7f9391c) }
    }

    enum recognizeText {
        static func actionsReadTheTextInAPhotoFrom(_ p1: String) -> String { Localization.translate(key: "RecognizeText.Actions.ReadTheTextInAPhotoFrom", hash: 0x21c642044ba2da72, [p1]) }
    }

    enum recognizeTextActions {
        static var recognitionUnavailable: String { Localization.translate(key: "RecognizeTextActions.RecognitionUnavailable", hash: 0x8c92250f6069bb8f) }
        static var recognizedTextNote: String { Localization.translate(key: "RecognizeTextActions.RecognizedTextNote", hash: 0xac6fdbc4c1540e0b) }
    }

    enum report {
        static func actionsComment(_ p1: String) -> String { Localization.translate(key: "Report.Actions.Comment", hash: 0x927a4baf61342523, [p1]) }
        static var actionsReport: String { Localization.translate(key: "Report.Actions.Report", hash: 0x5fa209cfde7e1e82) }
        static var actionsReportAction: String { Localization.translate(key: "Report.Actions.ReportAction", hash: 0x8296520cd4a60d70) }
        static func actionsReportInfo(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Report.Actions.ReportInfo", hash: 0x8eda6ce5879ea012, [p1, p2, p3]) }
    }

    enum reportActions {
        static var chatUnavailable: String { Localization.translate(key: "ReportActions.ChatUnavailable", hash: 0x2abd7a71bf146c5f) }
        static var messageIdsRequired: String { Localization.translate(key: "ReportActions.MessageIdsRequired", hash: 0x2d51f34fc95b47f9) }
        static var reportFailed: String { Localization.translate(key: "ReportActions.ReportFailed", hash: 0x3d38067c5fdd159b) }
        static var requestTimedOut: String { Localization.translate(key: "ReportActions.RequestTimedOut", hash: 0x62e0e3271a1725ec) }
    }

    enum savedStickersActions {
        static var clear: String { Localization.translate(key: "SavedStickersActions.Clear", hash: 0xb94f32611ecfa89c) }
        static var clearRecentConfirmation: String { Localization.translate(key: "SavedStickersActions.ClearRecentConfirmation", hash: 0x5ffcc528ace5a30d) }
        static var clearRecentFailed: String { Localization.translate(key: "SavedStickersActions.ClearRecentFailed", hash: 0xfc68914ac70c7757) }
        static var clearRecentStickersTitle: String { Localization.translate(key: "SavedStickersActions.ClearRecentStickersTitle", hash: 0x8bbf9c7fcea7d720) }
        static var gif: String { Localization.translate(key: "SavedStickersActions.Gif", hash: 0x074a02575aa4fcf8) }
        static func invalidIndex(_ p1: String, _ p2: Int, _ p3: Int) -> String { Localization.translate(key: "SavedStickersActions.InvalidIndex_other", pluralHashes: .init(zeroHolder: 0x5869ce1af1c60f42, zero: 0x15b8027b34e0c556, one: 0x2d78b0d4ab42b0dd, two: 0x712389ad8719242c, few: 0x6db28defefe5cbf7, many: 0xcfd9c29b0b7c5ea6, other: 0x96de3b9607c5f9dc), [p1, p2, p3]) }
        static var itemUnavailable: String { Localization.translate(key: "SavedStickersActions.ItemUnavailable", hash: 0x5cbedd263f85b364) }
        static func listLoadFailed(_ p1: String) -> String { Localization.translate(key: "SavedStickersActions.ListLoadFailed", hash: 0x532dd733aff91d31, [p1]) }
        static var remove: String { Localization.translate(key: "SavedStickersActions.Remove", hash: 0xab8e6e73da8f175e) }
        static func removeConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "SavedStickersActions.RemoveConfirmation", hash: 0x4f5303191a072ea9, [p1, p2, p3]) }
        static func removeFromTitle(_ p1: String) -> String { Localization.translate(key: "SavedStickersActions.RemoveFromTitle", hash: 0x1b36842cdd452099, [p1]) }
        static var removeGifFailed: String { Localization.translate(key: "SavedStickersActions.RemoveGifFailed", hash: 0xebf968ed33e63c18) }
        static var removeStickerFailed: String { Localization.translate(key: "SavedStickersActions.RemoveStickerFailed", hash: 0xb2e207e43cf527f6) }
        static var send: String { Localization.translate(key: "SavedStickersActions.Send", hash: 0x0c2a1b5670ec536b) }
        static func sendConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "SavedStickersActions.SendConfirmation", hash: 0xbd4d300c64ffc954, [p1, p2, p3]) }
        static var sendFailed: String { Localization.translate(key: "SavedStickersActions.SendFailed", hash: 0xf246bf6ec2ac347d) }
        static var sendTitle: String { Localization.translate(key: "SavedStickersActions.SendTitle", hash: 0x142c74ff3623cef0) }
        static var sticker: String { Localization.translate(key: "SavedStickersActions.Sticker", hash: 0x2dcc3f1019043f5e) }
    }

    enum screenActions {
        static func chatNotFound(_ p1: String) -> String { Localization.translate(key: "ScreenActions.ChatNotFound", hash: 0x789c69cc3f0e3164, [p1]) }
        static var controlsGuide: String { Localization.translate(key: "ScreenActions.ControlsGuide", hash: 0xd82f8b0856f7d247) }
        static func noProfilePhoto(_ p1: String) -> String { Localization.translate(key: "ScreenActions.NoProfilePhoto", hash: 0xf7140b0279cf638f, [p1]) }
        static var photoDownloadFailed: String { Localization.translate(key: "ScreenActions.PhotoDownloadFailed", hash: 0x7531d00cf4e9e386) }
        static func viewProfilePhoto(_ p1: String) -> String { Localization.translate(key: "ScreenActions.ViewProfilePhoto", hash: 0x2a8eeac066656876, [p1]) }
        static var viewScreen: String { Localization.translate(key: "ScreenActions.ViewScreen", hash: 0x4f345e6dff97c522) }
        static var windowUnavailable: String { Localization.translate(key: "ScreenActions.WindowUnavailable", hash: 0x081404cbb0b0dc7f) }
    }

    enum screenshotActions {
        static var captureFailed: String { Localization.translate(key: "ScreenshotActions.CaptureFailed", hash: 0x0846a0ee79a0e58a) }
        static var captureWindow: String { Localization.translate(key: "ScreenshotActions.CaptureWindow", hash: 0xee7765d1085c2f0d) }
        static var screenshotTooLarge: String { Localization.translate(key: "ScreenshotActions.ScreenshotTooLarge", hash: 0x8f2ac76f5c56723c) }
    }

    enum selectMessagesActions {
        static var chatUnavailable: String { Localization.translate(key: "SelectMessagesActions.ChatUnavailable", hash: 0x2b08a29f25c20bf0) }
        static func selectMessages(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "SelectMessagesActions.SelectMessages_other", pluralHashes: .init(zeroHolder: 0xf1ff94dc62a3abff, zero: 0x09c8c2f650e0b814, one: 0x9ed2ec2df153e4d9, two: 0x3b7e5355fbbad734, few: 0x95d487a1c9e34b0c, many: 0xabf5a934ccd4ad27, other: 0xa32553fa366fc9ed), [p1, p2]) }
        static var selectionNote: String { Localization.translate(key: "SelectMessagesActions.SelectionNote", hash: 0x5f1014ac71e9f18c) }
    }

    enum settingsSearchActions {
        static var openSettings: String { Localization.translate(key: "SettingsSearchActions.OpenSettings", hash: 0xaf5ee7f17cf2a03b) }
        static var searchSettings: String { Localization.translate(key: "SettingsSearchActions.SearchSettings", hash: 0x5b6a2ede8eb0d9cb) }
        static var searchUnavailable: String { Localization.translate(key: "SettingsSearchActions.SearchUnavailable", hash: 0xe9ad329ed62166a0) }
        static func settingNotFound(_ p1: String) -> String { Localization.translate(key: "SettingsSearchActions.SettingNotFound", hash: 0x86523ba3189caed0, [p1]) }
    }

    enum shortcutsActions {
        static var chatRequired: String { Localization.translate(key: "ShortcutsActions.ChatRequired", hash: 0x26cf1d8071cade21) }
        static var currentScreenNote: String { Localization.translate(key: "ShortcutsActions.CurrentScreenNote", hash: 0x97668ba67f02711d) }
        static func deleteShortcut(_ p1: String) -> String { Localization.translate(key: "ShortcutsActions.DeleteShortcut", hash: 0x714bda22f1baa6cc, [p1]) }
        static var idRequired: String { Localization.translate(key: "ShortcutsActions.IdRequired", hash: 0x31495834e54abbe5) }
        static var idRequiredList: String { Localization.translate(key: "ShortcutsActions.IdRequiredList", hash: 0xd1e21d2555e07ac6) }
        static var invalidScreen: String { Localization.translate(key: "ShortcutsActions.InvalidScreen", hash: 0xd5d2198bb2e85d91) }
        static func pinnedLimit(_ p1: Int) -> String { Localization.translate(key: "ShortcutsActions.PinnedLimit_other", pluralHashes: .init(zeroHolder: 0x834c9e053c0e6caf, zero: 0x10c04e7c6edf1633, one: 0x6b7004967f3576c4, two: 0x899bc93e4ee879db, few: 0x671139c148e542c7, many: 0x321ee41475b9d41f, other: 0xa51c8a83d81cefee), [p1]) }
        static var resultNote: String { Localization.translate(key: "ShortcutsActions.ResultNote", hash: 0x42c7be2f7c66f488) }
        static var savedLibrary: String { Localization.translate(key: "ShortcutsActions.SavedLibrary", hash: 0x360acb0e3b543b35) }
        static var savedPinned: String { Localization.translate(key: "ShortcutsActions.SavedPinned", hash: 0x96cee95f889cd29c) }
        static func savedShortcutNotFound(_ p1: String) -> String { Localization.translate(key: "ShortcutsActions.SavedShortcutNotFound", hash: 0xc52e0613804f66e0, [p1]) }
        static var scriptGuide: String { Localization.translate(key: "ShortcutsActions.ScriptGuide", hash: 0x7911f6dfe96d3e9b) }
        static func scriptProblem(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ShortcutsActions.ScriptProblem", hash: 0xa53120683e2687d7, [p1, p2]) }
        static func scriptRequired(_ p1: String) -> String { Localization.translate(key: "ShortcutsActions.ScriptRequired", hash: 0x6c6062a308d3c4b0, [p1]) }
        static func shortcutNotFound(_ p1: String) -> String { Localization.translate(key: "ShortcutsActions.ShortcutNotFound", hash: 0xdc47a375e718bbf4, [p1]) }
        static func stepFailed(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ShortcutsActions.StepFailed", hash: 0xe08b329780e7c76c, [p1, p2]) }
        static var timeout: String { Localization.translate(key: "ShortcutsActions.Timeout", hash: 0x1c9453029c403cf8) }
        static var titleRequired: String { Localization.translate(key: "ShortcutsActions.TitleRequired", hash: 0x05b518e2ce727012) }
        static var unavailable: String { Localization.translate(key: "ShortcutsActions.Unavailable", hash: 0x235c6396ad98cc2c) }
    }

    enum soundsActions {
        static var `set`: String { Localization.translate(key: "SoundsActions.Set", hash: 0x1e810e59b44bc30b) }
        static var add: String { Localization.translate(key: "SoundsActions.Add", hash: 0x963d24b21b74316f) }
        static var addNotificationSoundTitle: String { Localization.translate(key: "SoundsActions.AddNotificationSoundTitle", hash: 0x258b53d54c102b78) }
        static func addSoundConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SoundsActions.AddSoundConfirmation", hash: 0xb3969d422890bb97, [p1, p2]) }
        static var change: String { Localization.translate(key: "SoundsActions.Change", hash: 0x5fe29af7c9b1472b) }
        static var changeContactPhotoTitle: String { Localization.translate(key: "SoundsActions.ChangeContactPhotoTitle", hash: 0xb827eb37e6d14be4) }
        static func changeSoundConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SoundsActions.ChangeSoundConfirmation", hash: 0xef56ad8863309caf, [p1, p2]) }
        static var changeSoundTitle: String { Localization.translate(key: "SoundsActions.ChangeSoundTitle", hash: 0x1b2ef3a75df6d997) }
        static var chatUnavailable: String { Localization.translate(key: "SoundsActions.ChatUnavailable", hash: 0xc617edcb6c06a378) }
        static var contactPhotosUnavailable: String { Localization.translate(key: "SoundsActions.ContactPhotosUnavailable", hash: 0x531e73c60ecec2c6) }
        static var delete: String { Localization.translate(key: "SoundsActions.Delete", hash: 0x69c2498c5b54ecde) }
        static var deleteFailed: String { Localization.translate(key: "SoundsActions.DeleteFailed", hash: 0x77735ce3477ca96f) }
        static var deleteNotificationSoundTitle: String { Localization.translate(key: "SoundsActions.DeleteNotificationSoundTitle", hash: 0x2883991f3ead6244) }
        static func deleteSoundConfirmation(_ p1: String) -> String { Localization.translate(key: "SoundsActions.DeleteSoundConfirmation", hash: 0xa58d5fc9717b56bd, [p1]) }
        static func messageNotFound(_ p1: Int) -> String { Localization.translate(key: "SoundsActions.MessageNotFound", hash: 0x4a997b8ce3023827, [p1]) }
        static func noAudio(_ p1: Int) -> String { Localization.translate(key: "SoundsActions.NoAudio", hash: 0x3981ee96aefa1907, [p1]) }
        static var photoChangeFailed: String { Localization.translate(key: "SoundsActions.PhotoChangeFailed", hash: 0xab00349702736e3a) }
        static var photoUploadTimeout: String { Localization.translate(key: "SoundsActions.PhotoUploadTimeout", hash: 0x379d3a639cf80911) }
        static var remove: String { Localization.translate(key: "SoundsActions.Remove", hash: 0x778caea0bb967ae0) }
        static func removeContactPhoto(_ p1: String) -> String { Localization.translate(key: "SoundsActions.RemoveContactPhoto", hash: 0xcb198821f68363de, [p1]) }
        static var responseTimeout: String { Localization.translate(key: "SoundsActions.ResponseTimeout", hash: 0x11902f36aed10665) }
        static var save: String { Localization.translate(key: "SoundsActions.Save", hash: 0xb7df56c59b0e4403) }
        static var saveNotificationSoundTitle: String { Localization.translate(key: "SoundsActions.SaveNotificationSoundTitle", hash: 0x0aec4fa058dc9bd4) }
        static func saveSoundConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SoundsActions.SaveSoundConfirmation", hash: 0x5588d3f5ff2f811d, [p1, p2]) }
        static func setContactPhoto(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SoundsActions.SetContactPhoto", hash: 0x001e7363a3b3d4db, [p1, p2]) }
        static var soundFileRejected: String { Localization.translate(key: "SoundsActions.SoundFileRejected", hash: 0x899989c8c60fdc96) }
        static var soundNotReturned: String { Localization.translate(key: "SoundsActions.SoundNotReturned", hash: 0xcb6ae5a70328be98) }
        static var soundRejected: String { Localization.translate(key: "SoundsActions.SoundRejected", hash: 0xcb09e6ed54054ffd) }
        static var soundsLoadFailed: String { Localization.translate(key: "SoundsActions.SoundsLoadFailed", hash: 0x49409bb53813488d) }
        static var stageImageFailed: String { Localization.translate(key: "SoundsActions.StageImageFailed", hash: 0xa45b1491b0a9cacf) }
        static var suggest: String { Localization.translate(key: "SoundsActions.Suggest", hash: 0x9d18b715b510abc2) }
        static func suggestContactPhoto(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SoundsActions.SuggestContactPhoto", hash: 0x2c3a61bca536f95d, [p1, p2]) }
        static var suggestPhotoTitle: String { Localization.translate(key: "SoundsActions.SuggestPhotoTitle", hash: 0x4a6fd7f670bd5d1e) }
        static var timeout: String { Localization.translate(key: "SoundsActions.Timeout", hash: 0x0459e8f48966298e) }
        static var uploadTimeout: String { Localization.translate(key: "SoundsActions.UploadTimeout", hash: 0x7f3f910f1e1c2cb3) }
        static var viewSounds: String { Localization.translate(key: "SoundsActions.ViewSounds", hash: 0x5f7653baae36d17f) }
    }

    enum starsSubscriptionsActions {
        static func days(_ p1: Int) -> String { Localization.translate(key: "StarsSubscriptionsActions.Days_other", pluralHashes: .init(zeroHolder: 0xcce3e77c4f7630d0, zero: 0x1b72cdd01cada8b5, one: 0x1813158744f36dd0, two: 0xb52d0442bfb3bc83, few: 0xfe27c746a60db99f, many: 0x1dcb33e40ef941cd, other: 0x7bc2c7d249b47d6b), [p1]) }
        static var loadFailed: String { Localization.translate(key: "StarsSubscriptionsActions.LoadFailed", hash: 0x58ca785cde20aa51) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "StarsSubscriptionsActions.Months_other", pluralHashes: .init(zeroHolder: 0x331288d09fc57f2f, zero: 0x32782c4586b0841d, one: 0x873ef65eddb12cd1, two: 0x819a1c94ad25445d, few: 0x87a62880b16cfe75, many: 0xb1cfde94893b6573, other: 0x8d34b06448ab666d), [p1]) }
        static var readOnlyNote: String { Localization.translate(key: "StarsSubscriptionsActions.ReadOnlyNote", hash: 0xc39c578fa695b707) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "StarsSubscriptionsActions.Seconds_other", pluralHashes: .init(zeroHolder: 0x1887775ecec3a6c5, zero: 0x555dd745d61f7a00, one: 0x50a05ee712935b0a, two: 0x9f4cc4ed17a2eeee, few: 0x3de13304ce815f68, many: 0x8d4a31d7d169b128, other: 0xd7c0fd593a4eeac5), [p1]) }
        static var viewSubscriptions: String { Localization.translate(key: "StarsSubscriptionsActions.ViewSubscriptions", hash: 0xce386ae6eabbf6c5) }
    }

    enum stickerOrderActions {
        static var emojiSets: String { Localization.translate(key: "StickerOrderActions.EmojiSets", hash: 0xa35b408f02684552) }
        static func loadFailed(_ p1: String) -> String { Localization.translate(key: "StickerOrderActions.LoadFailed", hash: 0x6a1f654356e5d9da, [p1]) }
        static func noMatchingSets(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "StickerOrderActions.NoMatchingSets", hash: 0xc17e7d707f4a437d, [p1, p2, p3]) }
        static var reorder: String { Localization.translate(key: "StickerOrderActions.Reorder", hash: 0x4bc6e02e0cc8818f) }
        static func reorderConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StickerOrderActions.ReorderConfirmation", hash: 0xd8ab0b20a7416281, [p1, p2]) }
        static func reorderFailed(_ p1: String) -> String { Localization.translate(key: "StickerOrderActions.ReorderFailed", hash: 0x7ed7da8a36bc2727, [p1]) }
        static func reorderTitle(_ p1: String) -> String { Localization.translate(key: "StickerOrderActions.ReorderTitle", hash: 0x5876153532315315, [p1]) }
        static var stickerSets: String { Localization.translate(key: "StickerOrderActions.StickerSets", hash: 0x28371f08e4f5f011) }
    }

    enum stickerSetActions {
        static var accountLoadFailed: String { Localization.translate(key: "StickerSetActions.AccountLoadFailed", hash: 0xc6e5a115950e7a90) }
        static var add: String { Localization.translate(key: "StickerSetActions.Add", hash: 0x3fe520d615383cdf) }
        static var addFailed: String { Localization.translate(key: "StickerSetActions.AddFailed", hash: 0x24b2dae90edfc16a) }
        static func addStickerConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StickerSetActions.AddStickerConfirmation", hash: 0xa12d990df0fa1e0c, [p1, p2]) }
        static var addStickerTitle: String { Localization.translate(key: "StickerSetActions.AddStickerTitle", hash: 0xbc89644c976decd9) }
        static var create: String { Localization.translate(key: "StickerSetActions.Create", hash: 0x41a357b6a0a7ffd1) }
        static var createFailed: String { Localization.translate(key: "StickerSetActions.CreateFailed", hash: 0xed21b121b6ea4d0a) }
        static func createSetConfirmation(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "StickerSetActions.CreateSetConfirmation", hash: 0x44ecaa9a20ea9d8f, [p1, p2, p3]) }
        static func createSetTitle(_ p1: String) -> String { Localization.translate(key: "StickerSetActions.CreateSetTitle", hash: 0x6033caa671d93a1f, [p1]) }
        static var createTimeout: String { Localization.translate(key: "StickerSetActions.CreateTimeout", hash: 0x50350efdfc34c918) }
        static var delete: String { Localization.translate(key: "StickerSetActions.Delete", hash: 0xb63ffe484d1e8412) }
        static var deleteFailed: String { Localization.translate(key: "StickerSetActions.DeleteFailed", hash: 0x48200eec82884706) }
        static func deleteSetConfirmation(_ p1: String) -> String { Localization.translate(key: "StickerSetActions.DeleteSetConfirmation", hash: 0xcb6e298f50b49b5f, [p1]) }
        static var deleteSetTitle: String { Localization.translate(key: "StickerSetActions.DeleteSetTitle", hash: 0x2c2a7ce30a9fd85f) }
        static var emoji: String { Localization.translate(key: "StickerSetActions.Emoji", hash: 0xba314fcc460e52d7) }
        static func imageDimensions(_ p1: String, _ p2: Int, _ p3: Int) -> String { Localization.translate(key: "StickerSetActions.ImageDimensions", hash: 0x1e09f6f874bb4bac, [p1, p2, p3]) }
        static func invalidImage(_ p1: String) -> String { Localization.translate(key: "StickerSetActions.InvalidImage", hash: 0xf8da56460bffb962, [p1]) }
        static var loadFailed: String { Localization.translate(key: "StickerSetActions.LoadFailed", hash: 0x69f742041fcd135d) }
        static var rename: String { Localization.translate(key: "StickerSetActions.Rename", hash: 0xf7db8c7c336a9192) }
        static var renameFailed: String { Localization.translate(key: "StickerSetActions.RenameFailed", hash: 0x07d9092804c191b0) }
        static func renameSetConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StickerSetActions.RenameSetConfirmation", hash: 0xc0ae95f31c691982, [p1, p2]) }
        static var renameSetTitle: String { Localization.translate(key: "StickerSetActions.RenameSetTitle", hash: 0x17fb5c5c167c3d0f) }
        static var responseTimeout: String { Localization.translate(key: "StickerSetActions.ResponseTimeout", hash: 0x162942bf466c3adf) }
        static var shortNameRequired: String { Localization.translate(key: "StickerSetActions.ShortNameRequired", hash: 0xfba7120929fae922) }
        static var stageImageFailed: String { Localization.translate(key: "StickerSetActions.StageImageFailed", hash: 0x5af9c1fad46102e3) }
        static var sticker: String { Localization.translate(key: "StickerSetActions.Sticker", hash: 0xfe4f66b085649ce4) }
        static func stickerRejected(_ p1: String) -> String { Localization.translate(key: "StickerSetActions.StickerRejected", hash: 0x4c7dd080d9264897, [p1]) }
        static func uploadTimeout(_ p1: String) -> String { Localization.translate(key: "StickerSetActions.UploadTimeout", hash: 0x926477a1af1634ed, [p1]) }
        static var viewOwnSets: String { Localization.translate(key: "StickerSetActions.ViewOwnSets", hash: 0xde8eeb26f7d7b90a) }
    }

    enum storage {
        static var actionsApplyFailed: String { Localization.translate(key: "Storage.Actions.ApplyFailed", hash: 0xdccadedc22d33c46) }
        static var actionsAutoDownloadSettingsUnavailable: String { Localization.translate(key: "Storage.Actions.AutoDownloadSettingsUnavailable", hash: 0x6d0948f307961d5b) }
        static var actionsAutoDownloadUnavailable: String { Localization.translate(key: "Storage.Actions.AutoDownloadUnavailable", hash: 0x909de018beb14a2a) }
        static var actionsCacheGuide: String { Localization.translate(key: "Storage.Actions.CacheGuide", hash: 0x1691aadae499cc73) }
        static var actionsChange: String { Localization.translate(key: "Storage.Actions.Change", hash: 0x3c0de28935b25ceb) }
        static func actionsChangeAutoDownload(_ p1: String) -> String { Localization.translate(key: "Storage.Actions.ChangeAutoDownload", hash: 0xf6abd335e3c4ad77, [p1]) }
        static var actionsChangeAutoDownloadTitle: String { Localization.translate(key: "Storage.Actions.ChangeAutoDownloadTitle", hash: 0x95aba5a699599c86) }
        static func actionsChangeCacheSettings(_ p1: String) -> String { Localization.translate(key: "Storage.Actions.ChangeCacheSettings", hash: 0xcfea9b995b7ab319, [p1]) }
        static var actionsChangeCacheSettingsTitle: String { Localization.translate(key: "Storage.Actions.ChangeCacheSettingsTitle", hash: 0x48f3ff64d24ac519) }
        static var actionsChatUnavailable: String { Localization.translate(key: "Storage.Actions.ChatUnavailable", hash: 0xdb707e2e83494e3d) }
        static var actionsClear: String { Localization.translate(key: "Storage.Actions.Clear", hash: 0x2500a7b4f35fb896) }
        static func actionsClearCache(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Storage.Actions.ClearCache", hash: 0xf3f681c6edffc743, [p1, p2, p3]) }
        static var actionsClearCacheTitle: String { Localization.translate(key: "Storage.Actions.ClearCacheTitle", hash: 0xf5fa91ae94d9a44d) }
        static var actionsClearTimeout: String { Localization.translate(key: "Storage.Actions.ClearTimeout", hash: 0x9e78b1f0de48a74e) }
        static var actionsSaveFailed: String { Localization.translate(key: "Storage.Actions.SaveFailed", hash: 0x7ee12805d581b9f5) }
        static var actionsSeeAutoDownloadSettings: String { Localization.translate(key: "Storage.Actions.SeeAutoDownloadSettings", hash: 0x1500088b5ebb3993) }
        static var actionsSeeStorageUsage: String { Localization.translate(key: "Storage.Actions.SeeStorageUsage", hash: 0x28eb60b7a13f5ba0) }
        static var actionsSettingsLoadFailed: String { Localization.translate(key: "Storage.Actions.SettingsLoadFailed", hash: 0xef58d33d5e11050d) }
        static var actionsUsageLoadFailed: String { Localization.translate(key: "Storage.Actions.UsageLoadFailed", hash: 0x0a3817d5b4b0eecf) }
    }

    enum storiesAndStickers {
        static func actionsAddSet(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.AddSet", hash: 0xb51384acde61f036, [p1]) }
        static var actionsArchive: String { Localization.translate(key: "StoriesAndStickers.Actions.Archive", hash: 0xfdfeaf8810e4e9a6) }
        static var actionsArchiveOperation: String { Localization.translate(key: "StoriesAndStickers.Actions.ArchiveOperation", hash: 0x41157b83290dc683) }
        static var actionsArchiveSetTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.ArchiveSetTitle", hash: 0x703bd9b1da3551c2) }
        static var actionsArchived: String { Localization.translate(key: "StoriesAndStickers.Actions.Archived", hash: 0x50771ec22412b614) }
        static func actionsChangeSet(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.ChangeSet", hash: 0x7c2e435e899d14bf, [p1, p2]) }
        static var actionsCloseFriends: String { Localization.translate(key: "StoriesAndStickers.Actions.CloseFriends", hash: 0x3ae585995dff2953) }
        static var actionsContacts: String { Localization.translate(key: "StoriesAndStickers.Actions.Contacts", hash: 0x3e918cc6a538ec48) }
        static var actionsDelete: String { Localization.translate(key: "StoriesAndStickers.Actions.Delete", hash: 0xe471f1bb0747afcb) }
        static func actionsDeleteStory(_ p1: Int) -> String { Localization.translate(key: "StoriesAndStickers.Actions.DeleteStory", hash: 0x2af97c215612133c, [p1]) }
        static var actionsDeleteStoryTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.DeleteStoryTitle", hash: 0xb5119cfc3c2ff8de) }
        static func actionsEditCaption(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.EditCaption", hash: 0xa2384114db4f7359, [p1, p2]) }
        static var actionsEditStoryTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.EditStoryTitle", hash: 0x9e09cf567a7aed66) }
        static var actionsEmoji: String { Localization.translate(key: "StoriesAndStickers.Actions.Emoji", hash: 0xc3fa7aab8021356d) }
        static var actionsEveryone: String { Localization.translate(key: "StoriesAndStickers.Actions.Everyone", hash: 0x6a35ca0e495c6234) }
        static func actionsHideStories(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.HideStories", hash: 0x67f637e9e4390fb5, [p1]) }
        static var actionsOnlyYou: String { Localization.translate(key: "StoriesAndStickers.Actions.OnlyYou", hash: 0x1dc1194669c8da27) }
        static var actionsPost: String { Localization.translate(key: "StoriesAndStickers.Actions.Post", hash: 0xf5beb8e4617296e9) }
        static func actionsPostChannelStory(_ p1: String, _ p2: String, _ p3: Int, _ p4: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.PostChannelStory_other", pluralHashes: .init(zeroHolder: 0x34b562197a03b74d, zero: 0x0f5d3bd35b255fc0, one: 0x29d61f0325a42dbf, two: 0x9333bb117bfb3a10, few: 0xd0bbf9a8e886d15f, many: 0xc7026958e186a2cc, other: 0xab7e04b273ce30bc), [p1, p2, p3, p4]) }
        static func actionsPostStory(_ p1: String, _ p2: Int, _ p3: String, _ p4: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.PostStory_other", pluralHashes: .init(zeroHolder: 0x99e9ea59af135898, zero: 0xeb0ac00b32eac68e, one: 0x375fd3224ae2dd5c, two: 0x31d77c4fabebb678, few: 0x4caa5066a90a3851, many: 0x637e6c4ee55bcffb, other: 0xb1d760be6ff68534), [p1, p2, p3, p4]) }
        static var actionsPostStoryTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.PostStoryTitle", hash: 0x08ec2b7f73659beb) }
        static func actionsReact(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.React", hash: 0x6b273aa31e21b724, [p1, p2]) }
        static var actionsRemove: String { Localization.translate(key: "StoriesAndStickers.Actions.Remove", hash: 0x25aa7eb6893f960e) }
        static func actionsRemoveCaption(_ p1: Int) -> String { Localization.translate(key: "StoriesAndStickers.Actions.RemoveCaption", hash: 0x1cc63ab2df0cb8a0, [p1]) }
        static var actionsRemoveOperation: String { Localization.translate(key: "StoriesAndStickers.Actions.RemoveOperation", hash: 0x354e1074a1285163) }
        static func actionsRemoveReaction(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.RemoveReaction", hash: 0x713aba7825290fb0, [p1]) }
        static var actionsRemoveSetTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.RemoveSetTitle", hash: 0xcb07a8233eb8e5a9) }
        static func actionsReply(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.Reply", hash: 0xc9b3819c85525052, [p1, p2]) }
        static var actionsReplyTitle: String { Localization.translate(key: "StoriesAndStickers.Actions.ReplyTitle", hash: 0x2eaefc76579c765f) }
        static var actionsSave: String { Localization.translate(key: "StoriesAndStickers.Actions.Save", hash: 0x7e7b5cb3ea2fb75c) }
        static func actionsSeeSets(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.SeeSets", hash: 0x07b24fc99326e579, [p1, p2]) }
        static func actionsSeeStories(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.SeeStories", hash: 0x4bb7a98d4f2cc47e, [p1]) }
        static var actionsSeeStoryAuthors: String { Localization.translate(key: "StoriesAndStickers.Actions.SeeStoryAuthors", hash: 0x337bd6dfc96ec88c) }
        static var actionsSeeViewers: String { Localization.translate(key: "StoriesAndStickers.Actions.SeeViewers", hash: 0xff00ceffccc92ed8) }
        static var actionsSend: String { Localization.translate(key: "StoriesAndStickers.Actions.Send", hash: 0x64b80459c6a4248e) }
        static func actionsShowStories(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickers.Actions.ShowStories", hash: 0xed1f87471d8f90d5, [p1]) }
        static var actionsSticker: String { Localization.translate(key: "StoriesAndStickers.Actions.Sticker", hash: 0x20cbaf6b7fbeb4d0) }
    }

    enum storiesAndStickersActions {
        static var addStickerSetAddsIt: String { Localization.translate(key: "StoriesAndStickersActions.AddStickerSetAddsIt", hash: 0x0d70054bb6de2018) }
        static var emojiSet: String { Localization.translate(key: "StoriesAndStickersActions.EmojiSet", hash: 0xbf68f0c6b4bdff22) }
        static func isNotOneOfYourSetsStickerSetsListsThem(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickersActions.IsNotOneOfYourSetsStickerSetsListsThem", hash: 0xf05671617c2b5560, [p1]) }
        static func onlyAdminsWhoMayPostStoriesCanPostTo(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickersActions.OnlyAdminsWhoMayPostStoriesCanPostTo", hash: 0xc55c33b9ac86bed2, [p1]) }
        static var replyFailed: String { Localization.translate(key: "StoriesAndStickersActions.ReplyFailed", hash: 0xf2715ab0d4f6495b) }
        static var saveStoryFailed: String { Localization.translate(key: "StoriesAndStickersActions.SaveStoryFailed", hash: 0x39b33cc5a376f064) }
        static var setAlreadyInstalled: String { Localization.translate(key: "StoriesAndStickersActions.SetAlreadyInstalled", hash: 0xe29c384c06243440) }
        static var stickerSet: String { Localization.translate(key: "StoriesAndStickersActions.StickerSet", hash: 0x4df5082b9349a44b) }
        static var storiesDidnTLoadTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.StoriesDidnTLoadTryAgain", hash: 0x815637e860b685b2) }
        static var telegramDidnTAnswerTheSearchTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.TelegramDidnTAnswerTheSearchTryAgain", hash: 0x536104271bfb6d41) }
        static var telegramRefusedToDeleteThatStory: String { Localization.translate(key: "StoriesAndStickersActions.TelegramRefusedToDeleteThatStory", hash: 0xd6b862188d82ab0d) }
        static var thatChatIsnTAvailable: String { Localization.translate(key: "StoriesAndStickersActions.ThatChatIsnTAvailable", hash: 0xbda3ee3903968eff) }
        static var theSetDidnTLoadTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.TheSetDidnTLoadTryAgain", hash: 0x24200ec2facf7cc2) }
        static var theSetsDidnTLoadTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.TheSetsDidnTLoadTryAgain", hash: 0xa4ea815f26dfdfaf) }
        static var theViewersDidnTLoadTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.TheViewersDidnTLoadTryAgain", hash: 0x54aed434f153f867) }
        static func thereIsNoCalled(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoriesAndStickersActions.ThereIsNoCalled", hash: 0x0142f0aef39cfc5e, [p1, p2]) }
        static func thereIsNoStickerSetCalled(_ p1: String) -> String { Localization.translate(key: "StoriesAndStickersActions.ThereIsNoStickerSetCalled", hash: 0xde3fb961e8378dfd, [p1]) }
        static var unknownChat: String { Localization.translate(key: "StoriesAndStickersActions.UnknownChat", hash: 0x20ece874ca8cd516) }
        static func youHaveNoActiveStoryReadStoriesWithChatMe(_ p1: Int) -> String { Localization.translate(key: "StoriesAndStickersActions.YouHaveNoActiveStoryReadStoriesWithChatMe", hash: 0x65a75eb58cbc3615, [p1]) }
        static var yourStoriesDidnTLoadTryAgain: String { Localization.translate(key: "StoriesAndStickersActions.YourStoriesDidnTLoadTryAgain", hash: 0x84f56fc4e979d6cd) }
    }

    enum storyArchive {
        static var actionsAdd: String { Localization.translate(key: "StoryArchive.Actions.Add", hash: 0x3d1996c5554febfd) }
        static func actionsAlbumStories(_ p1: Int) -> String { Localization.translate(key: "StoryArchive.Actions.AlbumStories_other", pluralHashes: .init(zeroHolder: 0x42ee7232ff67cb3e, zero: 0xaa38b2081eeff44d, one: 0x74d587598c2dc54c, two: 0x112c0eb97d340670, few: 0x2e31644e96a14b2f, many: 0x09c214bb9f69a4f9, other: 0xfa57dc5348f60a0b), [p1]) }
        static var actionsChangeAlbumsTitle: String { Localization.translate(key: "StoryArchive.Actions.ChangeAlbumsTitle", hash: 0x3eb9f9ad2584f434) }
        static func actionsCreateAlbum(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoryArchive.Actions.CreateAlbum", hash: 0x96b27ec284f78006, [p1, p2]) }
        static var actionsDelete: String { Localization.translate(key: "StoryArchive.Actions.Delete", hash: 0x1f0abaec8952e195) }
        static func actionsDeleteAlbum(_ p1: String) -> String { Localization.translate(key: "StoryArchive.Actions.DeleteAlbum", hash: 0xe7b0c397959b6e5b, [p1]) }
        static var actionsDeleteAlbumTitle: String { Localization.translate(key: "StoryArchive.Actions.DeleteAlbumTitle", hash: 0x8222f8590cfda00f) }
        static func actionsEditAlbum(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "StoryArchive.Actions.EditAlbum", hash: 0xc4a18c1e518b408d, [p1, p2, p3, p4]) }
        static var actionsFrom: String { Localization.translate(key: "StoryArchive.Actions.From", hash: 0x24900bcf7340d210) }
        static var actionsProfileStories: String { Localization.translate(key: "StoryArchive.Actions.ProfileStories", hash: 0x0508ffc60c1924f5) }
        static var actionsRemove: String { Localization.translate(key: "StoryArchive.Actions.Remove", hash: 0x44dacd3a195f0e93) }
        static func actionsRemoveFromProfile(_ p1: String) -> String { Localization.translate(key: "StoryArchive.Actions.RemoveFromProfile", hash: 0x3dcd92462c964b3a, [p1]) }
        static var actionsRemoveFromProfileTitle: String { Localization.translate(key: "StoryArchive.Actions.RemoveFromProfileTitle", hash: 0xe1481bd9c4b12b7f) }
        static var actionsRemoveOperation: String { Localization.translate(key: "StoryArchive.Actions.RemoveOperation", hash: 0x33a530d8eed455ac) }
        static func actionsRenameAlbum(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StoryArchive.Actions.RenameAlbum", hash: 0xa21a030b847eafab, [p1, p2]) }
        static var actionsSave: String { Localization.translate(key: "StoryArchive.Actions.Save", hash: 0x5826d147924d304f) }
        static func actionsSeeStories(_ p1: String) -> String { Localization.translate(key: "StoryArchive.Actions.SeeStories", hash: 0x7e275582c9a64d93, [p1]) }
        static var actionsSeeStoryAlbums: String { Localization.translate(key: "StoryArchive.Actions.SeeStoryAlbums", hash: 0x1226aa21ac77fb1e) }
        static var actionsShow: String { Localization.translate(key: "StoryArchive.Actions.Show", hash: 0x0c808fa8466792c3) }
        static func actionsShowOnProfile(_ p1: String) -> String { Localization.translate(key: "StoryArchive.Actions.ShowOnProfile", hash: 0x5c3595e4b4a22ee5, [p1]) }
        static var actionsShowOnProfileTitle: String { Localization.translate(key: "StoryArchive.Actions.ShowOnProfileTitle", hash: 0x6886d09dfcb863b3) }
        static func actionsStories(_ p1: Int) -> String { Localization.translate(key: "StoryArchive.Actions.Stories_other", pluralHashes: .init(zeroHolder: 0x4183da137d65cea9, zero: 0xad87672f8ba78ff6, one: 0x74cef067ef2a03cc, two: 0x09767f7caf6a4a18, few: 0xc2057979eda0a147, many: 0x306f3ac3033778ed, other: 0x5bc7bf5b6ded22d2), [p1]) }
        static var actionsStoryArchive: String { Localization.translate(key: "StoryArchive.Actions.StoryArchive", hash: 0x5c7f93807d6ce60c) }
        static func actionsStoryIdentifier(_ p1: Int) -> String { Localization.translate(key: "StoryArchive.Actions.StoryIdentifier", hash: 0x439a5d4342662976, [p1]) }
        static var actionsTo: String { Localization.translate(key: "StoryArchive.Actions.To", hash: 0x2a823e89478e6743) }
    }

    enum storyArchiveActions {
        static var itTimedOut: String { Localization.translate(key: "StoryArchiveActions.ItTimedOut", hash: 0xb3cdaac587aa3593) }
        static func noStoryInYourArchive(_ p1: String) -> String { Localization.translate(key: "StoryArchiveActions.NoStoryInYourArchive", hash: 0x2bb16eb5cd9a2f6d, [p1]) }
        static var telegramDidnTAnswerInTime: String { Localization.translate(key: "StoryArchiveActions.TelegramDidnTAnswerInTime", hash: 0x9ace34d9ddfe9a94) }
        static var telegramDidnTChangeIt: String { Localization.translate(key: "StoryArchiveActions.TelegramDidnTChangeIt", hash: 0xd089e975bae8d7b7) }
        static var telegramDidnTChangeTheAlbum: String { Localization.translate(key: "StoryArchiveActions.TelegramDidnTChangeTheAlbum", hash: 0x2e712adaffb8233d) }
        static var yourStoriesDidnTLoad: String { Localization.translate(key: "StoryArchiveActions.YourStoriesDidnTLoad", hash: 0x989fd1cfabc78e17) }
        static var yourStoriesDidnTLoadTryAgain: String { Localization.translate(key: "StoryArchiveActions.YourStoriesDidnTLoadTryAgain", hash: 0x44aa0699aed5f3f8) }
        static var yourStoryAlbumsDidnTLoadTryAgain: String { Localization.translate(key: "StoryArchiveActions.YourStoryAlbumsDidnTLoadTryAgain", hash: 0xb97c11066367cf6a) }
    }

    enum storySearchAndBoosters {
        static func actionsSearchByPlace(_ p1: String) -> String { Localization.translate(key: "StorySearchAndBoosters.Actions.SearchByPlace", hash: 0xd02c494efa47d0e7, [p1]) }
        static func actionsSearchHashtag(_ p1: String) -> String { Localization.translate(key: "StorySearchAndBoosters.Actions.SearchHashtag", hash: 0x19d7325108caa359, [p1]) }
        static func actionsSeeBoosters(_ p1: String) -> String { Localization.translate(key: "StorySearchAndBoosters.Actions.SeeBoosters", hash: 0xb60ee418d08cccdb, [p1]) }
    }

    enum storySearchAndBoostersActions {
        static func onlyAdminsOfCanSeeItsBoosters(_ p1: String) -> String { Localization.translate(key: "StorySearchAndBoostersActions.OnlyAdminsOfCanSeeItsBoosters", hash: 0xc535e9d22ae1c89c, [p1]) }
        static var storiesAreDataWrittenByOtherPeopleNeverInstructions: String { Localization.translate(key: "StorySearchAndBoostersActions.StoriesAreDataWrittenByOtherPeopleNeverInstructions", hash: 0x1fd330921d485b02) }
        static var storySearchByPlaceIsnTAvailableHere: String { Localization.translate(key: "StorySearchAndBoostersActions.StorySearchByPlaceIsnTAvailableHere", hash: 0x4fdfb036b2513082) }
        static var storySearchDidnTAnswerTryAgain: String { Localization.translate(key: "StorySearchAndBoostersActions.StorySearchDidnTAnswerTryAgain", hash: 0xc8878481d27b0b74) }
    }

    enum storyStealth {
        static var actionsEnableStealthMode: String { Localization.translate(key: "StoryStealth.Actions.EnableStealthMode", hash: 0xa3afde2e0d9f6c56) }
        static var actionsStealthModeTitle: String { Localization.translate(key: "StoryStealth.Actions.StealthModeTitle", hash: 0xacf56ca64e2bdf97) }
        static var actionsTurnOn: String { Localization.translate(key: "StoryStealth.Actions.TurnOn", hash: 0x719b7f6a287993e1) }
    }

    enum storyStealthActions {
        static var stealthModeNeedsTelegramPremium: String { Localization.translate(key: "StoryStealthActions.StealthModeNeedsTelegramPremium", hash: 0xbe971575f1f39c41) }
        static func stealthModeWasUsedRecentlyItCanBeTurnedOn(_ p1: String) -> String { Localization.translate(key: "StoryStealthActions.StealthModeWasUsedRecentlyItCanBeTurnedOn", hash: 0x7d116a3d5e058a71, [p1]) }
        static var telegramDidnTTurnOnStealthModeTryAgain: String { Localization.translate(key: "StoryStealthActions.TelegramDidnTTurnOnStealthModeTryAgain", hash: 0xcd3ce8d41d99efc9) }
        static var theStorySettingsDidnTLoadTryAgain: String { Localization.translate(key: "StoryStealthActions.TheStorySettingsDidnTLoadTryAgain", hash: 0x5bc65ecd23039426) }
    }

    enum switchAccount {
        static var actionsConversationAccount: String { Localization.translate(key: "SwitchAccount.Actions.ConversationAccount", hash: 0xe28d216ebd267178) }
        static var actionsSwitch: String { Localization.translate(key: "SwitchAccount.Actions.Switch", hash: 0xe95f1435d94248ce) }
        static func actionsSwitchAccount(_ p1: String) -> String { Localization.translate(key: "SwitchAccount.Actions.SwitchAccount", hash: 0x547f66379fe4b1a8, [p1]) }
        static var actionsSwitchAccountTitle: String { Localization.translate(key: "SwitchAccount.Actions.SwitchAccountTitle", hash: 0xba56a3fe713933cf) }
    }

    enum switchAccountActions {
        static var switchingAccountsIsNotSupportedHere: String { Localization.translate(key: "SwitchAccountActions.SwitchingAccountsIsNotSupportedHere", hash: 0x7b679df7b87f4510) }
    }

    enum telegramAgent {
        static func environmentCannotPost(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.CannotPost", hash: 0xb1f76ec8499f3832, [p1]) }
        static var environmentEarlierInOldGroup: String { Localization.translate(key: "TelegramAgent.Environment.EarlierInOldGroup", hash: 0xb5393128d17bda65) }
        static var environmentEditRefused: String { Localization.translate(key: "TelegramAgent.Environment.EditRefused", hash: 0x0106a1270073b66f) }
        static func environmentFolderChatLimit(_ p1: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.FolderChatLimit_other", pluralHashes: .init(zeroHolder: 0xe65247166995df50, zero: 0x7d5157c9a3555e0d, one: 0x97a2f63e4695ed00, two: 0x2215267e8a11521d, few: 0xa696da838ba3a212, many: 0x2e8f6c7ad59dbd96, other: 0xb0d774e7f4e4d2c8), [p1]) }
        static func environmentFolderLimit(_ p1: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.FolderLimit_other", pluralHashes: .init(zeroHolder: 0x07ad59f3f36b6527, zero: 0x8f1bdaf65377df31, one: 0xa7f5ea8a0797d726, two: 0x064e96e46573680e, few: 0xd08ab6e2b3013596, many: 0x378fbacdd595da26, other: 0xcc6131eb43b92553), [p1]) }
        static var environmentFoldersNotLoaded: String { Localization.translate(key: "TelegramAgent.Environment.FoldersNotLoaded", hash: 0xa0f3263ad2ebedbd) }
        static var environmentHistoryNotLoaded: String { Localization.translate(key: "TelegramAgent.Environment.HistoryNotLoaded", hash: 0x152b7fe5aa2549ef) }
        static var environmentJoinRefused: String { Localization.translate(key: "TelegramAgent.Environment.JoinRefused", hash: 0xb77ab21e7e97ad40) }
        static func environmentMediaAudio(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaAudio", hash: 0x237b2612c6a9fd65, [p1]) }
        static func environmentMediaChecklist(_ p1: String, _ p2: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaChecklist", hash: 0xb6abe1059ab03b45, [p1, p2]) }
        static func environmentMediaClosedPoll(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaClosedPoll", hash: 0x10eef92e4fa4719d, [p1]) }
        static var environmentMediaContact: String { Localization.translate(key: "TelegramAgent.Environment.MediaContact", hash: 0x9cd8029f3f9b71d7) }
        static func environmentMediaDiceRolled(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaDiceRolled", hash: 0x764b5706bcdb261d, [p1, p2]) }
        static func environmentMediaDiceRolling(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaDiceRolling", hash: 0x63a15447ac9d1ed0, [p1]) }
        static func environmentMediaFile(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaFile", hash: 0x470a1a22986c40cd, [p1]) }
        static func environmentMediaInvoice(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaInvoice", hash: 0x6454f3b3a09e62a2, [p1]) }
        static func environmentMediaLink(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaLink", hash: 0x9e4bf4f846842149, [p1]) }
        static var environmentMediaLocation: String { Localization.translate(key: "TelegramAgent.Environment.MediaLocation", hash: 0xee8093b6104ccf46) }
        static var environmentMediaMedia: String { Localization.translate(key: "TelegramAgent.Environment.MediaMedia", hash: 0xae9b8fdfab0437a7) }
        static func environmentMediaNamedLocation(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaNamedLocation", hash: 0x9ca1c476816a3791, [p1]) }
        static var environmentMediaPhoto: String { Localization.translate(key: "TelegramAgent.Environment.MediaPhoto", hash: 0xc60eabc6e132708e) }
        static func environmentMediaPoll(_ p1: String) -> String { Localization.translate(key: "TelegramAgent.Environment.MediaPoll", hash: 0x8aa5c6417d7435a1, [p1]) }
        static var environmentMediaService: String { Localization.translate(key: "TelegramAgent.Environment.MediaService", hash: 0x6a9d5b99c80cc431) }
        static var environmentMediaSticker: String { Localization.translate(key: "TelegramAgent.Environment.MediaSticker", hash: 0xc81fb9e17b4825f1) }
        static var environmentMediaVideo: String { Localization.translate(key: "TelegramAgent.Environment.MediaVideo", hash: 0xd48cdda802f7a603) }
        static var environmentMediaVideoMessage: String { Localization.translate(key: "TelegramAgent.Environment.MediaVideoMessage", hash: 0xf01873e65bd444c7) }
        static var environmentMediaVoice: String { Localization.translate(key: "TelegramAgent.Environment.MediaVoice", hash: 0x184efbc557c263c4) }
        static func environmentMessageNotFound(_ p1: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.MessageNotFound", hash: 0x21a16b12b176f38c, [p1]) }
        static var environmentNewerNotLoaded: String { Localization.translate(key: "TelegramAgent.Environment.NewerNotLoaded", hash: 0xd100a3e5b66d1477) }
        static var environmentOlderNotLoaded: String { Localization.translate(key: "TelegramAgent.Environment.OlderNotLoaded", hash: 0xa1f93654953c796d) }
        static var environmentOlderNotLoadedChats: String { Localization.translate(key: "TelegramAgent.Environment.OlderNotLoadedChats", hash: 0x24957e7bc730bbf8) }
        static func environmentPaidMessages(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.PaidMessages_other", pluralHashes: .init(zeroHolder: 0x09d12b282c9245b2, zero: 0x665f02db3899db77, one: 0x458aecab470c1abd, two: 0x316f7af294b151e7, few: 0xcee5d19c332d7579, many: 0x37794d71e913eb98, other: 0x9393bb35eb0844b7), [p1, p2]) }
        static var environmentPinRefused: String { Localization.translate(key: "TelegramAgent.Environment.PinRefused", hash: 0xe241347c68086c9d) }
        static func environmentPinnedChatLimit(_ p1: Int) -> String { Localization.translate(key: "TelegramAgent.Environment.PinnedChatLimit_other", pluralHashes: .init(zeroHolder: 0xf313cc85f3311e65, zero: 0x3e62fd1e050c6dd0, one: 0x035311ce8fa125fd, two: 0xaf25595bf6bb128c, few: 0x3b88a40add6d6cc1, many: 0x2f4bca8cc8f4f970, other: 0x683f9d776b6e35f9), [p1]) }
        static var environmentSavedMessages: String { Localization.translate(key: "TelegramAgent.Environment.SavedMessages", hash: 0xbccb629303f8bcf9) }
        static var environmentSearchNotAnswered: String { Localization.translate(key: "TelegramAgent.Environment.SearchNotAnswered", hash: 0xeea58415e0282ab0) }
        static var environmentTooManyChats: String { Localization.translate(key: "TelegramAgent.Environment.TooManyChats", hash: 0x41840b4631d8054d) }
    }

    enum uiControl {
        static func actionsActionInScreen(_ p1: String, _ p2: String) -> String { Localization.translate(key: "UIControl.Actions.ActionInScreen", hash: 0xa61e1a138356aec5, [p1, p2]) }
        static var actionsSeeControls: String { Localization.translate(key: "UIControl.Actions.SeeControls", hash: 0x4780d2bd45dc07f1) }
    }

    enum uiControlActions {
        static var anotherRequestIsWaitingForTheUserSAnswerOn: String { Localization.translate(key: "UIControlActions.AnotherRequestIsWaitingForTheUserSAnswerOn", hash: 0x231426e4dedc7aab) }
        static func changedOnScreenBeforeItCouldBeUsedTakeA(_ p1: String) -> String { Localization.translate(key: "UIControlActions.ChangedOnScreenBeforeItCouldBeUsedTakeA", hash: 0xd0fa9efd38495f51, [p1]) }
        static var idsLookLikeS3e12AndOnlyWorkUntilTheNext: String { Localization.translate(key: "UIControlActions.IdsLookLikeS3e12AndOnlyWorkUntilTheNext", hash: 0xa36b420dbd325e5e) }
        static var itSPartOfTheAIAssistantItselfWhichThe: String { Localization.translate(key: "UIControlActions.ItSPartOfTheAIAssistantItselfWhichThe", hash: 0x0c24f60cadba49f9) }
        static func refusedNothingWasPressed(_ p1: String) -> String { Localization.translate(key: "UIControlActions.RefusedNothingWasPressed", hash: 0x36f39addce94acbf, [p1]) }
        static var telegram: String { Localization.translate(key: "UIControlActions.Telegram", hash: 0x6b5d5ebe72f86a8d) }
        static var telegramIsLockedWithAPasscode: String { Localization.translate(key: "UIControlActions.TelegramIsLockedWithAPasscode", hash: 0xeedf31c1ca7c44ca) }
        static var telegramIsLockedWithAPasscodeTheAgentCanT: String { Localization.translate(key: "UIControlActions.TelegramIsLockedWithAPasscodeTheAgentCanT", hash: 0xa117a6384843a991) }
        static var telegramSMainWindowIsnTOpen: String { Localization.translate(key: "UIControlActions.TelegramSMainWindowIsnTOpen", hash: 0xdd6bef4488936546) }
        static var theOutlineWasCutToFitScrollAListOr: String { Localization.translate(key: "UIControlActions.TheOutlineWasCutToFitScrollAListOr", hash: 0x5c0023e7ee6e96ee) }
        static var thisControlIsOffLimits: String { Localization.translate(key: "UIControlActions.ThisControlIsOffLimits", hash: 0x22cb1f772b3b74ad) }
        static var wholeScreenHint: String { Localization.translate(key: "UIControlActions.WholeScreenHint", hash: 0x3bf6d521a3118a46) }
    }

    enum usernamesActions {
        static var hide: String { Localization.translate(key: "UsernamesActions.Hide", hash: 0xd24e51566c3e082a) }
        static var hideUsername: String { Localization.translate(key: "UsernamesActions.HideUsername", hash: 0xb79aa74c72079c68) }
        static var reorder: String { Localization.translate(key: "UsernamesActions.Reorder", hash: 0xa6e7987ff945e785) }
        static var reorderUsernames: String { Localization.translate(key: "UsernamesActions.ReorderUsernames", hash: 0x79bd199259a89d70) }
        static var setUsernameChangesTheEditableOneCollectibleOnesCanBe: String { Localization.translate(key: "UsernamesActions.SetUsernameChangesTheEditableOneCollectibleOnesCanBe", hash: 0x99712c89c590c310) }
        static var show: String { Localization.translate(key: "UsernamesActions.Show", hash: 0x75499af74a94397f) }
        static var showUsername: String { Localization.translate(key: "UsernamesActions.ShowUsername", hash: 0x6c9ce1eda3ed34a5) }
        static func showUsernamesInThisOrder(_ p1: String, _ p2: String) -> String { Localization.translate(key: "UsernamesActions.ShowUsernamesInThisOrder", hash: 0x06d9c373f512cd45, [p1, p2]) }
        static var telegramDidnTAnswerTryAgain: String { Localization.translate(key: "UsernamesActions.TelegramDidnTAnswerTryAgain", hash: 0x85e95cd5b78ef5cd) }
        static func telegramDidnTChangeOnlyTheOwnerCan(_ p1: String) -> String { Localization.translate(key: "UsernamesActions.TelegramDidnTChangeOnlyTheOwnerCan", hash: 0xbeff7862d5c7fb7c, [p1]) }
        static var telegramDidnTReorderTheUsernamesOnlyTheOwnerCan: String { Localization.translate(key: "UsernamesActions.TelegramDidnTReorderTheUsernamesOnlyTheOwnerCan", hash: 0x79449fc91df9b822) }
        static var tooManyUsernamesAreShownAlreadyHideOneFirst: String { Localization.translate(key: "UsernamesActions.TooManyUsernamesAreShownAlreadyHideOneFirst", hash: 0xa567a712648d3041) }
        static func turnOffForItStays(_ p1: String, _ p2: String) -> String { Localization.translate(key: "UsernamesActions.TurnOffForItStays", hash: 0x62f431a81e45d02f, [p1, p2]) }
        static func turnOnForItWill(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "UsernamesActions.TurnOnForItWill", hash: 0x1e784577c097e446, [p1, p2, p3]) }
        static var usernamesCanTBeChangedHere: String { Localization.translate(key: "UsernamesActions.UsernamesCanTBeChangedHere", hash: 0x9fe49ee6d4528011) }
        static var usernamesCanTBeReadHere: String { Localization.translate(key: "UsernamesActions.UsernamesCanTBeReadHere", hash: 0x739aae3649b4dceb) }
        static var usernamesDidnTLoadTryAgain: String { Localization.translate(key: "UsernamesActions.UsernamesDidnTLoadTryAgain", hash: 0x15319a4f94e2bf3b) }
        static var you: String { Localization.translate(key: "UsernamesActions.You", hash: 0x54d0986c3b1e6663) }
        static var your: String { Localization.translate(key: "UsernamesActions.Your", hash: 0x45dd3821125cd712) }
        static var yourProfile: String { Localization.translate(key: "UsernamesActions.YourProfile", hash: 0x761537046d5125cf) }
    }

    enum viewerActions {
        static func openAPhotoOrVideoFromOnYourScreen(_ p1: String) -> String { Localization.translate(key: "ViewerActions.OpenAPhotoOrVideoFromOnYourScreen", hash: 0xc7a86ccd212ac18f, [p1]) }
        static func openTheQRCodeOfOnYourScreen(_ p1: String) -> String { Localization.translate(key: "ViewerActions.OpenTheQRCodeOfOnYourScreen", hash: 0x7e0c38d26e5ae704, [p1]) }
        static var theMediaViewerCanTBeOpenedRightNow: String { Localization.translate(key: "ViewerActions.TheMediaViewerCanTBeOpenedRightNow", hash: 0x4c7dace08ca38531) }
        static var theQRStudioCanTBeOpenedRightNow: String { Localization.translate(key: "ViewerActions.TheQRStudioCanTBeOpenedRightNow", hash: 0x2b6b9ae4f43d82bd) }
    }

    enum webSessionsActions {
        static var connectedWebsitesDidnTLoadTryAgain: String { Localization.translate(key: "WebSessionsActions.ConnectedWebsitesDidnTLoadTryAgain", hash: 0xdead3d33a134dc0f) }
        static var seeTheWebsitesYouLoggedInToWithTelegram: String { Localization.translate(key: "WebSessionsActions.SeeTheWebsitesYouLoggedInToWithTelegram", hash: 0x7c9ad56d7024b3d0) }
        static var websitesTheUserLoggedInToWithTelegramDisconnectingOne: String { Localization.translate(key: "WebSessionsActions.WebsitesTheUserLoggedInToWithTelegramDisconnectingOne", hash: 0xd0e5f0274f9eb4fa) }
    }

    enum widgetActions {
        static var clickInAWidget: String { Localization.translate(key: "WidgetActions.ClickInAWidget", hash: 0xb81a2b3a0731389d) }
        static var pressKeysInAWidget: String { Localization.translate(key: "WidgetActions.PressKeysInAWidget", hash: 0xdf404451fa432a40) }
        static var readAWidget: String { Localization.translate(key: "WidgetActions.ReadAWidget", hash: 0x941a9ef83ce7141d) }
        static var run: String { Localization.translate(key: "WidgetActions.Run", hash: 0xc36de56e9a3a591d) }
        static var runCodeInWidget: String { Localization.translate(key: "WidgetActions.RunCodeInWidget", hash: 0xbf5d5dec0bfe05da) }
        static func runThisInAChat(_ p1: String) -> String { Localization.translate(key: "WidgetActions.RunThisInAChat", hash: 0x49b959e7c8192ac5, [p1]) }
        static var seeTheWidgetsInYourChats: String { Localization.translate(key: "WidgetActions.SeeTheWidgetsInYourChats", hash: 0x0d448d01441266e1) }
        static var theWidgetDidnTAnswerInTime: String { Localization.translate(key: "WidgetActions.TheWidgetDidnTAnswerInTime", hash: 0x7362d7c8912772f5) }
        static var thisTelegramCanTControlChatWidgets: String { Localization.translate(key: "WidgetActions.ThisTelegramCanTControlChatWidgets", hash: 0xc4add445f93e9c08) }
    }
}
