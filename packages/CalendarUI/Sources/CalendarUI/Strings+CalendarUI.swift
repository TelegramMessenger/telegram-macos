import Foundation
import Localization

enum L {
    enum calendarSearch {
        static var controllerSearch: String { Localization.translate(key: "CalendarSearch.Controller.Search", hash: 0x82b8b749270e62ce) }
    }

    enum chat {
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
        static func messageRangeDeletedForBothSides(_ p1: Int) -> String { Localization.translate(key: "Chat.MessageRangeDeleted.ForBothSides_other", pluralHashes: .init(zeroHolder: 0xa10247bbd6c95a83, zero: 0xe841999a6c6d7770, one: 0x48caa81fd9854f3b, two: 0xdc17ef2e5ff67d57, few: 0x9a637deb86bd8b59, many: 0xfde026b44f8dbc80, other: 0x695f23b83f30b161), [p1]) }
        static func messageRangeDeletedForMe(_ p1: Int) -> String { Localization.translate(key: "Chat.MessageRangeDeleted.ForMe_other", pluralHashes: .init(zeroHolder: 0x3d04c8e2ec17c25d, zero: 0x9e7b775704cb4058, one: 0x4e80cab94e9efd47, two: 0x923a5d25ab235ebd, few: 0x6bfd81411f9c89a2, many: 0x8df3d972c16899a2, other: 0x041bfb1c6c7fa574), [p1]) }
        static func messageRangeDeletedMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.MessageRangeDeleted.Messages_other", pluralHashes: .init(zeroHolder: 0x41bb18ecc6ab894d, zero: 0x4524091d575980a1, one: 0xe4bd81fdea618139, two: 0x07fa87a267122425, few: 0x3b003619a3c4ea52, many: 0x33856dbfa76d9697, other: 0x8941e918cb43a717), [p1]) }
    }

    enum date {
        static var today: String { Localization.translate(key: "Date.Today", hash: 0x3deb170a03067d18) }
    }

    enum deleteChat {
        static var deleteGroupForAll: String { Localization.translate(key: "DeleteChat.DeleteGroupForAll", hash: 0x84ab2e8fcdbd583e) }
    }

    enum messageCalendar {
        static var clearHistoryForTheseDays: String { Localization.translate(key: "MessageCalendar.ClearHistoryForTheseDays", hash: 0xdeee8d106a8d9da6) }
        static var clearHistoryForThisDay: String { Localization.translate(key: "MessageCalendar.ClearHistoryForThisDay", hash: 0xab36bd0f7562fe59) }
        static func daysSelectedTitle(_ p1: Int) -> String { Localization.translate(key: "MessageCalendar.DaysSelectedTitle_other", pluralHashes: .init(zeroHolder: 0xdb3b4c2e283c2e5c, zero: 0x613abd5283686ae3, one: 0x2af639dbce599939, two: 0x3bb1a2137a072c2d, few: 0x808a2ef89153fd5f, many: 0xa5e91cdb7287134e, other: 0x28574ce66e1a6c99), [p1]) }
        static func deleteAlertText(_ p1: Int) -> String { Localization.translate(key: "MessageCalendar.DeleteAlertText_other", pluralHashes: .init(zeroHolder: 0xed61a36d61e16aba, zero: 0xf02053b1eb00e096, one: 0x0f1e427935cf5ab6, two: 0x759577ba3d08f1a4, few: 0x917deec33bfcb704, many: 0x44ccc3a7a9f4f62f, other: 0x6a2bfbd187a01e64), [p1]) }
        static func deleteForAllAlertText(_ p1: Int) -> String { Localization.translate(key: "MessageCalendar.DeleteForAllAlertText_other", pluralHashes: .init(zeroHolder: 0x7abcfb5d576821c7, zero: 0x323f7c5a4d7e62f8, one: 0x5c2001af0b0c5335, two: 0x752dc76279f1c51c, few: 0xae7f126002945e1d, many: 0x0b02d0d18be29bad, other: 0x01bfba761ce20bbf), [p1]) }
        static func deleteOwnAlertText(_ p1: Int) -> String { Localization.translate(key: "MessageCalendar.DeleteOwnAlertText_other", pluralHashes: .init(zeroHolder: 0x044833efd85f8344, zero: 0xf7e12d8c55017064, one: 0x2ba6b38b434d0ebd, two: 0xaf0d595b6c738967, few: 0x1776bb683a6930c3, many: 0x4c368cc14e57df2e, other: 0x4db2e36d1cf4e81e), [p1]) }
        static var nothingToDelete: String { Localization.translate(key: "MessageCalendar.NothingToDelete", hash: 0xb6a493ea8a1a6247) }
        static var title: String { Localization.translate(key: "MessageCalendar.Title", hash: 0xd34eee48796651b1) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
    }
}
