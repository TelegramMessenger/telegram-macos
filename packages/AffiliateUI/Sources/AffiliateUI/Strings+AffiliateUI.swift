import Foundation
import Localization

enum L {
    enum affiliate {
        static var duration: String { Localization.translate(key: "Affiliate.Duration", hash: 0x2469572b9e6f391c) }
        static var durationOneYear: String { Localization.translate(key: "Affiliate.DurationOneYear", hash: 0x116a422549e66482) }
        static func programStartDelay(_ p1: String) -> String { Localization.translate(key: "Affiliate.Program.StartDelay", hash: 0x3cc430b35d607093, [p1]) }
        static var start: String { Localization.translate(key: "Affiliate.Start", hash: 0xefcf1325271dd789) }
    }

    enum affiliateProgram {
        static var actionCopyLink: String { Localization.translate(key: "AffiliateProgram.ActionCopyLink", hash: 0x46274a552304683c) }
        static var actionJoin: String { Localization.translate(key: "AffiliateProgram.ActionJoin", hash: 0x5232ee8bc688f65b) }
        static var alertConnected: String { Localization.translate(key: "AffiliateProgram.Alert.Connected", hash: 0x2ac06dd219be4588) }
        static func dailyRevenueText(_ p1: String) -> String { Localization.translate(key: "AffiliateProgram.DailyRevenueText", hash: 0x097bb3b8c65fb608, [p1]) }
        static var durationLifetime: String { Localization.translate(key: "AffiliateProgram.DurationLifetime", hash: 0xdb41228ff2a03cc1) }
        static func joinSubtitle(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AffiliateProgram.JoinSubtitle", hash: 0x5157d21c993e015c, [p1, p2, p3]) }
        static var joinTerms: String { Localization.translate(key: "AffiliateProgram.JoinTerms", hash: 0x98ebe2b11999f72d) }
        static var joinTitle: String { Localization.translate(key: "AffiliateProgram.JoinTitle", hash: 0xae601f962f2b50e7) }
        static var linkSubtitleLifetime: String { Localization.translate(key: "AffiliateProgram.LinkSubtitleLifetime", hash: 0xa8e07fd3c29179af) }
        static var linkSubtitleMonths1: String { Localization.translate(key: "AffiliateProgram.LinkSubtitleMonths_1", hash: 0xc4010c0f433f46b1) }
        static func linkSubtitleMonthsAny(_ p1: Int) -> String { Localization.translate(key: "AffiliateProgram.LinkSubtitleMonths_any", hash: 0xf8338fdcc218af2c, [p1]) }
        static var linkSubtitleYears1: String { Localization.translate(key: "AffiliateProgram.LinkSubtitleYears_1", hash: 0xad86138e023105e9) }
        static func linkSubtitleYearsAny(_ p1: Int) -> String { Localization.translate(key: "AffiliateProgram.LinkSubtitleYears_any", hash: 0xf85a93c503c07bbe, [p1]) }
        static var linkTitle: String { Localization.translate(key: "AffiliateProgram.LinkTitle", hash: 0xb0b10faf80cdd392) }
        static var monthlyText: String { Localization.translate(key: "AffiliateProgram.MonthlyText", hash: 0x07c0234fd21943e3) }
        static var sortSelectorDate: String { Localization.translate(key: "AffiliateProgram.SortSelectorDate", hash: 0x039f1d134fe756df) }
        static var sortSelectorProfitability: String { Localization.translate(key: "AffiliateProgram.SortSelectorProfitability", hash: 0x78a34b89ef5e210f) }
        static var sortSelectorRevenue: String { Localization.translate(key: "AffiliateProgram.SortSelectorRevenue", hash: 0xda7c9d5101882203) }
        static func toastLinkCopiedText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AffiliateProgram.ToastLinkCopied.Text", hash: 0x1fc41ef74c0df7c2, [p1, p2]) }
        static var toastLinkCopiedTitle: String { Localization.translate(key: "AffiliateProgram.ToastLinkCopied.Title", hash: 0xcb41fe3644586e8f) }
        static func userCountFooter(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "AffiliateProgram.UserCountFooter_other", pluralHashes: .init(zeroHolder: 0xeda2955c0b18779e, zero: 0xdd5948751f6acbc1, one: 0x81e85fa3710d2173, two: 0x876b1867fa817c56, few: 0xff44ad145cdb3540, many: 0xbdd17b4675d0aaaa, other: 0xc182db322ab5962f), [p1, p2]) }
        static var userCountFooter1: String { Localization.translate(key: "AffiliateProgram.UserCountFooter_1", hash: 0xfecc8883a1869a37) }
        static func userCountFooterZeroValueHolder(_ p1: String) -> String { Localization.translate(key: "AffiliateProgram.UserCountFooter_ZeroValueHolder", hash: 0xeda2955c0b18779e, [p1]) }
    }

    enum affiliatePrograms {
        static var confirmAlert: String { Localization.translate(key: "AffiliatePrograms.Confirm.Alert", hash: 0x07bcd2c8b7fb04dd) }
        static var confirmAlertOK: String { Localization.translate(key: "AffiliatePrograms.Confirm.Alert.OK", hash: 0x40ac413725349d8c) }
        static var empty: String { Localization.translate(key: "AffiliatePrograms.Empty", hash: 0xddde0b6c2f3507a9) }
        static var existingPrograms: String { Localization.translate(key: "AffiliatePrograms.ExistingPrograms", hash: 0x1898598d2a693ec0) }
    }

