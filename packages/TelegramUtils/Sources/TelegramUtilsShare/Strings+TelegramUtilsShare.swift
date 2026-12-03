import Foundation
import Localization

enum L {
    enum channel {
        static var persmissionDeniedSendFileDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.DefaultRestrictedText", hash: 0x742cae2c85a84a06) }
        static var persmissionDeniedSendFileForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.Forever", hash: 0xb3646eaf795a272a) }
        static func persmissionDeniedSendFileUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.Until", hash: 0xefaa4e067a0a2466, [p1]) }
        static var persmissionDeniedSendGifsDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.DefaultRestrictedText", hash: 0xbf9341f11f310370) }
        static var persmissionDeniedSendGifsForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.Forever", hash: 0x713dbf8497c2722e) }
        static func persmissionDeniedSendGifsUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.Until", hash: 0xa1921688df52620e, [p1]) }
        static var persmissionDeniedSendInlineDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.DefaultRestrictedText", hash: 0x8d9daa57331f3907) }
        static var persmissionDeniedSendInlineForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.Forever", hash: 0xb30211a73faa4cc6) }
        static func persmissionDeniedSendInlineUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.Until", hash: 0xde490dbba31708dd, [p1]) }
        static var persmissionDeniedSendInstantVideoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.DefaultRestrictedText", hash: 0x23122ad1a9f6aebc) }
        static var persmissionDeniedSendInstantVideoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.Forever", hash: 0x6334dec9bcbdcd67) }
        static func persmissionDeniedSendInstantVideoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.Until", hash: 0xc0e76e4e66281787, [p1]) }
        static var persmissionDeniedSendMediaDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.DefaultRestrictedText", hash: 0x4eac4fe6ccc9cd36) }
        static var persmissionDeniedSendMediaForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.Forever", hash: 0x990f27ba7af5dee1) }
        static func persmissionDeniedSendMediaUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.Until", hash: 0xf7a5d82f1cb45ce2, [p1]) }
        static var persmissionDeniedSendMessagesDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText", hash: 0xd951f065210d0b8e) }
        static var persmissionDeniedSendMessagesForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.Forever", hash: 0x70e54d4cfc260de8) }
        static func persmissionDeniedSendMessagesUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.Until", hash: 0x8d98e02ba0e0a4c7, [p1]) }
        static var persmissionDeniedSendMusicDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.DefaultRestrictedText", hash: 0x461270ba9440ba34) }
        static var persmissionDeniedSendMusicForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.Forever", hash: 0x71fffa6e6f75e73a) }
        static func persmissionDeniedSendMusicUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.Until", hash: 0x982f0d66ea2e6ac3, [p1]) }
        static var persmissionDeniedSendPhotoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.DefaultRestrictedText", hash: 0xdf43d20fdf206227) }
        static var persmissionDeniedSendPhotoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.Forever", hash: 0x31fa7173e42bbaab) }
        static func persmissionDeniedSendPhotoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.Until", hash: 0xb9196a4f01f82ec4, [p1]) }
        static var persmissionDeniedSendPollDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.DefaultRestrictedText", hash: 0xceac9a6f35f8eb48) }
        static var persmissionDeniedSendPollForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.Forever", hash: 0x53a374d9cb63ae98) }
        static func persmissionDeniedSendPollUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.Until", hash: 0x94e6579b9a532e82, [p1]) }
        static var persmissionDeniedSendStickersDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.DefaultRestrictedText", hash: 0x2775cda39123d6d1) }
        static var persmissionDeniedSendStickersForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.Forever", hash: 0x00f1758a76ca539f) }
        static func persmissionDeniedSendStickersUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.Until", hash: 0x37f7c97bcda1d0fb, [p1]) }
        static var persmissionDeniedSendVideoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.DefaultRestrictedText", hash: 0x7263a7583c28ba5a) }
        static var persmissionDeniedSendVideoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.Forever", hash: 0x8b08533f5a43ae67) }
        static func persmissionDeniedSendVideoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.Until", hash: 0x347e2558804ec3e5, [p1]) }
        static var persmissionDeniedSendVoiceDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.DefaultRestrictedText", hash: 0x428b32df6955d1c5) }
        static var persmissionDeniedSendVoiceForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.Forever", hash: 0x7d620c73aa90a781) }
        static func persmissionDeniedSendVoiceUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.Until", hash: 0xf7500cfc2883bde7, [p1]) }
        static func slowModeToolTip(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.SlowMode.ToolTip", hash: 0xac30f68c82d5cc5d, [p1, p2]) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterArchive: String { Localization.translate(key: "ChatList.Filter.Archive", hash: 0x3dcf490d5a09d52b) }
        static var filterBots: String { Localization.translate(key: "ChatList.Filter.Bots", hash: 0x985d2b060c18757b) }
        static var filterChannels: String { Localization.translate(key: "ChatList.Filter.Channels", hash: 0xedf1ec31eeccbe72) }
        static var filterContacts: String { Localization.translate(key: "ChatList.Filter.Contacts", hash: 0xf19539a2071e3415) }
        static var filterExistingChats: String { Localization.translate(key: "ChatList.Filter.ExistingChats", hash: 0x482a14cf8f9ddc3a) }
        static var filterGroups: String { Localization.translate(key: "ChatList.Filter.Groups", hash: 0x2e6880b42a5391f3) }
        static var filterMiniApps: String { Localization.translate(key: "ChatList.Filter.MiniApps", hash: 0xb39d43ff63889671) }
        static var filterMutedChats: String { Localization.translate(key: "ChatList.Filter.MutedChats", hash: 0xa091afd4ca35590a) }
        static var filterNewChats: String { Localization.translate(key: "ChatList.Filter.NewChats", hash: 0xd9b5e724beae1c2d) }
        static var filterNonContacts: String { Localization.translate(key: "ChatList.Filter.NonContacts", hash: 0x6362fc2b6427f364) }
        static var filterPremiumUsers: String { Localization.translate(key: "ChatList.Filter.PremiumUsers", hash: 0xdc83e385e43f9721) }
        static var filterReadChats: String { Localization.translate(key: "ChatList.Filter.ReadChats", hash: 0xe2f7debcbc51fda1) }
    }

