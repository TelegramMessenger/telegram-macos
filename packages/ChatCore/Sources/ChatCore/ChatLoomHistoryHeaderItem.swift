import AppKit
import ChatHistoryModel
import LoomCore
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import ColorEquality

public final class ChatLoomHistoryHeaderItem: HostedRowItem {
    public enum Kind: String {
        case comments
        case replies
        case newThread
    }

    public struct Content {
        public let kind: Kind
        public let presentation: TelegramPresentationTheme
        fileprivate let words: LoomRecord
        fileprivate let vertical: Bool
        public init?(entry: ChatHistoryEntry, topic: Bool, presentation: TelegramPresentationTheme) {
            var facts: [String: Value] = ["topic": .bool(topic)]
            switch entry {
            case let .commentsHeader(empty, _, _):
                kind = .comments
                facts["empty"] = .bool(empty)
            case .repliesHeader:
                kind = .replies
            case .newThread:
                kind = .newThread
            default:
                return nil
            }
            facts["kind"] = .string(kind.rawValue)
            guard let words = ChatPresentationDocument.historyHeader.record("header", facts) else { return nil }
            self.words = words
            self.vertical = entry.additionalData.monoforumState == .vertical
            self.presentation = presentation
        }
    }

    public struct Prepared {
        public let content: Content
        fileprivate let width: CGFloat
        fileprivate let metrics: Value
        fileprivate let layout: LoomRecord

        public init(content: Content, rowWidth: CGFloat) {
            self.content = content
            width = rowWidth
            metrics = ChatHistoryMetrics.current.header
            let colors = content.presentation.colors
            guard let plan = ChatPresentationDocument.historyHeader.record("measure", [
                "kind": .string(content.kind.rawValue), "w": .double(rowWidth), "m": metrics,
                "text": content.words["text"] ?? .null, "detail": content.words["detail"] ?? .null,
                "flat": .bool(colors.listBackground == colors.background), "vertical": .bool(content.vertical),
                "font": .double(CGFloat(content.presentation.fontSize))
            ]) else { preconditionFailure("Missing chat history header plan") }
            layout = plan
        }
    }

    private weak var interaction: ChatInteraction?
    private var prepared: Prepared
    public var kind: Kind { prepared.content.kind }
    public var chatTheme: TelegramPresentationTheme { prepared.content.presentation }
    public var liteBlur: Bool { TelegramUtilsHooks.shared.isLite(.blur) }
    public var interactionLiteBlur: Bool { interaction?.interactionContext.isLite(.blur) ?? false }

    public init(_ size: NSSize, entry: ChatHistoryEntry, prepared: Prepared, interaction: ChatInteraction) {
        self.interaction = interaction
        self.prepared = prepared
        super.init(size, stableId: entry.stableId)
    }

    private func plan(at width: CGFloat) -> Prepared {
        if prepared.width == width && prepared.metrics == ChatHistoryMetrics.current.header { return prepared }
        return Prepared(content: prepared.content, rowWidth: width)
    }

    public func layout(at width: CGFloat) -> LoomRecord { plan(at: width).layout }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        prepared = plan(at: width)
        return true
    }

    public override var height: CGFloat { prepared.layout.dimension("height") }
    public override var canBeAnchor: Bool { kind != .comments }
    public override var instantlyResize: Bool { true }
    public override var backdorColor: NSColor { .clear }
    public override var accessibilityLabel: String? { prepared.layout["text"]?.asString }
    public override var accessibilityValue: String? { prepared.layout["detail"]?.asString }
    public override var accessibilityRole: NSAccessibility.Role? { .staticText }
    public override var accessibilityIncludesChildren: Bool { false }
}
