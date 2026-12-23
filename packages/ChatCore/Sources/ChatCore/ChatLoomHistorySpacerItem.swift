import Foundation; import Colors
import ChatHistoryModel
import SwiftSignalKit
import LoomCore
import HostedRows

public final class ChatLoomHistorySpacerItem: HostedRowItem {
    private enum Spacing {
        case empty(bubbled: Bool)
        case threadInset(CGFloat)
        case bottom(inset: Atomic<CGFloat>, readingSpace: Atomic<CGFloat>)
    }

    private let spacing: Spacing

    public init?(_ initialSize: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction) {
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

    public override var height: CGFloat {
        let facts: [String: Value]
        switch spacing {
        case let .empty(bubbled):
            facts = ["bubbled": .bool(bubbled), "m": ChatHistoryMetrics.current.header]
        case let .threadInset(height):
            facts = ["thread": .double(height)]
        case let .bottom(inset, readingSpace):
            facts = ["bottom": .double(Double(inset.with { $0 })), "reading": .double(Double(readingSpace.with { $0 }))]
        }
        guard let plan = ChatPresentationDocument.historyHeader.record("spacing", facts) else { preconditionFailure("Missing history spacing plan") }
        return plan.dimension("height")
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

    public override var ignoreAtInitialization: Bool {
        switch spacing {
        case .empty, .bottom: return true
        case .threadInset: return false
        }
    }

    public override var canBeAnchor: Bool { false }
    public override var instantlyResize: Bool { true }
    public override var backdorColor: PlatformColor { .clear }
    public override var accessibilityIsSpacer: Bool { true }
}
