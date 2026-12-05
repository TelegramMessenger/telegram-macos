import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public final class InstantViewBrowserSession {
    public struct Chrome: Equatable {
        public let isBackButton: Bool
        public let title: String
    }

    private let stack: InstantPageStack
    private let context: any AccountContextProtocol
    private let appearanceDisposable = MetaDisposable()
    public let libraries: LoomLibraries
    public let media: LoomNativeControlFactory
    public let chrome = ValuePromise<Chrome>(ignoreRepeated: true)
    public private(set) var fontSerif = false

    public static var source: LoomScreenSource {
        .bundled(id: "instantPage.instantView", bundle: .module)
    }

    public static let initialState: [String: Value] = ["windowed": .bool(false)]

    public init?(context: any AccountContextProtocol, webPage: TelegramMediaWebpage, url: String, anchor: String?) {
        let article = InstantPageArticle(context: context, url: url, webPage: webPage, message: nil, anchor: anchor)
        guard let controller = InstantPageViewController(context, url: url, webPage: webPage, message: nil, anchor: anchor, article: article) else { return nil }
        let stack = InstantPageStack(root: article, controller: controller, values: [
            "spaceScroll": .bool(true),
            "fullScreen": .bool(false)
        ])
        self.context = context
        self.stack = stack
        self.libraries = InstantViewLoomLibrary.libraries(context: context, stack: stack)
        self.media = InstantViewLoomLibrary.media(stack: stack)
        chrome.set(Chrome(isBackButton: false, title: article.defaultBarTitle))
        stack.onCurrentChanged = { [weak self] article in
            guard let self else { return }
            self.chrome.set(Chrome(isBackButton: self.stack.canBack, title: article.websiteName ?? ""))
        }
        appearanceDisposable.set((ivAppearance(postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak self] appearance in
            self?.fontSerif = appearance.fontSerif
        }))
    }

    deinit {
        stack.stop()
        appearanceDisposable.dispose()
    }

    public var currentArticle: InstantPageArticle? {
        stack.currentArticle
    }

    public var canGoBack: Bool {
        stack.canBack
    }

    public func attach(_ screen: LoomScreenController) {
        stack.pageSizeProvider = { [weak screen] in
            let bounds = screen?.view.bounds ?? .zero
            return NSSize(width: max(1, bounds.width), height: max(1, bounds.height))
        }
        stack.attach(screen, window: nil)
        stack.start(observing: nil)
    }

    public func setWindow(_ window: Window?) {
        stack.observeFullScreen(window)
    }

    public var isEditingFindText: Bool { stack.currentArticle?.isEditingFindText == true }

    public func performPageFind(_ action: NSTextFinder.Action) -> Bool {
        stack.currentArticle?.performPageFind(action) ?? false
    }

    public func dismissPageFind() -> Bool {
        stack.currentArticle?.dismissPageFind() ?? false
    }

    public func back() {
        _ = dismissPageFind()
        stack.back()
    }

    public func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool {
        if let existing = stack.page(forWebPage: webPage.webpageId) {
            stack.push(existing)
            if let anchor {
                (existing.article as? InstantPageArticle)?.scrollToAnchor(anchor, animated: false)
            }
            return true
        }
        let article = InstantPageArticle(context: context, url: url, webPage: webPage, message: nil, anchor: anchor)
        guard let controller = InstantPageViewController(context, url: url, webPage: webPage, message: nil, anchor: anchor, article: article) else { return false }
        stack.push(InstantPageStack.Page(article: article, controller: controller))
        return true
    }

    public func viewWillAppear(_ animated: Bool) {
        stack.viewWillAppear(animated)
    }

    public func viewDidAppear(_ animated: Bool) {
        stack.viewDidAppear(animated)
    }

    public func viewWillDisappear(_ animated: Bool) {
        _ = dismissPageFind()
        stack.viewWillDisappear(animated)
    }

    public func viewDidDisappear(_ animated: Bool) {
        stack.viewDidDisappear(animated)
    }
}
