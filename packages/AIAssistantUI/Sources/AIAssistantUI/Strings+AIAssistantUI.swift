import Foundation
import Localization

enum L {
    enum aiAssistant {
        static var activityWidgetDidNotFinish: String { Localization.translate(key: "AIAssistant.ActivityWidget.DidNotFinish", hash: 0x4c5721b8f323f352) }
        static var activityWidgetDone: String { Localization.translate(key: "AIAssistant.ActivityWidget.Done", hash: 0x10a27976f7dd32af) }
        static var activityWidgetGoalPrefix: String { Localization.translate(key: "AIAssistant.ActivityWidget.GoalPrefix", hash: 0x8c23ca1eb9178bda) }
        static var activityWidgetStopped: String { Localization.translate(key: "AIAssistant.ActivityWidget.Stopped", hash: 0xf0d24b5d534a41da) }
        static var activityWidgetThinking: String { Localization.translate(key: "AIAssistant.ActivityWidget.Thinking", hash: 0xe02d61522160db95) }
        static var builtInCardConfirmApproved: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmApproved", hash: 0x7c46a5b092f295d5) }
        static var builtInCardConfirmApprovedDetail: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmApprovedDetail", hash: 0x2723a0eb017d36a9) }
        static var builtInCardConfirmCancelled: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmCancelled", hash: 0x3627bfb882dbafc0) }
        static var builtInCardConfirmCancelledDetail: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmCancelledDetail", hash: 0x5c87b4f838344f2d) }
        static var builtInCardConfirmExpired: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmExpired", hash: 0x496b9b890a5d7152) }
        static var builtInCardConfirmExpiredDetail: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmExpiredDetail", hash: 0x2350f3ed70469cc9) }
        static var builtInCardConfirmWaiting: String { Localization.translate(key: "AIAssistant.BuiltInCard.ConfirmWaiting", hash: 0x009778287cfb6846) }
        static var builtInCardLiveTranscript: String { Localization.translate(key: "AIAssistant.BuiltInCard.LiveTranscript", hash: 0xf56f007f2309a966) }
        static func builtInCardLoop(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.Loop", hash: 0x422f852834316a96, [p1]) }
        static func builtInCardLoopQuiet(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.LoopQuiet", hash: 0x1946fb9ca72345a1, [p1]) }
        static var builtInCardLoopRunning: String { Localization.translate(key: "AIAssistant.BuiltInCard.LoopRunning", hash: 0x26e0ba4ae3d42779) }
        static func builtInCardLoopRuns(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.LoopRuns", hash: 0xf0d4e34ece986c88, [p1]) }
        static func builtInCardLoopStopped(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.LoopStopped_other", pluralHashes: .init(zeroHolder: 0xe5767dc1f2dabf6b, zero: 0x74bd7af9e01fe304, one: 0x516e033bef759c60, two: 0x57f24d23d7b5e939, few: 0x70613b7e949b934e, many: 0x9edd807f4c5be252, other: 0x85f1eeded920c686), [p1]) }
        static var builtInCardLoopWaiting: String { Localization.translate(key: "AIAssistant.BuiltInCard.LoopWaiting", hash: 0xdef7aa87d61614b3) }
        static var builtInCardTranscript: String { Localization.translate(key: "AIAssistant.BuiltInCard.Transcript", hash: 0x8953a35822d40808) }
        static var builtInCardTranscriptEnded: String { Localization.translate(key: "AIAssistant.BuiltInCard.TranscriptEnded", hash: 0xaa24b83e34ab1715) }
        static func builtInCardTranscriptLines(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.TranscriptLines_other", pluralHashes: .init(zeroHolder: 0x6ec16017d23e9454, zero: 0x46e994fe0ba3741b, one: 0xf4a36c4744a411b7, two: 0x8d0b9b086171be7e, few: 0x29e6aa1acb5a1ad7, many: 0x60b167ed234216d9, other: 0xb790c70c18b4d753), [p1]) }
        static func builtInCardTranscriptSpeakers(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.TranscriptSpeakers_other", pluralHashes: .init(zeroHolder: 0xd08201fb190f3f92, zero: 0x904a101c13fdcf66, one: 0x3c494b0ec584c0c8, two: 0x8a16a1a6ff3b78dd, few: 0x752c61ef967fcf3c, many: 0xf9eae8388466389c, other: 0x12064dd0d193386b), [p1]) }
        static func builtInCardTranscriptSpeaking(_ p1: String) -> String { Localization.translate(key: "AIAssistant.BuiltInCard.TranscriptSpeaking", hash: 0x5e614ba786378d74, [p1]) }
        static var builtInCardTranscriptWaiting: String { Localization.translate(key: "AIAssistant.BuiltInCard.TranscriptWaiting", hash: 0x8b7b57e95787fbe7) }
        static var callListenerCallNotes: String { Localization.translate(key: "AIAssistant.CallListener.CallNotes", hash: 0xb038dabfbeea4a77) }
        static func callListenerCallWith(_ p1: String) -> String { Localization.translate(key: "AIAssistant.CallListener.CallWith", hash: 0xac3c47adbc6f4ead, [p1]) }
        static func callListenerCouldNotListen(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.CallListener.CouldNotListen", hash: 0x36f8afe2ea7305ec, [p1, p2]) }
        static func callListenerEndedWithFailure(_ p1: String, _ p2: Int, _ p3: String) -> String { Localization.translate(key: "AIAssistant.CallListener.EndedWithFailure_other", pluralHashes: .init(zeroHolder: 0x1ff21796a00f285b, zero: 0x1ed6b32d0b5a9f73, one: 0x6e7fff18f67ea124, two: 0x660b6595aaa648d2, few: 0xa02f9a504fb06bf0, many: 0xf2ba6b322b433f9c, other: 0xed6feb1c9f70b05e), [p1, p2, p3]) }
        static func callListenerEndedWithoutSpeech(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "AIAssistant.CallListener.EndedWithoutSpeech_other", pluralHashes: .init(zeroHolder: 0x39b2bc1d49de9d9e, zero: 0x94ec59ea1e260d3d, one: 0x1e7f524246b7e758, two: 0xb25caed290ee8f58, few: 0x42c7be6c4f8dec4e, many: 0x9884226dd330169d, other: 0x8dd57dac710a97af), [p1, p2]) }
        static func callListenerInterruptedWithTranscript(_ p1: String) -> String { Localization.translate(key: "AIAssistant.CallListener.InterruptedWithTranscript", hash: 0x4ff1d9315026e2f1, [p1]) }
        static func callListenerInterruptedWithoutTranscript(_ p1: String) -> String { Localization.translate(key: "AIAssistant.CallListener.InterruptedWithoutTranscript", hash: 0x47b5c75efcf9a66a, [p1]) }
        static func callListenerTakingNotes(_ p1: String) -> String { Localization.translate(key: "AIAssistant.CallListener.TakingNotes", hash: 0x6905d4bbf736cb74, [p1]) }
        static func callListenerWritingNotes(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "AIAssistant.CallListener.WritingNotes_other", pluralHashes: .init(zeroHolder: 0xb8bce11fc1b043d1, zero: 0xbcc54a19d4ff00be, one: 0xa893722ea369575c, two: 0x1bd3788c059048f8, few: 0xc9e93d2df4c6ec44, many: 0x6ef264c525238157, other: 0x3205dab5f244b564), [p1, p2]) }
        static var callListenerYou: String { Localization.translate(key: "AIAssistant.CallListener.You", hash: 0x783a2fdb2ef29bec) }
        static var chatContentsAgent: String { Localization.translate(key: "AIAssistant.ChatContents.Agent", hash: 0x260a7b9e748e380b) }
        static var chatContentsAgentOffline: String { Localization.translate(key: "AIAssistant.ChatContents.AgentOffline", hash: 0xbb13ced305cf8b0c) }
        static func chatContentsAgentRemoved(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.AgentRemoved", hash: 0xe3c73346d5be7365, [p1, p2]) }
        static func chatContentsAgents(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.ChatContents.Agents_other", pluralHashes: .init(zeroHolder: 0xd73df4418faf5ab0, zero: 0x3fc70a35db675cc1, one: 0x7efc54493dd1ec88, two: 0xb16357ae5ba6af08, few: 0xd53ffc931b920044, many: 0x49f39071503ab709, other: 0x64ea661ebef05bcc), [p1]) }
        static var chatContentsAlreadySent: String { Localization.translate(key: "AIAssistant.ChatContents.AlreadySent", hash: 0xc312c16cf34037cf) }
        static var chatContentsAnswerInterrupted: String { Localization.translate(key: "AIAssistant.ChatContents.AnswerInterrupted", hash: 0x1c8f4b61a743d0f9) }
        static func chatContentsAskAbout(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.AskAbout", hash: 0xbcfc6599c18e39c8, [p1]) }
        static func chatContentsAskIn(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.AskIn", hash: 0xa1f52dc8f749c0d8, [p1]) }
        static var chatContentsAssistant: String { Localization.translate(key: "AIAssistant.ChatContents.Assistant", hash: 0x2fde88a4a06a86b4) }
        static var chatContentsAssistantCompacting: String { Localization.translate(key: "AIAssistant.ChatContents.AssistantCompacting", hash: 0xc5b914ac49c87c39) }
        static func chatContentsAttachmentClosed(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.AttachmentClosed", hash: 0xd43478ef84268f7a, [p1]) }
        static var chatContentsAttachmentLimit: String { Localization.translate(key: "AIAssistant.ChatContents.AttachmentLimit", hash: 0x1d811191365406e7) }
        static var chatContentsBackgroundTask: String { Localization.translate(key: "AIAssistant.ChatContents.BackgroundTask", hash: 0xa13bddf76dc07fa3) }
        static var chatContentsChecking: String { Localization.translate(key: "AIAssistant.ChatContents.Checking", hash: 0x8dd81e1d24d31af3) }
        static var chatContentsChecklist: String { Localization.translate(key: "AIAssistant.ChatContents.Checklist", hash: 0x063c265e895d1873) }
        static var chatContentsCompactCommand: String { Localization.translate(key: "AIAssistant.ChatContents.CompactCommand", hash: 0xa31813e7c9f51da9) }
        static var chatContentsCompacting: String { Localization.translate(key: "AIAssistant.ChatContents.Compacting", hash: 0x4babab3c246a3d60) }
        static var chatContentsCompactionInterrupted: String { Localization.translate(key: "AIAssistant.ChatContents.CompactionInterrupted", hash: 0x1a82262214836b4a) }
        static func chatContentsCouldNotLoadAttachment(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotLoadAttachment", hash: 0xa16911ee7940c2d8, [p1]) }
        static func chatContentsCouldNotPackFolder(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotPackFolder", hash: 0x45a4e8b177fe7111, [p1]) }
        static func chatContentsCouldNotReadFile(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotReadFile", hash: 0x9868c5cccd39333d, [p1]) }
        static func chatContentsCouldNotSaveFile(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotSaveFile", hash: 0x3adfa102365117bf, [p1]) }
        static func chatContentsCouldNotSend(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotSend", hash: 0x16aabc0538931b15, [p1]) }
        static func chatContentsCouldNotSendWithError(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.CouldNotSendWithError", hash: 0x732c09f3cf0ae882, [p1, p2]) }
        static var chatContentsDailyLimit: String { Localization.translate(key: "AIAssistant.ChatContents.DailyLimit", hash: 0xf464d3819ddd6d80) }
        static var chatContentsDetach: String { Localization.translate(key: "AIAssistant.ChatContents.Detach", hash: 0x8e999f4139b36f95) }
        static var chatContentsDeveloperIntroText: String { Localization.translate(key: "AIAssistant.ChatContents.DeveloperIntroText", hash: 0x8e1ab61d737a2b2a) }
        static var chatContentsDeveloperIntroTitle: String { Localization.translate(key: "AIAssistant.ChatContents.DeveloperIntroTitle", hash: 0xc270e1e590ec47a5) }
        static var chatContentsDictatorUnavailable: String { Localization.translate(key: "AIAssistant.ChatContents.DictatorUnavailable", hash: 0xa517d0717f326c65) }
        static var chatContentsDoNotSend: String { Localization.translate(key: "AIAssistant.ChatContents.DoNotSend", hash: 0x3063523323e4f01f) }
        static var chatContentsEdit: String { Localization.translate(key: "AIAssistant.ChatContents.Edit", hash: 0xa9ad1da6030dfee0) }
        static var chatContentsEditBeforeSending: String { Localization.translate(key: "AIAssistant.ChatContents.EditBeforeSending", hash: 0x8753818bd9a874de) }
        static var chatContentsExpired: String { Localization.translate(key: "AIAssistant.ChatContents.Expired", hash: 0x0664d9634370d989) }
        static func chatContentsFileLimit(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.ChatContents.FileLimit_other", pluralHashes: .init(zeroHolder: 0xb5701a24403f5b51, zero: 0xae96a507956fa3da, one: 0x58f2215c063bd551, two: 0x06448dc341067c89, few: 0x4efc9813e93f0fe4, many: 0x6a85d9814ef2816a, other: 0xdd9887f9f807defb), [p1]) }
        static var chatContentsFirstName: String { Localization.translate(key: "AIAssistant.ChatContents.FirstName", hash: 0xed25b1227b652fd3) }
        static var chatContentsForward: String { Localization.translate(key: "AIAssistant.ChatContents.Forward", hash: 0xba5b1a8e35425682) }
        static var chatContentsHelp: String { Localization.translate(key: "AIAssistant.ChatContents.Help", hash: 0x0b6116a069d152e6) }
        static var chatContentsHelpCommand: String { Localization.translate(key: "AIAssistant.ChatContents.HelpCommand", hash: 0x67f0d4788b76a1ad) }
        static var chatContentsInChat: String { Localization.translate(key: "AIAssistant.ChatContents.InChat", hash: 0x2e4147788f536591) }
        static var chatContentsLastName: String { Localization.translate(key: "AIAssistant.ChatContents.LastName", hash: 0xcad0968bea6460cc) }
        static var chatContentsLiveTranscript: String { Localization.translate(key: "AIAssistant.ChatContents.LiveTranscript", hash: 0x354933022478fc10) }
        static var chatContentsLocation: String { Localization.translate(key: "AIAssistant.ChatContents.Location", hash: 0x0a3d86ffa51e06be) }
        static func chatContentsMoreReplies(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.ChatContents.MoreReplies_other", pluralHashes: .init(zeroHolder: 0x04e8d59c4c36cd95, zero: 0x8b874347363fcdfd, one: 0x125bc17c799b23ca, two: 0x41ead179e1d6155a, few: 0x75ed3fb2ac5e8c27, many: 0x0dc6ab845ddc24fe, other: 0x8454abe025d0ee3d), [p1]) }
        static var chatContentsMultiReply: String { Localization.translate(key: "AIAssistant.ChatContents.MultiReply", hash: 0x1e718bd481c617c5) }
        static var chatContentsNewCommand: String { Localization.translate(key: "AIAssistant.ChatContents.NewCommand", hash: 0x96b676649d842bbf) }
        static var chatContentsNewConversation: String { Localization.translate(key: "AIAssistant.ChatContents.NewConversation", hash: 0xa79ee366fa94ff50) }
        static var chatContentsNotEnoughToCompact: String { Localization.translate(key: "AIAssistant.ChatContents.NotEnoughToCompact", hash: 0x1b3855671747d11b) }
        static var chatContentsNotSent: String { Localization.translate(key: "AIAssistant.ChatContents.NotSent", hash: 0x1234cd3c1ee2122e) }
        static var chatContentsOpenDictator: String { Localization.translate(key: "AIAssistant.ChatContents.OpenDictator", hash: 0xcdee3701269da475) }
        static var chatContentsOpenInChat: String { Localization.translate(key: "AIAssistant.ChatContents.OpenInChat", hash: 0x1d697d0e54f67f91) }
        static var chatContentsOpening: String { Localization.translate(key: "AIAssistant.ChatContents.Opening", hash: 0x1003703b4420e125) }
        static var chatContentsPausedPrefix: String { Localization.translate(key: "AIAssistant.ChatContents.PausedPrefix", hash: 0x94a2acc6e1955fb7) }
        static var chatContentsPlan: String { Localization.translate(key: "AIAssistant.ChatContents.Plan", hash: 0xc180c687c7d8d66c) }
        static var chatContentsPlanCommand: String { Localization.translate(key: "AIAssistant.ChatContents.PlanCommand", hash: 0xe4bd55a45ef974c5) }
        static var chatContentsQueued: String { Localization.translate(key: "AIAssistant.ChatContents.Queued", hash: 0xabcea38b23b5fc36) }
        static var chatContentsRecover: String { Localization.translate(key: "AIAssistant.ChatContents.Recover", hash: 0x16713f255621f729) }
        static func chatContentsRecoverRequestInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.RecoverRequestInfo", hash: 0x91bfd131f0fd8677, [p1]) }
        static var chatContentsRecoverRequestTitle: String { Localization.translate(key: "AIAssistant.ChatContents.RecoverRequestTitle", hash: 0x91006eeb5fbb7bd2) }
        static var chatContentsRemove: String { Localization.translate(key: "AIAssistant.ChatContents.Remove", hash: 0x9dacb37f1c071e1e) }
        static func chatContentsRemoveAgentInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.RemoveAgentInfo", hash: 0x14c6fa3834988d07, [p1, p2]) }
        static func chatContentsRemoveAgentTitle(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.RemoveAgentTitle", hash: 0x949427d916798489, [p1]) }
        static var chatContentsRequestKept: String { Localization.translate(key: "AIAssistant.ChatContents.RequestKept", hash: 0x4c84c87f222c7c6e) }
        static var chatContentsRetry: String { Localization.translate(key: "AIAssistant.ChatContents.Retry", hash: 0x48f22852736c6c29) }
        static var chatContentsRetryCommand: String { Localization.translate(key: "AIAssistant.ChatContents.RetryCommand", hash: 0x0bc980fb91bdc53e) }
        static var chatContentsRetryNow: String { Localization.translate(key: "AIAssistant.ChatContents.RetryNow", hash: 0xbf4352e900832984) }
        static var chatContentsRetrying: String { Localization.translate(key: "AIAssistant.ChatContents.Retrying", hash: 0x0908bba6d762831f) }
        static var chatContentsRunPlan: String { Localization.translate(key: "AIAssistant.ChatContents.RunPlan", hash: 0x5f457a0ddc62eb70) }
        static var chatContentsRunPlanPrefix: String { Localization.translate(key: "AIAssistant.ChatContents.RunPlanPrefix", hash: 0x0e94065977576862) }
        static var chatContentsScheduled: String { Localization.translate(key: "AIAssistant.ChatContents.Scheduled", hash: 0xbf3cac1fc6d8aaa8) }
        static func chatContentsSelectedMessages(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.ChatContents.SelectedMessages_other", pluralHashes: .init(zeroHolder: 0x5266afa4ed1881bf, zero: 0x929e004905697321, one: 0x3e3eca06fffafd4f, two: 0x8696d11a029153de, few: 0x632268f50c455caa, many: 0xe4a8311652140941, other: 0x27ee4269853bdeb6), [p1]) }
        static var chatContentsSelectedWindow: String { Localization.translate(key: "AIAssistant.ChatContents.SelectedWindow", hash: 0x3b32cf42539cd518) }
        static var chatContentsSend: String { Localization.translate(key: "AIAssistant.ChatContents.Send", hash: 0x8e4edba1665765f6) }
        static func chatContentsSendNowTo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.SendNowTo", hash: 0xb51aaaed55ab4bc9, [p1]) }
        static var chatContentsSending: String { Localization.translate(key: "AIAssistant.ChatContents.Sending", hash: 0x85ac1563afbef0a2) }
        static var chatContentsSent: String { Localization.translate(key: "AIAssistant.ChatContents.Sent", hash: 0x211bab141add3033) }
        static var chatContentsStop: String { Localization.translate(key: "AIAssistant.ChatContents.Stop", hash: 0xad5af985214f0238) }
        static func chatContentsStopAgent(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.StopAgent", hash: 0xedc1497f1aaa56dd, [p1]) }
        static var chatContentsStopLoop: String { Localization.translate(key: "AIAssistant.ChatContents.StopLoop", hash: 0xa158543270317153) }
        static var chatContentsTemporaryChat: String { Localization.translate(key: "AIAssistant.ChatContents.TemporaryChat", hash: 0x1234ac26b635e8ff) }
        static var chatContentsTemporaryChatInfo: String { Localization.translate(key: "AIAssistant.ChatContents.TemporaryChatInfo", hash: 0xf69ad07ec3593591) }
        static var chatContentsTemporaryStatus: String { Localization.translate(key: "AIAssistant.ChatContents.TemporaryStatus", hash: 0xa5f97b5a3e4bd19f) }
        static var chatContentsThinking: String { Localization.translate(key: "AIAssistant.ChatContents.Thinking", hash: 0x6e15bd028587a202) }
        static var chatContentsThinkingWordBrewingIdeas: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordBrewingIdeas", hash: 0xb6654d7bd7485f0d) }
        static var chatContentsThinkingWordCogitating: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordCogitating", hash: 0xf3c179c19a97027f) }
        static var chatContentsThinkingWordConjuring: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordConjuring", hash: 0x011d05e3129d381a) }
        static var chatContentsThinkingWordConnectingTheDots: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordConnectingTheDots", hash: 0x2005a3ab28b1f27b) }
        static var chatContentsThinkingWordContemplating: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordContemplating", hash: 0xbaa26d2ef173f360) }
        static var chatContentsThinkingWordCrunching: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordCrunching", hash: 0xbd824be4a29df2f4) }
        static var chatContentsThinkingWordDeliberating: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordDeliberating", hash: 0xdd53eccc54c3c245) }
        static var chatContentsThinkingWordDistilling: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordDistilling", hash: 0xa23f1d625ec95d90) }
        static var chatContentsThinkingWordMullingItOver: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordMullingItOver", hash: 0xd4d10adfcb040531) }
        static var chatContentsThinkingWordMusing: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordMusing", hash: 0xb1e99cb1ad40a790) }
        static var chatContentsThinkingWordNoodling: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordNoodling", hash: 0x256a3d1a5cf1de3a) }
        static var chatContentsThinkingWordPercolating: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordPercolating", hash: 0xa2a48721d5a39a30) }
        static var chatContentsThinkingWordPiecingItTogether: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordPiecingItTogether", hash: 0x3396b377406e5b23) }
        static var chatContentsThinkingWordPondering: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordPondering", hash: 0xa5dea4e6588eafef) }
        static var chatContentsThinkingWordRuminating: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordRuminating", hash: 0x2c3756c905808deb) }
        static var chatContentsThinkingWordSpelunking: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordSpelunking", hash: 0xc6d8ba37f3810f5d) }
        static var chatContentsThinkingWordSynthesizing: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordSynthesizing", hash: 0xf1f909f0bf5c07d9) }
        static var chatContentsThinkingWordThinking: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordThinking", hash: 0x98bda14f0875f0dc) }
        static var chatContentsThinkingWordUntangling: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordUntangling", hash: 0x23a498747663a7bd) }
        static var chatContentsThinkingWordWeavingThoughts: String { Localization.translate(key: "AIAssistant.ChatContents.ThinkingWordWeavingThoughts", hash: 0x818641c5550491be) }
        static var chatContentsThisChat: String { Localization.translate(key: "AIAssistant.ChatContents.ThisChat", hash: 0x05d053543647699b) }
        static var chatContentsTitle: String { Localization.translate(key: "AIAssistant.ChatContents.Title", hash: 0x5d8f84f4354d33da) }
        static func chatContentsToChat(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ChatContents.ToChat", hash: 0xdd57a0ab985287ff, [p1]) }
        static func chatContentsTurnProgress(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "AIAssistant.ChatContents.TurnProgress_other", pluralHashes: .init(zeroHolder: 0x1c5e799ca68cef39, zero: 0xd5d86fc5601a1751, one: 0xa1cfe40f6bf12182, two: 0x1e843889735abd25, few: 0xe810597b5f94b9ef, many: 0xefbe80b622d68db7, other: 0x12162152e1ef7956), [p1, p2]) }
        static var chatContentsTyping: String { Localization.translate(key: "AIAssistant.ChatContents.Typing", hash: 0x625534232bb5f588) }
        static var chatContentsUnsupportedAttachment: String { Localization.translate(key: "AIAssistant.ChatContents.UnsupportedAttachment", hash: 0x6db730ba70c93a40) }
        static var chatContentsVoiceUnreadable: String { Localization.translate(key: "AIAssistant.ChatContents.VoiceUnreadable", hash: 0x9f7ff13e2a5f3b07) }
        static var chatContentsWaitToCompact: String { Localization.translate(key: "AIAssistant.ChatContents.WaitToCompact", hash: 0x35117aedf48a9406) }
        static var chatContentsWelcome: String { Localization.translate(key: "AIAssistant.ChatContents.Welcome", hash: 0xf2d4aadd83c000cd) }
        static var chatContentsYou: String { Localization.translate(key: "AIAssistant.ChatContents.You", hash: 0xc2b462a3bbffeec8) }
        static var chatListAIAssistant: String { Localization.translate(key: "AIAssistant.ChatList.AIAssistant", hash: 0x12c66d4c503c9578) }
        static var chatListAIChat: String { Localization.translate(key: "AIAssistant.ChatList.AIChat", hash: 0xbcc58387cca7ade2) }
        static var chatListAgent: String { Localization.translate(key: "AIAssistant.ChatList.Agent", hash: 0x73c3a68a8c38a5a0) }
        static var chatListAgentGroup: String { Localization.translate(key: "AIAssistant.ChatList.AgentGroup", hash: 0xeff52b1be8a4ecb5) }
        static var chatsAIAssistant: String { Localization.translate(key: "AIAssistant.Chats.AIAssistant", hash: 0x287ca4dfb6503792) }
        static var chatsAgent: String { Localization.translate(key: "AIAssistant.Chats.Agent", hash: 0x4656679c4407ef90) }
        static var chatsChatLimitReached: String { Localization.translate(key: "AIAssistant.Chats.ChatLimitReached", hash: 0x360f1e0e01371587) }
        static var chatsClear: String { Localization.translate(key: "AIAssistant.Chats.Clear", hash: 0x21f9d82b302f3738) }
        static var chatsClearChat: String { Localization.translate(key: "AIAssistant.Chats.ClearChat", hash: 0xa45ffdfe6cbf71dc) }
        static var chatsClearChatConfirmation: String { Localization.translate(key: "AIAssistant.Chats.ClearChatConfirmation", hash: 0x8204ab3c7f85f14d) }
        static var chatsHistoryUnavailable: String { Localization.translate(key: "AIAssistant.Chats.HistoryUnavailable", hash: 0x44d6fc2f6ed12aaa) }
        static var chatsNewChat: String { Localization.translate(key: "AIAssistant.Chats.NewChat", hash: 0x85695a9fed6da991) }
        static var chatsNewMessage: String { Localization.translate(key: "AIAssistant.Chats.NewMessage", hash: 0x5672094a9b9b60ad) }
        static var chatsNewTemporaryChat: String { Localization.translate(key: "AIAssistant.Chats.NewTemporaryChat", hash: 0xe6f4407bbcbb29ac) }
        static var chatsRecentChats: String { Localization.translate(key: "AIAssistant.Chats.RecentChats", hash: 0x8b63e036cc490e6c) }
        static var chatsRecoverSavedRequest: String { Localization.translate(key: "AIAssistant.Chats.RecoverSavedRequest", hash: 0xb049f8173a24298f) }
        static func chatsSwitchTo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Chats.SwitchTo", hash: 0x9eb958be30d74bb4, [p1]) }
        static var compactWidgetCompactingConversation: String { Localization.translate(key: "AIAssistant.CompactWidget.CompactingConversation", hash: 0xe0f5253f3a98a090) }
        static var compactWidgetCompactionFailed: String { Localization.translate(key: "AIAssistant.CompactWidget.CompactionFailed", hash: 0x1626f26d68c480cb) }
        static var compactWidgetConversationCompacted: String { Localization.translate(key: "AIAssistant.CompactWidget.ConversationCompacted", hash: 0x21f11cb564433cab) }
        static func designCardText(_ p1: String) -> String { Localization.translate(key: "AIAssistant.DesignCard.Text", hash: 0x4d8fb64e34b43313, [p1]) }
        static var liveTranscriptCallEnded: String { Localization.translate(key: "AIAssistant.LiveTranscript.CallEnded", hash: 0x452db151d9e5bc29) }
        static func liveTranscriptCallWith(_ p1: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.CallWith", hash: 0xb46bb2b9fa346713, [p1]) }
        static var liveTranscriptDetachTranscript: String { Localization.translate(key: "AIAssistant.LiveTranscript.DetachTranscript", hash: 0x15e3899e1a0285bd) }
        static func liveTranscriptEndedCallContext(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.EndedCallContext", hash: 0x51bb83bf889e0938, [p1, p2]) }
        static func liveTranscriptListeningFailed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.ListeningFailed", hash: 0xbb561aec7548a0a0, [p1, p2]) }
        static func liveTranscriptLiveCallContext(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.LiveCallContext", hash: 0x21ef2aca00462322, [p1, p2]) }
        static var liveTranscriptNothingSaidYet: String { Localization.translate(key: "AIAssistant.LiveTranscript.NothingSaidYet", hash: 0x7e445318948e8c87) }
        static var liveTranscriptNothingWasSaid: String { Localization.translate(key: "AIAssistant.LiveTranscript.NothingWasSaid", hash: 0xd977a69d62253a19) }
        static func liveTranscriptSkippedSeconds(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.SkippedSeconds_other", pluralHashes: .init(zeroHolder: 0x5a6e6a8b9b727001, zero: 0x9c4c3893e8ceab1b, one: 0xc8a28d928356c363, two: 0xd5f976aa3f6b6c3f, few: 0x2b8d8302e5a54fce, many: 0x6717721bde3020f4, other: 0xa165b8a7d5b28af2), [p1]) }
        static var liveTranscriptSomeone: String { Localization.translate(key: "AIAssistant.LiveTranscript.Someone", hash: 0xfc9f2012eeab4191) }
        static var liveTranscriptStopTheLiveTranscript: String { Localization.translate(key: "AIAssistant.LiveTranscript.StopTheLiveTranscript", hash: 0xf543bb5d7a13aadb) }
        static var liveTranscriptStoppedTheLiveTranscript: String { Localization.translate(key: "AIAssistant.LiveTranscript.StoppedTheLiveTranscript", hash: 0x6e0931f77057e33f) }
        static func liveTranscriptTranscribeIn(_ p1: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.TranscribeIn", hash: 0x15b9c169526677eb, [p1]) }
        static func liveTranscriptTranscribingInFromNowOn(_ p1: String) -> String { Localization.translate(key: "AIAssistant.LiveTranscript.TranscribingInFromNowOn", hash: 0x8895373beb07fa49, [p1]) }
        static var liveTranscriptTranscriptDetached: String { Localization.translate(key: "AIAssistant.LiveTranscript.TranscriptDetached", hash: 0x4dd0e08f46d14dff) }
        static var liveTranscriptUnsupportedMacOS: String { Localization.translate(key: "AIAssistant.LiveTranscript.UnsupportedMacOS", hash: 0xb0713b021abf4a09) }
        static var liveTranscriptYou: String { Localization.translate(key: "AIAssistant.LiveTranscript.You", hash: 0x7ce42094652a525d) }
        static var lockdownChipTitle: String { Localization.translate(key: "AIAssistant.Lockdown.ChipTitle", hash: 0x9b45387b8c69dad4) }
        static var lockdownExplanationTitle: String { Localization.translate(key: "AIAssistant.Lockdown.ExplanationTitle", hash: 0x27db04cee318ceb8) }
        static func lockdownImageFrom(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Lockdown.ImageFrom", hash: 0xa66aabe9332330f2, [p1]) }
        static func lockdownImageWithAltFrom(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.Lockdown.ImageWithAltFrom", hash: 0x90028ae708b77b94, [p1, p2]) }
        static var lockdownOpenSettingsTitle: String { Localization.translate(key: "AIAssistant.Lockdown.OpenSettingsTitle", hash: 0x51296c5fe64fdd46) }
        static var lockdownWidgetNote: String { Localization.translate(key: "AIAssistant.Lockdown.WidgetNote", hash: 0xd0b088132ec0aac5) }
        static var planWidgetApproved: String { Localization.translate(key: "AIAssistant.PlanWidget.Approved", hash: 0x35e88f903696c746) }
        static var planWidgetNothingChangesUntilYouRunIt: String { Localization.translate(key: "AIAssistant.PlanWidget.NothingChangesUntilYouRunIt", hash: 0x08bf64da42a94766) }
        static func planWidgetSteps(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.PlanWidget.Steps_other", pluralHashes: .init(zeroHolder: 0xf602962aaf9fae28, zero: 0x3c5e983bff79baf3, one: 0x21ee9412ac84a836, two: 0x60b0aa2deeb58867, few: 0x46e46360d40096bd, many: 0x8b18238ef8edc6e1, other: 0x8fdaff0f5016bc66), [p1]) }
        static var settingsControllerDictatorNotInstalled: String { Localization.translate(key: "AIAssistant.SettingsController.DictatorNotInstalled", hash: 0xe1818a017392f7d5) }
        static var setupStageOpenDictator: String { Localization.translate(key: "AIAssistant.SetupStage.OpenDictator", hash: 0x8d538508fd8d2c55) }
        static func shortcutsCannotRun(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.CannotRun", hash: 0x744bd67a04f1f8d4, [p1, p2, p3]) }
        static var shortcutsContinue: String { Localization.translate(key: "AIAssistant.Shortcuts.Continue", hash: 0xb7ab4a02306268a8) }
        static var shortcutsConversationRequired: String { Localization.translate(key: "AIAssistant.Shortcuts.ConversationRequired", hash: 0xf5d0a7bfc29ed71d) }
        static var shortcutsDelete: String { Localization.translate(key: "AIAssistant.Shortcuts.Delete", hash: 0x5438ce60dd0de090) }
        static func shortcutsDeleteShortcut(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.DeleteShortcut", hash: 0xe1fd2cd6162d18dd, [p1]) }
        static var shortcutsDone: String { Localization.translate(key: "AIAssistant.Shortcuts.Done", hash: 0xbad276099b7412b6) }
        static var shortcutsHideShortcuts: String { Localization.translate(key: "AIAssistant.Shortcuts.HideShortcuts", hash: 0xcef32090daaf410a) }
        static var shortcutsNewShortcut: String { Localization.translate(key: "AIAssistant.Shortcuts.NewShortcut", hash: 0x3a9825c697db8714) }
        static func shortcutsReviewHeader(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ReviewHeader", hash: 0x6ed4a00e1a4c7e80, [p1]) }
        static func shortcutsReviewInformation(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ReviewInformation", hash: 0x75ebeda2e0658795, [p1]) }
        static var shortcutsShortcutLibrary: String { Localization.translate(key: "AIAssistant.Shortcuts.ShortcutLibrary", hash: 0x093e0d2369d42ad8) }
        static func shortcutsShortcutNotFound(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ShortcutNotFound", hash: 0xa00748c154835ad1, [p1]) }
        static var shortcutsShowShortcuts: String { Localization.translate(key: "AIAssistant.Shortcuts.ShowShortcuts", hash: 0xb16a0582e35dd7f4) }
        static func shortcutsStoppedAtStep(_ p1: String, _ p2: String, _ p3: Int, _ p4: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.StoppedAtStep_other", pluralHashes: .init(zeroHolder: 0x3cdaedfa5a2e353d, zero: 0xcac9c6d2ea85e350, one: 0x060c1218858af81a, two: 0x2c49ac39660a866a, few: 0x345ebe92fdb14ee5, many: 0x3cbfc92e4940a225, other: 0xbb4969a0ca98e069), [p1, p2, p3, p4]) }
        static var statusWidgetAgentAway: String { Localization.translate(key: "AIAssistant.StatusWidget.AgentAway", hash: 0xc9305fc46ee51a5c) }
        static var statusWidgetAgentBack: String { Localization.translate(key: "AIAssistant.StatusWidget.AgentBack", hash: 0x86d4ddf47c353fde) }
        static var statusWidgetAnswered: String { Localization.translate(key: "AIAssistant.StatusWidget.Answered", hash: 0xe397ef54ba5ade83) }
        static var statusWidgetAnsweredInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.AnsweredInfo", hash: 0x87a88318775b58dd) }
        static var statusWidgetAnsweringInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.AnsweringInfo", hash: 0x3b15a020e27dfcd5) }
        static var statusWidgetAnsweringNow: String { Localization.translate(key: "AIAssistant.StatusWidget.AnsweringNow", hash: 0x0ef0cf3a8d153e49) }
        static var statusWidgetCheckingAgent: String { Localization.translate(key: "AIAssistant.StatusWidget.CheckingAgent", hash: 0x0bf11815a4c9d798) }
        static var statusWidgetCheckingAgentInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.CheckingAgentInfo", hash: 0x1604c4e8c04655ff) }
        static var statusWidgetConnecting: String { Localization.translate(key: "AIAssistant.StatusWidget.Connecting", hash: 0x8e5ddd5646ad49cc) }
        static var statusWidgetDictatorNotRunning: String { Localization.translate(key: "AIAssistant.StatusWidget.DictatorNotRunning", hash: 0x6d337469a8eac76e) }
        static var statusWidgetDictatorWasNotRunning: String { Localization.translate(key: "AIAssistant.StatusWidget.DictatorWasNotRunning", hash: 0x72518c0a2886a596) }
        static var statusWidgetMessageNotSentInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.MessageNotSentInfo", hash: 0x2253e5cd7c696563) }
        static var statusWidgetMessageSaved: String { Localization.translate(key: "AIAssistant.StatusWidget.MessageSaved", hash: 0x21d40daf705580d6) }
        static var statusWidgetMessageSavedInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.MessageSavedInfo", hash: 0xb7fd3d3f7dd0bb7b) }
        static var statusWidgetNotSent: String { Localization.translate(key: "AIAssistant.StatusWidget.NotSent", hash: 0x15d287bcfbed5e8e) }
        static var statusWidgetOpenDictatorInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.OpenDictatorInfo", hash: 0x45101f808beb7c2f) }
        static var statusWidgetOpeningDictator: String { Localization.translate(key: "AIAssistant.StatusWidget.OpeningDictator", hash: 0x5cacac4f4dc383bb) }
        static var statusWidgetSendingAgain: String { Localization.translate(key: "AIAssistant.StatusWidget.SendingAgain", hash: 0xc19df669d661c537) }
        static var statusWidgetTryingAgainInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.TryingAgainInfo", hash: 0x0bb1a5a13a2151f3) }
        static var statusWidgetWaitingForModel: String { Localization.translate(key: "AIAssistant.StatusWidget.WaitingForModel", hash: 0xd9dc2ebd7bb6823b) }
        static var statusWidgetWaitingToConnect: String { Localization.translate(key: "AIAssistant.StatusWidget.WaitingToConnect", hash: 0x9fa4a0e08ae3fc0b) }
        static var statusWidgetWaitingToConnectInfo: String { Localization.translate(key: "AIAssistant.StatusWidget.WaitingToConnectInfo", hash: 0x601d097351c31570) }
    }

    enum aiConversation {
        static var profileControllerNewProjectTitle: String { Localization.translate(key: "AIConversation.ProfileController.NewProjectTitle", hash: 0x6582de44836f754f) }
        static var profileControllerRenameChat: String { Localization.translate(key: "AIConversation.ProfileController.RenameChat", hash: 0x3e358df59fe1b29b) }
        static var profileControllerRenameGroup: String { Localization.translate(key: "AIConversation.ProfileController.RenameGroup", hash: 0x8b38d308b76c09b0) }
    }

    enum aiFloating {
        static var assistantChat: String { Localization.translate(key: "AIFloating.Assistant.Chat", hash: 0x425647ed69cb33f2) }
        static func assistantDetachFrom(_ p1: String) -> String { Localization.translate(key: "AIFloating.Assistant.DetachFrom", hash: 0x8bcd8b613a0c9e28, [p1]) }
        static func assistantDetachedFrom(_ p1: String) -> String { Localization.translate(key: "AIFloating.Assistant.DetachedFrom", hash: 0x41d83949db9b1915, [p1]) }
        static var assistantMacApp: String { Localization.translate(key: "AIFloating.Assistant.MacApp", hash: 0x4a5d4470798a916e) }
        static var assistantStopWorkingWithApp: String { Localization.translate(key: "AIFloating.Assistant.StopWorkingWithApp", hash: 0x0ce2418a1625be75) }
    }

    enum aiRoutine {
        static var editorControllerAfterYouSendAMessage: String { Localization.translate(key: "AIRoutine.EditorController.AfterYouSendAMessage", hash: 0x4f28da712122f309) }
        static var editorControllerBeforeYouEditAMessage: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouEditAMessage", hash: 0x4ec0235a2eb6f516) }
        static var editorControllerBeforeYouPostAStory: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouPostAStory", hash: 0x5b18c6772938f86d) }
        static var editorControllerBeforeYouSendACaption: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendACaption", hash: 0xc5e2fd480bb5beea) }
        static var editorControllerBeforeYouSendAMessage: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendAMessage", hash: 0x0a765e198cd56f2b) }
        static var editorControllerBeforeYouSendAPoll: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendAPoll", hash: 0xdbaf99278338823c) }
        static func editorControllerChatCount(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.ChatCount_other", pluralHashes: .init(zeroHolder: 0x1375be3e26ab0350, zero: 0x021a7d3244a6ac34, one: 0xdff50989e3b523a5, two: 0x5a3f1603834dd405, few: 0x811c3e1ee98f62a1, many: 0xc5ef5aaa9f45e766, other: 0x7f122b76eb90b51a), [p1]) }
        static func editorControllerInChat(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.InChat", hash: 0xa224b4c9c6bf616a, [p1]) }
        static var editorControllerInPrivateChat: String { Localization.translate(key: "AIRoutine.EditorController.InPrivateChat", hash: 0x3501e1d98677f89b) }
        static var editorControllerRoutine: String { Localization.translate(key: "AIRoutine.EditorController.Routine", hash: 0x2ed97672f025ba39) }
        static func editorControllerSingleChat(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.SingleChat_other", pluralHashes: .init(zeroHolder: 0xfcad94fb3b5ff6be, zero: 0x6d9090295a325933, one: 0x95e9eea57ac0f848, two: 0x2c15dda3b9077fc7, few: 0xb8b99e06bc59ee84, many: 0x21a48369985e93fe, other: 0x100e2fbf8bd1c24a), [p1]) }
        static func editorControllerWatch(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.Watch", hash: 0x6dfe393a272b1406, [p1]) }
        static var editorControllerWhenACallEnds: String { Localization.translate(key: "AIRoutine.EditorController.WhenACallEnds", hash: 0xfb48ce0a682f24b4) }
        static var editorControllerWhenADownloadFinishes: String { Localization.translate(key: "AIRoutine.EditorController.WhenADownloadFinishes", hash: 0x42d7a816437c6372) }
        static var editorControllerWhenAMessageArrives: String { Localization.translate(key: "AIRoutine.EditorController.WhenAMessageArrives", hash: 0x1759d44a101247f2) }
        static var editorControllerWhenAVoiceMessageArrives: String { Localization.translate(key: "AIRoutine.EditorController.WhenAVoiceMessageArrives", hash: 0x79beea0ad5e8864f) }
        static func editorControllerWhenSomeoneJoins(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.WhenSomeoneJoins", hash: 0x7fada79afc461782, [p1]) }
        static var editorControllerWhenSomeoneJoinsAGroup: String { Localization.translate(key: "AIRoutine.EditorController.WhenSomeoneJoinsAGroup", hash: 0x90169438a42c615d) }
        static var editorControllerWhenSomeoneMentionsYou: String { Localization.translate(key: "AIRoutine.EditorController.WhenSomeoneMentionsYou", hash: 0xbf4d1a4bc113f796) }
        static var editorControllerWhenSomeoneReactsToYourMessage: String { Localization.translate(key: "AIRoutine.EditorController.WhenSomeoneReactsToYourMessage", hash: 0xf6b2e172b66c88bd) }
        static func editorControllerWhenYouOpen(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.WhenYouOpen", hash: 0x512ed556ad254a5b, [p1]) }
        static var editorControllerWhenYouOpenAChat: String { Localization.translate(key: "AIRoutine.EditorController.WhenYouOpenAChat", hash: 0x800719eca17c9bc5) }
        static var editorControllerWhenYouOpenALink: String { Localization.translate(key: "AIRoutine.EditorController.WhenYouOpenALink", hash: 0xdc8d6b81fab6720d) }
        static var editorControllerWhenYouPostAStory: String { Localization.translate(key: "AIRoutine.EditorController.WhenYouPostAStory", hash: 0x97f0797f0eadd9c3) }
        static var editorControllerWhenYouReceiveAGift: String { Localization.translate(key: "AIRoutine.EditorController.WhenYouReceiveAGift", hash: 0x615900f7e50f3ca2) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum chat {
        static var transcriptionListening: String { Localization.translate(key: "Chat.Transcription.Listening", hash: 0xd1175754c188005f) }
    }

    enum lockdown {
        static var assistantReadOnlyInfo: String { Localization.translate(key: "Lockdown.Assistant.ReadOnlyInfo", hash: 0xeeddcd5e88faa8f2) }
        static var blockedAssistant: String { Localization.translate(key: "Lockdown.Blocked.Assistant", hash: 0xa284c7dd4d3ffb22) }
    }

    enum voiceOver {
        static var aiAssistantStartNewChat: String { Localization.translate(key: "VoiceOver.AIAssistant.StartNewChat", hash: 0x936386bcabe438b0) }
    }
}
