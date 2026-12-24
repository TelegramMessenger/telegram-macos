import Foundation
import Localization

enum L {
    enum formattedDate {
        static func daysAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.DaysAgo_other", pluralHashes: .init(zeroHolder: 0x6842593c874e396e, zero: 0xe0b163f15c5a1f14, one: 0x3be7e49ecfe2ce03, two: 0x6c953f8a1dd97e91, few: 0x8a3e24a213c2fbd1, many: 0x3011bd927ecc850d, other: 0x63d8c4338b51cae2), [p1]) }
        static func hoursAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.HoursAgo_other", pluralHashes: .init(zeroHolder: 0x925bcf7b888ee536, zero: 0x8a5002c51fc55cbe, one: 0x091dba8e6438eb3f, two: 0x85e70184b2fb42ec, few: 0x336a8ebd8136f368, many: 0x8d7f7e726ee44a4b, other: 0x7b4981229739cdd6), [p1]) }
        static func inDays(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InDays_other", pluralHashes: .init(zeroHolder: 0x32c04da63bc88a53, zero: 0x6234fd1f631e23db, one: 0x99faa034cf46846e, two: 0x898e602127748015, few: 0x2edd87295f7f18ee, many: 0xd1f692f6296ce736, other: 0xab3daf18d7d648f2), [p1]) }
        static func inHours(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InHours_other", pluralHashes: .init(zeroHolder: 0x3220ec4ed32bdc5a, zero: 0xa9547de399743549, one: 0xba17b7be091e41e7, two: 0xb6491e00cb02a6ac, few: 0xa50212c70b073db8, many: 0xc07ca56a32acc2f5, other: 0x7da7f868af56e694), [p1]) }
        static func inMinutes(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InMinutes_other", pluralHashes: .init(zeroHolder: 0x0ab88bbfb9259529, zero: 0x4e4363c2325a5b59, one: 0x35bb572922574ecd, two: 0x87e92d3090b2d77b, few: 0x39eef1115d52dfec, many: 0x0a95fb09c4dfa2ed, other: 0x813f5a0a3b86c32a), [p1]) }
        static func inSeconds(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.InSeconds_other", pluralHashes: .init(zeroHolder: 0xf4cc2f540ba8b189, zero: 0xdb723a114aed60bd, one: 0x32d090ec874ebb8d, two: 0xa21a5a8786bbf1d2, few: 0xd0d82161b2a457dd, many: 0x00c30357f196f64b, other: 0xc1801de58a267fa5), [p1]) }
        static func longDateM1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m1", hash: 0x5365c045be7af8a1, [p1, p2]) }
        static func longDateM10(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m10", hash: 0x2e7019e4420a890b, [p1, p2]) }
        static func longDateM11(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m11", hash: 0xac8b0ba2ae5d3b67, [p1, p2]) }
        static func longDateM12(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m12", hash: 0x53a37677ba000316, [p1, p2]) }
        static func longDateM2(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m2", hash: 0x1aa07df4027d7538, [p1, p2]) }
        static func longDateM3(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m3", hash: 0xb126751620f02005, [p1, p2]) }
        static func longDateM4(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m4", hash: 0xa62124d38a318b24, [p1, p2]) }
        static func longDateM5(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m5", hash: 0x0e89f9938755b474, [p1, p2]) }
        static func longDateM6(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m6", hash: 0xcbff483b52aa4311, [p1, p2]) }
        static func longDateM7(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m7", hash: 0x2d33d900ceb1a069, [p1, p2]) }
        static func longDateM8(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m8", hash: 0xa8ab316d36ec3989, [p1, p2]) }
        static func longDateM9(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FormattedDate.LongDate.m9", hash: 0x96957effc1af805e, [p1, p2]) }
        static func minutesAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.MinutesAgo_other", pluralHashes: .init(zeroHolder: 0xf52180fd33bd90ac, zero: 0xbb0e4e60a8f1aca7, one: 0x9003ac213fec0377, two: 0x552f375e57233bc9, few: 0xbc0716dda400a2a1, many: 0x41e2e5ed3a238d0f, other: 0x708c12531147de42), [p1]) }
        static func secondsAgo(_ p1: Int) -> String { Localization.translate(key: "FormattedDate.SecondsAgo_other", pluralHashes: .init(zeroHolder: 0x8702ee6718ef5afb, zero: 0x51bfbd0314eefa7f, one: 0xdeb1ac52a554048e, two: 0x986e9fd1e04e69c1, few: 0x064357b4c80d95b6, many: 0x345731df55172eaa, other: 0x9fa5d21aae0f6a42), [p1]) }
    }

    enum time {
        static func atPreciseDate(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.AtPreciseDate", hash: 0x3c052d8ba86e913f, [p1, p2]) }
    }

    enum weekday {
        static var friday: String { Localization.translate(key: "Weekday.Friday", hash: 0xa69762fadcb869b5) }
        static var monday: String { Localization.translate(key: "Weekday.Monday", hash: 0x0d01fcc9801f6790) }
        static var saturday: String { Localization.translate(key: "Weekday.Saturday", hash: 0x0fef8229ce352c3f) }
        static var shortFriday: String { Localization.translate(key: "Weekday.ShortFriday", hash: 0xa1e86b3c9029f0c1) }
        static var shortMonday: String { Localization.translate(key: "Weekday.ShortMonday", hash: 0x476236303622a5ea) }
        static var shortSaturday: String { Localization.translate(key: "Weekday.ShortSaturday", hash: 0x2cc3771d7a0a56bb) }
        static var shortSunday: String { Localization.translate(key: "Weekday.ShortSunday", hash: 0xe719756060f0f0a7) }
        static var shortThursday: String { Localization.translate(key: "Weekday.ShortThursday", hash: 0xf74ff3218884522a) }
        static var shortTuesday: String { Localization.translate(key: "Weekday.ShortTuesday", hash: 0x9387a2f71fd9e6f2) }
        static var shortWednesday: String { Localization.translate(key: "Weekday.ShortWednesday", hash: 0x89896addd0f2cbdc) }
        static var sunday: String { Localization.translate(key: "Weekday.Sunday", hash: 0x441a13ec71fc1f5b) }
        static var thursday: String { Localization.translate(key: "Weekday.Thursday", hash: 0x162da1c4191b806d) }
        static var tuesday: String { Localization.translate(key: "Weekday.Tuesday", hash: 0x69c69d49de469804) }
        static var wednesday: String { Localization.translate(key: "Weekday.Wednesday", hash: 0xe4765550ee2c0d9c) }
    }
}
