import Cocoa
import ChatHistoryModel
import CoreText
import InputTextView
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatCompactCaptionMetrics {
    enum Tail {
        case line(CTLine)
        case block
    }

    let size: CGSize
    let tail: Tail?
    let lineCount: Int

    init(_ host: LoomHostTextLayout) {
        size = host.size
        tail = host.lines.last.map(Tail.line)
        lineCount = host.lines.count
    }

    init(size: CGSize, tail: Tail?, lineCount: Int) {
        self.size = size
        self.tail = tail
        self.lineCount = lineCount
    }

    var lastLine: (width: CGFloat, single: Bool)? {
        switch tail {
        case let .line(line)?:
            return line.chatFirstRunIsRTL ? nil : (line.chatTrimmedWidth, lineCount == 1)
        case .block?:
            return (size.width, false)
        case nil:
            return nil
        }
    }
}

final class ChatCompactFoldedCaption {
    struct Part {
        let suffix: String
        let text: TextViewLayout
        let origin: CGPoint
        let fold: ChatLoomDrawnTextFold
        let runs: [ChatLoomDrawnTextRun]
    }

    let messageId: MessageId
    private let layout: FoldingTextLayout

    private init(messageId: MessageId, layout: FoldingTextLayout) {
        self.messageId = messageId
        self.layout = layout
    }

    static func make(_ caption: NSAttributedString?, message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                     presentation: TelegramPresentationTheme, incoming: Bool, bubbled: Bool) -> ChatCompactFoldedCaption? {
        guard let caption, hasCollapsedQuote(message, entry: entry) else { return nil }
        let chat = presentation.chat
        let mayItems = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        let spoilerColor = bubbled ? chat.grayText(incoming, true) : chat.textColor(incoming, false)
        let spoilerRevealed = interaction.presentation.interfaceState.revealedSpoilers.contains(message.id)
        let layout = FoldingTextLayout.make(caption, context: interaction.interactionContext, revealed: entry.additionalData.quoteRevealed, takeLayout: { string in
            TextViewLayout(string, selectText: chat.selectText(incoming, bubbled), strokeLinks: chat.strokeLinks(incoming, bubbled), alwaysStaticItems: true,
                           disableTooltips: false, mayItems: mayItems, spoilerColor: spoilerColor, isSpoilerRevealed: spoilerRevealed)
        })
        return ChatCompactFoldedCaption(messageId: message.id, layout: layout)
    }

    private static func hasCollapsedQuote(_ message: Message, entry: ChatHistoryEntry) -> Bool {
        let entities = ChatCompactTextEntry.replacementText(message, entry: entry)?.entities ?? message.textEntitiesAttribute?.entities ?? []
        return entities.contains {
            if case .BlockQuote(isCollapsed: true) = $0.type { return true }
            return false
        }
    }

    var menuLayout: TextViewLayout { layout.merged }

    func set(_ interactions: TextViewInteractions) {
        layout.set(interactions)
    }

    func measure(width: CGFloat) -> ChatCompactCaptionMetrics? {
        layout.measure(width: width)
        guard !layout.blocks.isEmpty else { return nil }
        let tail: ChatCompactCaptionMetrics.Tail? = layout.lastLineIsBlock ? .block : layout.lastLine.map { .line($0.line) }
        return ChatCompactCaptionMetrics(size: layout.size, tail: tail, lineCount: layout.linesCount)
    }

    func parts(_ suffix: String, at origin: CGPoint) -> (parts: [Part], families: ChatLoomBubbleFamilies)? {
        guard let blocks = ChatLoomDrawnHostText.bodyBlocks(layout),
              let families = ChatLoomDrawnHostText.bodyFamilies(blocks, ChatLoomTextBubble.textFamilies) else { return nil }
        let parts = blocks.map { block -> Part in
            let part = "\(suffix)q\(block.fold.index)"
            let point = CGPoint(x: origin.x, y: origin.y + block.y)
            let runs = families.contains(.richText)
                ? ChatLoomDrawnHostText.runs(part: part, layout: block.text, origin: point, fold: block.fold, message: messageId) : []
            return Part(suffix: part, text: block.text, origin: point, fold: block.fold, runs: runs)
        }
        return (parts, families)
    }
}
