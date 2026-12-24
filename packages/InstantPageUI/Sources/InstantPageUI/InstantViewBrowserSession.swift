import Foundation
import InputDataUI
import PlatformServices
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class InstantViewBrowserSession {
    public struct Chrome: Equatable {
        public let isBackButton: Bool
        public let title: String
    }

    private let stack: InstantPageStack
    private let context: any AccountContextProtocol
    public let media: LoomNativeControlFactory
    public let chrome = ValuePromise<Chrome>(ignoreRepeated: true)

    public init?(context: any AccountContextProtocol, webPage: TelegramMediaWebpage, url: String, anchor: String?) {
        guard let root = Self.page(context, webPage, url, anchor) else { return nil }
        self.context = context
        self.stack = InstantPageStack(root: root)
        self.media = stack.media
        chrome.set(Chrome(isBackButton: false, title: root.article?.defaultBarTitle ?? ""))
        stack.onStackChanged = { [weak self] back, title in
            self?.chrome.set(Chrome(isBackButton: back, title: title))
        }
    }

    deinit {
        stack.stop()
    }

    private static func page(_ context: any AccountContextProtocol, _ webPage: TelegramMediaWebpage, _ url: String, _ anchor: String?) -> InstantPageStack.Page? {
        let article = InstantPageArticle(context: context, url: url, webPage: webPage, anchor: anchor)
        article.session.binding = AppActions.perform(.articleData, context, article) ?? nil
        guard let binding = article.session.binding,
              let controller = LoomScreens.controller("instantPage.article", context: context, state: ["session": .string(binding.key)], native: ["title": article.defaultBarTitle, "article": article]) as? LoomScreenController else { return nil }
        return InstantPageStack.Page(webPageId: webPage.webpageId, values: article.values, controller: controller, article: article)
    }

    public var currentArticle: InstantPageArticle? {
        stack.current?.article
    }

    public var canGoBack: Bool {
        stack.stack.count > 1
    }

    public func attach(_ screen: LoomScreenController) {
        stack.pageSizeProvider = { [weak screen] in
            let bounds = screen?.view.bounds ?? .zero
            return NSSize(width: max(1, bounds.width), height: max(1, bounds.height))
        }
        stack.attach(screen)
    }

    public func setWindow(_ window: PlatformWindow?) {
        stack.window = window
    }

    public func back() {
        stack.back()
    }

    public func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool {
        if let existing = stack.stack.first(where: { $0.webPageId == webPage.webpageId }) {
            stack.push(existing)
            if let anchor { existing.article?.openAnchor(anchor) }
            return true
        }
        guard let page = Self.page(context, webPage, url, anchor) else { return false }
        stack.push(page)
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
