import ChatCore
import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputDataUI
import Localization
import LocalAnimations
import LoomCore
import LoomUI
import LoomWidgets
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import LoomAppKit; import ColorEquality; import FoundationUtils
import PlatformServices

public final class ChatCompactLoomWidgetItem: HostedRowItem {
    static let askPrefix = "ask:"

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    public let message: Message
    let widget: ChatCustomLoomWidget
    let spec: LoomWidgetPayload.Spec
    let document: Document
    private(set) var contentSize: NSSize = .zero
    private var rowHeight: CGFloat
    private var measuredWidth: CGFloat = 0
    private weak var session: LoomWidgetSession?
    private var cardSession: LoomWidgetSession?
    private let cacheKey = NSObject()
    private static let recentGames: NSCache<NSObject, LoomWidgetSession> = {
        let cache = NSCache<NSObject, LoomWidgetSession>()
        cache.countLimit = 2
        return cache
    }()

    public static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactLoomWidgetItem? {
        guard ChatCompactWidgetLayout.isAvailable, let message = entry.message, message.media.first is TelegramMediaWidget, let widget = interaction.mode.customChatContents?.loomWidget(message),
              case let .success(spec) = spec(widget),
              case let .ready(document)? = LoomWidgetCompiler.shared.cached(spec.key) else { return nil }
        return ChatCompactLoomWidgetItem(size, entry: entry, message: message, widget: widget, spec: spec, document: document, interaction: interaction, presentation: presentation)
    }

    static func spec(_ widget: ChatCustomLoomWidget) -> Result<LoomWidgetPayload.Spec, LoomWidgetPayload.Rejection> {
        guard let entry = widget.entry, !widget.files.isEmpty else {
            return LoomWidgetPayload.parse(source: widget.source, version: widget.version, stateJSON: widget.state)
        }
        return LoomWidgetPayload.parse(entry: entry, files: widget.files.filter { LoomWidgetPackage.validPath($0.key) }, version: widget.version, stateJSON: widget.state)
    }

    var installable: Bool {
        widget.project != nil
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, widget: ChatCustomLoomWidget, spec: LoomWidgetPayload.Spec, document: Document,
                 interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.message = message
        self.widget = widget
        self.spec = spec
        self.document = document
        self.rowHeight = ChatCompactWidgetLayout.height(0, installable: widget.project != nil) ?? 0
        super.init(size, stableId: entry.stableId)
    }

    fileprivate var placement: Value {
        .record([
            "bubble": .bool(entry.renderType == .bubble),
            "avatarColumn": .bool(!chatInteraction.assistantLayout),
            "inset": .double(ChatCompactRowGeometry.leftInset),
            "avatarInset": .double(ChatCompactRowGeometry.listAvatarColumn)
        ])
    }

    public override var height: CGFloat { rowHeight }

