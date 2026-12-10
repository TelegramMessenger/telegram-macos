import ChatHistoryModel
import ChatUI
import Cocoa
import DocumentXPC
import FilePanels
import HTMLBubbles
import HiddenChats
import HostedRows
import InlineStickers
import InputDataUI
import InstantPageUI
import LocalAnimations
import LockdownMode
import LoomCore
import LoomUI
import Postbox
import PremiumStatusViews
import SelectPeersUI
import ShortPeerRow
import SwiftSignalKit
import SystemPermissions
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import WebAppUI

extension LoomPeerAvatars: @retroactive BrowserPeerAvatars {}

private final class WebappBrowserLottieSurface {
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

    func apply(source: String, color: NSColor, size: CGSize, scale: CGFloat) {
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

private final class WebappBrowserLottieLayer: LoomHostedLayer {
    private let surface: WebappBrowserLottieSurface

    init(surface: WebappBrowserLottieSurface) {
        self.surface = surface
    }

    var layer: CALayer { surface.layer }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = NSColor(cgColor: theme.color(element.style.foreground, default: "text")) ?? NSColor.labelColor
        surface.apply(source: element.style.image, color: color, size: size, scale: scale)
    }
}

private final class WebappBrowserLottieSlot {
    weak var surface: WebappBrowserLottieSurface?

    init(_ surface: WebappBrowserLottieSurface) {
        self.surface = surface
    }
}

private final class AppBrowserToolbarLottieHost: BrowserToolbarLottieHost {
    private var lottieSurfaces: [String: WebappBrowserLottieSlot] = [:]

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
        if let existing = lottieSurfaces[slot]?.surface {
            return WebappBrowserLottieLayer(surface: existing)
        }
        lottieSurfaces = lottieSurfaces.filter { $0.value.surface != nil }
        let surface = WebappBrowserLottieSurface(kind: kind)
        lottieSurfaces[slot] = WebappBrowserLottieSlot(surface)
        return WebappBrowserLottieLayer(surface: surface)
    }
}

private final class AppBrowserInstantViewSession: BrowserInstantViewSession {
    private let session: InstantViewBrowserSession

    init?(_ context: any AccountContextProtocol, webPage: TelegramMediaWebpage, url: String, anchor: String?) {
        guard let session = InstantViewBrowserSession(context: context, webPage: webPage, url: url, anchor: anchor) else {
            return nil
        }
        self.session = session
    }

    var source: LoomScreenSource { InstantViewBrowserSession.source }
    var initialState: [String: Value] { InstantViewBrowserSession.initialState }
    var libraries: LoomLibraries { session.libraries }
    var media: LoomNativeControlFactory { session.media }
    var chromeState: Signal<BrowserInstantViewChrome, NoError> {
        session.chrome.get() |> map { BrowserInstantViewChrome(isBackButton: $0.isBackButton, title: $0.title) }
    }
    var fontSerif: Bool { session.fontSerif }
    var canGoBack: Bool { session.canGoBack }
    var currentArticle: BrowserInstantViewArticle? {
        session.currentArticle.map {
            BrowserInstantViewArticle(instantPage: $0.instantPage, webPage: $0.webPage, defaultBarTitle: $0.defaultBarTitle, url: $0.url)
        }
    }

    func attach(_ screen: LoomScreenController) {
        session.attach(screen)
    }

    func setWindow(_ window: Window?) {
        session.setWindow(window)
    }

    func back() {
        session.back()
    }

    func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool {
        session.add(url: url, webPage: webPage, anchor: anchor)
    }

    func viewWillAppear(_ animated: Bool) {
        session.viewWillAppear(animated)
    }

    func viewDidAppear(_ animated: Bool) {
        session.viewDidAppear(animated)
    }

    func viewWillDisappear(_ animated: Bool) {
        session.viewWillDisappear(animated)
    }

    func viewDidDisappear(_ animated: Bool) {
        session.viewDidDisappear(animated)
    }
}

private final class AppBrowserSharePreviewMessage: BrowserSharePreviewMessage {
    let item: HostedRowItem

    init(_ item: HostedRowItem) {
        self.item = item
    }

    var height: CGFloat { item.height }

    var accessibilityLabel: String? { item.accessibilityLabel }

    func makeSize(_ width: CGFloat) {
        _ = item.makeSize(width)
    }
}

private final class AppBrowserSharePreviewHost: View, HostedRowOwner, HTMLTwidgetHistory, BrowserSharePreviewHost {
    private static let spacing: CGFloat = 10
    private var item: HostedRowItem?
    private var row: HostedRowView?

    override var isFlipped: Bool { false }

