import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LoomAppKit

public final class InstantViewBrowserSession {
    public struct Chrome: Equatable {
        public let isBackButton: Bool
        public let title: String
    }

    private let stack: InstantPageStack
    private let context: any AccountContextProtocol
    public let media: LoomNativeControlFactory
    public let chrome = ValuePromise<Chrome>(ignoreRepeated: true)

    public static var source: LoomScreenSource {
        .bundled(id: "instantPage.instantView", bundle: .module)
    }

    public static let initialState: [String: Value] = ["windowed": .bool(false)]

    public init?(context: any AccountContextProtocol, webPage: TelegramMediaWebpage, url: String, anchor: String?) {
        let article = InstantPageArticle(context: context, url: url, webPage: webPage, message: nil, anchor: anchor)
        guard let controller = LoomScreens.controller("instantPage.article", context: context, native: ["article": article]) as? LoomScreenController else { return nil }
        let stack = InstantPageStack(root: article, controller: controller, values: [
            "spaceScroll": .bool(true),
            "fullScreen": .bool(false)
        ])
        self.context = context
        self.stack = stack
        self.media = stack.media
        chrome.set(Chrome(isBackButton: false, title: article.defaultBarTitle))
        stack.onCurrentChanged = { [weak self] article in
            guard let self else { return }
            self.chrome.set(Chrome(isBackButton: self.stack.canBack, title: article.websiteName ?? ""))
        }
    }

    deinit {
        stack.stop()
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

    public func back() {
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
        guard let controller = LoomScreens.controller("instantPage.article", context: context, native: ["article": article]) as? LoomScreenController else { return false }
        stack.push(InstantPageStack.Page(article: article, controller: controller))
        return true
    }

    public func viewWillAppear(_ animated: Bool) {
        stack.viewWillAppear(animated)
    }

    public func viewDidAppear() {
        stack.viewDidAppear()
    }

    public func viewWillDisappear(_ animated: Bool) {
        stack.viewWillDisappear(animated)
    }

    public func viewDidDisappear(_ animated: Bool) {
        stack.viewDidDisappear(animated)
    }
}
