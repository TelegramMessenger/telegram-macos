import Colors
import Foundation
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import ChatModeTypes
import InAppSettings
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils

class ChatLoomHistorySeparatorItem: ChatHistoryStickItem {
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

    private struct GlassLayout {
        let width: CGFloat
        let untruncatedWidth: CGFloat
        let isTruncated: Bool
        let layout: LoomHostTextLayout?

        func matches(_ width: CGFloat) -> Bool {
            self.width == width || (!isTruncated && width >= untruncatedWidth)
        }
    }

    let kind: Kind
    let entry: ChatHistoryEntry
    let presentation: TelegramPresentationTheme
    weak var interaction: ChatInteraction?
    private let title: String
    private(set) var text: Layout
    private(set) var layoutRevision = 0
    private var glass: GlassLayout?
    private var glassPendingWidth: CGFloat?
    private var glassWaiters: [() -> Void] = []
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
        switch entry {
        case let .DateEntry(index, _, _, _):
            title = chatDatePillDocument.value("title", [.record([
                "timestamp": .int(Int(index.timestamp)), "now": .double(Date().timeIntervalSince1970),
                "scheduled": .bool(interaction.mode == .scheduled), "language": .string(appAppearance.language.languageCode)
            ])], slot: "output")?.asString ?? ""
        case let .topicSeparator(_, type, _, _): title = type.title
        default: preconditionFailure("Invalid history separator")
        }
        let plan = kind.size(size.width, metrics: .current)
        preparedWidth = plan.dimension("text")
        measuredHeight = plan.dimension("height")
        text = Self.prepare(title, presentation: presentation, width: preparedWidth)
        super.init(size)
    }

    required init(_ _: NSSize) {
        preconditionFailure("History separators require a history entry")
    }

    private static func prepareSingleLine(_ source: ChatTextSpans, maxWidth: CGFloat) -> (layout: LoomHostTextLayout?, untruncatedWidth: CGFloat, isTruncated: Bool) {
        guard let result = source.layout(width: maxWidth, lines: 1, alignment: .center, mode: .singleLine, systemBaseline: false) else { return (nil, 0, false) }
        let natural = result.truncated ? source.layout(width: .greatestFiniteMagnitude, lines: 1, alignment: .center, mode: .singleLine, systemBaseline: false) : result
        return (result.host, natural?.lineGeometry.first?.width ?? 0, result.truncated)
    }

    private static func prepare(_ title: String, presentation: TelegramPresentationTheme, width: CGFloat) -> Layout {
        let service = ChatTextSpans(title, color: presentation.chatServiceItemTextColor, font: .medium(presentation.fontSize))
        let prepared = prepareSingleLine(service, maxWidth: width)
        return Layout(service: prepared.layout, width: width, untruncatedWidth: prepared.untruncatedWidth, isTruncated: prepared.isTruncated)
    }

    private func dispatchGlass(width: CGFloat) {
        let title = self.title
        let presentation = self.presentation
        Self.preparationQueue.async { [weak self] in
            let string = ChatTextSpans(title, color: presentation.colors.text, font: .medium(presentation.fontSize))
            let prepared = Self.prepareSingleLine(string, maxWidth: width)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.glassPendingWidth == width else { return }
                self.glassPendingWidth = nil
                let currentWidth = self.text.width
                if currentWidth != width && (prepared.isTruncated || currentWidth < prepared.untruncatedWidth) {
                    self.glassPendingWidth = currentWidth
                    self.dispatchGlass(width: currentWidth)
                    return
                }
                self.glass = GlassLayout(width: currentWidth, untruncatedWidth: prepared.untruncatedWidth, isTruncated: prepared.isTruncated, layout: prepared.layout)
                let waiters = self.glassWaiters
                self.glassWaiters.removeAll()
                waiters.forEach { $0() }
            }
        }
    }

    func label(glass usesGlass: Bool, ready: @escaping () -> Void) -> LoomHostTextLayout? {
        guard usesGlass else { return text.service }
        let width = text.width
        if let glass, glass.matches(width) {
            glassPendingWidth = nil
            glassWaiters.removeAll()
            return glass.layout
        }
        glassWaiters.append(ready)
        if glassPendingWidth != width {
            glassPendingWidth = width
            dispatchGlass(width: width)
        }
        return glass?.layout
    }

    override var stableId: AnyHashable { entry.stableId }
    override var instantlyResize: Bool { true }
    override var backdorColor: PlatformColor { .clear }
    override var accessibilityLabel: String? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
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
            text = Self.prepare(title, presentation: presentation, width: textWidth)
            layoutRevision += 1
            preparedWidth = textWidth
            return true
        }
        guard pendingWidth != textWidth else { return true }
        pendingWidth = textWidth
        Self.preparationQueue.async { [weak self, title, presentation] in
            let text = Self.prepare(title, presentation: presentation, width: textWidth)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingWidth == textWidth else { return }
                self.pendingWidth = nil
                self.preparedWidth = textWidth
                self.text = text
                self.layoutRevision += 1
                self.redraw()
            }
        }
        return true
    }
}

final class ChatLoomHistoryDateItem: ChatLoomHistorySeparatorItem, ChatHistoryDateSeparator {
    var timestamp: Int32 { entry.index.timestamp }
    var chatInteraction: ChatInteraction? { interaction }
    var monoforumState: MonoforumUIState? { entry.additionalData.monoforumState }
    var isBubbled: Bool { entry.renderType == .bubble }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction != nil else { return false }
        self.activateDate()
        return true
    }


    func prepareCountText(_ label: String, glass: Bool, width: CGFloat, completion: @escaping (LoomHostTextLayout?) -> Void) {
        let color = glass ? presentation.colors.text : presentation.chatServiceItemTextColor
        let countText = ChatTextSpans(label, color: color, font: .medium(presentation.fontSize))
        Self.preparationQueue.async {
            let layout = countText.layout(width: width, lines: 1, alignment: .center, mode: .singleLine)?.host
            DispatchQueue.main.async { completion(layout) }
        }
    }
}

final class ChatLoomHistoryTopicItem: ChatLoomHistorySeparatorItem {
    var context: (any AccountContextProtocol)? { interaction?.interactionContext }
    var color: PlatformColor { presentation.chatServiceItemTextColor }
    var allowsBlur: Bool { !TelegramUtilsHooks.shared.isLite(.blur) }
    override func accessibilityPerformPress() -> Bool {
        ChatLoomDrawnService.perform(.topic, item: self)
    }

}
