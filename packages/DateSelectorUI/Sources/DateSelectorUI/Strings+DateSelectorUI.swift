import Foundation
import Localization

enum L {
    enum dateSelector {
        static var scheduleRepeat: String { Localization.translate(key: "DateSelector.Schedule.Repeat", hash: 0xce3bb8feeec90de2) }
        static var scheduleRepeatEveryDay: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryDay", hash: 0x207c7ad322b491b1) }
        static var scheduleRepeatEveryMonth: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryMonth", hash: 0xa1e1a33615ca02ed) }
        static var scheduleRepeatEverySixMonths: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EverySixMonths", hash: 0xa36fd9b53daa0e4a) }
        static var scheduleRepeatEveryThreeMonths: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryThreeMonths", hash: 0x998cb0593d903429) }
        static var scheduleRepeatEveryTwoWeeks: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryTwoWeeks", hash: 0xc6be4427964ba690) }
        static var scheduleRepeatEveryWeek: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryWeek", hash: 0x7784ed7133076e81) }
        static var scheduleRepeatEveryYear: String { Localization.translate(key: "DateSelector.Schedule.Repeat.EveryYear", hash: 0x4140d2be0319a6a8) }
        static var scheduleRepeatNever: String { Localization.translate(key: "DateSelector.Schedule.Repeat.Never", hash: 0x06d3134c4d13df39) }
        static var scheduleRepeatPremiumInfo: String { Localization.translate(key: "DateSelector.Schedule.Repeat.PremiumInfo", hash: 0x7797518ed1ce9e6d) }
    }

    enum modal {
        static var save: String { Localization.translate(key: "Modal.Save", hash: 0xa32c29c95383babb) }
    }

    enum schedule {
        static func sendDate(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Schedule.SendDate", hash: 0x2f9c956c413629a8, [p1, p2]) }
        static func sendToday(_ p1: String) -> String { Localization.translate(key: "Schedule.SendToday", hash: 0xa3c78144ae1667e3, [p1]) }
        static var sendWhenOnline: String { Localization.translate(key: "Schedule.SendWhenOnline", hash: 0x4320d5c63227c4d6) }
    }

    enum scheduleController {
        static var at: String { Localization.translate(key: "ScheduleController.at", hash: 0xd0b39e4936c0fac2) }
        static var title: String { Localization.translate(key: "ScheduleController.Title", hash: 0x029ff6afe652c7a7) }
    }

    enum timer {
        static var never: String { Localization.translate(key: "Timer.Never", hash: 0x90d49fe5cc7c3029) }
    }

    enum voiceOver {
        static var commonDate: String { Localization.translate(key: "VoiceOver.Common.Date", hash: 0xf16034e0079e29d9) }
        static var commonLock: String { Localization.translate(key: "VoiceOver.Common.Lock", hash: 0x09d6eee0a9e1d26c) }
    }
}