    func host(_ message: any BrowserSharePreviewMessage) {
        guard let wrapped = message as? AppBrowserSharePreviewMessage else {
            return
        }
        let item = wrapped.item
        guard self.item !== item else {
            return
        }
        self.item?.owner = nil
        self.item?._index = nil
        row?.removeFromSuperview()
        row = nil
        self.item = item
        item._index = 0
        item.owner = self
        guard let cls = item.viewClass() as? HostedRowView.Type else {
            return
        }
        let row = cls.init(frame: rowFrame(item).size.bounds)
        self.row = row
        addSubview(row)
        row.frame = rowFrame(item)
        row.set(item: item, animated: false)
        row.updateLayout(size: row.frame.size, transition: .immediate)
    }

    func placeRow() {
        guard let item, let row else {
            return
        }
        let frame = rowFrame(item)
        if row.frame != frame {
            row.frame = frame
            row.updateLayout(size: frame.size, transition: .immediate)
        }
    }

    private func rowFrame(_ item: HostedRowItem) -> NSRect {
        return NSMakeRect(0, Self.spacing, bounds.width, item.height)
    }

    var rowOwnerWidth: CGFloat { bounds.width }

    func rowOwnerVisibleRows() -> NSRange {
        return NSMakeRange(0, item == nil ? 0 : 1)
    }

    func rowOwnerRect(of item: HostedRowItem) -> NSRect {
        return item === self.item ? rowFrame(item) : .zero
    }

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options: NSTableView.AnimationOptions, presentAsNew: Bool) {
        guard item === self.item, let row else {
            return
        }
        placeRow()
        row.set(item: item, animated: animated)
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard item === self.item else {
            return
        }
        placeRow()
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
        return item === self.item ? row : nil
    }

    var twidgetClip: NSView { self }
    var twidgetViewport: CGRect { bounds }
    var twidgetWindow: NSWindow? { window }
    var twidgetDocument: NSView? { self }
    var twidgetCount: Int { item == nil ? 0 : 1 }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { rowOwnerVisibleRows() }
    func twidgetItem(at index: Int) -> HostedRowItem { item! }
    func twidgetRect(of item: HostedRowItem) -> NSRect { rowOwnerRect(of: item) }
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
        return AppBrowserSharePreviewMessage(item)
    }, makeSharePreviewHost: {
        AppBrowserSharePreviewHost(frame: .zero)
    }, makeInstantViewSession: { context, webPage, url, anchor in
        AppBrowserInstantViewSession(context, webPage: webPage, url: url, anchor: anchor)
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
    hooks.hiddenChatsActivityFilter = { account in
        HiddenChatsContext.context(for: account).visibility |> map { visibility in
            { peerId in visibility.allowsActivity(from: peerId) }
        }
    }
    hooks.usesNonPersistentWebStorage = { account, botId in
        let hiddenChats = HiddenChatsContext.context(for: account).current
        return hiddenChats.isPrivate || botId.map({ hiddenChats.hiddenPeerIds.contains($0) }) == true
    }
    hooks.loadInlineEmoji = { context, fileId in
        context.inlinePacksContext.load(fileId: fileId)
    }
    hooks.markFileQuarantine = { path in
        FileQuarantine.mark(path)
    }
    hooks.presentBotInvitePicker = { context, window, bot in
        presentBotInvitePicker(context: context, window: window, bot: bot)
    }
    hooks.openFilePanel = { allowMultiple, canChooseDirectories, window, completion in
        filePanel(with: nil, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, completion: completion)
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
    hooks.premiumStatusControlSize = { peer, isBig, left in
        PremiumStatusControl.controlSize(peer, isBig, left: left)
    }
    hooks.makeEmojiStatusLayer = { element, avatars, context in
        guard let avatars = avatars as? LoomPeerAvatars else { return nil }
        return LoomEmojiStatusLayer.make(element, avatars: avatars, context: context)
    }
    hooks.makePeerAvatars = { account, fallback, placeholderFont in
        LoomPeerAvatars(account: account, fallback: fallback, placeholderFont: placeholderFont)
    }
    hooks.peerAvatarName = { peerId in
        LoomPeerAvatars.name(peerId)
    }
    hooks.makeToolbarLottieHost = {
        AppBrowserToolbarLottieHost()
    }
    hooks.menuIcon = { icon in
        switch icon {
        case .checkSelected:
            return MenuAnimation.menu_check_selected.value
        case .share:
            return MenuAnimation.menu_share.value
        case .clearHistory:
            return MenuAnimation.menu_clear_history.value
        case .apps:
            return MenuAnimation.menu_apps.value
        case .closeMultiple:
            return MenuAnimation.menu_close_multiple.value
        case .expand:
            return MenuAnimation.menu_expand.value
        case .collapse:
            return MenuAnimation.menu_collapse.value
        case .reload:
            return MenuAnimation.menu_reload.value
        case .gear:
            return MenuAnimation.menu_gear.value
        case .plus:
            return MenuAnimation.menu_plus.value
        case .delete:
            return MenuAnimation.menu_delete.value
        }
    }
    hooks.menuIconByName = { name in
        MenuAnimation(rawValue: name)?.value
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
