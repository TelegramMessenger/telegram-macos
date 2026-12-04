import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import HostedRows
import TGUIKit

final class ChatLoomHistoryEmptyPeerItem: HostedRowItem, ChatHistoryEmptyPeerRow {
    private static let preparationQueue = DispatchQueue(label: "chat.history.empty-peer.text", qos: .userInitiated)

    private let source: NSAttributedString
    private(set) var text: LoomHostTextLayout?
    private var preparedWidth: CGFloat?
    private var requestedWidth: CGFloat?
    weak var interaction: ChatInteraction?
    let presentation: TelegramPresentationTheme
    var bottomObstruction: CGFloat = 0

    init(_ size: NSSize, text: NSAttributedString, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        source = text
        self.interaction = interaction
        self.presentation = presentation
        super.init(size, stableId: 0)
    }

    override var height: CGFloat { chatHistory?.frame.height ?? initialSize.height }
    override var index: Int { -1000 }
    override var animatable: Bool { false }
    override var accessibilityLabel: String? { TGUIKitAccessibility.spokenText(source) }
    override var accessibilityRole: NSAccessibility.Role? { .staticText }
    override var accessibilityIncludesChildren: Bool { false }
    override func viewClass() -> AnyClass { ChatLoomHistoryEmptyPeerView.self }

    func prepareText(rowWidth: CGFloat) {
        guard rowWidth > 0 else { return }
        let metrics = ChatHistoryMetrics.current
        let width = max(1, min(rowWidth - metrics.emptyPeerTextWidthInset, metrics.emptyPeerTextMaximumWidth))
        if width == preparedWidth {
            requestedWidth = nil
            return
        }
        guard requestedWidth != width else { return }
        requestedWidth = width
        Self.preparationQueue.async { [weak self, source] in
            let layout = TextSystem.prepareParagraph(source, maxWidth: width, centered: true)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestedWidth == width else { return }
                self.requestedWidth = nil
                self.preparedWidth = width
                self.text = layout
                self.view?.needsLayout = true
            }
        }
    }
}

private final class ChatLoomHistoryEmptyPeerView: HostedRowView {
    private static let source = LoomScreenSource.bundled(id: "chat.history.empty-peer", bundle: .module)
    private static let document = try! source.bundledDocument()
    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private var content: LoomView?
    private var displayedLayout: LoomHostTextLayout?
    private var spans: Value = .list([])

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        if self.item !== item {
            displayedLayout = nil
            spans = .list([])
            registry.unregister("label")
            content?.publish("card", .null)
        }
        super.set(item: item, animated: animated)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        updateLayout(size: bounds.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let item = item as? ChatLoomHistoryEmptyPeerItem else { return }
        item.prepareText(rowWidth: size.width)
        guard let layout = item.text else { return }
        let view: LoomView
        if let content {
            view = content
        } else {
            let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
            let native = (item.interaction?.interactionContext as? LoomUIContextProviding)?.loomUI.context
            view = LoomView(document: Self.document, theme: appearance, frame: size.bounds, native: native, trust: .app, startsSources: false, hostTextRegistry: registry)
            view.backgroundToken = "clear"
            content = view
            addSubview(view)
        }

        if displayedLayout?.lines.first !== layout.lines.first {
            displayedLayout = layout
            let generation = registry.register("label", layout.withPaletteIdentity(view.theme.identity))
            spans = LoomHostText.spans(id: "label", generation: generation, text: layout.string as String)
        }

        let metrics = ChatHistoryMetrics.current
        let cardSize = CGSize(width: layout.size.width + metrics.emptyPeerCardPadding, height: layout.size.height + metrics.emptyPeerCardPadding)
        let vertical = item.interaction?.presentation.monoforumState == .vertical
        let offset = vertical ? metrics.serviceVerticalTopicOffset : 0
        let centeredY = round((size.height - cardSize.height) / 2)
        let bottom = size.height - item.bottomObstruction - metrics.emptyPeerObstructionGap
        let y = item.bottomObstruction > 0 ? max(0, min(centeredY, bottom - cardSize.height)) : centeredY
        let assistant = item.interaction?.assistantLayout == true
        let background = item.presentation.colors.background
        let tint = assistant ? background.withAlphaComponent(0.4) : background
        let radius = layout.lines.count == 1 ? layout.size.height / 2 : metrics.emptyPeerCardRadius
        transition.updateFrame(view: view, frame: size.bounds)
        view.publish("card", .record(LoomRecord([
            "x": .double(round((size.width - cardSize.width) / 2) + offset), "y": .double(y),
            "width": .double(cardSize.width), "height": .double(cardSize.height),
            "padding": .double(round(metrics.emptyPeerCardPadding / 2)),
            "radius": .double(radius), "tint": .string(ChatLoomTextBubble.color(tint)),
            "shadow": .bool(assistant), "spans": spans
        ])))
    }
}
