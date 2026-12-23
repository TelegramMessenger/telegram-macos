import ChatCore
import ChatDrawnRows
import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputTextView
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

public final class ChatCompactActivityItem: HostedRowItem {
    private typealias Metrics = ChatActivityMetrics

    public struct StepLayout {
        public let title: ChatResizableSpans
        public let icon: String
        public let key: String
        public let hasIO: Bool
        public let expanded: Bool
        public let input: ChatResizableSpans?
        public let output: ChatResizableSpans?
        public var fraction: Double? = nil
        public var group: ChatResizableSpans? = nil
    }

    public static let topOffset: CGFloat = 3
    public static let toggleEarlierRequest = "toggle_earlier"
    public static let concealEarlierRequest = "conceal_earlier"

    let entry: ChatHistoryEntry
    public let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme
    public let message: Message
    public let activity: ChatCustomActivity
    private let labelFacts: Value
    let isBubbled: Bool
    public let headlineLayout: ChatResizableSpans
    let subtitleLineHeight: CGFloat
    public private(set) var stepLayouts: [StepLayout] = []
    public private(set) var moreLayout: ChatResizableSpans?
    public private(set) var taskTitleLayout: ChatResizableSpans?
    public private(set) var summaryLayout: ChatResizableSpans?
    public let earlierLayout: ChatResizableSpans?
    public private(set) var contentSize: NSSize = .zero
    private var measuredWidth: CGFloat = 0
    private var measuredSelecting = false

    private static var expandedIds = Set<MessageId>()
    private static var expandedSteps = Set<String>()
    private static let expansionLock = NSLock()

    private static func withExpansion<T>(_ body: () -> T) -> T {
        expansionLock.lock()
        defer { expansionLock.unlock() }
        return body()
    }

    public static var reducesMotion: Bool {
        Platform.current.accessibility.reduceMotion || TelegramUtilsHooks.shared.isLite(.animations)
    }

    public static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactActivityItem? {
        guard let message = entry.message, message.media.first is TelegramMediaWidget,
              let activity = interaction.mode.customChatContents?.activity(message) else { return nil }
        return ChatCompactActivityItem(size, entry: entry, message: message, activity: activity, interaction: interaction, presentation: presentation)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, activity: ChatCustomActivity, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.message = message
        self.activity = activity
        self.labelFacts = ChatCompactActivityLabels.facts(activity)
        self.isBubbled = entry.renderType == .bubble
        self.headlineLayout = ChatResizableSpans(ChatTextSpans(activity.headline, color: presentation.colors.text, font: .medium(.text)), lines: 1)
        self.subtitleLineHeight = ChatCompactActivityItem.lineHeight(.normal(.short))
        self.earlierLayout = activity.compaction.flatMap {
            ChatCompactActivityLabels.label("earlier", [.int(Int($0.earlier)), .bool($0.showsEarlier), .bool($0.concealing)])
        }.map {
            ChatResizableSpans(ChatTextSpans($0, color: presentation.colors.grayText, font: .normal(.text)), lines: 1, alignment: .center)
        }
        super.init(size, stableId: entry.stableId)
        makeLayouts()
    }