    public override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0 else { return result }
        if measuredWidth != width || contentSize == .zero {
            measure(width)
        }
        return result
    }

    private func measure(_ rowWidth: CGFloat) {
        guard let width = ChatCompactWidgetLayout.width(rowWidth, preferred: widget.width, placement: placement) else { return }
        measuredWidth = rowWidth
        LoomWidgetLayout.note(width: width)
        let height: CGFloat
        if widget.height > 0 {
            height = min(max(widget.height, LoomWidgetSession.minimumHeight), LoomWidgetSession.maximumHeight)
        } else if let cached = LoomWidgetLayout.cachedHeight(spec.key, width: width) {
            height = cached
        } else if Thread.isMainThread {
            height = LoomWidgetLayout.measure(document, source: spec.key, state: spec.state, width: width, fixed: widget.height, theme: theme, locale: appCurrentLanguage.languageCode)
        } else {
            height = LoomWidgetLayout.nearestHeight(spec.key, width: width) ?? LoomWidgetSession.minimumHeight
            DispatchQueue.main.async { [weak self] in
                self?.settle(width)
            }
        }
        setContentSize(NSSize(width: width, height: height))
    }

    private func settle(_ width: CGFloat) {
        guard contentSize.width == width else { return }
        let height = LoomWidgetLayout.measure(document, source: spec.key, state: spec.state, width: width, fixed: widget.height, theme: theme, locale: appCurrentLanguage.languageCode)
        guard abs(height - contentSize.height) > 0.5 else { return }
        setContentSize(NSSize(width: width, height: height))
        noteHeightOfRow(animated: false)
    }

    private func setContentSize(_ size: CGSize) {
        contentSize = size
        if let height = ChatCompactWidgetLayout.height(size.height, installable: installable) { rowHeight = height }
    }

    var theme: LoomTheme {
        let colors = presentation.colors
        let base = colors.isDark ? LoomTheme.dark : LoomTheme.light
        var palette = base.colors
        palette["text"] = colors.text.cgColor
        palette["secondary"] = colors.grayText.cgColor
        palette["accent"] = colors.accent.cgColor
        palette["accentText"] = colors.underSelectedColor.cgColor
        palette["background"] = colors.background.cgColor
        palette["card"] = colors.background.cgColor
        palette["surface"] = colors.grayBackground.cgColor
        palette["separator"] = colors.border.cgColor
        palette["red"] = colors.redUI.cgColor
        palette["green"] = colors.greenUI.cgColor
        return LoomTheme(colors: palette, fontSizes: base.fontSizes, isDark: colors.isDark)
    }

    func makeSession() -> LoomWidgetSession {
        if let session { return session }
        let messageId = message.id
        let contents = chatInteraction.mode.customChatContents
        let session = LoomWidgetSession(
            document: document, state: spec.state, theme: theme, locale: appCurrentLanguage.languageCode, canRequest: widget.canRequest,
            ask: { [weak contents] text in
                _ = contents?.widgetRequest(messageId: messageId, data: ChatCompactLoomWidgetItem.askPrefix + text, completion: { _ in })
            },
            request: { [weak contents] data, complete in
                guard !data.hasPrefix(ChatCompactLoomWidgetItem.askPrefix), let contents else {
                    complete(.failure(.notAllowed))
                    return
                }
                let handled = contents.widgetRequest(messageId: messageId, data: data, completion: { result in
                    switch result {
                    case let .success(answer): complete(.success(answer))
                    case .failure(.timeout): complete(.failure(.timeout))
                    case .failure(.notAllowed): complete(.failure(.notAllowed))
                    case .failure(.failed): complete(.failure(.failed))
                    }
                })
                if !handled {
                    complete(.failure(.notAllowed))
                }
            }
        )
        self.session = session
        if document.nodes.contains(where: { $0.kind == .scene3D || $0.kind == .particles || $0.prop(.physics) != nil || $0.prop(.particles) != nil }) {
            Self.recentGames.setObject(session, forKey: cacheKey)
        } else {
            cardSession = session
        }
        let view = session.makeView(width: contentSize.width)
        view.onUpdate = { [weak self] _ in
            DispatchQueue.main.async {
                self?.contentUpdated()
            }
        }
        return session
    }

    private func contentUpdated() {
        guard widget.height <= 0, let session, contentSize.width > 0 else { return }
        let height = session.height(for: contentSize.width, fixed: 0)
        guard abs(height - contentSize.height) > 0.5 else { return }
        setContentSize(NSSize(width: contentSize.width, height: height))
        if let model = owner as? ChatLoomHistoryModel {
            model.noteStructuralHeight(of: self) {}
        } else {
            noteHeightOfRow(animated: true)
        }
    }

    func install() {
        guard installable else { return }
        chatInteraction.mode.customChatContents?.installLoomWidget(message)
    }

    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let source = widget.source
        let own: [ContextMenuItem] = ChatCompactWidgetLayout.menuActions(installable: installable).compactMap { action in
            switch action {
            case "install":
                return ContextMenuItem(L.chat.contextInstallWidget, handler: { [weak self] in
                    self?.install()
                }, itemImage: MenuAnimation.menu_add.rawValue)
            case "copy":
                return ContextMenuItem(L.chat.contextCopyWidgetCode, handler: {
                    Platform.current.pasteboard.copy(source)
                }, itemImage: MenuAnimation.menu_copy.rawValue)
            case "separator":
                return ContextMenuItem.separator()
            default:
                return nil
            }
        }
        return ChatCompactRowsHooks.shared.chatMenuItems(message, entry, nil, chatInteraction)
            |> map { own + $0 }
    }

    public override func viewClass() -> AnyClass {
        LoomView.self
    }

    public override var backdorColor: NSColor { .clear }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactLoomWidgetItem else { return false }
        return entry == object.entry && widget == object.widget
    }
}

public final class ChatCompactLoomWidgetMount {
    private final class WidgetControl: LoomNativePlaybackControl {
        let container: LoomWidgetHostView
        let game: LoomView
        var view: NSView { game }

        init(_ container: LoomWidgetHostView, _ game: LoomView) {
            self.container = container
            self.game = game
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func setPlayable(_ playable: Bool) { container.setPlayable(playable) }
    }

