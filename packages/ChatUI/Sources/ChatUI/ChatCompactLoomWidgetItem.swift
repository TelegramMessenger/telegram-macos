import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Localization
import LocalAnimations
import LoomCore
import LoomUI
import LoomWidgets
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChatCompactLoomWidgetItem: HostedRowItem {
    static let topOffset: CGFloat = 3
    static let installHeight: CGFloat = 26
    static let askPrefix = "ask:"

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let message: Message
    let widget: ChatCustomLoomWidget
    let spec: LoomWidgetPayload.Spec
    let document: Document
    private(set) var contentSize: NSSize = .zero
    private var measuredWidth: CGFloat = 0
    private weak var session: LoomWidgetSession?
    private var cardSession: LoomWidgetSession?
    private let cacheKey = NSObject()
    private static let recentGames: NSCache<NSObject, LoomWidgetSession> = {
        let cache = NSCache<NSObject, LoomWidgetSession>()
        cache.countLimit = 2
        return cache
    }()

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactLoomWidgetItem? {
        guard let message = entry.message, message.media.first is TelegramMediaWidget, let widget = interaction.mode.customChatContents?.loomWidget(message),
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
        super.init(size, stableId: entry.stableId)
    }

    var contentLeft: CGFloat {
        entry.renderType == .bubble ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
    }

    override var height: CGFloat {
        contentSize.height + ChatCompactLoomWidgetItem.topOffset * 2 + (installable ? ChatCompactLoomWidgetItem.installHeight : 0)
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0 else { return result }
        if measuredWidth != width || contentSize == .zero {
            measure(width)
        }
        return result
    }

    private func measure(_ rowWidth: CGFloat) {
        measuredWidth = rowWidth
        let available = max(200, min(rowWidth - contentLeft - ChatCompactRowGeometry.leftInset, 600))
        let width = widget.width > 0 ? min(max(widget.width, 200), available) : available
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
        contentSize = NSMakeSize(width, height)
    }

    private func settle(_ width: CGFloat) {
        guard contentSize.width == width else { return }
        let height = LoomWidgetLayout.measure(document, source: spec.key, state: spec.state, width: width, fixed: widget.height, theme: theme, locale: appCurrentLanguage.languageCode)
        guard abs(height - contentSize.height) > 0.5 else { return }
        contentSize = NSMakeSize(width, height)
        noteHeightOfRow(animated: false)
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
        contentSize = NSMakeSize(contentSize.width, height)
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

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let source = widget.source
        let copy = ContextMenuItem(L.chat.contextCopyWidgetCode, handler: {
            copyToClipboard(source)
        }, itemImage: MenuAnimation.menu_copy.value)
        var own: [ContextMenuItem] = [copy]
        if installable {
            own.insert(ContextMenuItem(L.chat.contextInstallWidget, handler: { [weak self] in
                self?.install()
            }, itemImage: MenuAnimation.menu_add.value), at: 0)
        }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
            |> map { items in own + [ContextSeparatorItem()] + items }
    }

    override func viewClass() -> AnyClass {
        ChatCompactLoomWidgetView.self
    }

    override var backdorColor: NSColor { .clear }

    override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactLoomWidgetItem else { return false }
        return entry == object.entry && widget == object.widget
    }
}

private final class ChatCompactLoomWidgetView: HostedRowView {
    private let container = LoomWidgetHostView(frame: .zero)
    private var installButton: TextButton?
    private var displayedSession: LoomWidgetSession?
    private weak var observedModel: ChatLoomHistoryModel?
    private lazy var scrollListener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
        self?.updateAnimatableContent()
    })

    required init(frame: CGRect) {
        super.init(frame: frame)
        container.returnToInput = { [weak self] in
            (self?.item as? ChatCompactLoomWidgetItem)?.chatInteraction.focusInputField()
        }
        container.captureHint = L.plugins.pressEscToExit
        addSubview(container)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatCompactLoomWidgetItem else { return }
        let session = item.makeSession()
        displayedSession = session
        container.display(session.makeView(width: item.contentSize.width))
        updateInstallButton(item)
        needsLayout = true
    }

    private func updateInstallButton(_ item: ChatCompactLoomWidgetItem) {
        guard item.installable else {
            installButton?.removeFromSuperview()
            installButton = nil
            return
        }
        let button = installButton ?? TextButton()
        if installButton == nil {
            button.scaleOnClick = true
            button.set(handler: { [weak self] _ in
                (self?.item as? ChatCompactLoomWidgetItem)?.install()
            }, for: .Click)
            addSubview(button)
            installButton = button
        }
        button.set(font: .medium(.short), for: .Normal)
        button.set(color: item.presentation.colors.accent, for: .Normal)
        button.set(text: L.chat.widgetInstall, for: .Normal)
        button.sizeToFit(NSMakeSize(12, 6))
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatCompactLoomWidgetItem else { return }
        container.frame = NSRect(origin: NSPoint(x: item.contentLeft, y: ChatCompactLoomWidgetItem.topOffset), size: item.contentSize)
        if let installButton {
            installButton.setFrameOrigin(NSPoint(x: item.contentLeft - 6, y: container.frame.maxY + floor((ChatCompactLoomWidgetItem.installHeight - installButton.frame.height) / 2)))
        }
        updateAnimatableContent()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimatableContent()
    }

    deinit {
        observedModel?.removeScroll(listener: scrollListener)
    }

    override func updateAnimatableContent() {
        let model = window == nil ? nil : item?.owner as? ChatLoomHistoryModel
        if observedModel !== model {
            observedModel?.removeScroll(listener: scrollListener)
            observedModel = model
            model?.addScroll(listener: scrollListener)
        }
        guard let item, let model else { return }
        container.setInViewport(model.visibleHeight(of: item) > 0)
    }
}

extension LoomView: WindowFocusedEventResponder {
    public func routeFocusedEvent(_ event: NSEvent) -> Bool {
        if let host = superview as? LoomWidgetHostView { return host.route(event) }
        return routeCapturedPointer(event)
    }
}
