
public enum HTMLRenderEngine: CaseIterable {
    case twidget
    case webKit

    var title: String {
        switch self {
        case .twidget:
            return L.htmlRender.engineTwidget
        case .webKit:
            return L.htmlRender.engineWebKit
        }
    }
}
