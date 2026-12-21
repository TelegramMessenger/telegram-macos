import ChatHistoryModel
import ChatUI
import Cocoa
import DocumentXPC
import FeatureScreensUI
import HTMLBubbles
import HostedRows
import InputDataUI
import InstantPageUI
import LocalAnimations
import LockdownMode
import LoomCore
import LoomUI
import TelegramCoreBackend
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import TelegramLinks
import TelegramMedia
import TelegramTheme
import WebAppUI


private final class WebappBrowserLottieSurface: LoomHostedLayer {
    enum Kind {
        case backClose
        case more
    }

    let layer = CALayer()
    private let kind: Kind
    private var context: AnimationPlayerContext?
    private var generation = 0
    private var value = ""
    private var color: NSColor?
    private var size = CGSize.zero
    private var scale = 0
    private var restAnimation: LottieAnimation?

    init(kind: Kind) {
        self.kind = kind
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = NSColor(cgColor: theme.color(element.style.foreground, default: "text")) ?? NSColor.labelColor
        let source = element.style.image
        guard size.width > 0, size.height > 0 else { return }
        let parts = source.split(separator: ":")
        let next = parts.count >= 3 ? String(parts[2]) : ""
        let backing = max(1, Int(scale))
        let restyled = self.color != color || self.size != size || self.scale != backing
        let changed = next != value
        let first = value.isEmpty
        self.color = color
        self.size = size
        self.scale = backing
        layer.contentsScale = CGFloat(backing)
        switch kind {
        case .backClose:
            guard changed || restyled else { return }
            let animation: LocalAnimatedSticker = next == "back" ? .browser_close_to_back : .browser_back_to_close
            guard let data = animation.data else { return }
            let animates = !first && !restyled
            let policy: LottiePlayPolicy = animates ? .toEnd(from: 0) : .toEnd(from: .max)
            start(LottieAnimation(compressed: data, key: .init(key: .bundle(animation.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue()))
        case .more:
            if restyled, let data = LocalAnimatedSticker.browser_more.data {
                let built = LottieAnimation(compressed: data, key: .init(key: .bundle(LocalAnimatedSticker.browser_more.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: .toEnd(from: .max), maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue())
                restAnimation = built
                start(built)
            }
            if !first && changed, let rest = restAnimation {
                start(rest.withUpdatedPolicy(.onceEnd))
            }
        }
        value = next
    }

    private func start(_ animation: LottieAnimation) {
        generation &+= 1
        let current = generation
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}

private final class AppBrowserToolbarLottieHost: BrowserToolbarLottieHost {
    private var lottieSurfaces: [String: Weak<WebappBrowserLottieSurface>] = [:]

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        let source = element.style.image
        let kind: WebappBrowserLottieSurface.Kind
        let prefix: String
        if source.hasPrefix("webBrowser:backClose:") {
            kind = .backClose
            prefix = "backClose"
        } else if source.hasPrefix("webBrowser:more:") {
            kind = .more
            prefix = "more"
        } else {
            return nil
        }
        var anchor = element.parent
        while let candidate = anchor, candidate.style.id.isEmpty {
            anchor = candidate.parent
        }
        let slot = prefix + ":" + (anchor?.style.id ?? "")
        if let existing = lottieSurfaces[slot]?.value {
            return existing
        }
        lottieSurfaces = lottieSurfaces.filter { $0.value.value != nil }
        let surface = WebappBrowserLottieSurface(kind: kind)
        lottieSurfaces[slot] = Weak(surface)
        return surface
    }
}

extension InstantViewBrowserSession: @retroactive BrowserInstantViewSession {}

public extension BrowserInstantViewSession where Self: InstantViewBrowserSession {
    var source: LoomScreenSource { InstantViewBrowserSession.source }
    var initialState: [String: Value] { InstantViewBrowserSession.initialState }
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

    init?(_ item: HostedRowItem, width: CGFloat) {
        let rect = NSMakeRect(0, 0, width, item.height)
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

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options _: NSTableView.AnimationOptions, presentAsNew: Bool) {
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

    var twidgetViewportSource: HTMLTwidgetViewportSource { .control(control) }
    var twidgetViewport: CGRect { control.view.bounds }
    var twidgetWindow: NSWindow? { control.view.window }
    func twidgetRect(for view: NSView) -> CGRect? { view.convert(view.bounds, to: control.view) }
    var twidgetCount: Int { 1 }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { rowOwnerVisibleRows() }
    func twidgetItem(at index: Int) -> HostedRowItem { item }
    func twidgetRect(of item: HostedRowItem) -> NSRect { item === self.item ? control.view.bounds : .zero }
}

func installBrowserUIHooks() {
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
    hooks.importFavicon = { data, size, scale, allowSVG in
        Signal { subscriber in
            let importer = DocumentImageImport(faviconSize: size, scale: scale, allowSVG: allowSVG, client: .fast)
            importer.load(.data(data)) { image in
                subscriber.putNext(image)
                subscriber.putCompletion()
            }
            return ActionDisposable { importer.cancel() }
        }
    }
    hooks.browser = { context, tabs, find, start in
        (context as? AccountContext)?.loomAppData.browser(tabs: tabs, find: find, start: start)
    }
    hooks.webPage = { context, state, dispatch in
        (context as? AccountContext)?.loomAppData.webPage(state: state, dispatch: dispatch)
    }
    hooks.prepareWebApp = { context, tab, attach, theme in
        guard let context = context as? AccountContext, let id = tab.peer?.id else { return nil }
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
        (context as? AccountContext)?.loomAppData.linkAuthorization(request)
    }
    hooks.game = { context, id, present, recipients in
        (context as? AccountContext)?.loomAppData.game(messageId: id, present: present, recipients: recipients)
    }
    hooks.markFileQuarantine = { path in
        FileQuarantine.mark(path)
    }
    hooks.presentBotInvitePicker = { context, window, bot in
        LoomPeerPicker.presentBotInvite(context: context, window: window, bot: bot)
    }
    hooks.saveFilePanel = { file, named, window, completion in
        savePanel(file: file, named: named, for: window, completion: completion)
    }
    hooks.requestMediaPermission = { kind in
        switch kind {
        case .video:
            return requestMediaPermission(.video)
        case .audio:
            return requestMediaPermission(.audio)
        }
    }
    hooks.makeToolbarLottieHost = {
        AppBrowserToolbarLottieHost()
    }
    hooks.folderBotThumbFile = {
        MenuAnimation.menu_folder_bot.file
    }
    hooks.urlWithoutScheme = { url in
        urlWithoutScheme(from: url)
    }
    hooks.explicitUrl = { address in
        explicitUrl(address)
    }
    installBrowserHooks(hooks)
}
