import ChatHistoryModel
import ChatUI
import Foundation
import HTMLBubbles
import HostedRows
import InstantPageRendering
import InstantPageUI
import LockdownMode
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import WebAppUI

extension InstantViewBrowserSession: @retroactive BrowserInstantViewSession {}

public extension BrowserInstantViewSession where Self: InstantViewBrowserSession {
    var chromeState: Signal<BrowserInstantViewChrome, NoError> {
        chrome.get() |> map { BrowserInstantViewChrome(isBackButton: $0.isBackButton, title: $0.title) }
    }
    var currentArticle: BrowserInstantViewArticle? {
        let article: InstantPageArticle? = self.currentArticle
        return article.map {
            BrowserInstantViewArticle(instantPage: $0.instantPage, webPage: $0.webPage, defaultBarTitle: $0.defaultBarTitle, url: $0.url)
        }
    }
}

private final class AppBrowserSharePreviewMessage: BrowserSharePreviewMessage {
    let item: HostedRowItem
    private let text: String
    private var host: AppBrowserSharePreviewHost?

    init(_ item: HostedRowItem, text: String) {
        self.item = item
        self.text = text
    }

    var height: CGFloat { item.height }

    func makeSize(_ width: CGFloat) {
        _ = item.makeSize(width)
    }

    func mount(width: CGFloat, replacing previous: (any BrowserSharePreviewHost)?) -> (any BrowserSharePreviewHost)? {
        if let host { return host }
        guard let host = AppBrowserSharePreviewHost(item, width: width) else { return nil }
        self.host = host
        host.control.view.setAccessibilityLabel(item.accessibilityLabel ?? text)
        if let previous = previous?.control.view, let parent = previous.superview {
            parent.addSubview(host.control.view, positioned: .above, relativeTo: previous)
            previous.removeFromSuperview()
        }
        return host
    }
}

private final class AppBrowserSharePreviewHost: HostedRowOwner, HTMLTwidgetHistory, BrowserSharePreviewHost {
    private enum Mount {
        case widget(ChatMessagePreviewWidgetMount)
        case preview(any HostedRowPreviewMount)
        case row(HostedRowView)
    }

    private let item: HostedRowItem
    private let mount: Mount
    let control: any LoomNativeControl
    private var rect: CGRect
    private let placed = ValuePipe<Void>()

    init?(_ item: HostedRowItem, width: CGFloat) {
        let rect = CGRect(x: 0, y: 0, width: width, height: item.height)
        if let widget = (item as? ChatMessagePreviewWidgetItem)?.mount() {
            mount = .widget(widget)
            control = LoomDocumentModalView.HostedControl(view: widget.view)
        } else if item is ChatMessagePreviewWidgetItem {
            return nil
        } else if let preview = (item as? HostedRowPreviewItem)?.mountPreview(in: rect) {
            mount = .preview(preview)
            control = LoomDocumentModalView.HostedControl(view: preview.view)
        } else if item.hostsRowView, let row = HostedRowView(frame: rect.size.bounds) {
            mount = .row(row)
            control = LoomDocumentModalView.HostedControl(view: row.view)
        } else {
            return nil
        }
        self.item = item
        self.rect = rect
        item._index = 0
        item.owner = self
        switch mount {
        case let .widget(widget):
            HTMLTwidgetHistories.anchor(self, at: widget.view)
            widget.place(in: rect, flipped: true)
        case let .row(row):
            row.view.frame = rect
            row.set(item: item, animated: false)
        case .preview:
            break
        }
    }

    deinit {
        if item.owner === self {
            item.owner = nil
            item._index = nil
        }
    }

    func frame(for rect: CGRect) -> CGRect {
        self.rect = rect
        defer { placed.putNext(Void()) }
        switch mount {
        case let .widget(widget):
            widget.place(in: rect, flipped: control.view.superview?.isFlipped ?? true)
            return control.view.frame
        case let .preview(preview):
            preview.place(in: rect)
        case let .row(row):
            row.view.frame = rect
        }
        return rect
    }

    var rowOwnerWidth: CGFloat { rect.width }

    func rowOwnerVisibleRows() -> NSRange {
        return NSMakeRange(0, 1)
    }

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, presentAsNew: Bool) {
        guard item === self.item else { return }
        switch mount {
        case let .widget(widget):
            widget.place(in: rect, flipped: control.view.superview?.isFlipped ?? true, refresh: true)
        case let .preview(preview):
            _ = preview.bind(item, in: rect, animated: animated)
        case let .row(row):
            _ = frame(for: rect)
            row.set(item: item, animated: animated)
        }
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard item === self.item else {
            return
        }
        _ = frame(for: rect)
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary _: Bool) -> HostedRowView? {
        guard item === self.item, case let .row(row) = mount else { return nil }
        return row
    }

    var twidgetViewportChanges: Signal<Void, NoError> { placed.signal() }
    var twidgetViewport: CGRect { control.view.bounds }
    var twidgetWindow: PlatformWindow? { control.view.hostWindow }
    func twidgetRect(for view: PlatformHost) -> CGRect? { view.rect(view.bounds, toHost: control.view) }
    var twidgetCount: Int { 1 }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { rowOwnerVisibleRows() }
    func twidgetItem(at index: Int) -> HostedRowItem { item }
    func twidgetRect(of item: HostedRowItem) -> CGRect { item === self.item ? control.view.bounds : .zero }
}

public func browserHooks() -> BrowserHooks {
    var hooks = BrowserHooks(makeSharePreviewMessage: { initialSize, context, message, heightDidChange in
        let interactions = ChatInteraction(chatLocation: .peer(context.peerId), context: context, isLogInteraction: true)
        let entry = ChatHistoryEntry.MessageEntry(message, .init(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let item: HostedRowItem
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, message.media.first is TelegramMediaWidget {
            item = ChatMessagePreview.makeWidgetPreviewRow(initialSize, entry: entry, interaction: interactions, presentation: theme, heightDidChange: heightDidChange)
        } else {
            item = ChatMessagePreview.makeRow(initialSize, entry: entry, interaction: interactions, presentation: theme)
        }
        return AppBrowserSharePreviewMessage(item, text: message.text)
    }, makeInstantViewSession: { context, webPage, url, anchor in
        InstantViewBrowserSession(context: context, webPage: webPage, url: url, anchor: anchor)
    })
    hooks.browser = { context, tabs, find, start in
        (context as? any AppAccountContext)?.loomAppData.browser(tabs: tabs, find: find, start: start)
    }
    hooks.webPage = { context, state, dispatch in
        (context as? any AppAccountContext)?.loomAppData.webPage(state: state, dispatch: dispatch)
    }
    hooks.prepareWebApp = { context, tab, attach, theme in
        guard let context = context as? any AppAccountContext, let id = tab.peer?.id else { return nil }
        let app: LoomAppDataAccountBackend.WebApp
        switch tab {
        case let .mainapp(_, source): app = .main(context.peerId, source)
        case let .simple(_, url, _, source): app = .simple(url, source)
        case let .webapp(_, peer, _, url, payload, thread, reply, menu): app = .menu(peer, url, payload, menu, reply, thread)
        case let .straight(_, _, _, result): app = .resolved(result)
        default: return nil
        }
        return context.loomAppData.prepareWebApp(app, bot: id, attach: attach, theme: theme)
    }
    hooks.linkAuthorization = { context, request in
        (context as? any AppAccountContext)?.loomAppData.linkAuthorization(request)
    }
    hooks.game = { context, id, present, recipients in
        (context as? any AppAccountContext)?.loomAppData.game(messageId: id, present: present, recipients: recipients)
    }
    return hooks
}
