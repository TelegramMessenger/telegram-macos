import Foundation; import PlatformServices
import InputDataUI
import InstantPageDocument
import InstantPageRendering
import LoomUI
import TelegramCore

final class InstantPageInlineView: InstantPageInlineSurface {
    static let screenId = "instantPage.inline"

    private let screen: LoomEmbeddedScreen

    var canCopy = false {
        didSet { if oldValue != canCopy { screen.set("canCopy", .bool(canCopy)); view.updateNow() } }
    }
    var openUrl: ((InstantPageUrlItem) -> Void)?

    var view: any LoomPageView { screen.platformView }

    init?(account: AnyObject?) {
        guard Thread.isMainThread, let environment = (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: Self.screenId, bundle: .module), environment: environment, account: account,
                                              frame: .zero, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.onEvent = { [weak self] name, arguments in
            guard name == "openUrl", arguments.count == 2, let url = arguments[0].asString else { return }
            self?.openUrl?(InstantPageUrlItem(url: url, webpageId: ArticleIdentifiers.decodeMediaId(arguments[1].text)))
        }
    }

    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat? {
        let width = max(40, width)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil)))
        let view = screen.platformView, host = view as PlatformHost
        host.frame.size = CGSize(width: width, height: max(1, host.frame.height))
        screen.set("width", .double(Double(width)))
        screen.set("page", .record(source.document(theme: theme, ring: .clear)))
        view.updateNow()
        let height = ceil(view.measurePage(in: CGSize(width: width, height: .infinity)).height)
        guard height.isFinite, height > 0 else { return nil }
        host.frame.size = CGSize(width: width, height: height)
        view.updateNow()
        return height
    }
}

public enum InstantPageInlineViews {
    public static func install() {
        InstantPageInlineHooks.makeSurface = { InstantPageInlineView(account: $0) }
    }
}