    private func makeLayouts() {
        stepLayouts = []
        moreLayout = nil
        taskTitleLayout = nil
        summaryLayout = nil
        guard isExpanded else { return }
        let colors = presentation.colors
        let messageKey = "\(message.id.peerId.toInt64())|\(message.id.namespace)|\(message.id.id)"
        stepLayouts = activity.steps.map { step in
            var segments: [ChatTextSpans.Segment] = [.init(step.title)]
            if let detail = (step.finished ? nil : step.progress) ?? step.detail {
                segments.append(.init("  " + detail, color: colors.grayText))
            }
            let key = messageKey + "|" + step.key
            let expanded = step.hasIO && ChatCompactActivityItem.withExpansion { ChatCompactActivityItem.expandedSteps.contains(key) }
            let group = step.group.map { ChatResizableSpans(ChatTextSpans($0, color: colors.grayText, font: .medium(.small)), lines: 1) }
            return StepLayout(title: ChatResizableSpans(ChatTextSpans(segments: segments, color: colors.text, font: .normal(.short)), lines: 1), icon: step.icon, key: key, hasIO: step.hasIO, expanded: expanded,
                              input: expanded ? ioLayout(step.input, presentation: presentation) : nil,
                              output: expanded ? ioLayout(step.output, presentation: presentation) : nil,
                              fraction: step.finished ? nil : step.fraction, group: group)
        }
        let labels = ChatCompactActivityLabels.document.value("expanded", [
            labelFacts, .int(activity.steps.count), .bool(activity.steps.contains { $0.group != nil })
        ], slot: "label")
        if case let .record(fields)? = labels {
            moreLayout = fields["more"]?.asString.map { ChatResizableSpans(ChatTextSpans($0, color: colors.grayText, font: .normal(.short)), lines: 1) }
            taskTitleLayout = fields["title"]?.asString.map { ChatResizableSpans(ChatTextSpans($0, color: colors.grayText, font: .medium(.short)), lines: 1) }
        }
        if canReadSummary, let summary = activity.compaction?.summary {
            summaryLayout = ChatResizableSpans(ChatTextSpans(summary, color: colors.text, font: .normal(.text)), alwaysStaticItems: true)
        }
    }

