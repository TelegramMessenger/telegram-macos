import Foundation
import Localization

enum L {
    enum dateDetection {
        static var days: String { Localization.translate(key: "DateDetection.Days", hash: 0x6468be5ac5c0c20e) }
        static var hours: String { Localization.translate(key: "DateDetection.Hours", hash: 0x994f8fa717977929) }
        static var minutes: String { Localization.translate(key: "DateDetection.Minutes", hash: 0x916a09abe2b0b32e) }
        static var months: String { Localization.translate(key: "DateDetection.Months", hash: 0x62425a120c10eff6) }
        static var seconds: String { Localization.translate(key: "DateDetection.Seconds", hash: 0x49591b6e33dae2df) }
        static var weeks: String { Localization.translate(key: "DateDetection.Weeks", hash: 0xc6695419acdd75c9) }
    }

    enum formattedDate {
        static func daysAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.DaysAgo_other", pluralHashes: .init(zeroHolder: 0x6842593c874e396e, zero: 0xe0b163f15c5a1f14, one: 0x3be7e49ecfe2ce03, two: 0x6c953f8a1dd97e91, few: 0x8a3e24a213c2fbd1, many: 0x3011bd927ecc850d, other: 0x63d8c4338b51cae2), [p1]) }
        static func hoursAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.HoursAgo_other", pluralHashes: .init(zeroHolder: 0x925bcf7b888ee536, zero: 0x8a5002c51fc55cbe, one: 0x091dba8e6438eb3f, two: 0x85e70184b2fb42ec, few: 0x336a8ebd8136f368, many: 0x8d7f7e726ee44a4b, other: 0x7b4981229739cdd6), [p1]) }
        static func inDays(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InDays_other", pluralHashes: .init(zeroHolder: 0x32c04da63bc88a53, zero: 0x6234fd1f631e23db, one: 0x99faa034cf46846e, two: 0x898e602127748015, few: 0x2edd87295f7f18ee, many: 0xd1f692f6296ce736, other: 0xab3daf18d7d648f2), [p1]) }
        static func inHours(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InHours_other", pluralHashes: .init(zeroHolder: 0x3220ec4ed32bdc5a, zero: 0xa9547de399743549, one: 0xba17b7be091e41e7, two: 0xb6491e00cb02a6ac, few: 0xa50212c70b073db8, many: 0xc07ca56a32acc2f5, other: 0x7da7f868af56e694), [p1]) }
        static func inMinutes(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InMinutes_other", pluralHashes: .init(zeroHolder: 0x0ab88bbfb9259529, zero: 0x4e4363c2325a5b59, one: 0x35bb572922574ecd, two: 0x87e92d3090b2d77b, few: 0x39eef1115d52dfec, many: 0x0a95fb09c4dfa2ed, other: 0x813f5a0a3b86c32a), [p1]) }
        static func inSeconds(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InSeconds_other", pluralHashes: .init(zeroHolder: 0xf4cc2f540ba8b189, zero: 0xdb723a114aed60bd, one: 0x32d090ec874ebb8d, two: 0xa21a5a8786bbf1d2, few: 0xd0d82161b2a457dd, many: 0x00c30357f196f64b, other: 0xc1801de58a267fa5), [p1]) }
        static func minutesAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.MinutesAgo_other", pluralHashes: .init(zeroHolder: 0xf52180fd33bd90ac, zero: 0xbb0e4e60a8f1aca7, one: 0x9003ac213fec0377, two: 0x552f375e57233bc9, few: 0xbc0716dda400a2a1, many: 0x41e2e5ed3a238d0f, other: 0x708c12531147de42), [p1]) }
        static func secondsAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.SecondsAgo_other", pluralHashes: .init(zeroHolder: 0x8702ee6718ef5afb, zero: 0x51bfbd0314eefa7f, one: 0xdeb1ac52a554048e, two: 0x986e9fd1e04e69c1, few: 0x064357b4c80d95b6, many: 0x345731df55172eaa, other: 0x9fa5d21aae0f6a42), [p1]) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
    }
}