    enum format {
        static var timeoutShortDay: String { Localization.translate(key: "Format.TimeoutShort.day", hash: 0x6bd99c4dc718a8b4) }
        static var timeoutShortHour: String { Localization.translate(key: "Format.TimeoutShort.hour", hash: 0x9bcd711d38ebe272) }
        static var timeoutShortMinute: String { Localization.translate(key: "Format.TimeoutShort.minute", hash: 0x6154552e95cd7296) }
    }

    enum lastSeen {
        static func hoursAgo(_ p1: Int) -> String { Localization.translate(key: "LastSeen.HoursAgo_other", pluralHashes: .init(zeroHolder: 0x3d2ec8d8f4b17a8f, zero: 0xa5901344a132728f, one: 0x369bff51a232a23d, two: 0x5a587f245c2d5a00, few: 0xe4378de56e669e4b, many: 0x2e38a8a258d78b99, other: 0x86a0ff5f4ee6a005), [p1]) }
    }

    enum messageTimer {
        static func shortDays(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortDays", hash: 0x8c8385d554cd39ed, [p1]) }
        static func shortHours(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortHours", hash: 0x019d49fd5206fd47, [p1]) }
        static func shortMinutes(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortMinutes", hash: 0x56f6462499c2917c, [p1]) }
        static func shortMonths(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortMonths", hash: 0x0e7a062f8dd5cc39, [p1]) }
        static func shortSeconds(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortSeconds", hash: 0xee92e36e4ec21595, [p1]) }
        static func shortWeeks(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortWeeks", hash: 0x87d50cd0af1bbe74, [p1]) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
        static var statusJustNow: String { Localization.translate(key: "Peer.Status.justNow", hash: 0x6d7fcc9798a8372e) }
        static var statusLastMonth: String { Localization.translate(key: "Peer.Status.lastMonth", hash: 0xbf1e43d0aeee9265) }
        static func statusLastSeenAt(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Peer.Status.LastSeenAt", hash: 0x4a15e3fd491be7ff, [p1, p2]) }
        static var statusLastWeek: String { Localization.translate(key: "Peer.Status.lastWeek", hash: 0xfa1756a89f9ab431) }
        static var statusLongTimeAgo: String { Localization.translate(key: "Peer.Status.longTimeAgo", hash: 0x810e87b2664c3049) }
        static func statusMinAgo(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.minAgo_other", pluralHashes: .init(zeroHolder: 0x882f458edd792938, zero: 0x39dc66c700f78499, one: 0x963e0bd561c9e788, two: 0x168be919ae6b83f2, few: 0x138c1a4db0489440, many: 0x210336a3643c4f55, other: 0x8a424cd381f485c2), [p1]) }
        static var statusOnline: String { Localization.translate(key: "Peer.Status.online", hash: 0x4c12952407fac4c9) }
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
        static var statusToday: String { Localization.translate(key: "Peer.Status.Today", hash: 0x93cbab29c5317cd5) }
        static var statusYesterday: String { Localization.translate(key: "Peer.Status.Yesterday", hash: 0x159e91235dc6a4ae) }
    }

    enum time {
        static var lastSeen: String { Localization.translate(key: "Time.last_seen", hash: 0xb8b0707f660ed619) }
        static func preciseDateM1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m1", hash: 0xb44a5424b4a142d3, [p1, p2, p3]) }
        static func preciseDateM10(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m10", hash: 0x8a82541092efca9e, [p1, p2, p3]) }
        static func preciseDateM11(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m11", hash: 0x4c70cc13bf4d1adf, [p1, p2, p3]) }
        static func preciseDateM12(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m12", hash: 0x88f758758fbe5586, [p1, p2, p3]) }
        static func preciseDateM2(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m2", hash: 0x1dec25a10c4f83e5, [p1, p2, p3]) }
        static func preciseDateM3(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m3", hash: 0xade0d6983dedea1a, [p1, p2, p3]) }
        static func preciseDateM4(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m4", hash: 0x990d48985e5b55d5, [p1, p2, p3]) }
        static func preciseDateM5(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m5", hash: 0x56eb211aa40bf239, [p1, p2, p3]) }
        static func preciseDateM6(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m6", hash: 0xf99a351c06571c8d, [p1, p2, p3]) }
        static func preciseDateM7(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m7", hash: 0x7f010a83d122e067, [p1, p2, p3]) }
        static func preciseDateM8(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m8", hash: 0xd925773cfe46b582, [p1, p2, p3]) }
        static func preciseDateM9(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Time.PreciseDate_m9", hash: 0x4fd7a4d5e64dbcec, [p1, p2, p3]) }
        static func preciseMediumDateM1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m1", hash: 0x0940a8bf87c676e1, [p1, p2]) }
        static func preciseMediumDateM10(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m10", hash: 0x4da8495bc35f4fa0, [p1, p2]) }
        static func preciseMediumDateM11(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m11", hash: 0xca3587391194f56c, [p1, p2]) }
        static func preciseMediumDateM12(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m12", hash: 0xab0b340353b2bfcf, [p1, p2]) }
        static func preciseMediumDateM2(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m2", hash: 0xc6457e3d557c9ef6, [p1, p2]) }
        static func preciseMediumDateM3(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m3", hash: 0xc4938515f45ec3e8, [p1, p2]) }
        static func preciseMediumDateM4(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m4", hash: 0x4ee69903c9d62911, [p1, p2]) }
        static func preciseMediumDateM5(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m5", hash: 0xe2512abc4227b1f8, [p1, p2]) }
        static func preciseMediumDateM6(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m6", hash: 0x88314fb8541ed611, [p1, p2]) }
        static func preciseMediumDateM7(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m7", hash: 0x43fe3784150a11c7, [p1, p2]) }
        static func preciseMediumDateM8(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m8", hash: 0x7bde1b6e2ccf1503, [p1, p2]) }
        static func preciseMediumDateM9(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m9", hash: 0x09a66de04ff48aea, [p1, p2]) }
        static func todayAt(_ p1: String) -> String { Localization.translate(key: "Time.TodayAt", hash: 0xb34460f358c5804f, [p1]) }
        static func tomorrowAt(_ p1: String) -> String { Localization.translate(key: "Time.TomorrowAt", hash: 0x9a63df17520addd3, [p1]) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }
}
