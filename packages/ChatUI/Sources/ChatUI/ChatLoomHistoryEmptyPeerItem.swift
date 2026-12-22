import Foundation
import PlatformServices
import ChatCore
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import HostedRows
import InputTextView

final class ChatLoomHistoryEmptyPeerItem: HostedRowItem, ChatHistoryEmptyPeerRow, ChatHistoryEmptyOverlayItem {
    private static let preparationQueue = DispatchQueue(label: "chat.history.empty-peer.text", qos: .userInitiated)

    private let source: LoomCoreTextBackend.Label
    private(set) var text: LoomHostTextLayout?
    private var preparedWidth: CGFloat?
    private var requestedWidth: CGFloat?
    weak var interaction: ChatInteraction?
    let presentation: TelegramPresentationTheme
    var bottomObstruction: CGFloat = 0

    init(_ size: NSSize, text: LoomCoreTextBackend.Label, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        source = text
        self.interaction = interaction
        self.presentation = presentation
        super.init(size, stableId: 0)
    }

    override var height: CGFloat { chatHistory?.frame.height ?? initialSize.height }
    override var index: Int { -1000 }
    override var animatable: Bool { false }
    override var accessibilityLabel: String? { ChatAttributedTextValue(source.bridged).spoken }
    override var accessibilityRole: PlatformAccessibilityRole? { .staticText }
    override var accessibilityIncludesChildren: Bool { false }

    func makeEmptyOverlay(frame: NSRect) -> ChatHistoryEmptyOverlay? {
        guard let overlay = ChatLoomHistoryEmptyPeerOverlay(item: self, frame: frame) else { return nil }
        return ChatHistoryEmptyOverlay(self, screen: overlay.screen, update: overlay.update)
    }

    fileprivate func prepareText(rowWidth: CGFloat, ready: @escaping () -> Void) {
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
            let layout = TextSystem.prepareParagraph(source.bridged, maxWidth: width, centered: true)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestedWidth == width else { return }
                self.requestedWidth = nil
                self.preparedWidth = width
                self.text = layout
                ready()
            }
        }
    }
}

private final class ChatLoomHistoryEmptyPeerOverlay {
    let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private weak var item: ChatLoomHistoryEmptyPeerItem?
    private var displayedLayout: LoomHostTextLayout?
    private var paletteIdentity: Int?
    private var spans: Value = .list([])

    init?(item: ChatLoomHistoryEmptyPeerItem, frame: NSRect) {
        let account = item.interaction?.interactionContext
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (account as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.empty-peer", bundle: .module),
                                              environment: environment, account: account as AnyObject?, frame: frame,
                                              prefetchImages: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.registry = registry
    }

    func update(_ item: ChatLoomHistoryEmptyPeerItem) {
        let view = screen.view
        if self.item !== item {
            self.item = item
            displayedLayout = nil
            spans = .list([])
            registry.unregister("label")
            view.publish("p", .null)
        }
        screen.presentationOverride = item.presentation
        let size = view.bounds.size
        item.prepareText(rowWidth: size.width) { [weak self, weak item] in
            guard let self, let item, self.item === item else { return }
            self.update(item)
        }
        guard let layout = item.text else { return }
        if displayedLayout?.lines.first !== layout.lines.first || paletteIdentity != view.theme.identity {
            displayedLayout = layout
            paletteIdentity = view.theme.identity
            let generation = registry.register("label", layout.withPaletteIdentity(view.theme.identity))
            spans = LoomHostText.spans(id: "label", generation: generation, text: layout.string as String)
        }
        let metrics = ChatHistoryMetrics.current
        view.publish("p", .record(LoomRecord([
            "w": .double(size.width), "h": .double(size.height),
            "textWidth": .double(layout.size.width), "textHeight": .double(layout.size.height),
            "lines": .int(layout.lines.count), "bottom": .double(item.bottomObstruction),
            "vertical": .bool(item.interaction?.presentation.monoforumState == .vertical),
            "assistant": .bool(item.interaction?.assistantLayout == true),
            "verticalOffset": .double(metrics.serviceVerticalTopicOffset),
            "outerPadding": .double(metrics.emptyPeerCardPadding),
            "multilineRadius": .double(metrics.emptyPeerCardRadius),
            "gap": .double(metrics.emptyPeerObstructionGap),
            "tint": .string(ChatLoomTextBubble.color(item.presentation.colors.background)),
            "label": item.accessibilityLabel.map(Value.string) ?? .null,
            "spans": spans
        ])))
    }
}
