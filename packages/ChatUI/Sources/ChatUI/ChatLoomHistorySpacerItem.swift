import AppKit
import ChatHistoryModel
import SwiftSignalKit
import HostedRows
import TGUIKit

final class ChatLoomHistorySpacerItem: HostedRowItem {
    private enum Spacing {
        case empty(bubbled: Bool)
        case threadInset(CGFloat)
        case bottom(inset: Atomic<CGFloat>, readingSpace: Atomic<CGFloat>)
    }

    private let spacing: Spacing

    init?(_ initialSize: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction) {
        switch entry {
        case let .empty(_, theme):
            spacing = .empty(bubbled: theme.bubbled)
        case let .topThreadInset(height, _, _):
            spacing = .threadInset(height)
        case .bottom:
            spacing = .bottom(inset: interaction.bottomInset, readingSpace: interaction.readingSpace)
        default:
            return nil
        }
        super.init(initialSize, stableId: entry.stableId)
    }

    override var height: CGFloat {
        switch spacing {
        case let .empty(bubbled):
            let metrics = ChatHistoryMetrics.current
            return bubbled ? metrics.bubbleEmptySpacerHeight : metrics.plainEmptySpacerHeight
        case let .threadInset(height):
            return height
        case let .bottom(inset, readingSpace):
            return inset.with { $0 } + readingSpace.with { $0 }
        }
    }

    var composerInset: CGFloat? {
        if case let .bottom(inset, _) = spacing {
            return inset.with { $0 }
        }
        return nil
    }

    func setReadingSpace(_ value: CGFloat) -> Bool {
        guard case let .bottom(_, readingSpace) = spacing else { return false }
        return readingSpace.swap(value) != value
    }

    override var ignoreAtInitialization: Bool {
        switch spacing {
        case .empty, .bottom: return true
        case .threadInset: return false
        }
    }

    override var canBeAnchor: Bool { false }
    override var instantlyResize: Bool { true }
    override var backdorColor: NSColor { .clear }
    override var accessibilityIsSpacer: Bool { true }
}
