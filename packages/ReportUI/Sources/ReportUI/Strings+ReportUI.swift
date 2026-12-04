import Foundation
import Localization

enum L {
    enum chatMessage {
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum peerInfo {
        static var report: String { Localization.translate(key: "PeerInfo.Report", hash: 0x20d26e8d29a66f67) }
    }

    enum report {
        static var additionText: String { Localization.translate(key: "Report.AdditionText", hash: 0xc0c6de9f1b1971e5) }
        static var additionTextButton: String { Localization.translate(key: "Report.AdditionText.Button", hash: 0x23dcda4b09189a0b) }
        static var additionTextPlaceholder: String { Localization.translate(key: "Report.AdditionText.Placeholder", hash: 0x0fee01f89357526a) }
        static var complicatedSendReport: String { Localization.translate(key: "Report.Complicated.SendReport", hash: 0xd67edf80fb57100b) }
    }

    enum reportReason {
        static var report: String { Localization.translate(key: "ReportReason.Report", hash: 0x7f759f4ff7ab302c) }
    }
}
