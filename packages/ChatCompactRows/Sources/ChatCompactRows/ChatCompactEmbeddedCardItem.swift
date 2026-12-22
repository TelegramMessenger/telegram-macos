import LoomUI; import Colors
import ChatCore
import Foundation
import ChatHistoryModel
import ChatModeTypes
import HostedRows

public final class ChatCompactEmbeddedCardItem: HostedRowItem {
    public struct Layout {
        let x: CGFloat
        let width: CGFloat
        let padding: CGFloat

        public init(x: CGFloat, width: CGFloat, padding: CGFloat) {
            self.x = x
            self.width = width
            self.padding = padding
        }
    }

    let entry: ChatHistoryEntry
    let card: ChatEmbeddedCard
    let revision: Int
    private let measureLayout: (CGFloat) -> Layout?
    private var layout: Layout
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat = 0

    public static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, initial: Layout,
                            measureLayout: @escaping (CGFloat) -> Layout?) -> ChatCompactEmbeddedCardItem? {
        guard let message = entry.message, interaction.mode.customChatContents?.kind.isAIAssistant == true,
              let attribute = message.attributes.first(where: { $0 is ChatEmbeddedCardAttribute }) as? ChatEmbeddedCardAttribute,
              let card = attribute.card else { return nil }
        return ChatCompactEmbeddedCardItem(size, entry: entry, card: card, initial: initial, measureLayout: measureLayout)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, card: ChatEmbeddedCard, initial: Layout,
                 measureLayout: @escaping (CGFloat) -> Layout?) {
        self.entry = entry
        self.card = card
        self.revision = card.revision
        self.measureLayout = measureLayout
        self.layout = initial
        super.init(size, stableId: entry.stableId)
    }

    public var embeddedFrame: CGRect {
        CGRect(x: layout.x, y: layout.padding, width: layout.width, height: contentHeight)
    }

    public func embeddedView() -> LoomView? {
        card.view(width: embeddedFrame.width)
    }

    public override var height: CGFloat {
        contentHeight + layout.padding * 2
    }

    public override var backdorColor: PlatformColor { .clear }

    public override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0, measuredWidth != width || layout.width == 0,
              let layout = measureLayout(width) else { return result }
        measuredWidth = width
        self.layout = layout
        if Thread.isMainThread {
            contentHeight = card.measure(width: layout.width)
        } else {
            contentHeight = card.estimatedHeight(for: layout.width)
            DispatchQueue.main.async { [weak self] in
                self?.settle(layout.width)
            }
        }
        return result
    }

    private func settle(_ width: CGFloat) {
        guard layout.width == width else { return }
        let height = card.measure(width: width)
        guard abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        if let model = owner as? ChatLoomHistoryModel {
            model.noteStructuralHeight(of: self) {}
        } else {
            noteHeightOfRow(animated: false)
        }
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactEmbeddedCardItem else { return false }
        return entry == object.entry && card === object.card && revision == object.revision
    }
}
