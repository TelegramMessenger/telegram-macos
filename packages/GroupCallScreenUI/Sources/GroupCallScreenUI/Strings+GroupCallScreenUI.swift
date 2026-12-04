import Foundation
import Localization

enum L {
    enum alert {
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
        static var yes: String { Localization.translate(key: "Alert.Yes", hash: 0xba3abfa11edadfbc) }
    }

    enum call {
        static var groupCall: String { Localization.translate(key: "Call.GroupCall", hash: 0xd917f4e3a65dd55f) }
        static func privacyErrorMessage(_ p1: String) -> String { Localization.translate(key: "Call.PrivacyErrorMessage", hash: 0xa00d2c91abecd688, [p1]) }
    }

    enum callSettings {
        static var deviceDefault: String { Localization.translate(key: "CallSettings.Device.Default", hash: 0xfc8a9d09accc31e7) }
        static var inputLevel: String { Localization.translate(key: "CallSettings.InputLevel", hash: 0x2a0f6a216f03c8e7) }
        static var inputText: String { Localization.translate(key: "CallSettings.Input.Text", hash: 0x2d219d6d14b76c2e) }
        static var inputTitle: String { Localization.translate(key: "CallSettings.Input.Title", hash: 0x3a0f9589c9a45c7a) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum groupCall {
        static var encryptionKeyInfo: String { Localization.translate(key: "GroupCall.EncryptionKey.Info", hash: 0x6479e074f6563e8f) }
        static var endToEndTitle: String { Localization.translate(key: "GroupCall.EndToEnd.Title", hash: 0x2d08b750201a1f7d) }
        static var endToEndTitleShort: String { Localization.translate(key: "GroupCall.EndToEnd.TitleShort", hash: 0xe22e63d590bdc99e) }
        static var inputPlaceholder: String { Localization.translate(key: "GroupCall.Input.Placeholder", hash: 0x19d15b544506c375) }
        static var inviteLinksShareLink: String { Localization.translate(key: "GroupCall.InviteLinks.ShareLink", hash: 0xd834491265a9521e) }
        static var settingsEnableMessages: String { Localization.translate(key: "GroupCall.Settings.EnableMessages", hash: 0x9a16b238a7b2a02d) }
        static var statusBarStartScreen: String { Localization.translate(key: "GroupCall.StatusBar.StartScreen", hash: 0x70c60549d6cbd5eb) }
        static var statusBarStartVideo: String { Localization.translate(key: "GroupCall.StatusBar.StartVideo", hash: 0x5a069d5ba5bfefec) }
        static var statusBarStopScreen: String { Localization.translate(key: "GroupCall.StatusBar.StopScreen", hash: 0x1003d80a1262cf57) }
        static var statusBarStopVideo: String { Localization.translate(key: "GroupCall.StatusBar.StopVideo", hash: 0x2c510c9358ad0ed5) }
        static var titleViewLiveCaptions: String { Localization.translate(key: "GroupCall.TitleView.LiveCaptions", hash: 0xdad68d5665373b79) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum navigation {
        static var close: String { Localization.translate(key: "Navigation.Close", hash: 0x0f8046ea7253d2de) }
    }

    enum peer {
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
    }

    enum requestAcces {
        static var errorConirmSettings: String { Localization.translate(key: "RequestAcces.Error.Conirm.Settings", hash: 0x5275074c351b6b24) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum text {
        static var copy: String { Localization.translate(key: "Text.Copy", hash: 0x20da3902280f6905) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceChat {
        static var alertRecording: String { Localization.translate(key: "VoiceChat.Alert.Recording", hash: 0x0067399c9f89dd32) }
        static var anonymousDisabledAlertText: String { Localization.translate(key: "VoiceChat.AnonymousDisabledAlertText", hash: 0xeee5cd563c6e94b6) }
        static var chatFullAlertText: String { Localization.translate(key: "VoiceChat.ChatFullAlertText", hash: 0x18b79dbfedd1bb35) }
        static var conferenceDiscardInvite: String { Localization.translate(key: "VoiceChat.Conference.DiscardInvite", hash: 0x8c646dcafbce680d) }
        static var conferenceStopCalling: String { Localization.translate(key: "VoiceChat.Conference.StopCalling", hash: 0x0a673ba29da046c7) }
        static var downHand: String { Localization.translate(key: "VoiceChat.DownHand", hash: 0xc1481ffcc093fa7f) }
        static var endOK: String { Localization.translate(key: "VoiceChat.End.OK", hash: 0xfa56443df68b5e17) }
        static var endText: String { Localization.translate(key: "VoiceChat.End.Text", hash: 0x206161f356c4fae6) }
        static var endThird: String { Localization.translate(key: "VoiceChat.End.Third", hash: 0x46c8bd8481e42079) }
        static var endTitle: String { Localization.translate(key: "VoiceChat.End.Title", hash: 0x2ccf11cc19816ac1) }
        static var inviteAddMember: String { Localization.translate(key: "VoiceChat.Invite.AddMember", hash: 0xe29c39a930b29793) }
        static var inviteChannelsTitle: String { Localization.translate(key: "VoiceChat.Invite.Channels.Title", hash: 0xe588616da6bc3f35) }
        static var inviteChats: String { Localization.translate(key: "VoiceChat.Invite.Chats", hash: 0xf5c468362396cd9e) }
        static var inviteConferenceTitle: String { Localization.translate(key: "VoiceChat.Invite.Conference.Title", hash: 0xc7dcd8232f6c3f89) }
        static var inviteConfirmHeader: String { Localization.translate(key: "VoiceChat.Invite.Confirm.Header", hash: 0x979afe2833c265d5) }
        static var inviteConfirmOK: String { Localization.translate(key: "VoiceChat.Invite.Confirm.OK", hash: 0x1eb75463b7233136) }
        static var inviteConfirmText: String { Localization.translate(key: "VoiceChat.Invite.Confirm.Text", hash: 0x3f8c7b9335d2bb5c) }
        static var inviteConfirmThird: String { Localization.translate(key: "VoiceChat.Invite.Confirm.Third", hash: 0xb183cb692dca7d01) }
        static var inviteContacts: String { Localization.translate(key: "VoiceChat.Invite.Contacts", hash: 0xa14a95ee35d432c6) }
        static var inviteCopyInviteLink: String { Localization.translate(key: "VoiceChat.Invite.CopyInviteLink", hash: 0xb9ac0e8ba99461d9) }
        static var inviteCopyListenersLink: String { Localization.translate(key: "VoiceChat.Invite.CopyListenersLink", hash: 0xd5ffe5e016c60330) }
        static var inviteCopySpeakersLink: String { Localization.translate(key: "VoiceChat.Invite.CopySpeakersLink", hash: 0x5d75b80f1b8efecb) }
        static var inviteGlobalSearch: String { Localization.translate(key: "VoiceChat.Invite.GlobalSearch", hash: 0xcdbcaf7554ff05ca) }
        static var inviteGroupMembers: String { Localization.translate(key: "VoiceChat.Invite.GroupMembers", hash: 0xd6c2c5c082012397) }
        static var inviteInvite: String { Localization.translate(key: "VoiceChat.Invite.Invite", hash: 0x54fd45742ba09725) }
        static var inviteInviteMembers: String { Localization.translate(key: "VoiceChat.Invite.InviteMembers", hash: 0x2b5c16678e00c033) }
        static var inviteMemberToGroupFirstAdd: String { Localization.translate(key: "VoiceChat.InviteMemberToGroupFirstAdd", hash: 0x2bfd0a75329ba9fa) }
        static func inviteMemberToGroupFirstText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "VoiceChat.InviteMemberToGroupFirstText", hash: 0x308f8c09d5c3baeb, [p1, p2]) }
        static var inviteTitle: String { Localization.translate(key: "VoiceChat.Invite.Title", hash: 0xe00d186fe9f6b0db) }
        static func joinAsChannel(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.JoinAs.Channel_other", pluralHashes: .init(zeroHolder: 0x88c27852345eda22, zero: 0x7f93d3b3b8a10ac0, one: 0x309741ee453303ad, two: 0x404baf0dac66061e, few: 0x8386026c2a8b74c6, many: 0xe95668c284f17423, other: 0x06947e2584efd5bd), [p1]) }
        static func joinAsGroup(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.JoinAs.Group_other", pluralHashes: .init(zeroHolder: 0xe25b26cb64f5005f, zero: 0xc283373d733df21b, one: 0x77c25266e74fe9f3, two: 0x3c87b31e151d594d, few: 0x4bfbc1b073bead8f, many: 0x5029929dbfae72b0, other: 0x7d57d1628156547e), [p1]) }
        static var leaveGrupCall: String { Localization.translate(key: "VoiceChat.LeaveGrupCall", hash: 0x0f55a60f4f9ffb71) }
        static var muteForMe: String { Localization.translate(key: "VoiceChat.MuteForMe", hash: 0xd643e7203845481d) }
        static var mutePeer: String { Localization.translate(key: "VoiceChat.MutePeer", hash: 0x4bc027419baec736) }
        static var pinScreencast: String { Localization.translate(key: "VoiceChat.PinScreencast", hash: 0xc119d04b783553b9) }
        static var pinVideo: String { Localization.translate(key: "VoiceChat.PinVideo", hash: 0xeaa15c7a8420e6f0) }
        static var recordingStartOK: String { Localization.translate(key: "VoiceChat.Recording.Start.OK", hash: 0x22a9ff830116c1b8) }
        static var recordingStartText1: String { Localization.translate(key: "VoiceChat.Recording.Start.Text1", hash: 0xe2b4819263e1bac4) }
        static var recordingStartTitle: String { Localization.translate(key: "VoiceChat.Recording.Start.Title", hash: 0x2e8c06a960b1804c) }
        static var recordingStopOK: String { Localization.translate(key: "VoiceChat.Recording.Stop.OK", hash: 0xe58f844580dc6ed2) }
        static var recordingStopText: String { Localization.translate(key: "VoiceChat.Recording.Stop.Text", hash: 0x67c065d24df95634) }
        static var recordingStopTitle: String { Localization.translate(key: "VoiceChat.Recording.Stop.Title", hash: 0xef2b526f88cd173f) }
        static var removePeer: String { Localization.translate(key: "VoiceChat.RemovePeer", hash: 0xa338cdb10153423a) }
        static func removePeerConfirm(_ p1: String) -> String { Localization.translate(key: "VoiceChat.RemovePeer.Confirm", hash: 0x9681bd89a04658d8, [p1]) }
        static var removePeerConfirmCancel: String { Localization.translate(key: "VoiceChat.RemovePeer.Confirm.Cancel", hash: 0x053d8c6a1bc6803c) }
        static func removePeerConfirmChannel(_ p1: String) -> String { Localization.translate(key: "VoiceChat.RemovePeer.Confirm.Channel", hash: 0xc8a89236d9ae1d53, [p1]) }
        static var removePeerConfirmOK: String { Localization.translate(key: "VoiceChat.RemovePeer.Confirm.OK", hash: 0x037d6039cb0bced6) }
        static var removeReminder: String { Localization.translate(key: "VoiceChat.RemoveReminder", hash: 0x9d92632777ef8706) }
        static var requestAccess: String { Localization.translate(key: "VoiceChat.RequestAccess", hash: 0x424b2c075f27ff14) }
        static var rtmpDesc: String { Localization.translate(key: "VoiceChat.RTMP.Desc", hash: 0x5ad09fd28dcb6c1d) }
        static var rtmpError: String { Localization.translate(key: "VoiceChat.RTMP.Error", hash: 0x101bf9be559e16f5) }
        static var rtmpInfo: String { Localization.translate(key: "VoiceChat.RTMP.Info", hash: 0x913da51d794e73d0) }
        static var rtmpOk: String { Localization.translate(key: "VoiceChat.RTMP.OK", hash: 0xf890397119afba65) }
        static var rtmpRevoke: String { Localization.translate(key: "VoiceChat.RTMP.Revoke", hash: 0xbba9cd24f75d91bf) }
        static var rtmpRevokeInfo: String { Localization.translate(key: "VoiceChat.RTMP.Revoke.Info", hash: 0xe2a5ccfd161866b9) }
        static var rtmpServerURL: String { Localization.translate(key: "VoiceChat.RTMP.ServerURL", hash: 0xc39ffe7e053b77f7) }
        static var rtmpStreamKey: String { Localization.translate(key: "VoiceChat.RTMP.StreamKey", hash: 0x4dcb14c1d4b9286a) }
        static var rtmpTitle: String { Localization.translate(key: "VoiceChat.RTMP.Title", hash: 0xd38125e4fd7d3852) }
        static func rtmpViewerError(_ p1: String) -> String { Localization.translate(key: "VoiceChat.RTMP.ViewerError", hash: 0xff298584322664d9, [p1]) }
        static var scheduledHeader: String { Localization.translate(key: "VoiceChat.Scheduled.Header", hash: 0x079a930cd66e1347) }
        static var scheduledHeaderLate: String { Localization.translate(key: "VoiceChat.Scheduled.HeaderLate", hash: 0x6405c175e9258be2) }
        static var screencastConfirmHeader: String { Localization.translate(key: "VoiceChat.Screencast.Confirm.Header", hash: 0x6915c1e5c80d3725) }
        static var screencastConfirmOK: String { Localization.translate(key: "VoiceChat.Screencast.Confirm.OK", hash: 0x403b52a116af520e) }
        static func screencastConfirmText(_ p1: String) -> String { Localization.translate(key: "VoiceChat.Screencast.Confirm.Text", hash: 0x257c8ada468db651, [p1]) }
        static var screencastPaused: String { Localization.translate(key: "VoiceChat.Screencast.Paused", hash: 0xed5a9ae603773eda) }
        static var setReminder: String { Localization.translate(key: "VoiceChat.SetReminder", hash: 0xce0986d66f57fbec) }
        static var settings: String { Localization.translate(key: "VoiceChat.Settings", hash: 0x120fc7804ab9877e) }
        static var settingsAllMembers: String { Localization.translate(key: "VoiceChat.Settings.AllMembers", hash: 0xbd7a881395ac1d30) }
        static var settingsDisplayAsPersonalAccount: String { Localization.translate(key: "VoiceChat.Settings.DisplayAs.PersonalAccount", hash: 0x03454d8b7b667746) }
        static var settingsDisplayAsTitle: String { Localization.translate(key: "VoiceChat.Settings.DisplayAs.Title", hash: 0x45f799a5bf9859bb) }
        static var settingsEnd: String { Localization.translate(key: "VoiceChat.Settings.End", hash: 0xbb6e9234a3089cab) }
        static var settingsEndConfirm: String { Localization.translate(key: "VoiceChat.Settings.End.Confirm", hash: 0xf1650f59ec07fb97) }
        static var settingsEndConfirmOK: String { Localization.translate(key: "VoiceChat.Settings.End.Confirm.OK", hash: 0x7f98e109fe7b4a9c) }
        static var settingsEndConfirmTitle: String { Localization.translate(key: "VoiceChat.Settings.End.Confirm.Title", hash: 0xdab5dd23de02990b) }
        static var settingsInputMode: String { Localization.translate(key: "VoiceChat.Settings.InputMode", hash: 0xe8fe9f939a5f5706) }
        static var settingsInputModeAlways: String { Localization.translate(key: "VoiceChat.Settings.InputMode.Always", hash: 0xce129b69b0582121) }
        static var settingsInputModePushToTalk: String { Localization.translate(key: "VoiceChat.Settings.InputMode.PushToTalk", hash: 0x1c5363aa45466e64) }
        static var settingsNoiseSuppression: String { Localization.translate(key: "VoiceChat.Settings.NoiseSuppression", hash: 0x008c6458c9d7058d) }
        static var settingsOnlyAdmins: String { Localization.translate(key: "VoiceChat.Settings.OnlyAdmins", hash: 0x25444a7f34d6f761) }
        static var settingsOutput: String { Localization.translate(key: "VoiceChat.Settings.Output", hash: 0xce0b6e31c825eee4) }
        static var settingsOutputDevice: String { Localization.translate(key: "VoiceChat.Settings.Output.Device", hash: 0xb2f69ccb8f38f373) }
        static var settingsPerformanceDesc: String { Localization.translate(key: "VoiceChat.Settings.Performance.Desc", hash: 0xae311ca405ac409c) }
        static var settingsPerformanceHeader: String { Localization.translate(key: "VoiceChat.Settings.Performance.Header", hash: 0xa9d06870e951d116) }
        static var settingsPermissionsTitle: String { Localization.translate(key: "VoiceChat.Settings.Permissions.Title", hash: 0xcdd82b74346230a8) }
        static var settingsPushToTalk: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk", hash: 0x712b7e8655964770) }
        static var settingsPushToTalkAccess: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.Access", hash: 0x16ce145407b391ed) }
        static var settingsPushToTalkDesc: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.Desc", hash: 0xe57336160e930b55) }
        static var settingsPushToTalkEditKeybind: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.EditKeybind", hash: 0x2a30a104ca9e8588) }
        static var settingsPushToTalkEnabled: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.Enabled", hash: 0x52da1f465b1ae059) }
        static var settingsPushToTalkStopRecording: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.StopRecording", hash: 0x9cb65bdcc53f2cf0) }
        static var settingsPushToTalkTitle: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.Title", hash: 0xca7dcade04a33fb2) }
        static var settingsPushToTalkUndefined: String { Localization.translate(key: "VoiceChat.Settings.PushToTalk.Undefined", hash: 0x54821d3b1f06051d) }
        static var settingsRTMP: String { Localization.translate(key: "VoiceChat.Settings.RTMP", hash: 0xc2df1d2b6fd1b591) }
        static var settingsRecordIncludeVideo: String { Localization.translate(key: "VoiceChat.Settings.Record.IncludeVideo", hash: 0x9cbc9fbcaffdb4cf) }
        static var settingsRecordOrientationLandscape: String { Localization.translate(key: "VoiceChat.Settings.Record.Orientation.Landscape", hash: 0xf441c00204ec8b62) }
        static var settingsRecordOrientationPortrait: String { Localization.translate(key: "VoiceChat.Settings.Record.Orientation.Portrait", hash: 0x3f1c00041720baf6) }
        static var settingsResetLink: String { Localization.translate(key: "VoiceChat.Settings.ResetLink", hash: 0x0a94ecd72696e236) }
        static var settingsResetLinkSuccess: String { Localization.translate(key: "VoiceChat.Settings.ResetLink.Success", hash: 0xb69ab13c3d40c6cf) }
        static var settingsTitlePlaceholder: String { Localization.translate(key: "VoiceChat.Settings.Title.Placeholder", hash: 0x33c8ca84c6738950) }
        static var shareInviteLink: String { Localization.translate(key: "VoiceChat.ShareInviteLink", hash: 0x740792dccb50839e) }
        static var shareScreenMutedError: String { Localization.translate(key: "VoiceChat.ShareScreen.MutedError", hash: 0xb1117087f99c2d81) }
        static var shareVideoMutedError: String { Localization.translate(key: "VoiceChat.ShareVideo.MutedError", hash: 0x59983d3876eb952f) }
        static var sharingPlaceholder: String { Localization.translate(key: "VoiceChat.Sharing.Placeholder", hash: 0x1f8fbe9ce7b6a3a0) }
        static var sharingStop: String { Localization.translate(key: "VoiceChat.Sharing.Stop", hash: 0x0af744de8e239edf) }
        static var startNow: String { Localization.translate(key: "VoiceChat.StartNow", hash: 0x3d3a1bbe5b8c4cfb) }
        static var startRecording: String { Localization.translate(key: "VoiceChat.StartRecording", hash: 0x7081bc8ddc99c06e) }
        static var statusCalling: String { Localization.translate(key: "VoiceChat.Status.Calling", hash: 0x4c66d9b5885ca139) }
        static var statusConnecting: String { Localization.translate(key: "VoiceChat.Status.Connecting", hash: 0xeab6ef7bc3552497) }
        static var statusInvited: String { Localization.translate(key: "VoiceChat.Status.Invited", hash: 0x112115640da64fe3) }
        static var statusListening: String { Localization.translate(key: "VoiceChat.Status.Listening", hash: 0x5f91e9cddfc935d7) }
        static var statusLoading: String { Localization.translate(key: "VoiceChat.Status.Loading", hash: 0xa9eca4bbc1d62be2) }
        static func statusMembers(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.Status.Members_other", pluralHashes: .init(zeroHolder: 0x2325042f08989a62, zero: 0x676f1b5608407d70, one: 0x91c43dc1e60c3706, two: 0x2430c59bf2952707, few: 0xf3f1131f3906a627, many: 0x00de31759a82d4a3, other: 0x4de1a58bc20b3bea), [p1]) }
        static var statusMuted: String { Localization.translate(key: "VoiceChat.Status.Muted", hash: 0x9cb7b43ee865aad3) }
        static var statusMutedForYou: String { Localization.translate(key: "VoiceChat.Status.MutedForYou", hash: 0xce21700d0466bdcd) }
        static var statusScreensharing: String { Localization.translate(key: "VoiceChat.Status.Screensharing", hash: 0x0e81ff274ec1c7f9) }
        static var statusSpeaking: String { Localization.translate(key: "VoiceChat.Status.Speaking", hash: 0xb3dc96b5c15ce299) }
        static var statusStream: String { Localization.translate(key: "VoiceChat.Status.Stream", hash: 0x314c9d8260f4bcf2) }
        static func statusViewers(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.Status.Viewers_other", pluralHashes: .init(zeroHolder: 0xad18ad620cfc7b44, zero: 0x98c21da5f661613b, one: 0x9216e5f13f00d36f, two: 0x08f74f003f23b419, few: 0xd6dc4543f11b2dfd, many: 0x6d18bb3d27ab2288, other: 0xea913549c990ed1d), [p1]) }
        static var statusWantsSpeak: String { Localization.translate(key: "VoiceChat.Status.WantsSpeak", hash: 0x929941e881841941) }
        static var statusYou: String { Localization.translate(key: "VoiceChat.Status.You", hash: 0x8b1fc83362a93e1e) }
        static var stopRecording: String { Localization.translate(key: "VoiceChat.StopRecording", hash: 0xa609457454d93615) }
        static var titleScheduled: String { Localization.translate(key: "VoiceChat.Title.Scheduled", hash: 0xdbe2a5c2edf639cd) }
        static var titleScheduledSoon: String { Localization.translate(key: "VoiceChat.Title.Scheduled.Soon", hash: 0x047c638569b9feb1) }
        static var toastStop: String { Localization.translate(key: "VoiceChat.Toast.Stop", hash: 0x7f01da77ba35f212) }
        static var toastYouCanSpeak: String { Localization.translate(key: "VoiceChat.Toast.YouCanSpeak", hash: 0x8f4172fcb8fefe96) }
        static var tooltipEnableCamera: String { Localization.translate(key: "VoiceChat.Tooltip.EnableCamera", hash: 0x4c0351a727f282db) }
        static var tooltipEnableMicro: String { Localization.translate(key: "VoiceChat.Tooltip.EnableMicro", hash: 0xda7c4f81bbfa067c) }
        static func tooltipErrorScreenUnavailable(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.Tooltip.Error.ScreenUnavailable", hash: 0xb819377c2715424b, [p1]) }
        static func tooltipErrorVideoUnavailable(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.Tooltip.Error.VideoUnavailable", hash: 0x77cc46e625287f50, [p1]) }
        static func tooltipIsSpeaking(_ p1: String) -> String { Localization.translate(key: "VoiceChat.Tooltip.IsSpeaking", hash: 0x507f5a0730d6d75a, [p1]) }
        static var tooltipNoCameraFound: String { Localization.translate(key: "VoiceChat.Tooltip.NoCameraFound", hash: 0x132d034bd6950744) }
        static var tooltipPinWindow: String { Localization.translate(key: "VoiceChat.Tooltip.PinWindow", hash: 0x008bd48ae558978a) }
        static var tooltipScreencastFailed: String { Localization.translate(key: "VoiceChat.Tooltip.ScreencastFailed", hash: 0xf9f1fe9339a19ce3) }
        static var tooltipShareScreen: String { Localization.translate(key: "VoiceChat.Tooltip.ShareScreen", hash: 0x42eca72a2c0e88f1) }
        static var tooltipShareVideo: String { Localization.translate(key: "VoiceChat.Tooltip.ShareVideo", hash: 0xff07151cc61b519a) }
        static var tooltipStopScreen: String { Localization.translate(key: "VoiceChat.Tooltip.StopScreen", hash: 0x5a8c25f99c601160) }
        static var tooltipStopVideo: String { Localization.translate(key: "VoiceChat.Tooltip.StopVideo", hash: 0x33d884f5fb223876) }
        static var tooltipSubscribe: String { Localization.translate(key: "VoiceChat.Tooltip.Subscribe", hash: 0x3451da0053bb6742) }
        static var tooltipUnpinWindow: String { Localization.translate(key: "VoiceChat.Tooltip.UnpinWindow", hash: 0xfa06f046ec828201) }
        static var tooltipVideoFailed: String { Localization.translate(key: "VoiceChat.Tooltip.VideoFailed", hash: 0x6cc223b42e346b0f) }
        static var unmuteForMe: String { Localization.translate(key: "VoiceChat.UnmuteForMe", hash: 0x4a6a4f120c3e2212) }
        static var unmutePeer: String { Localization.translate(key: "VoiceChat.UnmutePeer", hash: 0x6c457d8db0a48c71) }
        static var unpinScreencast: String { Localization.translate(key: "VoiceChat.UnpinScreencast", hash: 0x11450db597df27d5) }
        static var unpinVideo: String { Localization.translate(key: "VoiceChat.UnpinVideo", hash: 0x777c08037949e34c) }
        static var videoPaused: String { Localization.translate(key: "VoiceChat.Video.Paused", hash: 0xa0d93dac60ac9cee) }
        static var videoStreamMessage: String { Localization.translate(key: "VoiceChat.Video.Stream.Message", hash: 0xd47d0b4e102b206e) }
        static var videoStreamScreencast: String { Localization.translate(key: "VoiceChat.Video.Stream.Screencast", hash: 0x5d58762220cea72e) }
        static var videoStreamVideo: String { Localization.translate(key: "VoiceChat.Video.Stream.Video", hash: 0xfae10a5f336b4d1b) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonCall: String { Localization.translate(key: "VoiceOver.Common.Call", hash: 0x96280bd1f9411082) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonEndCall: String { Localization.translate(key: "VoiceOver.Common.EndCall", hash: 0x050e2e3fe8cd7be2) }
        static var commonExitFullscreen: String { Localization.translate(key: "VoiceOver.Common.ExitFullscreen", hash: 0x8c609c066aa35a5c) }
        static var commonFullscreen: String { Localization.translate(key: "VoiceOver.Common.Fullscreen", hash: 0xab71ffc412de99a1) }
        static var commonHide: String { Localization.translate(key: "VoiceOver.Common.Hide", hash: 0x6213a2b54d9898ef) }
        static var commonInvite: String { Localization.translate(key: "VoiceOver.Common.Invite", hash: 0x3c836fee2c1b280c) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonOff: String { Localization.translate(key: "VoiceOver.Common.Off", hash: 0xa810df38600ae06b) }
        static var commonOn: String { Localization.translate(key: "VoiceOver.Common.On", hash: 0x4516f3981bccf82d) }
        static var commonPin: String { Localization.translate(key: "VoiceOver.Common.Pin", hash: 0x954746f75a5f6722) }
        static var commonRaiseHand: String { Localization.translate(key: "VoiceOver.Common.RaiseHand", hash: 0xc4d1a2a85656be2e) }
        static var commonRecording: String { Localization.translate(key: "VoiceOver.Common.Recording", hash: 0xb6878f2a0bb16697) }
        static var commonSettings: String { Localization.translate(key: "VoiceOver.Common.Settings", hash: 0x80dde176c354be0f) }
        static var commonShareScreen: String { Localization.translate(key: "VoiceOver.Common.ShareScreen", hash: 0x226a43aa893c508d) }
        static var commonShow: String { Localization.translate(key: "VoiceOver.Common.Show", hash: 0x1deee0079c6148d3) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var commonUnpin: String { Localization.translate(key: "VoiceOver.Common.Unpin", hash: 0x782b210f37b3ebb1) }
        static var commonVideoCall: String { Localization.translate(key: "VoiceOver.Common.VideoCall", hash: 0x5e59d091f4bd46d7) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }

    enum voiecChat {
        static var settingsRecordLiveTitle: String { Localization.translate(key: "VoiecChat.Settings.Record.Live.Title", hash: 0x883e5e767a6f8c92) }
        static var settingsRecordPlaceholder1: String { Localization.translate(key: "VoiecChat.Settings.Record.Placeholder1", hash: 0x0f41ef2b57d3f15d) }
        static var settingsRecordTitle: String { Localization.translate(key: "VoiecChat.Settings.Record.Title", hash: 0xe762cd75033b05f2) }
        static var settingsRecordVideoTitle: String { Localization.translate(key: "VoiecChat.Settings.Record.Video.Title", hash: 0x34ee5b5e46b1e9b5) }
    }
}
