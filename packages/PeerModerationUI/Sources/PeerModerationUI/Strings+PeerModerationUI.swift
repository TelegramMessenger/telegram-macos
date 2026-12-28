import Foundation
import Localization

enum L {
    enum channel {
        static var blacklistDemoteAdminError: String { Localization.translate(key: "Channel.Blacklist.DemoteAdminError", hash: 0x7147dd277466047a) }
        static var memberEditTag: String { Localization.translate(key: "Channel.Member.EditTag", hash: 0xca7ba0331d563ee4) }
        static var memberPromote: String { Localization.translate(key: "Channel.Member.Promote", hash: 0x394e37681b077b66) }
    }

    enum channelMembers {
        static var selectTitle: String { Localization.translate(key: "ChannelMembers.Select.Title", hash: 0xd6f3a0d18850b68f) }
    }

    enum channelParticipant {
        static var controllerPermissionsUnverified: String { Localization.translate(key: "ChannelParticipant.Controller.PermissionsUnverified", hash: 0x8d87d0f87e9e4ae7) }
        static var previewMessage: String { Localization.translate(key: "ChannelParticipant.PreviewMessage", hash: 0x1b2b30df8a448898) }
    }

    enum chat {
        static var contextBan: String { Localization.translate(key: "Chat.Context.Ban", hash: 0x32683f86f9553cfe) }
        static var contextPeerOpenInfo: String { Localization.translate(key: "Chat.Context.Peer.OpenInfo", hash: 0x79ed272cbd95c5c0) }
        static var contextRestrict: String { Localization.translate(key: "Chat.Context.Restrict", hash: 0xf5259cc172dd290b) }
    }

    enum chatMessage {
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportAready: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Aready", hash: 0xecaecf9c619f0b85) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum selectPeers {
        static var titleSearchMembers: String { Localization.translate(key: "SelectPeers.Title.SearchMembers", hash: 0xd8090c2198fed639) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
