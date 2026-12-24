import Foundation; import PlatformServices
import InputDataUI
import InstantPageDocument
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import TelegramCore

final class InstantPageInlineView: InstantPageInlineSurface {
    static let screenId = "instantPage.inline"

    private let screen: LoomEmbeddedScreen
    private var applied: (page: InstantPage, theme: ObjectIdentifier, width: CGFloat, height: CGFloat)?

    var openUrl: ((String) -> Void)?

    var view: LoomView { screen.view }

    init?(account: AnyObject?) {
        guard Thread.isMainThread, let environment = (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: Self.screenId, bundle: .module), environment: environment, account: account,
                                              frame: .zero, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.onEvent = { [weak self] name, arguments in
            guard name == "openUrl", let url = arguments.first?.asString else { return }
            self?.openUrl?(url)
        }
    }

    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat? {
        let width = max(40, width)
        if let applied, applied.page == page, applied.theme == ObjectIdentifier(theme), applied.width == width {
            return applied.height
        }
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
        let view = screen.view, host = view as PlatformHost
        host.frame.size = CGSize(width: width, height: max(1, host.frame.height))
        view.runtime.set("width", .int(Int(width)))
        view.runtime.set("page", .record(LoomRecord(source.document(theme: theme, ring: .clear))))
        view.updateNow()
        let height = ceil(view.layoutEngine.size(view.runtime.root, CGSize(width: width, height: .infinity)).height)
        guard height > 0 else { return nil }
        host.frame.size = CGSize(width: width, height: height)
        view.updateNow()
        applied = (page, ObjectIdentifier(theme), width, height)
        return height
    }
}

public enum InstantPageInlineViews {
    public static func install() {
        InstantPageInlineHooks.install(InstantPageInlineHooks(makeSurface: { account in
            InstantPageInlineView(account: account)
        }))
    }
}
