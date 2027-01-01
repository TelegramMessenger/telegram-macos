import Colors
import Foundation
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InAppSettings
import LoomApp
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils

class ChatLoomHistorySeparatorItem: ChatHistoryStickItem, ChatHistorySeparatorEntryRow {
    static let preparationQueue = DispatchQueue(label: "chat.history.separator.text", qos: .userInitiated)

    enum Kind {
        case date
        case forumTopic
        case peerTopic

        init?(entry: ChatHistoryEntry) {
            switch entry {
            case .DateEntry: self = .date
            case .topicSeparator(_, .topic, _, _): self = .forumTopic
            case .topicSeparator(_, .peer, _, _): self = .peerTopic
            default: return nil
            }
        }

        private static let geometry = ChatPresentationDocument("chat.history.separator.layout", bundle: .module)

        func size(_ width: CGFloat, metrics: ChatHistoryMetrics) -> LoomRecord {
            let m: Value = .record(["forumHeight": .double(metrics.forumTopicPillHeight), "forumPadding": .double(metrics.forumTopicVerticalPadding),
                "peerHeight": .double(metrics.peerTopicPillHeight), "peerPadding": .double(metrics.peerTopicVerticalPadding),
                "dateHeight": .double(metrics.dateRowHeight), "dateInset": .double(metrics.datePillMaximumWidthInset),
                "topicInset": .double(metrics.topicTitleWidthInset)])
            guard case let .record(plan)? = Self.geometry.value("separatorSize", [.double(width), .bool(self == .date), .bool(self == .forumTopic), m], slot: "layout") else {
                preconditionFailure("Missing separator size")
            }
            return plan
        }
    }

    struct Layout {
        let service: LoomHostTextLayout?
        let width: CGFloat
        let untruncatedWidth: CGFloat
        let isTruncated: Bool
    }

    let kind: Kind
    let entry: ChatHistoryEntry
    let presentation: TelegramPresentationTheme
    weak var interaction: ChatInteraction?
    private let title: ChatTextSpans
    private(set) var text: Layout
    private var measuredHeight: CGFloat
    override var height: CGFloat { measuredHeight }
    private var preparedWidth: CGFloat
    private var pendingWidth: CGFloat?

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatLoomHistorySeparatorItem? {
        guard let kind = Kind(entry: entry) else { return nil }
        switch kind {
        case .date:
            return ChatLoomHistoryDateItem(size, kind: kind, entry: entry, interaction: interaction, presentation: presentation)
        case .forumTopic, .peerTopic:
            return ChatLoomHistoryTopicItem(size, kind: kind, entry: entry, interaction: interaction, presentation: presentation)
        }
    }

    fileprivate init(_ size: NSSize, kind: Kind, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        self.kind = kind
        self.entry = entry
        self.interaction = interaction
        self.presentation = presentation
        let metrics = ChatHistoryMetrics.current
        let fullDate = kind == .date && metrics.datePillFullDate
        let label: String
        switch entry {
        case let .DateEntry(index, _, _, _):
            label = chatDatePillDocument.value("title", [.record([
                "fullDate": .bool(fullDate),
                "timestamp": .int(Int(index.timestamp)), "now": .double(Date().timeIntervalSince1970),
                "scheduled": .bool(interaction.mode == .scheduled), "language": .string(appAppearance.language.languageCode)
            ])], slot: "output")?.asString ?? ""
        case let .topicSeparator(_, type, _, _): label = type.title
        default: preconditionFailure("Invalid history separator")
        }
        title = ChatTextSpans(label, color: presentation.chatServiceItemTextColor, font: fullDate ? .semibold(presentation.fontSize) : .medium(presentation.fontSize))
        let plan = kind.size(size.width, metrics: metrics)
        preparedWidth = plan.dimension("text")
        measuredHeight = plan.dimension("height")
        text = Self.prepare(title, width: preparedWidth)
        super.init(size)
    }

    required init(_ _: NSSize) {
        preconditionFailure("History separators require a history entry")
    }

    private static func prepare(_ source: ChatTextSpans, width: CGFloat) -> Layout {
        let result = source.layout(width: width, lines: 1, alignment: .center, mode: .singleLine, systemBaseline: false)
        let natural = result?.truncated == true ? source.layout(width: .greatestFiniteMagnitude, lines: 1, alignment: .center, mode: .singleLine, systemBaseline: false) : result
        return Layout(service: result?.host, width: width, untruncatedWidth: natural?.lineGeometry.first?.width ?? 0, isTruncated: result?.truncated ?? false)
    }

    override var stableId: AnyHashable { entry.stableId }
    override var instantlyResize: Bool { true }
    override var backdorColor: PlatformColor { .clear }
    override var accessibilityLabel: String? {
        let text = title.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let plan = kind.size(width, metrics: .current)
        measuredHeight = plan.dimension("height")
        let textWidth = plan.dimension("text")
        if textWidth == preparedWidth {
            pendingWidth = nil
            return true
        }
        if !text.isTruncated, textWidth >= text.untruncatedWidth {
            pendingWidth = nil
            preparedWidth = textWidth
            return true
        }
        if !Thread.isMainThread {
            text = Self.prepare(title, width: textWidth)
            preparedWidth = textWidth
            return true
        }
        guard pendingWidth != textWidth else { return true }
        pendingWidth = textWidth
        Self.preparationQueue.async { [weak self, title] in
            let text = Self.prepare(title, width: textWidth)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingWidth == textWidth else { return }
                self.pendingWidth = nil
                self.preparedWidth = textWidth
                self.text = text
                self.redraw()
            }
        }
        return true
    }
}

final class ChatLoomHistoryDateItem: ChatLoomHistorySeparatorItem {
    var timestamp: Int32 { entry.index.timestamp }
    var chatInteraction: ChatInteraction? { interaction }
    var monoforumState: MonoforumUIState? { entry.additionalData.monoforumState }
    var isBubbled: Bool { entry.renderType == .bubble }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction != nil else { return false }
        self.activateDate()
        return true
    }


    func prepareCountText(_ label: String, width: CGFloat, completion: @escaping (LoomHostTextLayout?) -> Void) {
        let countText = ChatTextSpans(label, color: presentation.chatServiceItemTextColor, font: .medium(presentation.fontSize))
        Self.preparationQueue.async {
            let layout = countText.layout(width: width, lines: 1, alignment: .center, mode: .singleLine)?.host
            DispatchQueue.main.async { completion(layout) }
        }
    }
}

final class ChatLoomHistoryTopicItem: ChatLoomHistorySeparatorItem {
    lazy var topicFrame: EmojiFrameRegistration? = {
        guard let id = ChatLoomDrawnServiceAssets.topic(self)?.info.icon, id != 0, let context else { return nil }
        return EmojiFrames.register(fileId: id, context: context)
    }()
    var context: (any AccountContextProtocol)? { interaction?.interactionContext }
    var color: PlatformColor { presentation.chatServiceItemTextColor }
    var allowsBlur: Bool { !isLite(.blur) }
    override func accessibilityPerformPress() -> Bool {
        ChatLoomDrawnService.perform(.topic, item: self)
    }

}