    public var contentLeft: CGFloat {
        isBubbled ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: !chatInteraction.assistantLayout)
    }

    public var earlierHeight: CGFloat {
        earlierLayout != nil ? Metrics.earlierHeight : 0
    }

    public var canReadSummary: Bool {
        activity.state == .done && activity.compaction?.summary.isEmpty == false
    }

    public var hasToggle: Bool {
        !activity.steps.isEmpty || canReadSummary
    }

    public var isExpanded: Bool {
        ChatCompactActivityItem.withExpansion { ChatCompactActivityItem.expandedIds.contains(message.id) }
    }

    public var isOneLine: Bool {
        activity.compaction == nil
    }

    private(set) var sections = LoomRecord()
    public var currentHeaderHeight: CGFloat { sections["headerHeight"]?.asFiniteDouble ?? 0 }
    public var subtitleWidth: CGFloat { sections["subtitle"]?.asFiniteDouble ?? 0 }
    public var buttonsWidth: CGFloat { sections["buttonsWidth"]?.asFiniteDouble ?? 0 }

    private var selecting: Bool {
        !isBubbled && chatInteraction.presentation.selectionState != nil
    }

    public override var height: CGFloat {
        contentSize.height + ChatCompactActivityItem.topOffset * 2
    }

    public override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0 else { return result }
        if measuredWidth != width || measuredSelecting != selecting || contentSize == .zero {
            measure(width)
        }
        return result
    }

    private func measure(_ rowWidth: CGFloat) {
        measuredWidth = rowWidth
        measuredSelecting = selecting
        let stats = isOneLine ? Self.statsWidth(subtitle(now: Int32(Date().timeIntervalSince1970))) : 0
        guard let limits = ChatLoomDrawnActivityGeometry.plan("constraints", [
            "row": .double(rowWidth), "left": .double(contentLeft), "inset": .double(ChatCompactRowGeometry.leftInset),
            "bubble": .bool(isBubbled), "selecting": .bool(selecting), "oneLine": .bool(isOneLine), "stats": .double(stats),
            "stop": .bool(activity.canStop), "retry": .bool(activity.canRetry), "details": .bool(activity.hasDetails),
            "toggle": .bool(hasToggle), "readable": .bool(canReadSummary)
        ]) else { return }
        headlineLayout.measure(width: limits.dimension("headline"))
        for step in stepLayouts {
            step.title.measure(width: limits.dimension(step.hasIO ? "stepIO" : "step"))
            step.group?.measure(width: limits.dimension("group"))
            step.input?.measure(width: limits.dimension("io"))
            step.output?.measure(width: limits.dimension("io"))
        }
        moreLayout?.measure(width: limits.dimension("width"))
        taskTitleLayout?.measure(width: limits.dimension("body"))
        summaryLayout?.measure(width: limits.dimension("body"))
        earlierLayout?.measure(width: limits.dimension("earlier"))
        let height = ChatLoomDrawnActivityGeometry.height
        let steps: [Value] = stepLayouts.map { ["group": .bool($0.group != nil), "expanded": .bool($0.expanded),
                                                  "input": height($0.input), "output": height($0.output)] }
        guard let plan = ChatLoomDrawnActivityGeometry.plan("sections", .record(limits), .double(headlineLayout.size.height),
            .double(subtitleLineHeight), height(taskTitleLayout), height(summaryLayout), height(moreLayout),
            .list(steps), .bool(isExpanded), .double(earlierHeight)) else { return }
        sections = plan
        contentSize = CGSize(width: plan.dimension("width"), height: plan.dimension("height"))
    }

    static func statsWidth(_ text: String) -> CGFloat {
        ceil(LoomCoreTextBackend.Label(text, font: .normal(.short)).size.width)
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        ChatHostSelectableText(ChatTextSpans("0", color: .black, font: font), width: 10_000, lines: 1, mode: .textView)?.layoutSize.height ?? 0
    }

    private func ioLayout(_ text: String?, presentation: TelegramPresentationTheme) -> ChatResizableSpans? {
        guard let text, !text.isEmpty else { return nil }
        return ChatResizableSpans(ChatTextSpans(text, color: presentation.colors.text, font: .code(.small)), lines: Metrics.ioMaxLines, alwaysStaticItems: true)
    }

    public func subtitle(now: Int32) -> String {
        ChatCompactActivityLabels.label("subtitle", [labelFacts, .int(Int(now)), .bool(isExpanded)]) ?? ""
    }

    public override var accessibilityLabel: String? {
        let now = Int32(Date().timeIntervalSince1970)
        return ChatCompactActivityLabels.label("accessibility", [labelFacts, .int(Int(now)), .bool(isExpanded)]) ?? activity.headline
    }

    public override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let previous = previous as? ChatCompactActivityItem, previous.earlierLayout == nil, earlierLayout != nil else { return nil }
        return .bottom(oldHeight: Double(previous.height), newHeight: Double(height))
    }

    public func stepTime(_ step: ChatCustomActivity.Step, now: Int32) -> String {
        ChatCompactActivityLabels.label("stepTime", [
            labelFacts, .int(Int(now)), .int(Int(step.start)), step.end.map { .int(Int($0)) } ?? .null, .bool(step.finished)
        ]) ?? ""
    }

    public func toggleSteps() {
        Self.withExpansion { Self.expandedIds.formSymmetricDifference([message.id]) }
        relayout()
    }

    public func toggleStep(_ key: String) {
        Self.withExpansion { Self.expandedSteps.formSymmetricDifference([key]) }
        relayout()
    }

    private func relayout() {
        makeLayouts()
        if measuredWidth > 0 {
            measure(measuredWidth)
        }
        if let model = owner as? ChatLoomHistoryModel {
            model.noteStructuralHeight(of: self) {
                ChatLoomDrawnRichTextRefresh.invalidate(self)
            }
        } else {
            noteHeightOfRow(animated: true)
            ChatLoomDrawnRichTextRefresh.invalidate(self)
        }
    }

    public func request(_ data: String) {
        guard let contents = chatInteraction.mode.customChatContents else { return }
        _ = contents.widgetRequest(messageId: message.id, data: data, completion: { _ in })
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactActivityItem else { return false }
        return entry == object.entry && activity == object.activity
    }
}

extension ChatCustomActivity.Step {
    var hasIO: Bool {
        input?.isEmpty == false || output?.isEmpty == false
    }
}

private enum ChatCompactActivityLabels {
    static let document = ChatPresentationDocument("chat.activity.labels", bundle: .module)

    static func facts(_ activity: ChatCustomActivity) -> Value {
        let compaction = activity.compaction.map {
            Value.record(["count": .int($0.count), "error": $0.error.map(Value.string) ?? .null])
        }
        return .record([
            "running": .bool(activity.state == .running), "done": .bool(activity.state == .done),
            "headline": .string(activity.headline), "title": activity.title.map(Value.string) ?? .null,
            "start": .int(Int(activity.start)), "end": activity.end.map { .int(Int($0)) } ?? .null,
            "total": .int(activity.total), "compaction": compaction ?? .null
        ])
    }

    static func label(_ handler: String, _ arguments: [Value]) -> String? {
        document.value(handler, arguments, slot: "label")?.asString
    }
}
