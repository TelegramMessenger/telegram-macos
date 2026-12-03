import Foundation
import Localization

public enum HTMLRenderEngine: CaseIterable {
    case twidget
    case webKit

    public var usesWidgetSandbox: Bool {
        return self == .twidget || self == .webKit
    }

    var title: String {
        switch self {
        case .twidget:
            return L.htmlRender.engineTwidget
        case .webKit:
            return L.htmlRender.engineWebKit
        }
    }

    var chatId: String {
        switch self {
        case .twidget:
            return "html-bot-twidget"
        case .webKit:
            return "html-bot-webkit"
        }
    }
}
