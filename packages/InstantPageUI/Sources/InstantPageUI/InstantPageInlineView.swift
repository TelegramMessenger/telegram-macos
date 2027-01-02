import Foundation; import PlatformServices
import InputDataUI
import InstantPageDocument
import InstantPageRendering
import LoomUI
import TelegramCore

public final class InstantPageInlineView: InstantPageInlineSurface {
    private let screen: LoomEmbeddedScreen

    public var canCopy = false {
        didSet { if oldValue != canCopy { screen.set("canCopy", .bool(canCopy)); view.updateNow() } }
    }
    public var openUrl: ((InstantPageUrlItem) -> Void)?
    public private(set) var height: CGFloat = 0

    public var view: any LoomPageView { screen.platformView }

    public init?(account: AnyObject?) {
        guard Thread.isMainThread, let environment = (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "instantPage.inline", bundle: .module), environment: environment, account: account,
                                              frame: .zero, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.onEvent = { [weak self] name, arguments in
            if name == "resized", let self, self.fit() { var above = (self.view as LoomHostView).superview; while let host = above { (host as? any LoomPageView)?.invalidateMedia { _ in true }; above = host.superview } }
            guard name == "openUrl", arguments.count == 2, let url = arguments[0].asString else { return }
            self?.openUrl?(InstantPageUrlItem(url: url, webpageId: ArticleIdentifiers.decodeMediaId(arguments[1].text)))
        }
    }

    public func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat? {
        let width = max(40, width)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil)))
        let view = screen.platformView, host = view as PlatformHost
        host.frame.size = CGSize(width: width, height: max(1, host.frame.height))
        screen.set("width", .double(Double(width)))
        screen.set("page", .record(source.document(theme: theme, ring: .clear)))
        return fit() ? height : nil
    }

    private func fit() -> Bool {
        view.updateNow()
        let host = view as PlatformHost, width = host.frame.width
        let measured = ceil(view.measurePage(in: CGSize(width: width, height: .infinity)).height)
        guard measured.isFinite, measured > 0 else { return false }
        (height, host.frame.size) = (measured, CGSize(width: width, height: measured))
        view.updateNow()
        return true
    }
}