    enum affiliateSetup {
        static var alertApplySectionCommission: String { Localization.translate(key: "AffiliateSetup.AlertApply.SectionCommission", hash: 0xde20b1dfe1fd9def) }
        static var alertApplySectionDuration: String { Localization.translate(key: "AffiliateSetup.AlertApply.SectionDuration", hash: 0xd567d97c03583854) }
        static var alertApplyText: String { Localization.translate(key: "AffiliateSetup.AlertApply.Text", hash: 0x0367e8d5d3b1f9a4) }
        static var alertApplyTitle: String { Localization.translate(key: "AffiliateSetup.AlertApply.Title", hash: 0x055ea0573d3aa7a2) }
        static var alertTerminateAction: String { Localization.translate(key: "AffiliateSetup.AlertTerminate.Action", hash: 0x150e654acd6af51d) }
        static var alertTerminateText: String { Localization.translate(key: "AffiliateSetup.AlertTerminate.Text", hash: 0x3c428696553cae89) }
        static var alertTerminateTitle: String { Localization.translate(key: "AffiliateSetup.AlertTerminate.Title", hash: 0x21d90e77278a14e0) }
        static var connectedSectionTitle: String { Localization.translate(key: "AffiliateSetup.ConnectedSectionTitle", hash: 0x0d9ce0f7af874e8f) }
        static var endAction: String { Localization.translate(key: "AffiliateSetup.EndAction", hash: 0x2b0ee7296c3d1c1c) }
        static var existingProgramsAction: String { Localization.translate(key: "AffiliateSetup.ExistingPrograms.Action", hash: 0x86ea5dcbfb478f21) }
        static var existingProgramsFooter: String { Localization.translate(key: "AffiliateSetup.ExistingPrograms.Footer", hash: 0xd048cd709baab3b2) }
        static var headerInfo: String { Localization.translate(key: "AffiliateSetup.Header.Info", hash: 0xcc812c4a2161f511) }
        static var introJoinText1: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Text1", hash: 0xdb20df5825ca8a8e) }
        static var introJoinText2: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Text2", hash: 0x2bc2ca381ed7088d) }
        static var introJoinText3: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Text3", hash: 0x2c29c862bf3e4221) }
        static var introJoinTitle1: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Title1", hash: 0x060ca2e2caf3d1b7) }
        static var introJoinTitle2: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Title2", hash: 0x7585cfc0ca59b2c9) }
        static var introJoinTitle3: String { Localization.translate(key: "AffiliateSetup.IntroJoin.Title3", hash: 0x63b8eb50e3f99805) }
        static var introNewText1: String { Localization.translate(key: "AffiliateSetup.IntroNew.Text1", hash: 0x1c0ffaa2fbf3e3d9) }
        static var introNewText2: String { Localization.translate(key: "AffiliateSetup.IntroNew.Text2", hash: 0x333d6924d8cd7376) }
        static var introNewText3: String { Localization.translate(key: "AffiliateSetup.IntroNew.Text3", hash: 0x28ca343bb28901f6) }
        static var introNewTitle1: String { Localization.translate(key: "AffiliateSetup.IntroNew.Title1", hash: 0xd4a058d180f1ba56) }
        static var introNewTitle2: String { Localization.translate(key: "AffiliateSetup.IntroNew.Title2", hash: 0x316efd4aa2b30fe7) }
        static var introNewTitle3: String { Localization.translate(key: "AffiliateSetup.IntroNew.Title3", hash: 0x9065651e35948725) }
        static var sectionCommission: String { Localization.translate(key: "AffiliateSetup.SectionCommission", hash: 0xe77ea158cb4f1e5a) }
        static var sectionCommissionFooter: String { Localization.translate(key: "AffiliateSetup.SectionCommissionFooter", hash: 0xcaec3b10f72155cc) }
        static var sectionDurationFooter: String { Localization.translate(key: "AffiliateSetup.SectionDurationFooter", hash: 0xb811034d42c5c3c7) }
        static var sortSectionHeader: String { Localization.translate(key: "AffiliateSetup.SortSectionHeader", hash: 0xc4c4d425a4400ee2) }
        static var start: String { Localization.translate(key: "AffiliateSetup.Start", hash: 0xf7a6252d1a46c21b) }
        static var suggestedSectionTitle: String { Localization.translate(key: "AffiliateSetup.SuggestedSectionTitle", hash: 0x82b14d74ebf6a024) }
        static var textJoin: String { Localization.translate(key: "AffiliateSetup.TextJoin", hash: 0xcd1827e00e1c52fc) }
        static var titleJoin: String { Localization.translate(key: "AffiliateSetup.TitleJoin", hash: 0x778c5de425dd0253) }
        static var titleNew: String { Localization.translate(key: "AffiliateSetup.TitleNew", hash: 0xb8ff2c731ef785cb) }
        static var toastStartedText: String { Localization.translate(key: "AffiliateSetup.ToastStarted.Text", hash: 0x5ca750ccfd04217d) }
        static var toastTerminatedText: String { Localization.translate(key: "AffiliateSetup.ToastTerminated.Text", hash: 0xee3908cf4c1521f0) }
        static var toastTerminatedTitle: String { Localization.translate(key: "AffiliateSetup.ToastTerminated.Title", hash: 0x89bca14997a45f31) }
        static var update: String { Localization.translate(key: "AffiliateSetup.Update", hash: 0x02f60ed6e87b176d) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum timer {
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
    }
}
