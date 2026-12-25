import ChatCore
import Foundation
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
import FoundationUtils
import PlatformServices

public final class ChatCompactLoomWidgetItem: HostedRowItem, ChatSurfaceRow {
    public static func focusedEventRoute(_ view: LoomView) -> (PlatformInputEvent) -> Bool {
        LoomWidgetHostView.router(for: view)?.route ?? { $0.loomEvent.map(view.routeCapturedPointer) == true }
    }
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
    private static let recentGames: PlatformCache<LoomWidgetSession, LoomWidgetSession> = {
        let cache = PlatformCache<LoomWidgetSession, LoomWidgetSession>()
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

    private var placement: Value {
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
            Self.recentGames.setObject(session, forKey: session)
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

    public func surface(key: Int) -> Value? {
        guard let leading = ChatCompactWidgetLayout.leading(placement) else { return nil }
        let frame = CGRect(origin: CGPoint(x: leading, y: ChatCompactWidgetLayout.top), size: contentSize)
        return ChatSurfaceControl.record(key: key, view: makeSession().makeView(width: contentSize.width), frame: frame, extra: [
            "widget": true, "install": installable ? .string(L.chat.widgetInstall) : .null, "smooth": .bool(System.backingScale == 1)
        ])
    }

    public func surfaceControl(for element: Element, key: Int, in history: LoomView) -> LoomNativeControl? {
        ChatWidgetSurfaceControl(makeSession(), item: self, element: element, key: key, in: history)
    }

    public func install() {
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

    public override var backdorColor: PlatformColor { .clear }
}

private enum ChatCompactWidgetLayout {
    private static let presentation = ChatPresentationDocument("chat.compact.widget", bundle: .module)
    static let isAvailable = number("measureHeight", [.int(0), .bool(false)]) != nil

    static func width(_ width: CGFloat, preferred: CGFloat, placement: Value) -> CGFloat? {
        number("measureWidth", [.double(width), .double(preferred), placement])
    }

    static func height(_ contentHeight: CGFloat, installable: Bool) -> CGFloat? {
        number("measureHeight", [.double(contentHeight), .bool(installable)])
    }

    static let top = CGFloat(presentation.initial("widgetTop")?.asDouble ?? 3)

    static func leading(_ placement: Value) -> CGFloat? {
        number("measureLeading", [placement])
    }

    static func menuActions(installable: Bool) -> [String] {
        (presentation.value("menuActions", [.bool(installable)], slot: "output")?.asList ?? []).compactMap(\.asString)
    }

    private static func number(_ handler: String, _ arguments: [Value]) -> CGFloat? {
        guard let result = presentation.value(handler, arguments, slot: "output")?.asFiniteDouble else { return nil }
        return CGFloat(result)
    }
}

