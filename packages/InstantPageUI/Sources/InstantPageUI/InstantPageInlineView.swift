import Cocoa
import InputDataUI
import InstantPageRendering
import LoomUI
import TelegramCore

final class InstantPageInlineView: InstantPageInlineSurface {
    static let screenId = "instantPage.inline"

    private let screen: LoomEmbeddedScreen
    private var links: [String: String] = [:]
    private var applied: (page: InstantPage, theme: ObjectIdentifier, width: CGFloat, height: CGFloat)?

    var openUrl: ((String) -> Void)?

    var view: NSView { screen.view }

    init?(account: AnyObject?) {
        guard Thread.isMainThread, let environment = (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: Self.screenId, bundle: .module), environment: environment, account: account,
                                              frame: .zero, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.onEvent = { [weak self] name, arguments in
            guard name == "openUrl", let key = arguments.first?.asString, let self else { return }
            self.openUrl?(self.links[key] ?? key)
        }
    }

    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat? {
        let width = max(40, width)
        if let applied, applied.page == page, applied.theme == ObjectIdentifier(theme), applied.width == width {
            return applied.height
        }
        guard let document = InstantPageInlineDocument.make(page: page, theme: theme) else { return nil }
        links = document.links
        let view = screen.view
        view.setFrameSize(NSSize(width: width, height: max(1, view.frame.height)))
        view.runtime.set("width", .int(Int(width)))
        view.runtime.set("page", document.value)
        view.updateNow()
        let height = ceil(view.layoutEngine.size(view.runtime.root, CGSize(width: width, height: .infinity)).height)
        view.setFrameSize(NSSize(width: width, height: height))
        view.updateNow()
        applied = (page, ObjectIdentifier(theme), width, height)
        return height
    }
}

extension InstantPageInlineView {
    static func installHooks() {
        InstantPageInlineHooks.install(InstantPageInlineHooks(makeSurface: { account in
            InstantPageInlineView(account: account)
        }))
    }
}
