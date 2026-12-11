import Foundation
import Localization

enum L {
    enum aiAgent {
        static var editControllerAvatar: String { Localization.translate(key: "AIAgent.EditController.Avatar", hash: 0x2ee1a0ac9e2325e7) }
        static func editControllerColor(_ p1: Int) -> String { Localization.translate(key: "AIAgent.EditController.Color", hash: 0xb334ac3ccd249f1f, [p1]) }
        static var editControllerInstructionsHeader: String { Localization.translate(key: "AIAgent.EditController.InstructionsHeader", hash: 0x69c20046df6c1297) }
        static var editControllerInstructionsPlaceholder: String { Localization.translate(key: "AIAgent.EditController.InstructionsPlaceholder", hash: 0x71d7ccd2e0b51825) }
        static var editControllerName: String { Localization.translate(key: "AIAgent.EditController.Name", hash: 0x9e5d04c2e8e5606c) }
        static var editControllerNamePlaceholder: String { Localization.translate(key: "AIAgent.EditController.NamePlaceholder", hash: 0xd17de39665884f51) }
        static var editControllerSave: String { Localization.translate(key: "AIAgent.EditController.Save", hash: 0x502b52d33f81d82a) }
        static var editControllerSaving: String { Localization.translate(key: "AIAgent.EditController.Saving", hash: 0x7d877ab5b298a2de) }
        static func editControllerShape(_ p1: Int) -> String { Localization.translate(key: "AIAgent.EditController.Shape", hash: 0xaca3032e1a1581ea, [p1]) }
        static var editControllerTitle: String { Localization.translate(key: "AIAgent.EditController.Title", hash: 0xb4550ad0c44ae32c) }
        static var profileControllerAccess: String { Localization.translate(key: "AIAgent.ProfileController.Access", hash: 0x207c1d6be6e9f938) }
        static var profileControllerAddRoutine: String { Localization.translate(key: "AIAgent.ProfileController.AddRoutine", hash: 0x27cdc324b317d123) }
        static var profileControllerAgentAccess: String { Localization.translate(key: "AIAgent.ProfileController.AgentAccess", hash: 0xb31c2221a9540424) }
        static var profileControllerAnd: String { Localization.translate(key: "AIAgent.ProfileController.And", hash: 0xb5614c256491d0ee) }
        static var profileControllerDailyScheduleDraft: String { Localization.translate(key: "AIAgent.ProfileController.DailyScheduleDraft", hash: 0x814807bfb9272864) }
        static var profileControllerDelete: String { Localization.translate(key: "AIAgent.ProfileController.Delete", hash: 0x26caa0402c8b13e0) }
        static var profileControllerDeleteAgent: String { Localization.translate(key: "AIAgent.ProfileController.DeleteAgent", hash: 0xd129213261de7f45) }
        static var profileControllerDeleteHook: String { Localization.translate(key: "AIAgent.ProfileController.DeleteHook", hash: 0x6fa3f1669805f679) }
        static var profileControllerDeleteRoutine: String { Localization.translate(key: "AIAgent.ProfileController.DeleteRoutine", hash: 0x6bcec419f73456b4) }
        static var profileControllerEdit: String { Localization.translate(key: "AIAgent.ProfileController.Edit", hash: 0x68b4af965e3c3a7d) }
        static func profileControllerEmptyGroupsDeleted(_ p1: Int) -> String { Localization.translate(key: "AIAgent.ProfileController.EmptyGroupsDeleted_other", pluralHashes: .init(zeroHolder: 0x8fd05397ef36ec9a, zero: 0x7085e206e5f7ba73, one: 0xdddea8abb9547e26, two: 0x5241d9a30ee44f2b, few: 0xbbf8ab4b8a3f24c6, many: 0xb6f20aa272075d1f, other: 0x161a8090bd6452a9), [p1]) }
        static var profileControllerGroups: String { Localization.translate(key: "AIAgent.ProfileController.Groups", hash: 0xe1ffc5522c9457da) }
        static var profileControllerHideFromChatList: String { Localization.translate(key: "AIAgent.ProfileController.HideFromChatList", hash: 0x375fbb090a5417ae) }
        static var profileControllerInstructions: String { Localization.translate(key: "AIAgent.ProfileController.Instructions", hash: 0x2c7f91b893bcc693) }
        static var profileControllerInstructionsHeader: String { Localization.translate(key: "AIAgent.ProfileController.InstructionsHeader", hash: 0xad7e57934cfc3461) }
        static var profileControllerInstructionsPlaceholder: String { Localization.translate(key: "AIAgent.ProfileController.InstructionsPlaceholder", hash: 0xab47bae04c110ee1) }
        static func profileControllerLeadMembers(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.LeadMembers", hash: 0x19bd1f040efda428, [p1]) }
        static func profileControllerLeaveGroup(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.LeaveGroup", hash: 0x0b7ccdf5b255e025, [p1]) }
        static func profileControllerLeaveGroups(_ p1: Int) -> String { Localization.translate(key: "AIAgent.ProfileController.LeaveGroups_other", pluralHashes: .init(zeroHolder: 0xc208821bb6e31495, zero: 0x38a93c352c70d056, one: 0xee7ce178ece220ec, two: 0xfb67ca1e19e15e34, few: 0x570f919345621031, many: 0x9d3febd9f6f69470, other: 0xe8f95969a74f5f74), [p1]) }
        static func profileControllerMembers(_ p1: Int) -> String { Localization.translate(key: "AIAgent.ProfileController.Members_other", pluralHashes: .init(zeroHolder: 0xec5c9c1ca9cfaa35, zero: 0x8223c3645daae617, one: 0x909a213c56563138, two: 0x6cf48163babc38f6, few: 0x79347137d26fa837, many: 0x3cbcc42aa92b723c, other: 0xca0365d7feb1772a), [p1]) }
        static var profileControllerMessage: String { Localization.translate(key: "AIAgent.ProfileController.Message", hash: 0x671ecc630a393356) }
        static var profileControllerMore: String { Localization.translate(key: "AIAgent.ProfileController.More", hash: 0x3178cfde2b165a1f) }
        static func profileControllerNoRoutines(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.NoRoutines", hash: 0x3b37e94df4494e0e, [p1]) }
        static var profileControllerNotSet: String { Localization.translate(key: "AIAgent.ProfileController.NotSet", hash: 0xaf22b4d15e9c2d5c) }
        static func profileControllerRemovalConfirmation(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.RemovalConfirmation", hash: 0xfec0f7380b26fe75, [p1]) }
        static func profileControllerRemovedHooks(_ p1: Int) -> String { Localization.translate(key: "AIAgent.ProfileController.RemovedHooks_other", pluralHashes: .init(zeroHolder: 0xb62c1cfadb3c8026, zero: 0x888af1d6370e8a50, one: 0x9389ced928220585, two: 0x424516598e84a4ab, few: 0xde1d906f2a987367, many: 0x9ecd5f9b4aa6f9ec, other: 0xefbeeaff7d227c7e), [p1]) }
        static func profileControllerRemovedItems(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.RemovedItems", hash: 0x65f5cdfbc476bac0, [p1]) }
        static func profileControllerRemovedRoutines(_ p1: Int) -> String { Localization.translate(key: "AIAgent.ProfileController.RemovedRoutines_other", pluralHashes: .init(zeroHolder: 0x0dd12eabbaf9f2ce, zero: 0xec5a0aee097bb9e4, one: 0x3d15f6bd468fa83b, two: 0x6308dd3dbd7a2762, few: 0x2bd2efc79905a868, many: 0x0262074a9b40f71c, other: 0x8b94102c2992996d), [p1]) }
        static func profileControllerRoutineStops(_ p1: String) -> String { Localization.translate(key: "AIAgent.ProfileController.RoutineStops", hash: 0x0c631efe93d283e4, [p1]) }
        static var profileControllerRoutines: String { Localization.translate(key: "AIAgent.ProfileController.Routines", hash: 0x0fe348a88fb5610c) }
        static var profileControllerRoutinesInfo: String { Localization.translate(key: "AIAgent.ProfileController.RoutinesInfo", hash: 0x244fec240df83efd) }
        static var profileControllerSave: String { Localization.translate(key: "AIAgent.ProfileController.Save", hash: 0xa25ed656e3423a1d) }
        static var profileControllerSaving: String { Localization.translate(key: "AIAgent.ProfileController.Saving", hash: 0xf271885aa1cb9dfb) }
        static var profileControllerSettings: String { Localization.translate(key: "AIAgent.ProfileController.Settings", hash: 0x5bfd98aa020bae3e) }
        static var profileControllerShowInChatList: String { Localization.translate(key: "AIAgent.ProfileController.ShowInChatList", hash: 0x3061425990d3a33a) }
        static var profileControllerSpeed: String { Localization.translate(key: "AIAgent.ProfileController.Speed", hash: 0xa9a01a7adb036406) }
        static var profileControllerSpeedAuto: String { Localization.translate(key: "AIAgent.ProfileController.SpeedAuto", hash: 0xb3ad8c169fb34256) }
        static var profileControllerSpeedDeep: String { Localization.translate(key: "AIAgent.ProfileController.SpeedDeep", hash: 0x1cc7d7deb2683c76) }
        static var profileControllerSpeedFast: String { Localization.translate(key: "AIAgent.ProfileController.SpeedFast", hash: 0xb55291d88d6afc12) }
        static var profileControllerTitle: String { Localization.translate(key: "AIAgent.ProfileController.Title", hash: 0xe45f0adc2adf560e) }
        static var profileControllerTurnOff: String { Localization.translate(key: "AIAgent.ProfileController.TurnOff", hash: 0x6a36cec8dcbe25e7) }
        static var profileControllerTurnOn: String { Localization.translate(key: "AIAgent.ProfileController.TurnOn", hash: 0xddb9cc9b4a7e8e77) }
    }

    enum aiAssistant {
        static var activityWidgetDidNotFinish: String { Localization.translate(key: "AIAssistant.ActivityWidget.DidNotFinish", hash: 0x4c5721b8f323f352) }
        static var activityWidgetDone: String { Localization.translate(key: "AIAssistant.ActivityWidget.Done", hash: 0x10a27976f7dd32af) }
        static var activityWidgetGoalPrefix: String { Localization.translate(key: "AIAssistant.ActivityWidget.GoalPrefix", hash: 0x8c23ca1eb9178bda) }
        static var activityWidgetStopped: String { Localization.translate(key: "AIAssistant.ActivityWidget.Stopped", hash: 0xf0d24b5d534a41da) }
        static var activityWidgetThinking: String { Localization.translate(key: "AIAssistant.ActivityWidget.Thinking", hash: 0xe02d61522160db95) }
        static var automationControllerAutomation: String { Localization.translate(key: "AIAssistant.AutomationController.Automation", hash: 0xebe7e82003fa8dd4) }
        static var automationControllerDelete: String { Localization.translate(key: "AIAssistant.AutomationController.Delete", hash: 0x37e56687de27be8c) }
        static var automationControllerDeleteAutomation: String { Localization.translate(key: "AIAssistant.AutomationController.DeleteAutomation", hash: 0x14d35aa3f42fe83b) }
        static var automationControllerDone: String { Localization.translate(key: "AIAssistant.AutomationController.Done", hash: 0x657b368b7539898a) }
        static var automationControllerEveryDay: String { Localization.translate(key: "AIAssistant.AutomationController.EveryDay", hash: 0x4d175af6c33febba) }
        static func automationControllerEveryDays(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.AutomationController.EveryDays_other", pluralHashes: .init(zeroHolder: 0xb974e25b66767267, zero: 0x78f5b51044e42ab1, one: 0xe756b44b0744bee3, two: 0xfb9617402b0c5667, few: 0x6d384375eb8e42b5, many: 0xd303d8519af9116a, other: 0x154a061b138bcc10), [p1]) }
        static var automationControllerEveryHour: String { Localization.translate(key: "AIAssistant.AutomationController.EveryHour", hash: 0x3b18c89232542c02) }
        static func automationControllerEveryHours(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.AutomationController.EveryHours_other", pluralHashes: .init(zeroHolder: 0xc58136438ab5a381, zero: 0x9394451a17c9574c, one: 0x98c1881993da1196, two: 0x45f3673ac2b23204, few: 0x357d14a0a41fdece, many: 0xb2405fea7b77953e, other: 0x58af767d2b57ce93), [p1]) }
        static func automationControllerEveryMinutes(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.AutomationController.EveryMinutes_other", pluralHashes: .init(zeroHolder: 0x4224421385f56399, zero: 0x3b82fe712662f07f, one: 0xd20e8f247fad5a87, two: 0xebc0b1c420298699, few: 0x7b63857c90a215a8, many: 0xd7666de38ff4699e, other: 0xb9ee7bab6b225b8a), [p1]) }
        static var automationControllerInstructions: String { Localization.translate(key: "AIAssistant.AutomationController.Instructions", hash: 0x98ee8db25b4915b6) }
        static var automationControllerLastRun: String { Localization.translate(key: "AIAssistant.AutomationController.LastRun", hash: 0xb9c95124894e84aa) }
        static var automationControllerNextRun: String { Localization.translate(key: "AIAssistant.AutomationController.NextRun", hash: 0x518ced587e5dd43a) }
        static func automationControllerNextRunDate(_ p1: String) -> String { Localization.translate(key: "AIAssistant.AutomationController.NextRunDate", hash: 0xeaae850016253365, [p1]) }
        static var automationControllerOnce: String { Localization.translate(key: "AIAssistant.AutomationController.Once", hash: 0x55a158ee20caafb0) }
        static var automationControllerPause: String { Localization.translate(key: "AIAssistant.AutomationController.Pause", hash: 0x22d9eb3364299bb1) }
        static var automationControllerPaused: String { Localization.translate(key: "AIAssistant.AutomationController.Paused", hash: 0xcc9d7130648c4152) }
        static var automationControllerRepeats: String { Localization.translate(key: "AIAssistant.AutomationController.Repeats", hash: 0x52b7eec7b18cd9d7) }
        static var automationControllerResume: String { Localization.translate(key: "AIAssistant.AutomationController.Resume", hash: 0x010ee31a6c8cf220) }
        static var automationControllerSchedule: String { Localization.translate(key: "AIAssistant.AutomationController.Schedule", hash: 0x501fba09129c4ba9) }
        static func automationControllerStopRunning(_ p1: String) -> String { Localization.translate(key: "AIAssistant.AutomationController.StopRunning", hash: 0xf52c01f8af91f3c5, [p1]) }
        static var automationControllerWatch: String { Localization.translate(key: "AIAssistant.AutomationController.Watch", hash: 0xa98386864b0fe54c) }
        static func automationControllerWatchTitle(_ p1: String) -> String { Localization.translate(key: "AIAssistant.AutomationController.WatchTitle", hash: 0x24f495e83d48e574, [p1]) }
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
        static var chatListHideFromChatList: String { Localization.translate(key: "AIAssistant.ChatList.HideFromChatList", hash: 0xd386c54cff2fa9cb) }
        static var chatListShowInChatList: String { Localization.translate(key: "AIAssistant.ChatList.ShowInChatList", hash: 0xca98713b3e179b85) }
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
        static var connectControllerAIAssistant: String { Localization.translate(key: "AIAssistant.ConnectController.AIAssistant", hash: 0x50b8698a51bcb5df) }
        static var connectControllerAPIKey: String { Localization.translate(key: "AIAssistant.ConnectController.APIKey", hash: 0xacb86ce79abd0924) }
        static var connectControllerAllowedChatsInfo: String { Localization.translate(key: "AIAssistant.ConnectController.AllowedChatsInfo", hash: 0x1053d2ad2e5657e5) }
        static var connectControllerAsksBeforeActing: String { Localization.translate(key: "AIAssistant.ConnectController.AsksBeforeActing", hash: 0x61decd30bbbc6429) }
        static func connectControllerChatGPTPlanInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ConnectController.ChatGPTPlanInfo", hash: 0xd0e456bc3ab03f72, [p1]) }
        static var connectControllerConfirmationInfo: String { Localization.translate(key: "AIAssistant.ConnectController.ConfirmationInfo", hash: 0xef90927f1bb3aa93) }
        static var connectControllerConnect: String { Localization.translate(key: "AIAssistant.ConnectController.Connect", hash: 0x857ac720c2366d15) }
        static var connectControllerConnectAIAssistant: String { Localization.translate(key: "AIAssistant.ConnectController.ConnectAIAssistant", hash: 0xf8e4c521b8f43a79) }
        static var connectControllerConnectionInfo: String { Localization.translate(key: "AIAssistant.ConnectController.ConnectionInfo", hash: 0xb1451979d9402cb9) }
        static func connectControllerDownloadIt(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ConnectController.DownloadIt", hash: 0xbefa8ff360c54202, [p1]) }
        static func connectControllerGetAKey(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ConnectController.GetAKey", hash: 0x1791d53ad7642bef, [p1, p2]) }
        static func connectControllerKeyStorageInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ConnectController.KeyStorageInfo", hash: 0x63f133ea230dd10e, [p1, p2]) }
        static func connectControllerLocalProviderInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIAssistant.ConnectController.LocalProviderInfo", hash: 0x70df6785fa21e4c1, [p1, p2]) }
        static var connectControllerMacPermissionsInfo: String { Localization.translate(key: "AIAssistant.ConnectController.MacPermissionsInfo", hash: 0x25bc1c9fe42615ed) }
        static var connectControllerModelProvider: String { Localization.translate(key: "AIAssistant.ConnectController.ModelProvider", hash: 0x4dd9a8db25143b39) }
        static var connectControllerReadsChatsYouAllow: String { Localization.translate(key: "AIAssistant.ConnectController.ReadsChatsYouAllow", hash: 0x2ef03e86b04b8068) }
        static var connectControllerUnderstandsVoice: String { Localization.translate(key: "AIAssistant.ConnectController.UnderstandsVoice", hash: 0xcfd0b6c439dd3262) }
        static var connectControllerVoicePluginInfo: String { Localization.translate(key: "AIAssistant.ConnectController.VoicePluginInfo", hash: 0xe7b3a12bbfbfed91) }
        static var connectControllerWorksWithYourMac: String { Localization.translate(key: "AIAssistant.ConnectController.WorksWithYourMac", hash: 0xf808a39e413f45ef) }
        static var designCardChanged: String { Localization.translate(key: "AIAssistant.DesignCard.Changed", hash: 0x3e476438fac3a396) }
        static func designCardChangedScreen(_ p1: String) -> String { Localization.translate(key: "AIAssistant.DesignCard.ChangedScreen", hash: 0x9fdecfd8da02671c, [p1]) }
        static var designCardHistory: String { Localization.translate(key: "AIAssistant.DesignCard.History", hash: 0x8d707afce89e3bf1) }
        static var designCardOriginal: String { Localization.translate(key: "AIAssistant.DesignCard.Original", hash: 0x8389168747365d58) }
        static var designCardOriginalButton: String { Localization.translate(key: "AIAssistant.DesignCard.OriginalButton", hash: 0x27aadb7f9cd01170) }
        static var designCardRedo: String { Localization.translate(key: "AIAssistant.DesignCard.Redo", hash: 0x436b7e9cc75f093f) }
        static func designCardText(_ p1: String) -> String { Localization.translate(key: "AIAssistant.DesignCard.Text", hash: 0x4d8fb64e34b43313, [p1]) }
        static var designCardUndo: String { Localization.translate(key: "AIAssistant.DesignCard.Undo", hash: 0x4182f006bb349b7a) }
        static func designCardVersion(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "AIAssistant.DesignCard.Version", hash: 0x6372875a6f4c3f0c, [p1, p2]) }
        static var designHistoryFooter: String { Localization.translate(key: "AIAssistant.DesignHistory.Footer", hash: 0x9b5a16185740a489) }
        static var designHistoryOriginal: String { Localization.translate(key: "AIAssistant.DesignHistory.Original", hash: 0xa02fe8f17eb53be9) }
        static var designHistoryOriginalDetail: String { Localization.translate(key: "AIAssistant.DesignHistory.OriginalDetail", hash: 0xef4fc371e327b5c8) }
        static var designHistoryTitle: String { Localization.translate(key: "AIAssistant.DesignHistory.Title", hash: 0x9edb9ba77dfb31f9) }
        static func designHistoryVersion(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "AIAssistant.DesignHistory.Version", hash: 0x018a5bd941668acd, [p1, p2]) }
        static var groupControllerAgentRequired: String { Localization.translate(key: "AIAssistant.GroupController.AgentRequired", hash: 0x8d5aa4761a20e4de) }
        static var groupControllerCreate: String { Localization.translate(key: "AIAssistant.GroupController.Create", hash: 0x871600def043ff9b) }
        static var groupControllerFirstAgentInfo: String { Localization.translate(key: "AIAssistant.GroupController.FirstAgentInfo", hash: 0xbe90eca314b03cd0) }
        static func groupControllerGroupMembersLimit(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.GroupController.GroupMembersLimit_other", pluralHashes: .init(zeroHolder: 0x264d42ff38766ad0, zero: 0xed509e8def0dfa7a, one: 0x200bd5846827d018, two: 0x82fc15aab7d49340, few: 0xc9f22ab047f4e49d, many: 0x2f23d0065310f819, other: 0x0f0be24ee70264b9), [p1]) }
        static var groupControllerLead: String { Localization.translate(key: "AIAssistant.GroupController.Lead", hash: 0xde9a51ff7bbd2120) }
        static var groupControllerLoadingAgents: String { Localization.translate(key: "AIAssistant.GroupController.LoadingAgents", hash: 0x7df632e79ac21a45) }
        static var groupControllerMembers: String { Localization.translate(key: "AIAssistant.GroupController.Members", hash: 0x24ddb03c40f58c52) }
        static var groupControllerName: String { Localization.translate(key: "AIAssistant.GroupController.Name", hash: 0x59ba528338582922) }
        static var groupControllerNamePlaceholder: String { Localization.translate(key: "AIAssistant.GroupController.NamePlaceholder", hash: 0x159c1d45da70354a) }
        static var groupControllerNewAgent: String { Localization.translate(key: "AIAssistant.GroupController.NewAgent", hash: 0x60b226cb259d7bde) }
        static var groupControllerNewGroup: String { Localization.translate(key: "AIAssistant.GroupController.NewGroup", hash: 0x96a5b5b19c294f34) }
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
        static var modelPickerKeysAndSettings: String { Localization.translate(key: "AIAssistant.ModelPicker.KeysAndSettings", hash: 0xf855653e4fbb081d) }
        static var modelPickerMoreModels: String { Localization.translate(key: "AIAssistant.ModelPicker.MoreModels", hash: 0x59ebc7edcafc96b1) }
        static var modelPickerOther: String { Localization.translate(key: "AIAssistant.ModelPicker.Other", hash: 0x861581ca1d17d0d0) }
        static func modelPickerProvider(_ p1: String) -> String { Localization.translate(key: "AIAssistant.ModelPicker.Provider", hash: 0x469f254117160f45, [p1]) }
        static var modelPickerRecommended: String { Localization.translate(key: "AIAssistant.ModelPicker.Recommended", hash: 0x5063b94d825f0b21) }
        static var planWidgetApproved: String { Localization.translate(key: "AIAssistant.PlanWidget.Approved", hash: 0x35e88f903696c746) }
        static var planWidgetNothingChangesUntilYouRunIt: String { Localization.translate(key: "AIAssistant.PlanWidget.NothingChangesUntilYouRunIt", hash: 0x08bf64da42a94766) }
        static func planWidgetSteps(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.PlanWidget.Steps_other", pluralHashes: .init(zeroHolder: 0xf602962aaf9fae28, zero: 0x3c5e983bff79baf3, one: 0x21ee9412ac84a836, two: 0x60b0aa2deeb58867, few: 0x46e46360d40096bd, many: 0x8b18238ef8edc6e1, other: 0x8fdaff0f5016bc66), [p1]) }
        static var safetyControllerAgentAccess: String { Localization.translate(key: "AIAssistant.SafetyController.AgentAccess", hash: 0x7d7b39aba8022142) }
        static var safetyControllerAgentAccessInfo: String { Localization.translate(key: "AIAssistant.SafetyController.AgentAccessInfo", hash: 0xc8750fb7b77273ed) }
        static var safetyControllerAgents: String { Localization.translate(key: "AIAssistant.SafetyController.Agents", hash: 0x8eb4349d33067e2d) }
        static var safetyControllerAllChats: String { Localization.translate(key: "AIAssistant.SafetyController.AllChats", hash: 0xb991565ce04abcb0) }
        static var safetyControllerAskBeforeChangesInfo: String { Localization.translate(key: "AIAssistant.SafetyController.AskBeforeChangesInfo", hash: 0x1e4ee968c29eebde) }
        static var safetyControllerAskBeforeEveryChange: String { Localization.translate(key: "AIAssistant.SafetyController.AskBeforeEveryChange", hash: 0x9fba598fc3cc94a7) }
        static var safetyControllerCanAct: String { Localization.translate(key: "AIAssistant.SafetyController.CanAct", hash: 0x8a29b23ce512e20a) }
        static var safetyControllerCanChangeThings: String { Localization.translate(key: "AIAssistant.SafetyController.CanChangeThings", hash: 0x4a682b644c61d609) }
        static var safetyControllerCanSee: String { Localization.translate(key: "AIAssistant.SafetyController.CanSee", hash: 0xd99318d571d95fc1) }
        static var safetyControllerCreateFoldersInfo: String { Localization.translate(key: "AIAssistant.SafetyController.CreateFoldersInfo", hash: 0x83d94de9fff9e0a6) }
        static func safetyControllerFolders(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SafetyController.Folders_other", pluralHashes: .init(zeroHolder: 0x6acd336f9c891d6a, zero: 0x342c463659dcb2df, one: 0xa5627641228827b7, two: 0xf8cd7d23d25399f6, few: 0x7adde7dc376091c0, many: 0xfe699a255113a316, other: 0x4711688f3565cfd2), [p1]) }
        static var safetyControllerFollowsYourTelegramPermissions: String { Localization.translate(key: "AIAssistant.SafetyController.FollowsYourTelegramPermissions", hash: 0x7428056ef14f3083) }
        static var safetyControllerGeneralAssistant: String { Localization.translate(key: "AIAssistant.SafetyController.GeneralAssistant", hash: 0xc32cd4084c27073d) }
        static var safetyControllerReadOnly: String { Localization.translate(key: "AIAssistant.SafetyController.ReadOnly", hash: 0x743bdce32249e3d2) }
        static var safetyControllerReadOnlyInfo: String { Localization.translate(key: "AIAssistant.SafetyController.ReadOnlyInfo", hash: 0x2322e3309bf2b65a) }
        static var safetyControllerSelectFoldersInfo: String { Localization.translate(key: "AIAssistant.SafetyController.SelectFoldersInfo", hash: 0xd4853d003dbe82ad) }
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
        static var settingsControllerAIAssistant: String { Localization.translate(key: "AIAssistant.SettingsController.AIAssistant", hash: 0x197accebbb94a134) }
        static var settingsControllerAgentAccess: String { Localization.translate(key: "AIAssistant.SettingsController.AgentAccess", hash: 0xe96013f72ce52697) }
        static var settingsControllerAgentAccessInfo: String { Localization.translate(key: "AIAssistant.SettingsController.AgentAccessInfo", hash: 0xeb12fdff3626f9a7) }
        static var settingsControllerAssistantRunning: String { Localization.translate(key: "AIAssistant.SettingsController.AssistantRunning", hash: 0x9d24a9c87f189c0d) }
        static var settingsControllerAssistantStarting: String { Localization.translate(key: "AIAssistant.SettingsController.AssistantStarting", hash: 0x57795405dc0b2670) }
        static var settingsControllerClear: String { Localization.translate(key: "AIAssistant.SettingsController.Clear", hash: 0xf97c898012d4f96b) }
        static var settingsControllerClearChatHistory: String { Localization.translate(key: "AIAssistant.SettingsController.ClearChatHistory", hash: 0x6262174220db19b6) }
        static var settingsControllerClearHistoryConfirmation: String { Localization.translate(key: "AIAssistant.SettingsController.ClearHistoryConfirmation", hash: 0xf9561caf96137382) }
        static var settingsControllerConnectDictator: String { Localization.translate(key: "AIAssistant.SettingsController.ConnectDictator", hash: 0xff6abee63331b6a3) }
        static var settingsControllerConnectDictatorInfo: String { Localization.translate(key: "AIAssistant.SettingsController.ConnectDictatorInfo", hash: 0x1f9d3ac346099680) }
        static var settingsControllerDeepMemory: String { Localization.translate(key: "AIAssistant.SettingsController.DeepMemory", hash: 0x1f67bb2ead3c632c) }
        static var settingsControllerDictator: String { Localization.translate(key: "AIAssistant.SettingsController.Dictator", hash: 0xc8f37e2a353a6a48) }
        static var settingsControllerDictatorNotInstalled: String { Localization.translate(key: "AIAssistant.SettingsController.DictatorNotInstalled", hash: 0xe1818a017392f7d5) }
        static var settingsControllerDictatorUnavailable: String { Localization.translate(key: "AIAssistant.SettingsController.DictatorUnavailable", hash: 0x0810187fb9adec87) }
        static var settingsControllerDisconnect: String { Localization.translate(key: "AIAssistant.SettingsController.Disconnect", hash: 0xadbb752735e1851d) }
        static var settingsControllerDisconnectAIAssistant: String { Localization.translate(key: "AIAssistant.SettingsController.DisconnectAIAssistant", hash: 0x924baf53f0d42691) }
        static var settingsControllerDisconnectConfirmation: String { Localization.translate(key: "AIAssistant.SettingsController.DisconnectConfirmation", hash: 0xe5d1eef5c89ae078) }
        static var settingsControllerDisconnectInfo: String { Localization.translate(key: "AIAssistant.SettingsController.DisconnectInfo", hash: 0xf33341beadecd050) }
        static var settingsControllerFinishSoundInfo: String { Localization.translate(key: "AIAssistant.SettingsController.FinishSoundInfo", hash: 0xb3ee0b51fd3a101f) }
        static var settingsControllerInstallWhisperInfo: String { Localization.translate(key: "AIAssistant.SettingsController.InstallWhisperInfo", hash: 0xb0798c0879686a1c) }
        static var settingsControllerLearnFromHowIUseTelegram: String { Localization.translate(key: "AIAssistant.SettingsController.LearnFromHowIUseTelegram", hash: 0x152599df3388cee1) }
        static var settingsControllerLeaveEmptyToKeepTheCurrentKey: String { Localization.translate(key: "AIAssistant.SettingsController.LeaveEmptyToKeepTheCurrentKey", hash: 0xac92d6c156e474ce) }
        static var settingsControllerLockWithMac: String { Localization.translate(key: "AIAssistant.SettingsController.LockWithMac", hash: 0x49401dd01c926d1e) }
        static var settingsControllerLockWithMacInfo: String { Localization.translate(key: "AIAssistant.SettingsController.LockWithMacInfo", hash: 0xf13fc9554119de4a) }
        static var settingsControllerMemory: String { Localization.translate(key: "AIAssistant.SettingsController.Memory", hash: 0x889f3d29d6422973) }
        static var settingsControllerModel: String { Localization.translate(key: "AIAssistant.SettingsController.Model", hash: 0x18ae7cf63630a234) }
        static var settingsControllerNeedsWhisper: String { Localization.translate(key: "AIAssistant.SettingsController.NeedsWhisper", hash: 0x4e307307b18627a9) }
        static var settingsControllerOn: String { Localization.translate(key: "AIAssistant.SettingsController.On", hash: 0xfdac725a6acc0068) }
        static var settingsControllerOpenChat: String { Localization.translate(key: "AIAssistant.SettingsController.OpenChat", hash: 0x26b9ee89f7116327) }
        static var settingsControllerOpenDictator: String { Localization.translate(key: "AIAssistant.SettingsController.OpenDictator", hash: 0x51f45ad197635d0d) }
        static var settingsControllerOpenDictatorInfo: String { Localization.translate(key: "AIAssistant.SettingsController.OpenDictatorInfo", hash: 0x6392d14d6ba798da) }
        static var settingsControllerPasteAPIKey: String { Localization.translate(key: "AIAssistant.SettingsController.PasteAPIKey", hash: 0xa026bb3912578d78) }
        static var settingsControllerRestartingWithChatGPT: String { Localization.translate(key: "AIAssistant.SettingsController.RestartingWithChatGPT", hash: 0x8e25b11b12f9a19a) }
        static var settingsControllerRestartingWithKey: String { Localization.translate(key: "AIAssistant.SettingsController.RestartingWithKey", hash: 0xc01f39908e1fc0cc) }
        static var settingsControllerSafety: String { Localization.translate(key: "AIAssistant.SettingsController.Safety", hash: 0x6a07a4e5669bd73a) }
        static var settingsControllerSaveAndRestartAssistant: String { Localization.translate(key: "AIAssistant.SettingsController.SaveAndRestartAssistant", hash: 0x6ab91214f2426bef) }
        static var settingsControllerSoundWhenATaskFinishes: String { Localization.translate(key: "AIAssistant.SettingsController.SoundWhenATaskFinishes", hash: 0x07a4909efe965ece) }
        static var settingsControllerStatus: String { Localization.translate(key: "AIAssistant.SettingsController.Status", hash: 0x718c7acd6c30e442) }
        static var settingsControllerUsageMemoryInfo: String { Localization.translate(key: "AIAssistant.SettingsController.UsageMemoryInfo", hash: 0x287b642a3e5567c8) }
        static var settingsControllerVoiceMessages: String { Localization.translate(key: "AIAssistant.SettingsController.VoiceMessages", hash: 0xad7dfa2933b11777) }
        static var setupStageOpenDictator: String { Localization.translate(key: "AIAssistant.SetupStage.OpenDictator", hash: 0x8d538508fd8d2c55) }
        static func shortcutsCannotRun(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.CannotRun", hash: 0x744bd67a04f1f8d4, [p1, p2, p3]) }
        static var shortcutsContinue: String { Localization.translate(key: "AIAssistant.Shortcuts.Continue", hash: 0xb7ab4a02306268a8) }
        static var shortcutsConversationRequired: String { Localization.translate(key: "AIAssistant.Shortcuts.ConversationRequired", hash: 0xf5d0a7bfc29ed71d) }
        static var shortcutsDelete: String { Localization.translate(key: "AIAssistant.Shortcuts.Delete", hash: 0x5438ce60dd0de090) }
        static func shortcutsDeleteShortcut(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.DeleteShortcut", hash: 0xe1fd2cd6162d18dd, [p1]) }
        static var shortcutsDone: String { Localization.translate(key: "AIAssistant.Shortcuts.Done", hash: 0xbad276099b7412b6) }
        static var shortcutsDontSuggest: String { Localization.translate(key: "AIAssistant.Shortcuts.DontSuggest", hash: 0x666a303acc231e0d) }
        static var shortcutsEdit: String { Localization.translate(key: "AIAssistant.Shortcuts.Edit", hash: 0xf1a0a5cdbf3d6c4a) }
        static var shortcutsHideShortcuts: String { Localization.translate(key: "AIAssistant.Shortcuts.HideShortcuts", hash: 0xcef32090daaf410a) }
        static var shortcutsKeepInAllChats: String { Localization.translate(key: "AIAssistant.Shortcuts.KeepInAllChats", hash: 0xae27c5c3e858737b) }
        static var shortcutsNewShortcut: String { Localization.translate(key: "AIAssistant.Shortcuts.NewShortcut", hash: 0x3a9825c697db8714) }
        static var shortcutsRemoveFromAllChats: String { Localization.translate(key: "AIAssistant.Shortcuts.RemoveFromAllChats", hash: 0x004165bd9500bf7c) }
        static func shortcutsReviewHeader(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ReviewHeader", hash: 0x6ed4a00e1a4c7e80, [p1]) }
        static func shortcutsReviewInformation(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ReviewInformation", hash: 0x75ebeda2e0658795, [p1]) }
        static var shortcutsShortcutLibrary: String { Localization.translate(key: "AIAssistant.Shortcuts.ShortcutLibrary", hash: 0x093e0d2369d42ad8) }
        static var shortcutsShortcutLibraryMenu: String { Localization.translate(key: "AIAssistant.Shortcuts.ShortcutLibraryMenu", hash: 0x96426e64c4f997f2) }
        static func shortcutsShortcutNotFound(_ p1: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.ShortcutNotFound", hash: 0xa00748c154835ad1, [p1]) }
        static var shortcutsShowShortcuts: String { Localization.translate(key: "AIAssistant.Shortcuts.ShowShortcuts", hash: 0xb16a0582e35dd7f4) }
        static var shortcutsStop: String { Localization.translate(key: "AIAssistant.Shortcuts.Stop", hash: 0x7e1566e2ab5d5455) }
        static func shortcutsStoppedAtStep(_ p1: String, _ p2: String, _ p3: Int, _ p4: String) -> String { Localization.translate(key: "AIAssistant.Shortcuts.StoppedAtStep_other", pluralHashes: .init(zeroHolder: 0x3cdaedfa5a2e353d, zero: 0xcac9c6d2ea85e350, one: 0x060c1218858af81a, two: 0x2c49ac39660a866a, few: 0x345ebe92fdb14ee5, many: 0x3cbfc92e4940a225, other: 0xbb4969a0ca98e069), [p1, p2, p3, p4]) }
        static var sidebarControllerAgentUsage: String { Localization.translate(key: "AIAssistant.SidebarController.AgentUsage", hash: 0x776dc7e9a0cf3c33) }
        static var sidebarControllerBlankAgent: String { Localization.translate(key: "AIAssistant.SidebarController.BlankAgent", hash: 0x4b0171284a8f62e3) }
        static var sidebarControllerCallRecordingInfo: String { Localization.translate(key: "AIAssistant.SidebarController.CallRecordingInfo", hash: 0x8c4c1270d7aefe76) }
        static var sidebarControllerChats: String { Localization.translate(key: "AIAssistant.SidebarController.Chats", hash: 0x81601f69b1adaab2) }
        static var sidebarControllerCreateAgent: String { Localization.translate(key: "AIAssistant.SidebarController.CreateAgent", hash: 0xd6fa93a6573f693d) }
        static func sidebarControllerDeleteChatInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.DeleteChatInfo", hash: 0xe2fbe869e2fcd6a2, [p1]) }
        static func sidebarControllerDeleteGroupInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.DeleteGroupInfo", hash: 0x7d53098fa92c5a38, [p1]) }
        static func sidebarControllerDeleteHookInfo(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.DeleteHookInfo", hash: 0xbc0bbc41e7a0adfa, [p1]) }
        static func sidebarControllerDeleteRecentsInfo(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SidebarController.DeleteRecentsInfo_other", pluralHashes: .init(zeroHolder: 0x8e534fa41bf6e662, zero: 0xd35beca201527307, one: 0x27b5cc5a0f0ba348, two: 0x611f2f87645643c6, few: 0xbc342b21846d7198, many: 0xedb4de129f66be26, other: 0x0cf2344c2870d7b7), [p1]) }
        static func sidebarControllerDoneDuration(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.DoneDuration", hash: 0xc20b2998cf41be2c, [p1]) }
        static func sidebarControllerDurationMinutes(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SidebarController.DurationMinutes_other", pluralHashes: .init(zeroHolder: 0xd173731812bec388, zero: 0x763592820f0c68ad, one: 0xfef2a7216f744179, two: 0xd6431b616ab254a0, few: 0xebea0841bcd086fb, many: 0x231d67acb7741815, other: 0x3f12014bde140bc7), [p1]) }
        static func sidebarControllerDurationSeconds(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SidebarController.DurationSeconds_other", pluralHashes: .init(zeroHolder: 0x6f15ea5850331f51, zero: 0x5ab52801acc12a4b, one: 0xa0128819f7e14c6e, two: 0xe4f877db21b0a5fe, few: 0x0dbacd8d327c2e80, many: 0x35403d0f59a989e3, other: 0x02e2a735cead9bd9), [p1]) }
        static var sidebarControllerEditAgentTitle: String { Localization.translate(key: "AIAssistant.SidebarController.EditAgentTitle", hash: 0xa3b101501de95c02) }
        static var sidebarControllerInstructionsHeader: String { Localization.translate(key: "AIAssistant.SidebarController.InstructionsHeader", hash: 0x18e8f34e0fac38ab) }
        static var sidebarControllerInstructionsPlaceholder: String { Localization.translate(key: "AIAssistant.SidebarController.InstructionsPlaceholder", hash: 0xcd6363dec0dbad6d) }
        static var sidebarControllerListenToCalls: String { Localization.translate(key: "AIAssistant.SidebarController.ListenToCalls", hash: 0x9a3a6a11deb4eb2c) }
        static var sidebarControllerName: String { Localization.translate(key: "AIAssistant.SidebarController.Name", hash: 0x9c316f3d2bc48515) }
        static var sidebarControllerNameHeader: String { Localization.translate(key: "AIAssistant.SidebarController.NameHeader", hash: 0x51cb89a4e265ff0e) }
        static var sidebarControllerNamePlaceholder: String { Localization.translate(key: "AIAssistant.SidebarController.NamePlaceholder", hash: 0xa8569d7f16b94a14) }
        static var sidebarControllerNewAgentTitle: String { Localization.translate(key: "AIAssistant.SidebarController.NewAgentTitle", hash: 0x81c93a6bcd8f12ae) }
        static var sidebarControllerPickStartingPoint: String { Localization.translate(key: "AIAssistant.SidebarController.PickStartingPoint", hash: 0x687555eb63884860) }
        static var sidebarControllerReplacesCallAgent: String { Localization.translate(key: "AIAssistant.SidebarController.ReplacesCallAgent", hash: 0x9e7dcb00c14791a0) }
        static func sidebarControllerRunningDuration(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.RunningDuration", hash: 0x87f5cca6afe392fb, [p1]) }
        static var sidebarControllerSave: String { Localization.translate(key: "AIAssistant.SidebarController.Save", hash: 0x31d3530d593bb717) }
        static func sidebarControllerShowMore(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SidebarController.ShowMore_other", pluralHashes: .init(zeroHolder: 0xed4f2f0259d037ce, zero: 0x90ace9adfa24cd8c, one: 0xf32d5265b883fe65, two: 0x5b4cf280bde6d7a9, few: 0x842aef225e9b6425, many: 0x38c1b19f8a2e6507, other: 0xdba859a1b9edcef1), [p1]) }
        static func sidebarControllerWatch(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarController.Watch", hash: 0x9eb004c6094483da, [p1]) }
        static var sidebarRowsClear: String { Localization.translate(key: "AIAssistant.SidebarRows.Clear", hash: 0x98d86ede4c8071ac) }
        static func sidebarRowsNewChatIn(_ p1: String) -> String { Localization.translate(key: "AIAssistant.SidebarRows.NewChatIn", hash: 0xa8249357a873a47c, [p1]) }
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
        static var tabFloatingAssistant: String { Localization.translate(key: "AIAssistant.Tab.FloatingAssistant", hash: 0x0c9a3f5adc004b88) }
        static var tabNewChat: String { Localization.translate(key: "AIAssistant.Tab.NewChat", hash: 0xf137b4a79fe9ec6a) }
        static var tabTitle: String { Localization.translate(key: "AIAssistant.Tab.Title", hash: 0x324593f7c53c56f9) }
        static var taskControllerAgentStarting: String { Localization.translate(key: "AIAssistant.TaskController.AgentStarting", hash: 0xdd4110864cdc09f5) }
        static func taskControllerAttempt(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.TaskController.Attempt_other", pluralHashes: .init(zeroHolder: 0xf1d77613d2c8cc9c, zero: 0x6f3586f33f7f59ab, one: 0x9c7eaa900a6e83c6, two: 0xa85a5f65e4ecb292, few: 0x1b5a2cab7125cba0, many: 0x23ff3ea0bd0d7dfd, other: 0x9a2fd0c4bfb431a2), [p1]) }
        static var taskControllerDone: String { Localization.translate(key: "AIAssistant.TaskController.Done", hash: 0x7e567380c55d92bd) }
        static var taskControllerNoSteps: String { Localization.translate(key: "AIAssistant.TaskController.NoSteps", hash: 0x2b3588ccf8fe811b) }
        static var taskControllerResult: String { Localization.translate(key: "AIAssistant.TaskController.Result", hash: 0xceeebe8b2414baa1) }
        static var taskControllerRetryTask: String { Localization.translate(key: "AIAssistant.TaskController.RetryTask", hash: 0x8641e5c37263e5e2) }
        static func taskControllerSteps(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.TaskController.Steps_other", pluralHashes: .init(zeroHolder: 0x922594a5b677ffd9, zero: 0x4778eb3552f7f15e, one: 0x730f4392eb3a9bc2, two: 0x8205ece2b2a63131, few: 0xc7d28aa5b9f9d368, many: 0xf69ba4c24fa9a9dd, other: 0x62858e574a03389a), [p1]) }
        static var taskControllerStopTask: String { Localization.translate(key: "AIAssistant.TaskController.StopTask", hash: 0x5e7ce019ffc549a1) }
        static var taskControllerTask: String { Localization.translate(key: "AIAssistant.TaskController.Task", hash: 0x04149ae5bcccc4b3) }
        static var taskControllerTitle: String { Localization.translate(key: "AIAssistant.TaskController.Title", hash: 0x172235f867d4ccc8) }
        static var taskControllerTranscript: String { Localization.translate(key: "AIAssistant.TaskController.Transcript", hash: 0x0948a2538cd8262c) }
        static func taskControllerTranscriptSteps(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.TaskController.TranscriptSteps_other", pluralHashes: .init(zeroHolder: 0xced019d4c6bbb7d9, zero: 0x0309e6b6397968eb, one: 0x4c6dc4f864f9695d, two: 0x78377c4d9a92687f, few: 0x3a4d9e70618df168, many: 0xd9bade5016c3eeac, other: 0xfd604081bd629d68), [p1]) }
        static var taskControllerWhatHappened: String { Localization.translate(key: "AIAssistant.TaskController.WhatHappened", hash: 0x093e6fb5feb4bdd4) }
    }

    enum aiConversation {
        static var profileControllerAIChat: String { Localization.translate(key: "AIConversation.ProfileController.AIChat", hash: 0x7f08ead7504a72c8) }
        static func profileControllerAIChatIn(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.AIChatIn", hash: 0xf778d9b93569c009, [p1]) }
        static var profileControllerAddAgent: String { Localization.translate(key: "AIConversation.ProfileController.AddAgent", hash: 0x96c13b6dca0a9a6e) }
        static var profileControllerAddAgentInfo: String { Localization.translate(key: "AIConversation.ProfileController.AddAgentInfo", hash: 0xf7e456f8da24b65d) }
        static var profileControllerAddMember: String { Localization.translate(key: "AIConversation.ProfileController.AddMember", hash: 0x3ee88e33f582b93b) }
        static var profileControllerAgent: String { Localization.translate(key: "AIConversation.ProfileController.Agent", hash: 0xb1b18fc7b86190ec) }
        static func profileControllerAgentCount(_ p1: Int) -> String { Localization.translate(key: "AIConversation.ProfileController.AgentCount_other", pluralHashes: .init(zeroHolder: 0xaafc43cb52659f12, zero: 0x2aafa608b3f39ef8, one: 0x4946424f159175a0, two: 0x64bffa0bdb56c935, few: 0x888feeb6df356e00, many: 0xc0029a0d7c3bcfbd, other: 0xae6226c51d861ace), [p1]) }
        static func profileControllerAgentWithId(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.AgentWithId", hash: 0x883fc94baf7182db, [p1]) }
        static var profileControllerAgentsInChat: String { Localization.translate(key: "AIConversation.ProfileController.AgentsInChat", hash: 0xd4f618a3b1bf1050) }
        static func profileControllerAgentsReplyInfo(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.AgentsReplyInfo", hash: 0x909c40b3a904b837, [p1]) }
        static var profileControllerChat: String { Localization.translate(key: "AIConversation.ProfileController.Chat", hash: 0xb7baf18de8111470) }
        static var profileControllerCreateAgentInfo: String { Localization.translate(key: "AIConversation.ProfileController.CreateAgentInfo", hash: 0x43a2c799aefc0c58) }
        static var profileControllerDelete: String { Localization.translate(key: "AIConversation.ProfileController.Delete", hash: 0x0fc2c57d6e379c93) }
        static var profileControllerDeleteChat: String { Localization.translate(key: "AIConversation.ProfileController.DeleteChat", hash: 0x25bc0800abdbe6f5) }
        static func profileControllerDeleteChatConfirm(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.DeleteChatConfirm", hash: 0x99274e33afe79720, [p1]) }
        static var profileControllerDeleteGroup: String { Localization.translate(key: "AIConversation.ProfileController.DeleteGroup", hash: 0x4ed170b7fb586c2b) }
        static func profileControllerDeleteGroupConfirm(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.DeleteGroupConfirm", hash: 0xf984d0a901f725f0, [p1]) }
        static var profileControllerDiscussionInfo: String { Localization.translate(key: "AIConversation.ProfileController.DiscussionInfo", hash: 0x2921c1acaa3d567a) }
        static var profileControllerDiscussionRound: String { Localization.translate(key: "AIConversation.ProfileController.DiscussionRound", hash: 0x08595af4537796ee) }
        static var profileControllerGroup: String { Localization.translate(key: "AIConversation.ProfileController.Group", hash: 0x7b11e2e2b872ef50) }
        static var profileControllerLead: String { Localization.translate(key: "AIConversation.ProfileController.Lead", hash: 0x84a015792f29c12d) }
        static var profileControllerLeadSummary: String { Localization.translate(key: "AIConversation.ProfileController.LeadSummary", hash: 0xeec832975494ac6c) }
        static var profileControllerMakeLead: String { Localization.translate(key: "AIConversation.ProfileController.MakeLead", hash: 0xcdc084fdce17266d) }
        static func profileControllerMaximumMembers(_ p1: Int) -> String { Localization.translate(key: "AIConversation.ProfileController.MaximumMembers_other", pluralHashes: .init(zeroHolder: 0x7ef5d58215d513c4, zero: 0xac297766a6f4497a, one: 0xe3f629133eafacd3, two: 0xd4905e3e73e1730c, few: 0xc5aa56ece02ed60a, many: 0x21b1e991c0908646, other: 0x9f4c08591c9bd66e), [p1]) }
        static var profileControllerMembers: String { Localization.translate(key: "AIConversation.ProfileController.Members", hash: 0xf3df8514b2fa7296) }
        static var profileControllerMembersInfo: String { Localization.translate(key: "AIConversation.ProfileController.MembersInfo", hash: 0xc7b50e33d1343387) }
        static var profileControllerMessage: String { Localization.translate(key: "AIConversation.ProfileController.Message", hash: 0x07f75a63dc9d74c4) }
        static var profileControllerMore: String { Localization.translate(key: "AIConversation.ProfileController.More", hash: 0x3a3c98a88ab1d3a6) }
        static var profileControllerName: String { Localization.translate(key: "AIConversation.ProfileController.Name", hash: 0x2d64c85aa58c10ee) }
        static var profileControllerNewProject: String { Localization.translate(key: "AIConversation.ProfileController.NewProject", hash: 0x7ae35c17c290bae7) }
        static var profileControllerNewProjectTitle: String { Localization.translate(key: "AIConversation.ProfileController.NewProjectTitle", hash: 0x6582de44836f754f) }
        static var profileControllerNoProject: String { Localization.translate(key: "AIConversation.ProfileController.NoProject", hash: 0xf4afba4dbfa57aec) }
        static var profileControllerNone: String { Localization.translate(key: "AIConversation.ProfileController.None", hash: 0xd001eef60a2bcbb9) }
        static var profileControllerPin: String { Localization.translate(key: "AIConversation.ProfileController.Pin", hash: 0x6394856cbd7d1958) }
        static var profileControllerPinned: String { Localization.translate(key: "AIConversation.ProfileController.Pinned", hash: 0x65df17b998e71d53) }
        static var profileControllerProject: String { Localization.translate(key: "AIConversation.ProfileController.Project", hash: 0x62447a6c0d5910f9) }
        static var profileControllerRemove: String { Localization.translate(key: "AIConversation.ProfileController.Remove", hash: 0x66ba7756cdbed0cd) }
        static func profileControllerRemoveAgent(_ p1: String) -> String { Localization.translate(key: "AIConversation.ProfileController.RemoveAgent", hash: 0x19983ecd91c08954, [p1]) }
        static func profileControllerRemoveAgentInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIConversation.ProfileController.RemoveAgentInfo", hash: 0x705959a9cca04130, [p1, p2]) }
        static var profileControllerRemoveFromChat: String { Localization.translate(key: "AIConversation.ProfileController.RemoveFromChat", hash: 0xa38b168f2abe1e50) }
        static var profileControllerRemoveFromGroup: String { Localization.translate(key: "AIConversation.ProfileController.RemoveFromGroup", hash: 0x554cabc322c1abeb) }
        static var profileControllerRename: String { Localization.translate(key: "AIConversation.ProfileController.Rename", hash: 0x801733603c8180a2) }
        static var profileControllerRenameChat: String { Localization.translate(key: "AIConversation.ProfileController.RenameChat", hash: 0x3e358df59fe1b29b) }
        static var profileControllerRenameGroup: String { Localization.translate(key: "AIConversation.ProfileController.RenameGroup", hash: 0x8b38d308b76c09b0) }
        static var profileControllerShowInChatList: String { Localization.translate(key: "AIConversation.ProfileController.ShowInChatList", hash: 0x4b9a2413ff2ec8a3) }
        static var profileControllerTitle: String { Localization.translate(key: "AIConversation.ProfileController.Title", hash: 0x4e461bd0c7ff8d6b) }
        static var profileControllerUnpin: String { Localization.translate(key: "AIConversation.ProfileController.Unpin", hash: 0x10a5b903ba13e8d9) }
    }

    enum aiDuck {
        static var modelClassic: String { Localization.translate(key: "AIDuck.Model.Classic", hash: 0xf2dc606e47f13af7) }
        static var modelGhost: String { Localization.translate(key: "AIDuck.Model.Ghost", hash: 0x65ae29aaacb6012c) }
    }

    enum aiFloating {
        static var assistantAuto: String { Localization.translate(key: "AIFloating.Assistant.Auto", hash: 0xd01eed22cdba59a5) }
        static var assistantChat: String { Localization.translate(key: "AIFloating.Assistant.Chat", hash: 0x425647ed69cb33f2) }
        static func assistantDetachFrom(_ p1: String) -> String { Localization.translate(key: "AIFloating.Assistant.DetachFrom", hash: 0x8bcd8b613a0c9e28, [p1]) }
        static func assistantDetachedFrom(_ p1: String) -> String { Localization.translate(key: "AIFloating.Assistant.DetachedFrom", hash: 0x41d83949db9b1915, [p1]) }
        static var assistantHideFloatingAssistant: String { Localization.translate(key: "AIFloating.Assistant.HideFloatingAssistant", hash: 0x7524487642867539) }
        static var assistantMacApp: String { Localization.translate(key: "AIFloating.Assistant.MacApp", hash: 0x4a5d4470798a916e) }
        static var assistantNewChat: String { Localization.translate(key: "AIFloating.Assistant.NewChat", hash: 0xffdc36efa6a0df71) }
        static var assistantSkin: String { Localization.translate(key: "AIFloating.Assistant.Skin", hash: 0xefa211f79ad21b4c) }
        static var assistantStopWorkingWithApp: String { Localization.translate(key: "AIFloating.Assistant.StopWorkingWithApp", hash: 0x0ce2418a1625be75) }
    }

    enum aiRoutine {
        static var editorControllerAddChat: String { Localization.translate(key: "AIRoutine.EditorController.AddChat", hash: 0xb46c4ce34bcdef70) }
        static var editorControllerAfterYouSendAMessage: String { Localization.translate(key: "AIRoutine.EditorController.AfterYouSendAMessage", hash: 0x4f28da712122f309) }
        static var editorControllerBeforeYouEditAMessage: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouEditAMessage", hash: 0x4ec0235a2eb6f516) }
        static var editorControllerBeforeYouPostAStory: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouPostAStory", hash: 0x5b18c6772938f86d) }
        static var editorControllerBeforeYouSendACaption: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendACaption", hash: 0xc5e2fd480bb5beea) }
        static var editorControllerBeforeYouSendAMessage: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendAMessage", hash: 0x0a765e198cd56f2b) }
        static var editorControllerBeforeYouSendAPoll: String { Localization.translate(key: "AIRoutine.EditorController.BeforeYouSendAPoll", hash: 0xdbaf99278338823c) }
        static func editorControllerChatCount(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.ChatCount_other", pluralHashes: .init(zeroHolder: 0x1375be3e26ab0350, zero: 0x021a7d3244a6ac34, one: 0xdff50989e3b523a5, two: 0x5a3f1603834dd405, few: 0x811c3e1ee98f62a1, many: 0xc5ef5aaa9f45e766, other: 0x7f122b76eb90b51a), [p1]) }
        static func editorControllerChatIdentifier(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.ChatIdentifier", hash: 0x8565d513809e3aac, [p1]) }
        static var editorControllerChats: String { Localization.translate(key: "AIRoutine.EditorController.Chats", hash: 0xa9cc23438ef5d0fb) }
        static var editorControllerCheck: String { Localization.translate(key: "AIRoutine.EditorController.Check", hash: 0x361b9600b65a7671) }
        static var editorControllerChecks: String { Localization.translate(key: "AIRoutine.EditorController.Checks", hash: 0x74b6f268149584ac) }
        static var editorControllerChooseChats: String { Localization.translate(key: "AIRoutine.EditorController.ChooseChats", hash: 0x80550551b6a892f7) }
        static var editorControllerDeleteHook: String { Localization.translate(key: "AIRoutine.EditorController.DeleteHook", hash: 0x52cd296c1f96719e) }
        static var editorControllerDeleteRoutine: String { Localization.translate(key: "AIRoutine.EditorController.DeleteRoutine", hash: 0xf1be88e538d891c5) }
        static var editorControllerDone: String { Localization.translate(key: "AIRoutine.EditorController.Done", hash: 0x50f0e42be2f29be2) }
        static var editorControllerEveryChat: String { Localization.translate(key: "AIRoutine.EditorController.EveryChat", hash: 0xb9d2fadfc1a2bef1) }
        static var editorControllerEveryDay: String { Localization.translate(key: "AIRoutine.EditorController.EveryDay", hash: 0xbac903096136b25d) }
        static func editorControllerEveryDays(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.EveryDays_other", pluralHashes: .init(zeroHolder: 0x3f3f5d6c8afe260b, zero: 0x84eef8fc876942c3, one: 0x1f901e3a154c0cb3, two: 0x3e8f88cd4420e9d1, few: 0x6a0b2a378e530de2, many: 0x467bb0d68bd37a9f, other: 0x4c8915dbd2f7ad29), [p1]) }
        static var editorControllerEveryHour: String { Localization.translate(key: "AIRoutine.EditorController.EveryHour", hash: 0xa37a979437ae6861) }
        static func editorControllerEveryHours(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.EveryHours_other", pluralHashes: .init(zeroHolder: 0x0d58ab3ab4de99fc, zero: 0xad959a150052505a, one: 0x6f59110d6178da3b, two: 0x22191c9cf7a14feb, few: 0x76cbd9eea35076d2, many: 0x2c21d693312c908a, other: 0x0eadc0b1624b1400), [p1]) }
        static var editorControllerEveryMinute: String { Localization.translate(key: "AIRoutine.EditorController.EveryMinute", hash: 0x86c686dc6ecdc5b5) }
        static func editorControllerEveryMinutes(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.EveryMinutes_other", pluralHashes: .init(zeroHolder: 0x37609343d40fcf96, zero: 0x273da2f3b5946449, one: 0xa5cc32de761b4a33, two: 0x7e1cc7100e4f7a4e, few: 0xb834315e68167aa3, many: 0x6f69f69ef912777c, other: 0x1d80c118f6a36498), [p1]) }
        static var editorControllerEveryWeek: String { Localization.translate(key: "AIRoutine.EditorController.EveryWeek", hash: 0x22e1e8ca53a46e78) }
        static func editorControllerEveryWeeks(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.EveryWeeks_other", pluralHashes: .init(zeroHolder: 0x907f158b86af8e24, zero: 0x1038be8e3fcbf669, one: 0x088bed4598dc8f3a, two: 0xfe38bf07248d4579, few: 0xec3c40f608a4d869, many: 0x2bc99bee2445f13d, other: 0xd61cc4a5ea245fc2), [p1]) }
        static func editorControllerInChat(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.InChat", hash: 0xa224b4c9c6bf616a, [p1]) }
        static var editorControllerInPrivateChat: String { Localization.translate(key: "AIRoutine.EditorController.InPrivateChat", hash: 0x3501e1d98677f89b) }
        static var editorControllerInstructions: String { Localization.translate(key: "AIRoutine.EditorController.Instructions", hash: 0x70be7b44b9da2436) }
        static var editorControllerInstructionsPlaceholder: String { Localization.translate(key: "AIRoutine.EditorController.InstructionsPlaceholder", hash: 0x47d75d442bb940da) }
        static var editorControllerNextRun: String { Localization.translate(key: "AIRoutine.EditorController.NextRun", hash: 0xff636a0752f5d98e) }
        static var editorControllerNotSet: String { Localization.translate(key: "AIRoutine.EditorController.NotSet", hash: 0x845da2bc7c20a0d4) }
        static var editorControllerOnce: String { Localization.translate(key: "AIRoutine.EditorController.Once", hash: 0xd8802a267f56f04f) }
        static func editorControllerOnceAt(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.OnceAt", hash: 0xabe748392fdc689b, [p1]) }
        static var editorControllerPrompt: String { Localization.translate(key: "AIRoutine.EditorController.Prompt", hash: 0x665719be3f38debf) }
        static var editorControllerRemove: String { Localization.translate(key: "AIRoutine.EditorController.Remove", hash: 0x287bfca00750d56b) }
        static var editorControllerRemoveChatHelp: String { Localization.translate(key: "AIRoutine.EditorController.RemoveChatHelp", hash: 0x0b0eb84dc93268b9) }
        static var editorControllerRepeat: String { Localization.translate(key: "AIRoutine.EditorController.Repeat", hash: 0x4a4cadc3f21c946f) }
        static func editorControllerRepeatAround(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIRoutine.EditorController.RepeatAround", hash: 0x4444f3732e2001ed, [p1, p2]) }
        static var editorControllerRoutine: String { Localization.translate(key: "AIRoutine.EditorController.Routine", hash: 0x2ed97672f025ba39) }
        static var editorControllerRoutineName: String { Localization.translate(key: "AIRoutine.EditorController.RoutineName", hash: 0x91986d80beeea5e5) }
        static var editorControllerRunsAt: String { Localization.translate(key: "AIRoutine.EditorController.RunsAt", hash: 0xb8d2f4b01b7c2b4d) }
        static var editorControllerSave: String { Localization.translate(key: "AIRoutine.EditorController.Save", hash: 0x5a53ba106c6c64bd) }
        static var editorControllerSaving: String { Localization.translate(key: "AIRoutine.EditorController.Saving", hash: 0x618a2b3a2c42363e) }
        static var editorControllerSchedule: String { Localization.translate(key: "AIRoutine.EditorController.Schedule", hash: 0x3b198baf4bb97b45) }
        static func editorControllerSingleChat(_ p1: Int) -> String { Localization.translate(key: "AIRoutine.EditorController.SingleChat_other", pluralHashes: .init(zeroHolder: 0xfcad94fb3b5ff6be, zero: 0x6d9090295a325933, one: 0x95e9eea57ac0f848, two: 0x2c15dda3b9077fc7, few: 0xb8b99e06bc59ee84, many: 0x21a48369985e93fe, other: 0x100e2fbf8bd1c24a), [p1]) }
        static var editorControllerTitle: String { Localization.translate(key: "AIRoutine.EditorController.Title", hash: 0x376703d94aa13695) }
        static func editorControllerTwoChats(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AIRoutine.EditorController.TwoChats", hash: 0x58f09bf1f30efd82, [p1, p2]) }
        static func editorControllerWatch(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.Watch", hash: 0x6dfe393a272b1406, [p1]) }
        static func editorControllerWatchesForNewMessages(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.WatchesForNewMessages", hash: 0x2703844d60c26009, [p1]) }
        static var editorControllerWhenACallEnds: String { Localization.translate(key: "AIRoutine.EditorController.WhenACallEnds", hash: 0xfb48ce0a682f24b4) }
        static var editorControllerWhenADownloadFinishes: String { Localization.translate(key: "AIRoutine.EditorController.WhenADownloadFinishes", hash: 0x42d7a816437c6372) }
        static var editorControllerWhenAMessageArrives: String { Localization.translate(key: "AIRoutine.EditorController.WhenAMessageArrives", hash: 0x1759d44a101247f2) }
        static func editorControllerWhenAMessageArrivesIn(_ p1: String) -> String { Localization.translate(key: "AIRoutine.EditorController.WhenAMessageArrivesIn", hash: 0xa346c509d39bacdd, [p1]) }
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

    enum aiShortcut {
        static var chipMenuRemovedFromAllChats: String { Localization.translate(key: "AIShortcut.ChipMenu.RemovedFromAllChats", hash: 0x9b3163c83738cde6) }
        static var chipMenuRemovedFromLibrary: String { Localization.translate(key: "AIShortcut.ChipMenu.RemovedFromLibrary", hash: 0x154a56f789184253) }
        static var editorControllerAddStep: String { Localization.translate(key: "AIShortcut.EditorController.AddStep", hash: 0xe8fb71b2b390f81f) }
        static var editorControllerAskMeForAValue: String { Localization.translate(key: "AIShortcut.EditorController.AskMeForAValue", hash: 0x1c1df969b0000c78) }
        static var editorControllerAskTheAgent: String { Localization.translate(key: "AIShortcut.EditorController.AskTheAgent", hash: 0xf9c16a1f7eb8c218) }
        static var editorControllerConfirmFirst: String { Localization.translate(key: "AIShortcut.EditorController.ConfirmFirst", hash: 0xa021d2b3ae540954) }
        static var editorControllerConfirmStepExample: String { Localization.translate(key: "AIShortcut.EditorController.ConfirmStepExample", hash: 0x33907837e28e078e) }
        static var editorControllerContinue: String { Localization.translate(key: "AIShortcut.EditorController.Continue", hash: 0x4c811174386a3b4e) }
        static var editorControllerDeleteShortcut: String { Localization.translate(key: "AIShortcut.EditorController.DeleteShortcut", hash: 0x3ad71112d1bb076d) }
        static var editorControllerDescribeChangePlaceholder: String { Localization.translate(key: "AIShortcut.EditorController.DescribeChangePlaceholder", hash: 0x2ac0a19fe2032344) }
        static var editorControllerDescribeShortcutPlaceholder: String { Localization.translate(key: "AIShortcut.EditorController.DescribeShortcutPlaceholder", hash: 0x038023a392e0ad3b) }
        static var editorControllerEditShortcut: String { Localization.translate(key: "AIShortcut.EditorController.EditShortcut", hash: 0x398f5369d85d0b06) }
        static var editorControllerEmojiPlaceholder: String { Localization.translate(key: "AIShortcut.EditorController.EmojiPlaceholder", hash: 0xa0c08142029fd59a) }
        static var editorControllerInputStepExample: String { Localization.translate(key: "AIShortcut.EditorController.InputStepExample", hash: 0x31d137fe50de7aad) }
        static var editorControllerNamePlaceholder: String { Localization.translate(key: "AIShortcut.EditorController.NamePlaceholder", hash: 0xd03a22729aee27fc) }
        static var editorControllerNewShortcut: String { Localization.translate(key: "AIShortcut.EditorController.NewShortcut", hash: 0x70bbd3f8a7ab0cf5) }
        static var editorControllerRewriteSteps: String { Localization.translate(key: "AIShortcut.EditorController.RewriteSteps", hash: 0xb262933af391ce68) }
        static var editorControllerRunATelegramAction: String { Localization.translate(key: "AIShortcut.EditorController.RunATelegramAction", hash: 0xc4b8abb31dfc6cc6) }
        static var editorControllerSave: String { Localization.translate(key: "AIShortcut.EditorController.Save", hash: 0xfcf335b87103f7dd) }
        static var editorControllerScriptPlaceholder: String { Localization.translate(key: "AIShortcut.EditorController.ScriptPlaceholder", hash: 0x4228cb180dab9fde) }
        static var editorControllerSendToTheChat: String { Localization.translate(key: "AIShortcut.EditorController.SendToTheChat", hash: 0xf1f3dc1884e680cc) }
        static var editorControllerShowANote: String { Localization.translate(key: "AIShortcut.EditorController.ShowANote", hash: 0xdbf6f0a30ab99d09) }
        static var editorControllerShowInAllChats: String { Localization.translate(key: "AIShortcut.EditorController.ShowInAllChats", hash: 0x47d37eeb43d6f16a) }
        static var editorControllerSteps: String { Localization.translate(key: "AIShortcut.EditorController.Steps", hash: 0x6750d5c79a8cfa3a) }
        static var editorControllerStepsHelp: String { Localization.translate(key: "AIShortcut.EditorController.StepsHelp", hash: 0x04e61af772354d35) }
        static var editorControllerWriteSteps: String { Localization.translate(key: "AIShortcut.EditorController.WriteSteps", hash: 0x0afecbda5d951d45) }
        static var editorControllerWriteWithAI: String { Localization.translate(key: "AIShortcut.EditorController.WriteWithAI", hash: 0x468448e0913ed9ff) }
        static var editorControllerWritingSteps: String { Localization.translate(key: "AIShortcut.EditorController.WritingSteps", hash: 0x593dc7c2f323024b) }
        static var fast: String { Localization.translate(key: "AIShortcut.Fast", hash: 0x9954f295d2a8161b) }
        static var libraryControllerCopySuffix: String { Localization.translate(key: "AIShortcut.LibraryController.CopySuffix", hash: 0xef868494acd4b5b0) }
        static var libraryControllerDelete: String { Localization.translate(key: "AIShortcut.LibraryController.Delete", hash: 0x1fa8f58dabb21ebf) }
        static var libraryControllerInAllChats: String { Localization.translate(key: "AIShortcut.LibraryController.InAllChats", hash: 0x21b04cd0090f988e) }
        static var libraryControllerListSeparator: String { Localization.translate(key: "AIShortcut.LibraryController.ListSeparator", hash: 0x1006a1b23fc57430) }
        static var libraryControllerNewShortcut: String { Localization.translate(key: "AIShortcut.LibraryController.NewShortcut", hash: 0xe7dbef52f8298ba6) }
        static var libraryControllerShortcuts: String { Localization.translate(key: "AIShortcut.LibraryController.Shortcuts", hash: 0xde0df99b821243ed) }
        static var libraryControllerShortcutsHelp: String { Localization.translate(key: "AIShortcut.LibraryController.ShortcutsHelp", hash: 0x66f095173db49a5e) }
        static var libraryControllerStarters: String { Localization.translate(key: "AIShortcut.LibraryController.Starters", hash: 0xc330552497c66bf0) }
        static var libraryControllerYourShortcuts: String { Localization.translate(key: "AIShortcut.LibraryController.YourShortcuts", hash: 0x505059f8731928bf) }
        static func line(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "AIShortcut.Line_other", pluralHashes: .init(zeroHolder: 0xe125062fdee83743, zero: 0xe0c9257df274d364, one: 0x8a524af0a406013d, two: 0x9fc0296870293912, few: 0x173a58d4007c5f74, many: 0x264bcf4f39b9fa96, other: 0x2c4e5c281ee2f99b), [p1, p2]) }
        static var noAI: String { Localization.translate(key: "AIShortcut.NoAI", hash: 0xca100524b3a45ae8) }
        static func steps(_ p1: Int) -> String { Localization.translate(key: "AIShortcut.Steps_other", pluralHashes: .init(zeroHolder: 0xef6b2c71c943c69d, zero: 0x7281895d9c44acf8, one: 0x9a822b2a93276310, two: 0x858ea967dc4cefed, few: 0x53f0f48c1b09c992, many: 0x1e446fa2614f4042, other: 0x21c3e6d1f4e84b58), [p1]) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum chat {
        static var transcriptionListening: String { Localization.translate(key: "Chat.Transcription.Listening", hash: 0xd1175754c188005f) }
    }

    enum dictator {
        static func controllerDictatorIsInstalled(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.DictatorIsInstalled", hash: 0x9d848758a3c3f252, [p1]) }
        static func controllerDictatorWasUpdatedTo(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.DictatorWasUpdatedTo", hash: 0x5ed93b4f98098d29, [p1]) }
        static func controllerDownloading(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.Downloading", hash: 0xfe5767dcb555a60f, [p1]) }
        static func controllerUpdateAvailableInfo(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.UpdateAvailableInfo", hash: 0xf9cbcc1d8cd29f8d, [p1]) }
        static func controllerUpdateAvailableReleaseInfo(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.UpdateAvailableReleaseInfo", hash: 0x08c0aa71a6d87b85, [p1]) }
        static func controllerUpdateTo(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.UpdateTo", hash: 0x84687f9ed9a78af5, [p1]) }
        static func controllerVersion(_ p1: String) -> String { Localization.translate(key: "Dictator.Controller.Version", hash: 0x2a1d009fe053df11, [p1]) }
        static func installerLocalBuild(_ p1: String) -> String { Localization.translate(key: "Dictator.Installer.LocalBuild", hash: 0x073b7268bead3068, [p1]) }
        static func installerVersionBuild(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Dictator.Installer.VersionBuild", hash: 0xd3cf7c2ab720c926, [p1, p2]) }
    }

    enum localAgent {
        static func clientCouldNotReachTheLocalAgent(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Client.CouldNotReachTheLocalAgent", hash: 0x2a26c482dc592725, [p1]) }
        static func clientLocalAgentFailed(_ p1: String) -> String { Localization.translate(key: "LocalAgent.Client.LocalAgentFailed", hash: 0x47f1afffd7db9697, [p1]) }
        static var clientLocalAgentIsNotRunningOpenDictatorOn: String { Localization.translate(key: "LocalAgent.Client.LocalAgentIsNotRunningOpenDictatorOn", hash: 0x2b93ec11f933b9bb) }
        static var clientStopped: String { Localization.translate(key: "LocalAgent.Client.Stopped", hash: 0x9f863d2f7304e28d) }
        static var harnessModelsDaily: String { Localization.translate(key: "LocalAgent.HarnessModels.Daily", hash: 0xb97bd34536766b43) }
        static func harnessModelsEveryDays(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryDays_other", pluralHashes: .init(zeroHolder: 0x6405d2ec3c5d7497, zero: 0xe142187897514a3a, one: 0x5fdd35df126bc1d8, two: 0x991106b251e298cb, few: 0x730ab1607cc31588, many: 0x18341ac2fe1e2cca, other: 0xe296dad332728b13), [p1]) }
        static func harnessModelsEveryHours(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryHours_other", pluralHashes: .init(zeroHolder: 0xd1d632e33485b1e2, zero: 0xbca3f0e724ed843c, one: 0x3cd4d357172e9774, two: 0x900aebf442448426, few: 0x05a44c0f6fdefd94, many: 0x5ea7c83f7a4195b6, other: 0xda3fd7aa6d9f20ba), [p1]) }
        static func harnessModelsEveryMinutes(_ p1: Int) -> String { Localization.translate(key: "LocalAgent.HarnessModels.EveryMinutes_other", pluralHashes: .init(zeroHolder: 0x3a43da952ea3dcbc, zero: 0x0c9a961c0aa4729c, one: 0xa538e1e2a8bf8ae6, two: 0xfab7ac1fd3b89e61, few: 0xc20f0236177d4ff4, many: 0x7995681b4225f519, other: 0x7b8e7659f9d3d2c4), [p1]) }
        static var harnessModelsPaused: String { Localization.translate(key: "LocalAgent.HarnessModels.Paused", hash: 0x9251e329182099ab) }
        static var statusUpdateAvailable: String { Localization.translate(key: "LocalAgent.Status.UpdateAvailable", hash: 0x2bc65c489a91d7a0) }
        static var statusUpdateFailed: String { Localization.translate(key: "LocalAgent.Status.UpdateFailed", hash: 0x01e33e7c510c4c0a) }
        static var statusUpdateReady: String { Localization.translate(key: "LocalAgent.Status.UpdateReady", hash: 0xaca25dd2455b28b0) }
        static var statusUpdating: String { Localization.translate(key: "LocalAgent.Status.Updating", hash: 0xca4172c129880a62) }
    }

    enum lockdown {
        static var assistantReadOnlyInfo: String { Localization.translate(key: "Lockdown.Assistant.ReadOnlyInfo", hash: 0xeeddcd5e88faa8f2) }
        static var blockedAssistant: String { Localization.translate(key: "Lockdown.Blocked.Assistant", hash: 0xa284c7dd4d3ffb22) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum voiceOver {
        static var aiAssistantStartNewChat: String { Localization.translate(key: "VoiceOver.AIAssistant.StartNewChat", hash: 0x936386bcabe438b0) }
        static func chatUnreadMessages(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.UnreadMessages_other", pluralHashes: .init(zeroHolder: 0x233fff467b67265f, zero: 0x50fd96e3f2617ee4, one: 0xd1177e06ad7973b8, two: 0x1d6523fba919eb18, few: 0x714c6c8bb71e1f50, many: 0xb7733770d3c09c0d, other: 0x1641f2e260c902c8), [p1]) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
    }
}
