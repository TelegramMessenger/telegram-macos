import AppKit
import ChatHistoryModel
import ChatModeTypes
import CoreText
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TGUIKit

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

        func titleWidth(_ width: CGFloat, metrics: ChatHistoryMetrics) -> CGFloat {
            max(1, width - (self == .date ? metrics.datePillMaximumWidthInset : metrics.topicTitleWidthInset))
        }
    }

    struct Layout {
        let service: LoomHostTextLayout?
        let width: CGFloat
    }

    let kind: Kind
    let entry: ChatHistoryEntry
    let presentation: TelegramPresentationTheme
    weak var interaction: ChatInteraction?
    private let title: String
    private(set) var text: Layout
    private(set) var layoutRevision = 0
    private var glass: (width: CGFloat, layout: LoomHostTextLayout?)?
    private var glassWaiters: [() -> Void] = []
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

    #if DEBUG || LOOM_BENCH
    static func makeForLab(_ size: NSSize, entries: [ChatHistoryEntry], interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> [ChatHistoryEntryId: ChatLoomHistorySeparatorItem] {
        let separators = entries.filter { Kind(entry: $0) != nil }
        guard !separators.isEmpty else { return [:] }
        let result = Atomic<[ChatHistoryEntryId: ChatLoomHistorySeparatorItem]>(value: [:])
        let finished = DispatchSemaphore(value: 0)
        preparationQueue.async {
            var rows: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem] = [:]
            for entry in separators {
                rows[entry.stableId] = make(size, entry: entry, interaction: interaction, presentation: presentation)
            }
            _ = result.swap(rows)
            finished.signal()
        }
        finished.wait()
        return result.with { $0 }
    }
    #endif

    fileprivate init(_ size: NSSize, kind: Kind, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        self.kind = kind
        self.entry = entry
        self.interaction = interaction
        self.presentation = presentation
        switch entry {
        case let .DateEntry(index, _, _, _): title = chatHistoryDateTitle(timestamp: index.timestamp, mode: interaction.mode)
        case let .topicSeparator(_, type, _, _): title = type.title
        default: preconditionFailure("Invalid history separator")
        }
        preparedWidth = kind.titleWidth(size.width, metrics: .current)
        text = Self.prepare(title, presentation: presentation, width: preparedWidth)
        super.init(size)
    }

    required init(_ initialSize: NSSize) {
        preconditionFailure("History separators require a history entry")
    }

    private static func prepare(_ title: String, presentation: TelegramPresentationTheme, width: CGFloat) -> Layout {
        let service = NSAttributedString.initialize(string: title, color: presentation.chatServiceItemTextColor, font: .medium(presentation.fontSize))
        return Layout(service: TextSystem.prepareSingleLine(service, maxWidth: width), width: width)
    }

    func label(glass usesGlass: Bool, ready: @escaping () -> Void) -> LoomHostTextLayout? {
        guard usesGlass else { return text.service }
        let width = text.width
        if let glass, glass.width == width { return glass.layout }
        glassWaiters.append(ready)
        guard glassWaiters.count == 1 else { return nil }
        let string = NSAttributedString.initialize(string: title, color: presentation.colors.text, font: .medium(presentation.fontSize))
        Self.preparationQueue.async { [weak self] in
            let layout = TextSystem.prepareSingleLine(string, maxWidth: width)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let waiters = self.glassWaiters
                self.glassWaiters.removeAll()
                guard self.text.width == width else { return }
                self.glass = (width, layout)
                waiters.forEach { $0() }
            }
        }
        return nil
    }

    override var stableId: AnyHashable { entry.stableId }
    override var instantlyResize: Bool { true }
    override var backdorColor: NSColor { .clear }
    override var accessibilityLabel: String? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = kind.titleWidth(width, metrics: .current)
        if textWidth == preparedWidth {
            pendingWidth = nil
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
        ChatLoomDrawnRowActions.openDate(self)
        return true
    }

    override var height: CGFloat { ChatHistoryMetrics.current.dateRowHeight }
    override func viewClass() -> AnyClass { ChatDateStickView.self }

    func countText(_ count: Int, glass: Bool, width: CGFloat, completion: @escaping (LoomHostTextLayout?) -> Void) {
        let metrics = ChatHistoryMetrics.current
        let available = max(0, width - (monoforumState == .vertical ? metrics.datePillVerticalTopicWidthInset : metrics.datePillMaximumWidthInset))
        let title = text.service
        let textWidth = available - min(available, title?.size.width ?? 0) - metrics.dateCounterGap
        let color = glass ? presentation.colors.text : presentation.chatServiceItemTextColor
        let countText = NSAttributedString.initialize(string: "(\(L.stats.groupTopPosterMessages(count)))", color: color, font: .medium(presentation.fontSize))
        Self.preparationQueue.async {
            let layout = TextSystem.prepareSingleLine(countText, maxWidth: textWidth)
            DispatchQueue.main.async { completion(layout) }
        }
    }
}

final class ChatLoomHistoryTopicItem: ChatLoomHistorySeparatorItem, ChatHistoryTopicSeparator {
    var color: NSColor { presentation.chatServiceItemTextColor }
    var shouldBlurService: Bool {
        !TelegramUtilsHooks.shared.isLite(.blur) && (presentation.shouldBlurService || presentation.bubbled && presentation.backgroundMode.hasWallpaper)
    }
    var pillHeight: CGFloat {
        let metrics = ChatHistoryMetrics.current
        return kind == .forumTopic ? metrics.forumTopicPillHeight : metrics.peerTopicPillHeight
    }
    override var height: CGFloat {
        let metrics = ChatHistoryMetrics.current
        let padding = kind == .forumTopic ? metrics.forumTopicVerticalPadding : metrics.peerTopicVerticalPadding
        return pillHeight + padding * 2
    }
    override func accessibilityPerformPress() -> Bool {
        guard let interaction, case let .topicSeparator(_, type, _, _) = entry else { return false }
        interaction.updateChatLocationThread(type.threadId)
        return true
    }

    override func viewClass() -> AnyClass { ChatTopicSeparatorItemView.self }
}

final class ChatLoomHistorySeparatorLabel {
    private final class LabelView: NSView {
        var layout: LoomHostTextLayout? {
            didSet { needsDisplay = true }
        }
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let layout, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let smooth = (window?.backingScaleFactor ?? System.backingScale) == 1
            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSubpixelPositioning(true)
            ctx.setShouldSubpixelPositionFonts(true)
            ctx.setAllowsFontSmoothing(smooth)
            ctx.setShouldSmoothFonts(smooth)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for (line, origin) in zip(layout.lines, layout.origins) {
                ctx.textPosition = origin
                CTLineDraw(line, ctx)
            }
            ctx.restoreGState()
        }
    }

    private let label = LabelView()
    private var line: CTLine?

    var view: NSView { label }

    init(container: NSView) {
        label.wantsLayer = true
        label.layerContentsRedrawPolicy = .onSetNeedsDisplay
        container.addSubview(label)
    }

    func update(_ layout: LoomHostTextLayout?) {
        let line = layout?.lines.first
        guard self.line !== line else { return }
        self.line = line
        label.layout = layout
    }
}
