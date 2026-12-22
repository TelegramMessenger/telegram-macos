import Colors; import Foundation
import ChatHistoryModel
import LoomCore
import TelegramTheme
import HostedRows

public final class ChatLoomUnreadRowItem: HostedRowItem {
    public let text: String
    public let presentation: TelegramPresentationTheme
    private let vertical: Bool

    public init?(_ initialSize: NSSize, entry: ChatHistoryEntry, presentation: TelegramPresentationTheme, text: String? = nil) {
        guard case .UnreadEntry = entry else { return nil }
        self.text = text ?? ChatPresentationDocument.historyHeader.record("unread")?["text"]?.asString ?? ""
        self.presentation = presentation
        self.vertical = entry.additionalData.monoforumState == .vertical
        super.init(initialSize, stableId: entry.stableId)
    }

    public func layers(width: CGFloat, height: CGFloat, fill: String, ink: String) -> Value? {
        ChatPresentationDocument.historyHeader.record("unreadRow", [
            "w": .double(width), "h": .double(height), "m": ChatHistoryMetrics.current.header,
            "vertical": .bool(vertical), "text": .string(text), "fill": .string(fill), "ink": .string(ink)
        ])?["layers"]
    }

    public override var height: CGFloat { ChatHistoryMetrics.current.unreadRowHeight }
    public override var canBeAnchor: Bool { false }
    public override var instantlyResize: Bool { true }
    public override var backdorColor: PlatformColor { .clear }
    public override var accessibilityLabel: String? { text }
}
