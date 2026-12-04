import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Localization
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatCompactActivityItem: HostedRowItem {
    typealias Metrics = ChatActivityMetrics

    struct StepLayout {
        let title: TextViewLayout
        let icon: String
        let key: String
        let hasIO: Bool
        let expanded: Bool
        let input: TextViewLayout?
        let output: TextViewLayout?
        var fraction: Double? = nil
        var group: TextViewLayout? = nil
    }

    static let topOffset: CGFloat = 3
    static let groupHeight: CGFloat = 20
    static let toggleEarlierRequest = "toggle_earlier"
    static let concealEarlierRequest = "conceal_earlier"

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let message: Message
    let activity: ChatCustomActivity
    let isBubbled: Bool
    let headlineLayout: TextViewLayout
    let subtitleLineHeight: CGFloat
    private(set) var stepLayouts: [StepLayout] = []
    private(set) var moreLayout: TextViewLayout?
    private(set) var taskTitleLayout: TextViewLayout?
    private(set) var summaryLayout: TextViewLayout?
    let earlierLayout: TextViewLayout?
    private(set) var contentSize: NSSize = .zero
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

    static var reducesMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || TelegramUtilsHooks.shared.isLite(.animations)
    }

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactActivityItem? {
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
        self.isBubbled = entry.renderType == .bubble
        self.headlineLayout = TextViewLayout(.initialize(string: activity.headline, color: presentation.colors.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
        self.subtitleLineHeight = ChatCompactActivityItem.lineHeight(.normal(.short))
        if let compaction = activity.compaction, compaction.earlier > 0, !compaction.concealing {
            let title = compaction.showsEarlier ? L.chat.activityRowItemHideEarlierMessages : L.chat.activityRowItemShowEarlierMessages(Int(compaction.earlier))
            self.earlierLayout = TextViewLayout(.initialize(string: title, color: presentation.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        } else {
            self.earlierLayout = nil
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
            let string = NSMutableAttributedString()
            _ = string.append(string: step.title, color: colors.text, font: .normal(.short))
            if let detail = (step.finished ? nil : step.progress) ?? step.detail {
                _ = string.append(string: "  " + detail, color: colors.grayText, font: .normal(.short))
            }
            let key = messageKey + "|" + step.key
            let expanded = step.hasIO && ChatCompactActivityItem.withExpansion { ChatCompactActivityItem.expandedSteps.contains(key) }
            let group = step.group.map { TextViewLayout(.initialize(string: $0, color: colors.grayText, font: .medium(.small)), maximumNumberOfLines: 1, truncationType: .end) }
            return StepLayout(title: TextViewLayout(string, maximumNumberOfLines: 1, truncationType: .end), icon: step.icon, key: key, hasIO: step.hasIO, expanded: expanded,
                              input: expanded ? ChatCompactActivityItem.ioLayout(step.input, presentation: presentation) : nil,
                              output: expanded ? ChatCompactActivityItem.ioLayout(step.output, presentation: presentation) : nil,
                              fraction: step.finished ? nil : step.fraction, group: group)
        }
        let hidden = activity.total - activity.steps.count
        if hidden > 0 {
            moreLayout = TextViewLayout(.initialize(string: L.chat.activityRowItemEarlierSteps(Int(hidden)), color: colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
        }
        if activity.compaction == nil, hasSteps, !activity.steps.contains(where: { $0.group != nil }), let title = activity.title {
            taskTitleLayout = TextViewLayout(.initialize(string: title, color: colors.grayText, font: .medium(.short)), maximumNumberOfLines: 1, truncationType: .end)
        }
        if canReadSummary, let summary = activity.compaction?.summary {
            summaryLayout = TextViewLayout(.initialize(string: summary, color: colors.text, font: .normal(.text)), alwaysStaticItems: true)
        }
    }

    var contentLeft: CGFloat {
        isBubbled ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
    }

    var earlierHeight: CGFloat {
        earlierLayout != nil ? Metrics.earlierHeight : 0
    }

    var canReadSummary: Bool {
        activity.state == .done && activity.compaction?.summary.isEmpty == false
    }

    var hasToggle: Bool {
        hasSteps || canReadSummary
    }

    var isExpanded: Bool {
        ChatCompactActivityItem.withExpansion { ChatCompactActivityItem.expandedIds.contains(message.id) }
    }

    var hasSteps: Bool {
        !activity.steps.isEmpty
    }

    var isOneLine: Bool {
        activity.compaction == nil
    }

    var currentHeaderHeight: CGFloat {
        ChatCompactActivityItem.headerHeight(oneLine: isOneLine, headline: headlineLayout.layoutSize.height, subtitle: subtitleLineHeight)
    }

    var subtitleWidth: CGFloat {
        let width = max(40, contentSize.width - Metrics.textInset - buttonsWidth)
        return isOneLine ? max(40, width - Metrics.minimumHeadlineWidth - Metrics.oneLineGap) : width
    }

    var buttonsWidth: CGFloat {
        let count = (hasToggle ? 1 : 0) + (activity.hasDetails ? 1 : 0) + (activity.canStop || activity.canRetry ? 1 : 0)
        return CGFloat(count) * (Metrics.buttonSize + Metrics.buttonSpacing)
    }

    private var selecting: Bool {
        !isBubbled && chatInteraction.presentation.selectionState != nil
    }

    override var height: CGFloat {
        contentSize.height + ChatCompactActivityItem.topOffset * 2
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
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
        let full = rowWidth - contentLeft - ChatCompactRowGeometry.leftInset
        let width = max(40, isBubbled ? min(full, 460) : selecting ? rowWidth - contentLeft - Metrics.selectionColumn : full)
        let textWidth = width - Metrics.textInset - buttonsWidth
        let statsReserve = isOneLine ? ChatCompactActivityItem.statsWidth(subtitle(now: Int32(Date().timeIntervalSince1970))) + Metrics.oneLineGap : 0
        headlineLayout.measure(width: max(Metrics.minimumHeadlineWidth, textWidth - statsReserve))
        let ioWidth = ChatCompactActivityItem.ioWidth(width)
        for layout in stepLayouts {
            layout.title.measure(width: max(40, width - Metrics.textInset - 22 - Metrics.stepTrailing - (layout.hasIO ? 14 : 0)))
            layout.group?.measure(width: max(40, width - Metrics.textInset - 4))
            layout.input?.measure(width: ioWidth)
            layout.output?.measure(width: ioWidth)
        }
        moreLayout?.measure(width: width)
        taskTitleLayout?.measure(width: max(40, width - Metrics.textInset))
        summaryLayout?.measure(width: max(40, width - Metrics.textInset))
        earlierLayout?.measure(width: max(40, width - 40))
        var height = currentHeaderHeight + earlierHeight
        if isExpanded {
            height += stepLayouts.reduce(0) { $0 + ChatCompactActivityItem.height(of: $1) } + (moreLayout != nil ? Metrics.stepHeight : 0) + (taskTitleLayout != nil ? Metrics.stepHeight : 0) + 4
            if let summaryLayout {
                height += summaryLayout.layoutSize.height + Metrics.summaryPadding * 2
            }
        }
        contentSize = NSMakeSize(width, height)
    }

    static func statsWidth(_ text: String) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: NSFont.normal(.short)]).size().width)
    }

    static func headerHeight(oneLine: Bool, headline: CGFloat, subtitle: CGFloat) -> CGFloat {
        let text = oneLine ? headline : headline + subtitle
        return max(Metrics.minimumHeaderHeight, ceil(text) + Metrics.textPadding * 2)
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        let layout = TextViewLayout(.initialize(string: "0", color: .black, font: font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize.height
    }

    static func ioLayout(_ text: String?, presentation: TelegramPresentationTheme) -> TextViewLayout? {
        guard let text, !text.isEmpty else { return nil }
        return TextViewLayout(.initialize(string: text, color: presentation.colors.text, font: .code(.small)), maximumNumberOfLines: Int32(Metrics.ioMaxLines), truncationType: .end, alwaysStaticItems: true)
    }

    static func ioWidth(_ width: CGFloat) -> CGFloat {
        max(60, width - Metrics.textInset - Metrics.ioIndent - Metrics.ioPadding * 2 - 4)
    }

    static func blockHeight(_ layout: TextViewLayout?) -> CGFloat {
        guard let layout else { return 0 }
        return Metrics.ioLabelHeight + layout.layoutSize.height + Metrics.ioPadding * 2 + Metrics.ioSpacing
    }

    static func groupOffset(_ step: StepLayout) -> CGFloat {
        step.group != nil ? groupHeight : 0
    }

    static func height(of step: StepLayout) -> CGFloat {
        guard step.expanded else { return groupOffset(step) + Metrics.stepHeight }
        return groupOffset(step) + Metrics.stepHeight + blockHeight(step.input) + blockHeight(step.output) + 4
    }

    func subtitle(now: Int32) -> String {
        ChatCompactActivityItem.subtitle(activity, now: now, expanded: isExpanded)
    }

    static func subtitle(_ activity: ChatCustomActivity, now: Int32, expanded: Bool = false) -> String {
        if let compaction = activity.compaction {
            let messages = L.chat.activityRowItemMessageCount(Int(compaction.count))
            switch activity.state {
            case .running:
                let elapsed = format(max(0, now - (activity.start == 0 ? now : activity.start)))
                return (compaction.count > 0 ? L.chat.activityRowItemSummarizing(messages) : L.chat.activityRowItemSummarizingEarlierMessages) + " · " + elapsed
            case .done:
                return L.chat.activityRowItemSummarized(messages, expanded ? L.chat.activityRowItemTapToHideSummary : L.chat.activityRowItemTapToReadSummary)
            case .failed, .stopped:
                return compaction.error ?? L.chat.activityRowItemNothingChanged
            }
        }
        let elapsed = format(elapsedSeconds(activity, now: now))
        let steps = activity.total > 0 ? L.chat.activityRowItemStepSuffix(Int(activity.total)) : ""
        switch activity.state {
        case .running:
            return "· " + elapsed + steps
        case .done:
            return L.chat.activityRowItemTookElapsed(elapsed, steps)
        case .failed, .stopped:
            guard activity.start != 0 else { return String(steps.dropFirst()) }
            return L.chat.activityRowItemAfterElapsed(elapsed, steps)
        }
    }

    static func elapsedSeconds(_ activity: ChatCustomActivity, now: Int32) -> Int32 {
        let end = activity.end ?? now
        return max(0, end - (activity.start == 0 ? end : activity.start))
    }

    static func spokenSummary(_ activity: ChatCustomActivity, now: Int32) -> String {
        var parts: [String] = []
        var headline = activity.headline
        for suffix in ["…", "..."] where headline.hasSuffix(suffix) {
            headline = String(headline.dropLast(suffix.count))
        }
        if activity.state == .running {
            parts.append(L.chat.activityRowItemWorking)
        }
        if !headline.isEmpty {
            parts.append(headline)
        }
        if let title = activity.title, title != headline {
            parts.append(title)
        }
        let duration = spokenDuration(elapsedSeconds(activity, now: now))
        switch activity.state {
        case .running:
            parts.append(duration)
        case .done:
            parts.append(L.chat.activityRowItemTookDuration(duration))
        case .failed, .stopped:
            if activity.start != 0 {
                parts.append(L.chat.activityRowItemAfterDuration(duration))
            }
        }
        if activity.total > 0 {
            parts.append(L.chat.activityRowItemStepCount(Int(activity.total)))
        }
        return parts.joined(separator: ", ")
    }

    static func spokenDuration(_ seconds: Int32) -> String {
        let minutes = seconds / 60
        let rest = seconds % 60
        let secondsText = L.chat.activityRowItemSecondCount(Int(rest))
        guard minutes > 0 else { return secondsText }
        let minutesText = L.chat.activityRowItemMinuteCount(Int(minutes))
        return rest == 0 ? minutesText : minutesText + " " + secondsText
    }

    override var accessibilityLabel: String? {
        let now = Int32(Date().timeIntervalSince1970)
        guard isOneLine else { return activity.headline + ", " + subtitle(now: now) }
        return ChatCompactActivityItem.spokenSummary(activity, now: now)
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let previous = previous as? ChatCompactActivityItem, previous.earlierLayout == nil, earlierLayout != nil else { return nil }
        return .bottom(oldHeight: previous.height, newHeight: height)
    }

    func stepTime(_ step: ChatCustomActivity.Step, now: Int32) -> String {
        let end = step.end ?? (activity.state == .running ? now : (activity.end ?? now))
        let took = max(0, end - step.start)
        return step.finished && took < 1 ? "" : ChatCompactActivityItem.format(took)
    }

    static func format(_ seconds: Int32) -> String {
        if seconds < 60 {
            return "\(seconds)s"
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func toggleSteps() {
        let id = message.id
        ChatCompactActivityItem.withExpansion {
            if ChatCompactActivityItem.expandedIds.remove(id) == nil {
                ChatCompactActivityItem.expandedIds.insert(id)
            }
        }
        relayout()
    }

    func toggleStep(_ key: String) {
        ChatCompactActivityItem.withExpansion {
            if ChatCompactActivityItem.expandedSteps.remove(key) == nil {
                ChatCompactActivityItem.expandedSteps.insert(key)
            }
        }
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

    func request(_ data: String) {
        guard let contents = chatInteraction.mode.customChatContents else { return }
        _ = contents.widgetRequest(messageId: message.id, data: data, completion: { _ in })
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactActivityItem else { return false }
        return entry == object.entry && activity == object.activity
    }
}

extension ChatCustomActivity.Step {
    var hasIO: Bool {
        input?.isEmpty == false || output?.isEmpty == false
    }
}
