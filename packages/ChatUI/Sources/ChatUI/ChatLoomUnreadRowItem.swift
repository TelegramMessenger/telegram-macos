import AppKit
import ChatHistoryModel
import Localization
import LoomUI
import SwiftSignalKit
import TelegramTheme
import HostedRows
import TGUIKit

final class ChatLoomUnreadRowItem: HostedRowItem {
    static let preparationQueue = Queue(name: "chat.history.unread.text")
    private static let preparedText: NSCache<NSAttributedString, PreparedText> = {
        let cache = NSCache<NSAttributedString, PreparedText>()
        cache.countLimit = 16
        return cache
    }()

    private final class PreparedText {
        let layout: LoomHostTextLayout

        init(_ layout: LoomHostTextLayout) {
            self.layout = layout
        }
    }

    static func text(presentation: TelegramPresentationTheme) -> NSAttributedString {
        .initialize(string: L.messages.unreadMark, color: presentation.colors.grayText, font: .normal(.text))
    }

    static func cachedLayout(for text: NSAttributedString) -> LoomHostTextLayout? {
        preparedText.object(forKey: text)?.layout
    }

    static func prepare(_ text: NSAttributedString) -> LoomHostTextLayout? {
        if let layout = cachedLayout(for: text) { return layout }
        guard let layout = TextSystem.prepareSingleLine(text, maxWidth: .greatestFiniteMagnitude) else { return nil }
        preparedText.setObject(PreparedText(layout), forKey: text)
        return layout
    }

    let text: LoomHostTextLayout
    let presentation: TelegramPresentationTheme
    let hasVerticalTopic: Bool

    init?(_ initialSize: NSSize, entry: ChatHistoryEntry, presentation: TelegramPresentationTheme, text: LoomHostTextLayout) {
        guard case .UnreadEntry = entry else { return nil }
        self.text = text
        self.presentation = presentation
        self.hasVerticalTopic = entry.additionalData.monoforumState == .vertical
        super.init(initialSize, stableId: entry.stableId)
    }

    override var height: CGFloat { ChatHistoryMetrics.current.unreadRowHeight }
    override var canBeAnchor: Bool { false }
    override var instantlyResize: Bool { true }
    override var backdorColor: NSColor { .clear }
}
