import Foundation
import Localization

enum L {
    enum htmlBubble {
        static var stateWidgetStopped: String { Localization.translate(key: "HTMLBubble.State.WidgetStopped", hash: 0xb04d3af875a6412d) }
    }

    enum htmlRender {
        static var engineTwidget: String { Localization.translate(key: "HTMLRender.Engine.Twidget", hash: 0xfbcdc674199b705f) }
        static var engineWebKit: String { Localization.translate(key: "HTMLRender.Engine.WebKit", hash: 0xad663c74176ea070) }
    }

    enum htmlWidget {
        static var storeWidgetUnavailable: String { Localization.translate(key: "HTMLWidget.Store.WidgetUnavailable", hash: 0x6129f7942d79d237) }
    }
}
