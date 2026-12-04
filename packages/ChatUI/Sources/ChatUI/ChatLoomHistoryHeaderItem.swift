import AppKit
import ChatHistoryModel
import Localization
import LoomUI
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

final class ChatLoomHistoryHeaderItem: HostedRowItem {
    enum Kind {
        case comments
        case replies
        case newThread

        func textWidth(_ width: CGFloat, metrics: ChatHistoryMetrics) -> CGFloat {
            switch self {
            case .comments:
                return max(1, width - metrics.commentsTextWidthInset)
            case .replies:
                return max(1, cardWidth(width, metrics: metrics) - metrics.repliesContentHorizontalInset * 2)
            case .newThread:
                return max(1, metrics.newThreadCardWidth - metrics.newThreadContentInset * 2)
            }
        }

        func cardWidth(_ width: CGFloat, metrics: ChatHistoryMetrics) -> CGFloat {
            max(0, min(metrics.repliesMaximumWidth, width - metrics.repliesHorizontalInset * 2))
        }
    }

    struct Content {
        let kind: Kind
        let text: NSAttributedString
        let detail: NSAttributedString?
        let presentation: TelegramPresentationTheme

        init?(entry: ChatHistoryEntry, topic: Bool, presentation: TelegramPresentationTheme) {
            switch entry {
            case let .commentsHeader(empty, _, _):
                let title = topic
                    ? (empty ? L.chat.topicHeaderEmpty : L.chat.topicHeaderFull)
                    : (empty ? L.chat.commentsHeaderEmpty : L.chat.commentsHeaderFull)
                self.kind = .comments
                self.text = .initialize(string: title, color: presentation.chatServiceItemTextColor, font: .medium(presentation.fontSize))
                self.detail = nil
            case .repliesHeader:
                self.kind = .replies
                self.text = .initialize(string: L.chat.repliesDesc, color: presentation.colors.text, font: .normal(.text))
                self.detail = nil
            case .newThread:
                self.kind = .newThread
                self.text = .initialize(string: L.chat.historyNewThreadTitle, color: presentation.chatServiceItemTextColor, font: .medium(.title))
                self.detail = .initialize(string: L.chat.historyNewThreadText, color: presentation.chatServiceItemTextColor, font: .normal(.text))
            default:
                return nil
            }
            self.presentation = presentation
        }

        fileprivate func prepare(width: CGFloat) -> (title: LoomHostTextLayout?, detail: LoomHostTextLayout?) {
            switch kind {
            case .comments:
                return (TextSystem.prepareSingleLine(text, maxWidth: width), nil)
            case .replies:
                return (TextSystem.prepareParagraph(text, maxWidth: width, centered: true), nil)
            case .newThread:
                return (TextSystem.prepareParagraph(text, maxWidth: width, centered: false),
                        detail.flatMap { TextSystem.prepareParagraph($0, maxWidth: width, centered: true) })
            }
        }
    }

    struct Prepared {
        let content: Content
        let width: CGFloat
        fileprivate let layout: (title: LoomHostTextLayout?, detail: LoomHostTextLayout?)

        init(content: Content, rowWidth: CGFloat) {
            let width = content.kind.textWidth(rowWidth, metrics: .current)
            self.content = content
            self.width = width
            self.layout = content.prepare(width: width)
        }
    }

    private static let preparationQueue = DispatchQueue(label: "chat.history.header.text", qos: .userInitiated)
    private let content: Content
    private weak var interaction: ChatInteraction?
    private(set) var text: LoomHostTextLayout?
    private(set) var detail: LoomHostTextLayout?
    let isVerticalTopic: Bool
    private var preparedWidth: CGFloat
    private var pendingWidth: CGFloat?

    var kind: Kind { content.kind }
    var chatTheme: TelegramPresentationTheme { content.presentation }
    var shouldBlurService: Bool {
        let isLite = kind == .newThread ? (interaction?.interactionContext.isLite(.blur) ?? false) : TelegramUtilsHooks.shared.isLite(.blur)
        return !isLite && chatTheme.shouldBlurService
    }

    init(_ size: NSSize, entry: ChatHistoryEntry, prepared: Prepared, interaction: ChatInteraction) {
        self.interaction = interaction
        self.content = prepared.content
        self.text = prepared.layout.title
        self.detail = prepared.layout.detail
        self.isVerticalTopic = entry.additionalData.monoforumState == .vertical
        self.preparedWidth = prepared.width
        super.init(size, stableId: entry.stableId)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = kind.textWidth(width, metrics: .current)
        if textWidth == preparedWidth {
            pendingWidth = nil
            return true
        }
        if !Thread.isMainThread {
            let layout = content.prepare(width: textWidth)
            text = layout.title
            detail = layout.detail
            preparedWidth = textWidth
            return true
        }
        guard textWidth != pendingWidth else { return true }
        pendingWidth = textWidth
        let content = self.content
        Self.preparationQueue.async { [weak self] in
            let layout = content.prepare(width: textWidth)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingWidth == textWidth else { return }
                self.pendingWidth = nil
                let previousHeight = self.height
                self.text = layout.title
                self.detail = layout.detail
                self.preparedWidth = textWidth
                if self.height != previousHeight { self.noteHeightOfRow() }
                self.redraw()
            }
        }
        return true
    }

    override var height: CGFloat {
        let metrics = ChatHistoryMetrics.current
        switch kind {
        case .comments:
            return metrics.commentsRowHeight
        case .replies:
            return (text?.size.height ?? 0) + metrics.repliesTopInset + metrics.repliesBottomInset + metrics.repliesContentVerticalInset * 2
        case .newThread:
            return (text?.size.height ?? 0) + (detail?.size.height ?? 0) + metrics.newThreadVerticalSpace
        }
    }

    override var canBeAnchor: Bool { kind != .comments }
    override var instantlyResize: Bool { true }
    override var backdorColor: NSColor { .clear }
    override var accessibilityLabel: String? { TGUIKitAccessibility.spokenText(content.text) }
    override var accessibilityValue: String? { content.detail.map(TGUIKitAccessibility.spokenText) }
    override var accessibilityRole: NSAccessibility.Role? { .staticText }
    override var accessibilityIncludesChildren: Bool { false }
}
