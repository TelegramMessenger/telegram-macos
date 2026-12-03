import Foundation
import Localization

enum L {
    enum htmlBubble {
        static var stateWidgetStopped: String { Localization.translate(key: "HTMLBubble.State.WidgetStopped", hash: 0xb04d3af875a6412d) }
    }

    enum htmlDemo {
        static var catalogAllWidgets: String { Localization.translate(key: "HTMLDemo.Catalog.AllWidgets", hash: 0x39a1d74f6225e83d) }
        static var catalogAllWidgetsWebKit: String { Localization.translate(key: "HTMLDemo.Catalog.AllWidgetsWebKit", hash: 0x398adbf4292b28be) }
        static var catalogStatsCommandDescription: String { Localization.translate(key: "HTMLDemo.Catalog.StatsCommandDescription", hash: 0xd4ce45384fddb2e6) }
        static func catalogStatsOff(_ p1: String) -> String { Localization.translate(key: "HTMLDemo.Catalog.StatsOff", hash: 0xe8a5e3500d815c87, [p1]) }
        static func catalogStatsOn(_ p1: String) -> String { Localization.translate(key: "HTMLDemo.Catalog.StatsOn", hash: 0xd83f1eea12d4b51e, [p1]) }
        static var catalogTypeToPick: String { Localization.translate(key: "HTMLDemo.Catalog.TypeToPick", hash: 0x177171165b10876a) }
        static func catalogWidgetsCount(_ p1: Int) -> String { Localization.translate(key: "HTMLDemo.Catalog.WidgetsCount_other", pluralHashes: .init(zeroHolder: 0x518a8a37b3933e18, zero: 0xe1e2e9d475514858, one: 0xa8e0f4f57ae89c19, two: 0x2febff496a760b29, few: 0x790d3e37427c6e63, many: 0xf70836bd49549f0a, other: 0x1cf8a04b7d115c13), [p1]) }
        static var chatContentsYou: String { Localization.translate(key: "HTMLDemo.ChatContents.You", hash: 0x821fc2479cb7844a) }
    }

    enum htmlRender {
        static var engineTwidget: String { Localization.translate(key: "HTMLRender.Engine.Twidget", hash: 0xfbcdc674199b705f) }
        static var engineWebKit: String { Localization.translate(key: "HTMLRender.Engine.WebKit", hash: 0xad663c74176ea070) }
    }

    enum htmlWidget {
        static var storeWidgetUnavailable: String { Localization.translate(key: "HTMLWidget.Store.WidgetUnavailable", hash: 0x6129f7942d79d237) }
    }
}