    private let screen: LoomEmbeddedScreen
    private let container: LoomWidgetHostView
    private let registry: LoomHostText
    private var item: ChatCompactLoomWidgetItem
    private var displayedSession: LoomWidgetSession?
    private weak var observedModel: ChatLoomHistoryModel?
    private var installInk: Value = .null
    private var publishedRow: Value = .null
    private var installTitle: (text: String, color: NSColor)?
    private var palette: Int?
    private let menuRequest = MetaDisposable()
    private lazy var scrollListener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
        self?.updateVisibility()
    })

    public var view: LoomView { screen.view }

    public init?(item: ChatCompactLoomWidgetItem, frame: CGRect) {
        let environment = InputDataUIHooks.shared.loomEnvironment(item.presentation) ?? LoomUIEnvironment {
            LoomUIContext(theme: item.theme, localize: { translate(key: $0, []) })
        }
        let container = LoomWidgetHostView()
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        guard let screen = LoomEmbeddedScreen(ChatCompactWidgetLayout.source, environment: environment,
                                              account: nil, frame: frame, media: { element, _ in
            element.style.image == "chat.widget.surface" ? container.game.map { WidgetControl(container, $0) } : nil
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false,
                                              hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.container = container
        self.registry = registry
        self.item = item
        container.returnToInput = { [weak self] in self?.item.chatInteraction.focusInputField() }
        container.captureHint = L.plugins.pressEscToExit
        container.released = { [weak screen] in screen?.view.releaseNative(id: "widget-surface") }
        screen.onEvent = { [weak self] name, _ in
            if name == "installWidget" { self?.item.install() }
            if name == "widgetMenu" { self?.showMenu() }
        }
        view.onWindowChange = { [weak self] change in
            switch change {
            case .attachment:
                self?.updateVisibility()
                self?.updateFontSmoothing()
            case .backingProperties:
                self?.updateFontSmoothing()
            }
        }
        updateFontSmoothing()
        update(item: item, size: frame.size)
    }

    deinit {
        observedModel?.removeScroll(listener: scrollListener)
        menuRequest.dispose()
    }

    public func update(item: ChatCompactLoomWidgetItem, size: CGSize) {
        if self.item !== item {
            self.item = item
            menuRequest.set(nil)
        }
        screen.presentationOverride = item.presentation
        let session = item.makeSession()
        displayedSession = session
        let game = session.makeView(width: item.contentSize.width)
        if container.game !== game {
            container.display(game)
            view.adoptNative(WidgetControl(container, game), forElementId: "widget-surface")
        }
        updateInstallInk()
        let row: Value = .record([
            "width": .double(size.width), "height": .double(size.height),
            "widgetWidth": .double(item.contentSize.width), "widgetHeight": .double(item.contentSize.height),
            "placement": item.placement, "install": installInk
        ])
        if view.frame.size != size { view.setFrameSize(size) }
        if publishedRow != row {
            publishedRow = row
            view.runtime.set("row", row)
            view.updateNow()
        }
        updateVisibility()
    }

    private func updateInstallInk() {
        guard item.installable else {
            if installTitle != nil { registry.unregister("install") }
            installTitle = nil
            installInk = .null
            return
        }
        let text = L.chat.widgetInstall
        let color = item.presentation.colors.accent
        let identity = view.theme.identity
        guard installTitle?.text != text || installTitle?.color != color || palette != identity else { return }
        installTitle = (text, color)
        palette = identity
        if let layout = LoomCoreTextBackend.Label(text, font: .medium(.short), color: color).layout(width: .greatestFiniteMagnitude, lineLimit: 1, alignment: .center) {
            let generation = registry.register("install", layout.withPaletteIdentity(identity))
            installInk = .record([
                "width": .double(layout.size.width), "height": .double(layout.size.height),
                "title": .string(text), "spans": LoomHostText.spans(id: "install", generation: generation, text: text)
            ])
        } else {
            registry.unregister("install")
            installInk = .null
        }
    }

    private func updateFontSmoothing() {
        let scale = view.window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 1
        view.runtime.set("smooth", .bool(scale == 1))
    }

    private func updateVisibility() {
        let model = view.window == nil ? nil : item.owner as? ChatLoomHistoryModel
        if observedModel !== model {
            observedModel?.removeScroll(listener: scrollListener)
            observedModel = model
            model?.addScroll(listener: scrollListener)
        }
        if let model {
            container.setInViewport(model.visibleHeight(of: item) > 0)
        }
    }

    private func showMenu() {
        guard let event = view.menuEvent else { return }
        let item = self.item
        let location = view.convert(event.locationInWindow, from: nil)
        menuRequest.set((item.menuItems(in: location) |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak item] items in
            guard let self, self.item === item, self.view.window === event.window else { return }
            self.view.showMenu(items, event: event)
        }))
    }
}

private enum ChatCompactWidgetLayout {
    static let source = LoomScreenSource.bundled(id: "chat.compact.widget", bundle: .module)
    private static let presentation = ChatPresentationDocument("chat.compact.widget", bundle: .module)
    static let isAvailable = number("measureHeight", [.int(0), .bool(false)]) != nil

    static func width(_ width: CGFloat, preferred: CGFloat, placement: Value) -> CGFloat? {
        number("measureWidth", [.double(width), .double(preferred), placement])
    }

    static func height(_ contentHeight: CGFloat, installable: Bool) -> CGFloat? {
        number("measureHeight", [.double(contentHeight), .bool(installable)])
    }

    static func menuActions(installable: Bool) -> [String] {
        (presentation.value("menuActions", [.bool(installable)], slot: "output")?.asList ?? []).compactMap(\.asString)
    }

    private static func number(_ handler: String, _ arguments: [Value]) -> CGFloat? {
        guard let result = presentation.value(handler, arguments, slot: "output")?.asFiniteDouble else { return nil }
        return CGFloat(result)
    }
}

extension LoomView: WindowFocusedEventResponder {
    public func routeFocusedEvent(_ event: NSEvent) -> Bool {
        if let host = LoomWidgetHostView.router(for: self) { return host.route(event) }
        return routeCapturedPointer(event)
    }
}
