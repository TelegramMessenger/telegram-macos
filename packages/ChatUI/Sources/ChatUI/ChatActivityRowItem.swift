import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import ChatHistoryModel
import ChatModeTypes
import TelegramContext
import TelegramTheme
import Localization
import TelegramUtils
import DustLayer

public final class ChatActivityRowItem: ChatRowItem {
    public let activity: ChatCustomActivity
    fileprivate let headlineLayout: TextViewLayout
    fileprivate let subtitleLineHeight: CGFloat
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

    fileprivate private(set) var stepLayouts: [StepLayout] = []
    fileprivate private(set) var moreLayout: TextViewLayout?
    fileprivate private(set) var summaryLayout: TextViewLayout?
    fileprivate private(set) var taskTitleLayout: TextViewLayout?
    fileprivate let earlierLayout: TextViewLayout?

    private static var expandedIds = Set<MessageId>()
    private static var expandedSteps = Set<String>()

    static let textPadding: CGFloat = 1
    static let oneLineGap: CGFloat = 4
    static let minimumHeadlineWidth: CGFloat = 40
    static let stepHeight: CGFloat = 22
    static let iconSize: CGFloat = 20
    static let spinnerOverflow: CGFloat = 7
    static let buttonSize: CGFloat = 22
    static let minimumHeaderHeight: CGFloat = buttonSize + 2
    static let buttonSpacing: CGFloat = 8
    static let textInset: CGFloat = iconSize + 10
    static let stepTrailing: CGFloat = 70
    static let ioLabelHeight: CGFloat = 18
    static let ioPadding: CGFloat = 8
    static let ioSpacing: CGFloat = 6
    static let ioIndent: CGFloat = 22
    static let ioMaxLines = 14
    static let summaryPadding: CGFloat = 6
    static let blackHoleBleed: CGFloat = 96
    static let earlierHeight: CGFloat = 36
    static let selectionColumn: CGFloat = 46
    static let toggleEarlierRequest = "toggle_earlier"
    static let concealEarlierRequest = "conceal_earlier"

    public init(_ initialSize: NSSize, _ chatInteraction: ChatInteraction, _ context: any AccountContextProtocol, _ entry: ChatHistoryEntry, theme: TelegramPresentationTheme, activity: ChatCustomActivity) {
        self.activity = activity
        self.headlineLayout = TextViewLayout(.initialize(string: activity.headline, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
        self.subtitleLineHeight = ChatActivityRowItem.lineHeight(.normal(.short))
        if let compaction = activity.compaction, compaction.earlier > 0, !compaction.concealing {
            let title = compaction.showsEarlier ? strings().chatActivityRowItemHideEarlierMessages : strings().chatActivityRowItemShowEarlierMessagesOther(Int(compaction.earlier))
            self.earlierLayout = TextViewLayout(.initialize(string: title, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        } else {
            self.earlierLayout = nil
        }
        super.init(initialSize, chatInteraction, context, entry, theme: theme)
        if isExpanded {
            let messageKey = message.map { "\($0.id.peerId.toInt64())|\($0.id.namespace)|\($0.id.id)" } ?? ""
            stepLayouts = activity.steps.map { step in
                let string = NSMutableAttributedString()
                _ = string.append(string: step.title, color: theme.colors.text, font: .normal(.short))
                if let detail = (step.finished ? nil : step.progress) ?? step.detail {
                    _ = string.append(string: "  " + detail, color: theme.colors.grayText, font: .normal(.short))
                }
                let key = messageKey + "|" + step.key
                let expanded = step.hasIO && ChatActivityRowItem.expandedSteps.contains(key)
                let group = step.group.map { TextViewLayout(.initialize(string: $0, color: theme.colors.grayText, font: .medium(.small)), maximumNumberOfLines: 1, truncationType: .end) }
                return StepLayout(title: TextViewLayout(string, maximumNumberOfLines: 1, truncationType: .end), icon: step.icon, key: key, hasIO: step.hasIO, expanded: expanded, input: expanded ? ChatActivityRowItem.ioLayout(step.input, theme: theme) : nil, output: expanded ? ChatActivityRowItem.ioLayout(step.output, theme: theme) : nil, fraction: step.finished ? nil : step.fraction, group: group)
            }
            let hidden = activity.total - activity.steps.count
            if hidden > 0 {
                moreLayout = TextViewLayout(.initialize(string: strings().chatActivityRowItemEarlierStepsOther(Int(hidden)), color: theme.colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
            }
            if activity.compaction == nil, hasSteps, !activity.steps.contains(where: { $0.group != nil }), let title = activity.title {
                taskTitleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.grayText, font: .medium(.short)), maximumNumberOfLines: 1, truncationType: .end)
            }
            if canReadSummary, let summary = activity.compaction?.summary {
                summaryLayout = TextViewLayout(.initialize(string: summary, color: theme.colors.text, font: .normal(.text)), alwaysStaticItems: true)
            }
        }
    }

    var earlierHeight: CGFloat {
        return earlierLayout != nil ? ChatActivityRowItem.earlierHeight : 0
    }

    var canReadSummary: Bool {
        return activity.state == .done && activity.compaction?.summary.isEmpty == false
    }

    var hasToggle: Bool {
        return hasSteps || canReadSummary
    }

    var isExpanded: Bool {
        return message.map { ChatActivityRowItem.expandedIds.contains($0.id) } ?? false
    }

    var hasSteps: Bool {
        return !activity.steps.isEmpty
    }

    var isOneLine: Bool {
        return ChatActivityRowItem.isOneLine(activity)
    }

    var currentHeaderHeight: CGFloat {
        return ChatActivityRowItem.headerHeight(oneLine: isOneLine, headline: headlineLayout.layoutSize.height, subtitle: subtitleLineHeight)
    }

    public override var defaultContentTopOffset: CGFloat {
        return isBubbled ? 5 : 3
    }

    var subtitleWidth: CGFloat {
        let width = max(40, contentSize.width - ChatActivityRowItem.textInset - buttonsWidth)
        return isOneLine ? max(40, width - ChatActivityRowItem.minimumHeadlineWidth - ChatActivityRowItem.oneLineGap) : width
    }

    static func isOneLine(_ activity: ChatCustomActivity) -> Bool {
        return activity.compaction == nil
    }

    static func statsWidth(_ text: String) -> CGFloat {
        return ceil(NSAttributedString(string: text, attributes: [.font: NSFont.normal(.short)]).size().width)
    }

    static func headerHeight(oneLine: Bool, headline: CGFloat, subtitle: CGFloat) -> CGFloat {
        let text = oneLine ? headline : headline + subtitle
        return max(minimumHeaderHeight, ceil(text) + textPadding * 2)
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        let layout = TextViewLayout(.initialize(string: "0", color: .black, font: font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize.height
    }

    var buttonsWidth: CGFloat {
        let count = (hasToggle ? 1 : 0) + (activity.hasDetails ? 1 : 0) + (activity.canStop || activity.canRetry ? 1 : 0)
        return CGFloat(count) * (ChatActivityRowItem.buttonSize + ChatActivityRowItem.buttonSpacing)
    }

    private(set) var measuredForSelection = false

    var needsSelectionRelayout: Bool {
        return !isBubbled && measuredForSelection != (chatInteraction.presentation.selectionState != nil)
    }

    public override func makeContentSize(_ width: CGFloat) -> NSSize {
        let selecting = !isBubbled && chatInteraction.presentation.selectionState != nil
        measuredForSelection = selecting
        let fullWidth = max(width, self.width - contentOffset.x * 2)
        let width = isBubbled ? min(width, 460) : selecting ? min(fullWidth, max(40, self.width - contentOffset.x - ChatActivityRowItem.selectionColumn)) : fullWidth
        let textWidth = width - ChatActivityRowItem.textInset - buttonsWidth
        let statsReserve = isOneLine ? ChatActivityRowItem.statsWidth(subtitle(now: Int32(Date().timeIntervalSince1970))) + ChatActivityRowItem.oneLineGap : 0
        headlineLayout.measure(width: max(ChatActivityRowItem.minimumHeadlineWidth, textWidth - statsReserve))
        let ioWidth = ChatActivityRowItem.ioWidth(width)
        for layout in stepLayouts {
            layout.title.measure(width: max(40, width - ChatActivityRowItem.textInset - 22 - ChatActivityRowItem.stepTrailing - (layout.hasIO ? 14 : 0)))
            layout.group?.measure(width: max(40, width - ChatActivityRowItem.textInset - 4))
            layout.input?.measure(width: ioWidth)
            layout.output?.measure(width: ioWidth)
        }
        moreLayout?.measure(width: width)
        taskTitleLayout?.measure(width: max(40, width - ChatActivityRowItem.textInset))
        summaryLayout?.measure(width: max(40, width - ChatActivityRowItem.textInset))
        earlierLayout?.measure(width: max(40, width - 40))
        var height = currentHeaderHeight + earlierHeight
        if isExpanded {
            height += stepLayouts.reduce(0) { $0 + ChatActivityRowItem.height(of: $1) } + (moreLayout != nil ? ChatActivityRowItem.stepHeight : 0) + (taskTitleLayout != nil ? ChatActivityRowItem.stepHeight : 0) + 4
            if let summaryLayout {
                height += summaryLayout.layoutSize.height + ChatActivityRowItem.summaryPadding * 2
            }
        }
        return NSMakeSize(width, height)
    }

    static func ioLayout(_ text: String?, theme: TelegramPresentationTheme) -> TextViewLayout? {
        guard let text, !text.isEmpty else {
            return nil
        }
        return TextViewLayout(.initialize(string: text, color: theme.colors.text, font: .code(.small)), maximumNumberOfLines: Int32(ChatActivityRowItem.ioMaxLines), truncationType: .end, alwaysStaticItems: true)
    }

    static func ioWidth(_ width: CGFloat) -> CGFloat {
        return max(60, width - ChatActivityRowItem.textInset - ChatActivityRowItem.ioIndent - ChatActivityRowItem.ioPadding * 2 - 4)
    }

    static func blockHeight(_ layout: TextViewLayout?) -> CGFloat {
        guard let layout else {
            return 0
        }
        return ioLabelHeight + layout.layoutSize.height + ioPadding * 2 + ioSpacing
    }

    static let groupHeight: CGFloat = 20

    static func groupOffset(_ step: StepLayout) -> CGFloat {
        return step.group != nil ? groupHeight : 0
    }

    static func height(of step: StepLayout) -> CGFloat {
        guard step.expanded else {
            return groupOffset(step) + stepHeight
        }
        return groupOffset(step) + stepHeight + blockHeight(step.input) + blockHeight(step.output) + 4
    }

    func toggleStep(_ key: String) {
        if ChatActivityRowItem.expandedSteps.contains(key) {
            ChatActivityRowItem.expandedSteps.remove(key)
        } else {
            ChatActivityRowItem.expandedSteps.insert(key)
        }
        copyAndUpdate(animated: true)
    }

    func subtitle(now: Int32) -> String {
        return ChatActivityRowItem.subtitle(activity, now: now, expanded: isExpanded)
    }

    static func subtitle(_ activity: ChatCustomActivity, now: Int32, expanded: Bool = false) -> String {
        if let compaction = activity.compaction {
            let messages = strings().chatActivityRowItemMessageCountOther(Int(compaction.count))
            switch activity.state {
            case .running:
                let elapsed = ChatActivityRowItem.format(max(0, now - (activity.start == 0 ? now : activity.start)))
                return (compaction.count > 0 ? strings().chatActivityRowItemSummarizing(messages) : strings().chatActivityRowItemSummarizingEarlierMessages) + " · " + elapsed
            case .done:
                return strings().chatActivityRowItemSummarized(messages, expanded ? strings().chatActivityRowItemTapToHideSummary : strings().chatActivityRowItemTapToReadSummary)
            case .failed, .stopped:
                return compaction.error ?? strings().chatActivityRowItemNothingChanged
            }
        }
        let elapsed = ChatActivityRowItem.format(elapsedSeconds(activity, now: now))
        let steps = activity.total > 0 ? strings().chatActivityRowItemStepSuffixOther(Int(activity.total)) : ""
        switch activity.state {
        case .running:
            return "· " + elapsed + steps
        case .done:
            return strings().chatActivityRowItemTookElapsed(elapsed, steps)
        case .failed, .stopped:
            guard activity.start != 0 else {
                return String(steps.dropFirst())
            }
            return strings().chatActivityRowItemAfterElapsed(elapsed, steps)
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
            parts.append(strings().chatActivityRowItemWorking)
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
            parts.append(strings().chatActivityRowItemTookDuration(duration))
        case .failed, .stopped:
            if activity.start != 0 {
                parts.append(strings().chatActivityRowItemAfterDuration(duration))
            }
        }
        if activity.total > 0 {
            parts.append(strings().chatActivityRowItemStepCountOther(Int(activity.total)))
        }
        return parts.joined(separator: ", ")
    }

    static func spokenDuration(_ seconds: Int32) -> String {
        let minutes = seconds / 60
        let rest = seconds % 60
        let secondsText = strings().chatActivityRowItemSecondCountOther(Int(rest))
        guard minutes > 0 else {
            return secondsText
        }
        let minutesText = strings().chatActivityRowItemMinuteCountOther(Int(minutes))
        return rest == 0 ? minutesText : minutesText + " " + secondsText
    }

    public override var accessibilityLabel: String? {
        guard isOneLine else {
            return super.accessibilityLabel
        }
        return ChatActivityRowItem.spokenSummary(activity, now: Int32(Date().timeIntervalSince1970))
    }

    func stepTime(_ step: ChatCustomActivity.Step, now: Int32) -> String {
        let end = step.end ?? (activity.state == .running ? now : (activity.end ?? now))
        let took = max(0, end - step.start)
        return step.finished && took < 1 ? "" : ChatActivityRowItem.format(took)
    }

    static func format(_ seconds: Int32) -> String {
        if seconds < 60 {
            return "\(seconds)s"
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func toggleSteps() {
        guard let id = message?.id else {
            return
        }
        if ChatActivityRowItem.expandedIds.contains(id) {
            ChatActivityRowItem.expandedIds.remove(id)
        } else {
            ChatActivityRowItem.expandedIds.insert(id)
        }
        copyAndUpdate(animated: true)
    }

    func request(_ data: String) {
        guard let id = message?.id, let contents = chatInteraction.mode.customChatContents else {
            return
        }
        _ = contents.widgetRequest(messageId: id, data: data, completion: { _ in })
    }

    public override func viewClass() -> AnyClass {
        return ChatActivityRowView.self
    }

    public override func resizeAnchor(previous: TableRowItem) -> TableRowResizeAnchor? {
        guard let previous = previous as? ChatActivityRowItem, previous.earlierLayout == nil, earlierLayout != nil else {
            return super.resizeAnchor(previous: previous)
        }
        return .bottom(oldHeight: previous.height, newHeight: height)
    }
}

final class ChatActivityIOBlockView: View {
    let label = TextView()
    let box = View()
    let text = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.userInteractionEnabled = false
        label.isSelectable = false
        addSubview(label)
        addSubview(box)
        box.layer?.cornerRadius = 8
        text.isSelectable = true
        box.addSubview(text)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, layout: TextViewLayout) {
        let labelLayout = TextViewLayout(.initialize(string: title, color: theme.colors.grayText, font: .medium(.small)), maximumNumberOfLines: 1)
        labelLayout.measure(width: .greatestFiniteMagnitude)
        label.update(labelLayout)
        text.update(layout)
        box.backgroundColor = theme.colors.grayForeground.withAlphaComponent(0.6)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        label.setFrameOrigin(NSMakePoint(2, floor((ChatActivityRowItem.ioLabelHeight - label.frame.height) / 2)))
        box.frame = NSMakeRect(0, ChatActivityRowItem.ioLabelHeight, frame.width, frame.height - ChatActivityRowItem.ioLabelHeight - ChatActivityRowItem.ioSpacing)
        text.setFrameOrigin(NSMakePoint(ChatActivityRowItem.ioPadding, ChatActivityRowItem.ioPadding))
    }
}

final class ChatActivityStepView: View {
    let header = Control()
    let groupLabel = TextView()
    private var groupOffset: CGFloat = 0
    let icon = TextView()
    let title = TextView()
    let time = TextView()
    let mark = ImageView()
    let chevron = ImageView()
    private let track = SimpleLayer()
    private let bar = SimpleLayer()
    private var fraction: Double?
    private(set) var input: ChatActivityIOBlockView?
    private(set) var output: ChatActivityIOBlockView?
    private var inputHeight: CGFloat = 0
    private var outputHeight: CGFloat = 0
    var onToggle: (() -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        groupLabel.userInteractionEnabled = false
        groupLabel.isSelectable = false
        groupLabel.isHidden = true
        addSubview(groupLabel)
        addSubview(header)
        for view in [icon, title, time] {
            view.userInteractionEnabled = false
            view.isSelectable = false
            header.addSubview(view)
        }
        chevron.isAccessibilityDecorative = true
        header.addSubview(mark)
        header.addSubview(chevron)
        track.cornerRadius = 1
        bar.cornerRadius = 1
        track.isHidden = true
        bar.isHidden = true
        header.layer?.addSublayer(track)
        header.layer?.addSublayer(bar)
        header.layer?.cornerRadius = 6
        header.set(handler: { [weak self] _ in
            self?.onToggle?()
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func block(_ current: ChatActivityIOBlockView?, title: String, layout: TextViewLayout?, animated: Bool) -> ChatActivityIOBlockView? {
        guard let layout else {
            if let current {
                performSubviewRemoval(current, animated: animated)
            }
            return nil
        }
        let view = current ?? ChatActivityIOBlockView(frame: .zero)
        if current == nil {
            addSubview(view)
            if animated {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                view.layer?.animatePosition(from: NSMakePoint(0, -6), to: .zero, duration: 0.25, timingFunction: .spring, additive: true)
            }
        }
        view.update(title: title, layout: layout)
        return view
    }

    func update(icon: String, step: ChatActivityRowItem.StepLayout, time: String, finished: Bool, animated: Bool) {
        let iconLayout = TextViewLayout(.initialize(string: icon, color: theme.colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
        iconLayout.measure(width: 20)
        self.icon.update(iconLayout)
        if let group = step.group {
            groupLabel.update(group)
            groupLabel.isHidden = false
        } else {
            groupLabel.isHidden = true
        }
        groupOffset = ChatActivityRowItem.groupOffset(step)
        self.title.update(step.title)
        let timeLayout = TextViewLayout(.initialize(string: time, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1)
        timeLayout.measure(width: 40)
        self.time.update(timeLayout)
        mark.image = ChatInputChipsView.symbol(finished ? "checkmark" : "circle.fill", color: finished ? theme.colors.text : theme.colors.grayText, size: finished ? 9 : 5, weight: .bold)
        mark.sizeToFit()
        mark.setAccessibilityLabel(finished ? strings().voiceOverCommonDone : strings().voiceOverAIActivityInProgress)
        chevron.isHidden = !step.hasIO
        chevron.image = ChatInputChipsView.symbol(step.expanded ? "chevron.down" : "chevron.right", color: theme.colors.grayText, size: 8, weight: .semibold)
        chevron.sizeToFit()
        header.userInteractionEnabled = step.hasIO
        header.toolTip = step.hasIO ? (step.expanded ? strings().chatActivityRowItemHideDetails : strings().chatActivityRowItemShowWhatThisStepDid) : nil
        header.set(background: .clear, for: .Normal)
        header.set(background: step.hasIO ? theme.colors.grayForeground.withAlphaComponent(0.5) : .clear, for: .Hover)
        input = block(input, title: strings().chatActivityRowItemInput, layout: step.input, animated: animated)
        output = block(output, title: strings().chatActivityRowItemOutput, layout: step.output, animated: animated)
        inputHeight = ChatActivityRowItem.blockHeight(step.input)
        outputHeight = ChatActivityRowItem.blockHeight(step.output)
        let previous = fraction
        fraction = step.fraction
        track.backgroundColor = theme.colors.grayText.withAlphaComponent(0.18).cgColor
        bar.backgroundColor = theme.colors.accent.cgColor
        track.isHidden = fraction == nil
        bar.isHidden = fraction == nil
        layoutBar(animated: animated && previous != nil && fraction != nil)
        needsLayout = true
    }

    private func layoutBar(animated: Bool) {
        guard let fraction else {
            return
        }
        let x: CGFloat = 22
        let width = max(0, frame.width - x - 52)
        let y = ChatActivityRowItem.stepHeight - 3
        track.frame = NSMakeRect(x, y, width, 2)
        let target = NSMakeRect(x, y, max(2, width * CGFloat(fraction)), 2)
        if animated {
            let from = bar.presentation()?.frame ?? bar.frame
            bar.frame = target
            bar.animateFrame(from: from, to: target, duration: 0.25, timingFunction: .easeOut)
        } else {
            bar.frame = target
        }
    }

    override func layout() {
        super.layout()
        if !groupLabel.isHidden {
            groupLabel.setFrameOrigin(NSMakePoint(2, floor((groupOffset - groupLabel.frame.height) / 2) + 2))
        }
        header.frame = NSMakeRect(0, groupOffset, frame.width, ChatActivityRowItem.stepHeight)
        layoutBar(animated: false)
        icon.centerY(x: 2)
        title.centerY(x: 22)
        mark.centerY(x: frame.width - mark.frame.width - 2)
        time.centerY(x: mark.frame.minX - time.frame.width - 6)
        chevron.centerY(x: title.frame.maxX + 6)
        var y = groupOffset + ChatActivityRowItem.stepHeight + 2
        let x = ChatActivityRowItem.ioIndent
        if let input {
            input.frame = NSMakeRect(x, y, frame.width - x - 4, inputHeight)
            y += inputHeight
        }
        if let output {
            output.frame = NSMakeRect(x, y, frame.width - x - 4, outputHeight)
        }
    }
}

private final class ChatActivityFlowTextView: NSView {
    private struct Glyph {
        let character: CTLine
        let x: CGFloat
        let width: CGFloat
        let isSpace: Bool
    }

    private static let period: CFTimeInterval = 1.7
    private static let waveWidth: Double = 2.2
    private static let swapInterval: CFTimeInterval = 0.07
    private static let resolveStagger: CFTimeInterval = 0.028
    private static let resolveDuration: CFTimeInterval = 0.12
    private static let baseAlpha: CGFloat = 0.45
    private static let dotsInterval: CFTimeInterval = 0.42

    private var text = ""
    private var dotted = false
    private var dot: CTLine?
    private var font: NSFont = .normal(13)
    private var color: NSColor = .textColor
    private var glyphs: [Glyph] = []
    private var symbols: [CTLine] = []
    private var ellipsis: CTLine?
    private var truncated = false
    private var start = CACurrentMediaTime()
    private var resolveStart: CFTimeInterval?
    private var ticker: ChatDictationRevealTicker?
    private var frameIndex = -1

    override var isFlipped: Bool {
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        ticker?.invalidate()
    }

    private var reduceMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func update(text: String, font: NSFont, color: NSColor, animated: Bool) {
        var text = text
        dotted = false
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            dotted = true
            break
        }
        let changed = text != self.text
        let restyled = font != self.font || color != self.color
        self.text = text
        self.font = font
        self.color = color
        if changed || restyled || glyphs.isEmpty {
            rebuild()
        }
        if changed, animated, !reduceMotion {
            resolveStart = CACurrentMediaTime()
        }
        needsDisplay = true
    }

    func setRunning(_ running: Bool) {
        if running, !reduceMotion {
            if ticker == nil {
                start = CACurrentMediaTime()
                ticker = ChatDictationRevealTicker(view: self, tick: { [weak self] in
                    self?.advance()
                })
            }
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed {
            rebuild()
        }
    }

    private func line(_ string: String, alpha: CGFloat = 1) -> CTLine {
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(color.alphaComponent * alpha)])
        return CTLineCreateWithAttributedString(attributed)
    }

    var naturalWidth: CGFloat {
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var width = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
        if dotted {
            width += CGFloat(CTLineGetTypographicBounds(line("."), nil, nil, nil)) * 3
        }
        return ceil(width)
    }

    func baseline(height: CGFloat) -> CGFloat {
        return floor((height - (font.ascender - font.descender)) / 2 + font.ascender)
    }

    private func rebuild() {
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let characters = Array(text)
        var result: [Glyph] = []
        var offset = text.startIndex
        let ellipsisLine = line("…")
        let ellipsisWidth = CGFloat(CTLineGetTypographicBounds(ellipsisLine, nil, nil, nil))
        let total = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
        let limit = frame.width > 0 && total > frame.width ? frame.width - ellipsisWidth : .greatestFiniteMagnitude
        truncated = false
        for character in characters {
            let next = text.index(after: offset)
            let lower = text.utf16.distance(from: text.startIndex, to: offset)
            let upper = text.utf16.distance(from: text.startIndex, to: next)
            let x = CTLineGetOffsetForStringIndex(full, lower, nil)
            let end = CTLineGetOffsetForStringIndex(full, upper, nil)
            if end > limit {
                truncated = true
                break
            }
            result.append(Glyph(character: line(String(character)), x: x, width: max(0, end - x), isSpace: character.isWhitespace))
            offset = next
        }
        glyphs = result
        ellipsis = truncated ? ellipsisLine : nil
        symbols = ChatDictationTextEffect.symbols.map { line($0) }
        dot = line(".")
        frameIndex = -1
    }

    private func advance() {
        let index = Int((CACurrentMediaTime() - start) * 40)
        if index != frameIndex {
            frameIndex = index
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        let now = CACurrentMediaTime()
        let ascent = font.ascender
        let baseline = floor((frame.height - (ascent - font.descender)) / 2 + ascent)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let animating = ticker != nil
        let elapsed = now - start
        let count = Double(glyphs.count)
        let travel = count + ChatActivityFlowTextView.waveWidth * 4
        let phase = (elapsed.truncatingRemainder(dividingBy: ChatActivityFlowTextView.period)) / ChatActivityFlowTextView.period
        let head = phase * travel - ChatActivityFlowTextView.waveWidth * 2
        let swap = Int(elapsed / ChatActivityFlowTextView.swapInterval)
        if let resolveStart, now - resolveStart > Double(glyphs.count) * ChatActivityFlowTextView.resolveStagger + ChatActivityFlowTextView.resolveDuration {
            self.resolveStart = nil
        }

        for (index, glyph) in glyphs.enumerated() where !glyph.isSpace {
            var boost: CGFloat = animating ? 0 : 1
            var scrambled = false
            if animating {
                let distance = Double(index) - head
                let wave = exp(-(distance * distance) / (2 * ChatActivityFlowTextView.waveWidth * ChatActivityFlowTextView.waveWidth))
                boost = CGFloat(wave)
                scrambled = abs(distance) < 0.9
            }
            if let resolveStart {
                let reveal = resolveStart + Double(index) * ChatActivityFlowTextView.resolveStagger
                if now < reveal + ChatActivityFlowTextView.resolveDuration {
                    scrambled = true
                    boost = max(boost, now < reveal ? 0.4 : 1)
                }
            }
            let alpha = animating ? ChatActivityFlowTextView.baseAlpha + (1 - ChatActivityFlowTextView.baseAlpha) * boost : 1
            context.saveGState()
            context.setAlpha(alpha)
            if scrambled, !symbols.isEmpty {
                let symbol = symbols[abs(index &* 31 &+ swap &* 17) % symbols.count]
                let width = CGFloat(CTLineGetTypographicBounds(symbol, nil, nil, nil))
                context.textPosition = CGPoint(x: glyph.x + (glyph.width - width) / 2, y: baseline)
                CTLineDraw(symbol, context)
            } else {
                context.textPosition = CGPoint(x: glyph.x, y: baseline)
                CTLineDraw(glyph.character, context)
            }
            context.restoreGState()
        }
        if dotted, ellipsis == nil, let dot, let last = glyphs.last {
            let count = animating ? Int(elapsed / ChatActivityFlowTextView.dotsInterval) % 3 + 1 : 3
            let width = CGFloat(CTLineGetTypographicBounds(dot, nil, nil, nil))
            context.saveGState()
            context.setAlpha(animating ? 0.75 : 1)
            for index in 0 ..< count {
                context.textPosition = CGPoint(x: last.x + last.width + CGFloat(index) * width, y: baseline)
                CTLineDraw(dot, context)
            }
            context.restoreGState()
        }
        if let ellipsis, let last = glyphs.last {
            context.saveGState()
            context.setAlpha(animating ? ChatActivityFlowTextView.baseAlpha : 1)
            context.textPosition = CGPoint(x: last.x + last.width, y: baseline)
            CTLineDraw(ellipsis, context)
            context.restoreGState()
        }
    }
}

final class ChatActivityRowView: ChatRowView {
    private let container = View()
    private var spinner: ChatNeuralActivityView?
    private var spinnerLift: ChatOverlayLift?
    private var blackHoleLift: ChatOverlayLift?
    private var finishingSpinner: ChatNeuralActivityView?
    private let badge = View()
    private let badgeIcon = ImageView()
    private let headline = TextView()
    private let flowHeadline = ChatActivityFlowTextView(frame: .zero)
    private let subtitle = DynamicCounterTextView()
    private let toggle = ImageButton()
    private let details = ImageButton()
    private let action = ImageButton()
    private var steps: [ChatActivityStepView] = []
    private let more = TextView()
    private let summary = TextView()
    private let taskTitle = TextView()
    private let headerControl = Control()
    private let earlierControl = Control()
    private let earlierText = TextView()
    private var blackHole: ChatBlackHoleView? {
        didSet {
            spill(blackHole != nil)
        }
    }
    private var spilled: (clips: Bool, masks: Bool, z: CGFloat)?
    private var banging = false
    private var concealsAfterBang = false

    private var bangStatics: [NSView] {
        return [headline, subtitle, badge, toggle]
    }
    private var timer: Foundation.Timer?
    private var shown: (id: MessageId, activity: ChatCustomActivity, expanded: Bool)?
    private var pendingHandoff: ChatThinkingHandoff?
    private var settleMoves: [(view: NSView, origin: NSPoint, structural: Bool)] = []
    private var settlingHeadline = false
    private var subtitleBaseline: CGFloat = 0

    private static let settleDuration: Double = 0.35
    private static let spinnerReach: CGFloat = 72
    private static let bangMargin: CGFloat = 160
    private static let settleFadeKey = "settle.opacity"
    private static let settleMoveKey = "settle.position"

    private static var reducesMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || TelegramUtilsHooks.shared.isLite(.animations)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(earlierControl)
        earlierControl.addSubview(earlierText)
        earlierControl.layer?.cornerRadius = 10
        earlierText.userInteractionEnabled = false
        earlierText.isSelectable = false
        earlierControl.set(handler: { [weak self] _ in
            self?.toggleEarlier()
        }, for: .Click)
        addSubview(container)
        container.layer?.masksToBounds = false
        container.addSubview(badge)
        badge.addSubview(badgeIcon)
        badge.layer?.cornerRadius = ChatActivityRowItem.iconSize / 2
        for view in [headline, more, taskTitle] {
            view.userInteractionEnabled = false
            view.isSelectable = false
            container.addSubview(view)
        }
        container.addSubview(subtitle)
        container.addSubview(flowHeadline)
        container.addSubview(summary)
        container.addSubview(headerControl)
        headerControl.set(handler: { [weak self] _ in
            (self?.item as? ChatActivityRowItem)?.toggleSteps()
        }, for: .Click)
        for button in [toggle, details, action] {
            button.autohighlight = false
            button.scaleOnClick = true
            button.setFrameSize(NSMakeSize(ChatActivityRowItem.buttonSize, ChatActivityRowItem.buttonSize))
            button.layer?.cornerRadius = ChatActivityRowItem.buttonSize / 2
            container.addSubview(button)
        }
        toggle.set(handler: { [weak self] _ in
            (self?.item as? ChatActivityRowItem)?.toggleSteps()
        }, for: .Click)
        details.set(handler: { [weak self] _ in
            (self?.item as? ChatActivityRowItem)?.request(ChatCustomActivity.detailsRequest)
        }, for: .Click)
        action.set(handler: { [weak self] _ in
            guard let item = self?.item as? ChatActivityRowItem else {
                return
            }
            if item.activity.canStop {
                item.request(ChatCustomActivity.stopRequest)
            } else if item.activity.canRetry {
                item.request(ChatCustomActivity.retryRequest)
            }
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
    }

    private func spill(_ active: Bool) {
        if active {
            guard spilled == nil else {
                return
            }
            var clips = false
            if #available(macOS 14.0, *) {
                clips = clipsToBounds
                clipsToBounds = false
            }
            spilled = (clips, layer?.masksToBounds ?? false, layer?.zPosition ?? 0)
            layer?.masksToBounds = false
            layer?.zPosition = 1
        } else if let spilled {
            self.spilled = nil
            if #available(macOS 14.0, *) {
                clipsToBounds = spilled.clips
            }
            layer?.masksToBounds = spilled.masks
            layer?.zPosition = spilled.z
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            spinnerLift?.land()
            blackHoleLift?.land()
        }
    }

    override func canMultiselectTextIn(_ location: NSPoint) -> Bool {
        if spinnerLift?.isLifted == true {
            return false
        }
        if let spinner, spinner.isInteractive, spinner.superview === container, spinner.frame.contains(container.convert(location, from: nil)) {
            return false
        }
        return super.canMultiselectTextIn(location)
    }

    override func set(item: TableRowItem, animated: Bool) {
        let next = item as? ChatActivityRowItem
        let sameCard = shown != nil && next?.message?.id == shown?.id
        let moves = animated && window != nil && !ChatActivityRowView.reducesMotion && sameCard && next?.isOneLine == true
        let crossfades = animated && window != nil && sameCard && shown?.activity.state == .running && next.map { $0.isOneLine && $0.activity.state != .running } == true
        settleMoves = moves ? captureSettle() : []
        super.set(item: item, animated: animated)
        guard let item = item as? ChatActivityRowItem, let id = item.message?.id else {
            return
        }
        let activity = item.activity
        let previous = shown?.id == id ? shown : nil
        let animate = animated && previous != nil
        if previous == nil || activity.state == .running {
            cancelHeadlineSettle()
        }
        let handoff = shown == nil && activity.state == .running ? ChatThinkingHandoff.take(item.stableId) : nil
        if previous == nil || previous?.activity.state != activity.state {
            finishingSpinner?.removeFromSuperview()
            finishingSpinner = nil
        }
        shown = (id, activity, item.isExpanded)

        headline.update(item.headlineLayout)
        if window != nil, earlierControl.isHidden, item.earlierLayout != nil, previous?.activity.compaction?.concealing == true {
            earlierControl.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
        }
        earlierControl.isHidden = item.earlierLayout == nil
        earlierControl.backgroundColor = theme.colors.grayBackground
        earlierText.update(item.earlierLayout)
        earlierControl.setAccessibilityLabel(item.earlierLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText))
        if item.activity.compaction?.showsEarlier == true {
            playReveal(item)
        } else {
            finishHide(item)
        }
        let running = activity.state == .running
        let settling = crossfades
        if settling {
            beginHeadlineSettle()
        } else if !settlingHeadline {
            let attributes = item.headlineLayout.attributedString.length > 0 ? item.headlineLayout.attributedString.attributes(at: 0, effectiveRange: nil) : [:]
            flowHeadline.update(text: activity.headline, font: attributes[.font] as? NSFont ?? .medium(.text), color: attributes[.foregroundColor] as? NSColor ?? theme.colors.text, animated: animate)
            flowHeadline.setRunning(running)
        }
        let wasRunning = previous?.activity.state == .running
        let bangs = animate && window != nil && activity.compaction != nil && activity.state == .done && blackHole?.isRunning == true
        if wasRunning, activity.state == .done, let compaction = activity.compaction, compaction.earlier > 0, !compaction.showsEarlier {
            if bangs {
                concealsAfterBang = true
            } else {
                concealEarlier(item)
            }
        }
        let compacting = running && activity.compaction != nil
        headline.isHidden = running
        flowHeadline.isHidden = (!running || compacting) && !settlingHeadline
        subtitle.isHidden = compacting
        if animate, !running, !bangs, wasRunning || previous?.activity.headline != activity.headline {
            headline.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
            if !settling, !ChatActivityRowView.reducesMotion, previous?.activity.headline != activity.headline {
                headline.layer?.animatePosition(from: NSMakePoint(0, 6), to: .zero, duration: 0.3, timingFunction: .spring, additive: true)
            }
        }

        if compacting {
            badge.isHidden = true
        } else if activity.state == .running {
            badge.isHidden = true
            if spinner == nil {
                let side = ChatActivityRowItem.iconSize + ChatActivityRowItem.spinnerOverflow * 2
                let spinner = ChatNeuralActivityView(frame: NSMakeRect(0, 0, side, side))
                spinner.cloudSide = side
                spinner.effectSide = ChatActivityRowView.spinnerReach
                spinner.isInteractive = !ChatActivityRowView.reducesMotion
                container.addSubview(spinner)
                let lift = ChatOverlayLift.neural(spinner, home: container)
                spinner.interactionChanged = { [weak lift] active in
                    if active {
                        lift?.lift()
                    } else {
                        lift?.land()
                    }
                }
                self.spinner = spinner
                self.spinnerLift = lift
                if animate {
                    spinner.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            spinner?.color = theme.colors.text
        } else {
            let appearing = badge.isHidden || previous?.activity.state != activity.state
            let symbol: String
            switch activity.state {
            case .failed:
                symbol = "xmark"
            case .stopped:
                symbol = "stop.fill"
            default:
                symbol = "checkmark"
            }
            let mark = ChatInputChipsView.symbol(symbol, color: theme.colors.background, size: 9, weight: .bold)
            badge.backgroundColor = theme.colors.text
            badgeIcon.image = mark
            badgeIcon.sizeToFit()
            switch activity.state {
            case .failed:
                badgeIcon.setAccessibilityLabel(strings().voiceOverAIActivityFailed)
            case .stopped:
                badgeIcon.setAccessibilityLabel(strings().voiceOverAIActivityStopped)
            default:
                badgeIcon.setAccessibilityLabel(strings().voiceOverCommonDone)
            }
            if let spinner {
                self.spinner = nil
                spinner.isInteractive = false
                spinner.interactionChanged = nil
                spinnerLift?.land()
                spinnerLift = nil
                if wasRunning, window != nil, appearing, let mark {
                    finishingSpinner = spinner
                    badge.layer?.opacity = 0
                    spinner.morph(radius: ChatActivityRowItem.iconSize / 2, mark: mark, markSize: badgeIcon.frame.size) { [weak self, weak spinner] in
                        guard let self, let spinner, self.finishingSpinner === spinner else {
                            return
                        }
                        self.finishingSpinner = nil
                        self.badge.layer?.opacity = 1
                        spinner.removeFromSuperview()
                    }
                } else {
                    performSubviewRemoval(spinner, animated: animate, scale: true)
                }
            }
            let morphing = finishingSpinner != nil
            badge.layer?.opacity = morphing ? 0 : 1
            badge.isHidden = false
            if animate, appearing, !morphing, !bangs {
                badge.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                badge.layer?.animateScaleSpring(from: 0.3, to: 1, duration: 0.45, bounce: true)
            }
        }

        configure(toggle, symbol: item.isExpanded ? "chevron.up" : "chevron.down", color: theme.colors.text, size: 11, weight: .semibold, visible: item.hasToggle, animate: animate && !bangs)
        toggle.toolTip = item.canReadSummary ? (item.isExpanded ? strings().chatActivityRowItemHideSummary : strings().chatActivityRowItemShowSummary) : (item.isExpanded ? strings().chatActivityRowItemHideSteps : strings().chatActivityRowItemShowSteps)
        headerControl.isHidden = !item.hasToggle
        headerControl.toolTip = item.isOneLine ? item.activity.title : nil
        if let taskTitleLayout = item.taskTitleLayout {
            taskTitle.update(taskTitleLayout)
            if taskTitle.isHidden, animate {
                taskTitle.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
            }
            taskTitle.isHidden = false
        } else {
            taskTitle.isHidden = true
        }
        headerControl.setAccessibilityLabel(item.canReadSummary ? (item.isExpanded ? strings().voiceOverAIActivityHideSummary : strings().voiceOverAIActivityShowSummary) : (item.isExpanded ? strings().voiceOverAIActivityHideSteps : strings().voiceOverAIActivityShowSteps))
        if let summaryLayout = item.summaryLayout {
            summary.update(summaryLayout)
            if summary.isHidden, animate {
                summary.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
                summary.layer?.animatePosition(from: NSMakePoint(0, -6), to: .zero, duration: 0.3, timingFunction: .spring, additive: true)
            }
            summary.isHidden = false
        } else {
            summary.isHidden = true
        }
        updateBlackHole(item, animate: animate, bangs: bangs)
        if banging {
            for view in bangStatics {
                view.alphaValue = 0
                view.layer?.opacity = 0
            }
        }
        if animate, previous?.expanded != item.isExpanded {
            toggle.layer?.animateAlpha(from: 0.2, to: 1, duration: 0.2)
        }
        configure(details, symbol: "info.circle", color: theme.colors.text, size: 13, weight: .regular, visible: activity.hasDetails, animate: animate)
        details.toolTip = strings().chatActivityRowItemDetails
        let actionSymbol = activity.canStop ? "stop.fill" : "arrow.clockwise"
        let actionChanged = previous.map { ($0.activity.canStop ? "stop.fill" : "arrow.clockwise") != actionSymbol } ?? false
        configure(action, symbol: actionSymbol, color: theme.colors.text, size: 10, weight: .bold, visible: activity.canStop || activity.canRetry, animate: animate)
        action.toolTip = activity.canStop ? strings().chatActivityRowItemStop : strings().chatActivityRowItemRetry
        if animate, actionChanged, !action.isHidden {
            action.layer?.animateScaleSpring(from: 0.5, to: 1, duration: 0.4, bounce: true)
        }

        let expandedNow = animate && previous?.expanded == false && item.isExpanded
        let known = previous?.expanded == true ? previous?.activity.steps.count ?? 0 : 0
        while steps.count < item.stepLayouts.count {
            let view = ChatActivityStepView(frame: .zero)
            container.addSubview(view)
            steps.append(view)
        }
        while steps.count > item.stepLayouts.count {
            let view = steps.removeLast()
            performSubviewRemoval(view, animated: animate)
        }
        if animate {
            for (index, view) in steps.enumerated() where expandedNow || index >= known {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.25 + (expandedNow ? Double(index) * 0.02 : 0))
                view.layer?.animatePosition(from: NSMakePoint(0, -6), to: .zero, duration: 0.3, timingFunction: .spring, additive: true)
            }
        }
        if let moreLayout = item.moreLayout {
            more.isHidden = false
            more.update(moreLayout)
            if expandedNow {
                more.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
            }
        } else {
            more.isHidden = true
        }
        tick(animated: animate)
        timer?.invalidate()
        timer = nil
        if activity.state == .running {
            let timer = Foundation.Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                self?.tick(animated: true)
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        needsLayout = true
        if let handoff {
            pendingHandoff = handoff
        }
    }

    private func captureSettle() -> [(view: NSView, origin: NSPoint, structural: Bool)] {
        let lifted = spinnerLift?.isLifted == true
        let header: [NSView] = [headline, flowHeadline, subtitle, badge, toggle, details, action] + [lifted ? nil : spinner, finishingSpinner].compactMap { $0 }
        let structural: [NSView] = [more, summary, taskTitle] + steps
        func shown(_ view: NSView) -> NSPoint {
            guard let layer = view.layer, let presentation = layer.presentation() else {
                return view.frame.origin
            }
            return NSMakePoint(view.frame.minX + presentation.position.x - layer.position.x, view.frame.minY + presentation.position.y - layer.position.y)
        }
        return header.map { ($0, shown($0), false) } + structural.map { ($0, shown($0), true) }
    }

    private func playSettle() {
        let moves = settleMoves
        settleMoves = []
        for move in moves where move.view.superview != nil {
            let delta = NSMakePoint(move.origin.x - move.view.frame.minX, move.origin.y - move.view.frame.minY)
            guard abs(delta.x) >= 0.5 || abs(delta.y) >= 0.5, let layer = move.view.layer else {
                continue
            }
            if move.structural {
                layer.animate(from: NSValue(point: delta), to: NSValue(point: .zero), keyPath: "position", timingFunction: .easeOut, duration: TableView.rowContentDuration, additive: true, forKey: ChatActivityRowView.settleMoveKey)
            } else {
                let animation = makeSpringAnimation("position")
                animation.fromValue = NSValue(point: delta)
                animation.toValue = NSValue(point: .zero)
                animation.isAdditive = true
                animation.speed = Float(animation.duration / ChatActivityRowView.settleDuration)
                layer.add(animation, forKey: ChatActivityRowView.settleMoveKey)
            }
        }
    }

    private func beginHeadlineSettle() {
        settlingHeadline = true
        flowHeadline.isHidden = false
        flowHeadline.layer?.animate(from: NSNumber(value: 1.0), to: NSNumber(value: 0.0), keyPath: "opacity", timingFunction: .easeOut, duration: 0.2, removeOnCompletion: false, completion: { [weak self] _ in
            self?.finishHeadlineSettle()
        }, forKey: ChatActivityRowView.settleFadeKey)
    }

    private func finishHeadlineSettle() {
        guard settlingHeadline else {
            return
        }
        settlingHeadline = false
        flowHeadline.setRunning(false)
        flowHeadline.isHidden = true
        flowHeadline.layer?.removeAnimation(forKey: ChatActivityRowView.settleFadeKey)
    }

    private func cancelHeadlineSettle() {
        guard settlingHeadline else {
            return
        }
        settlingHeadline = false
        flowHeadline.layer?.removeAnimation(forKey: ChatActivityRowView.settleFadeKey)
    }

    private static var pendingReveal: [MessageId: Set<AnyHashable>] = [:]

    private func rowsAbove(_ item: ChatActivityRowItem) -> [(TableRowItem, TableRowView)] {
        guard let table = item.table, let index = table.index(of: item) else {
            return []
        }
        let visible = table.visibleRows()
        var rows: [(TableRowItem, TableRowView)] = []
        var row = index + 1
        while row < min(table.count, visible.location + visible.length + 1) {
            if let view = table.viewNecessary(at: row) {
                rows.append((table.item(at: row), view))
            }
            row += 1
        }
        return rows
    }

    private static var pendingHide: [MessageId: [WeakReference<TableRowView>]] = [:]

    private static func afterUpdate(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func toggleEarlier() {
        guard let item = item as? ChatActivityRowItem, let compaction = item.activity.compaction, let id = item.message?.id, window != nil else {
            (self.item as? ChatActivityRowItem)?.request(ChatActivityRowItem.toggleEarlierRequest)
            return
        }
        if compaction.showsEarlier {
            hideEarlier(item, id: id, request: ChatActivityRowItem.toggleEarlierRequest)
        } else {
            if let table = item.table {
                var ids = Set<AnyHashable>()
                table.enumerateItems { row in
                    ids.insert(row.stableId)
                    return true
                }
                ChatActivityRowView.pendingReveal[id] = ids
            }
            item.request(ChatActivityRowItem.toggleEarlierRequest)
        }
    }

    private func hideEarlier(_ item: ChatActivityRowItem, id: MessageId, request: String) {
        var rows = rowsAbove(item).map { $0.1 }
        if rows.contains(where: { $0.layer?.superlayer == nil }) {
            CATransaction.flush()
        }
        var dissolved: [TableRowView] = []
        if request == ChatActivityRowItem.concealEarlierRequest {
            dissolved = dissolve(rows)
            rows.removeAll { row in dissolved.contains { $0 === row } }
        }
        ChatActivityRowView.pendingHide[id] = (dissolved + rows).map { WeakReference(value: $0) }
        if rows.isEmpty, !dissolved.isEmpty {
            item.request(request)
            return
        }
        let stagger = min(0.02, 0.1 / Double(max(1, rows.count)))
        for (index, view) in rows.enumerated() {
            let delay = Double(index) * stagger
            view.layer?.animate(from: NSNumber(value: 1.0), to: NSNumber(value: 0.0), keyPath: "opacity", timingFunction: .easeIn, duration: 0.14, delay: delay, removeOnCompletion: false, forKey: "earlier.opacity")
            view.layer?.animate(from: NSValue(point: .zero), to: NSValue(point: NSMakePoint(0, -10)), keyPath: "position", timingFunction: .easeIn, duration: 0.14, delay: delay, removeOnCompletion: false, additive: true, forKey: "earlier.position")
        }
        let total = Double(max(0, rows.count - 1)) * stagger + 0.14
        DispatchQueue.main.asyncAfter(deadline: .now() + total) { [weak item] in
            item?.request(request)
        }
    }

    private func dissolve(_ rows: [TableRowView]) -> [TableRowView] {
        guard !TelegramUtilsHooks.shared.isLite(.animations), let window, window.occlusionState.contains(.visible) else {
            return []
        }
        let shown = rows.compactMap { row -> ChatRowView? in
            guard let row = row as? ChatRowView, (row.item as? ChatRowItem)?.message != nil, row.frame.height < ChatActivityRowView.dissolveMaxHeight else {
                return nil
            }
            let visible = row.visibleRect
            return visible.height >= 1 && visible.width >= 1 ? row : nil
        }
        guard !shown.isEmpty, ApplyDustAnimations(for: shown.map { $0.rowView }) != nil else {
            return []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in shown {
            view.layer?.animate(from: NSNumber(value: 0.0), to: NSNumber(value: 0.0), keyPath: "opacity", timingFunction: .linear, duration: 0.01, removeOnCompletion: false, forKey: "earlier.opacity")
        }
        CATransaction.commit()
        return shown
    }

    private static let dissolveMaxHeight: CGFloat = 300

    private func concealEarlier(_ item: ChatActivityRowItem) {
        guard let id = item.message?.id else {
            return
        }
        ChatActivityRowView.afterUpdate { [weak self, weak item] in
            guard let self, let current = self.item as? ChatActivityRowItem, current.message?.id == id, self.window != nil else {
                item?.request(ChatActivityRowItem.concealEarlierRequest)
                return
            }
            self.hideEarlier(current, id: id, request: ChatActivityRowItem.concealEarlierRequest)
        }
    }

    private func finishHide(_ item: ChatActivityRowItem) {
        guard let id = item.message?.id, let rows = ChatActivityRowView.pendingHide.removeValue(forKey: id) else {
            return
        }
        ChatActivityRowView.afterUpdate {
            for view in rows.compactMap(\.value) {
                view.layer?.removeAnimation(forKey: "earlier.opacity")
                view.layer?.removeAnimation(forKey: "earlier.position")
            }
        }
    }

    private func playReveal(_ item: ChatActivityRowItem) {
        guard let id = item.message?.id, let before = ChatActivityRowView.pendingReveal.removeValue(forKey: id) else {
            return
        }
        ChatActivityRowView.afterUpdate { [weak self, weak item] in
            guard let self, let item = item ?? (self.item as? ChatActivityRowItem) else {
                return
            }
            let rows = self.rowsAbove(item).filter { !before.contains($0.0.stableId) }
            let stagger = min(0.025, 0.2 / Double(max(1, rows.count)))
            let detached = rows.contains { $0.1.layer?.superlayer == nil }
            if detached {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for (_, view) in rows {
                    view.layer?.opacity = 0
                }
                CATransaction.commit()
                CATransaction.flush()
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (_, view) in rows {
                view.layer?.opacity = 1
            }
            for (index, (_, view)) in rows.enumerated() {
                let delay = Double(index) * stagger
                view.layer?.animate(from: NSNumber(value: 0.0), to: NSNumber(value: 1.0), keyPath: "opacity", timingFunction: .easeOut, duration: 0.2, delay: delay, forKey: "earlier.opacity")
                view.layer?.animate(from: NSValue(point: NSMakePoint(0, -10)), to: NSValue(point: .zero), keyPath: "position", timingFunction: .spring, duration: 0.3, delay: delay, additive: true, forKey: "earlier.position")
            }
            CATransaction.commit()
        }
    }

    private func updateBlackHole(_ item: ChatActivityRowItem, animate: Bool, bangs: Bool) {
        let activity = item.activity
        guard activity.compaction != nil else {
            removeBlackHole(animated: false)
            return
        }
        if activity.state == .running {
            let view: ChatBlackHoleView
            if let blackHole, blackHole.isRunning {
                view = blackHole
            } else {
                removeBlackHole(animated: false)
                view = ChatBlackHoleView(frame: .zero)
                container.addSubview(view, positioned: .below, relativeTo: headerControl)
                let lift = ChatOverlayLift.widened(view, home: container, margin: ChatActivityRowView.bangMargin)
                view.onBang = { [weak lift] in
                    lift?.lift()
                }
                blackHole = view
                blackHoleLift = lift
                if animate {
                    view.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
                }
            }
            view.disk.color = theme.colors.text
            view.disk.accent = theme.colors.grayText
            view.disk.shadowColor = .black
            view.particleColors = [theme.colors.text, theme.colors.text, theme.colors.grayText]
            view.update(text: activity.headline, subtitle: item.subtitle(now: Int32(Date().timeIntervalSince1970)), font: .medium(.text), subtitleFont: .normal(.short), color: theme.colors.text, subtitleColor: theme.colors.grayText)
            view.setRunning(true)
            return
        }
        guard let blackHole else {
            return
        }
        if bangs {
            banging = true
            blackHole.onFinished = { [weak self, weak blackHole] in
                guard let self, let blackHole, self.blackHole === blackHole else {
                    return
                }
                self.banging = false
                self.concealPendingEarlier()
                for view in self.bangStatics {
                    view.alphaValue = 1
                    view.layer?.opacity = 1
                    view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
                self.blackHoleLift?.land()
                self.blackHoleLift = nil
                self.blackHole = nil
                blackHole.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak blackHole] _ in
                    blackHole?.removeFromSuperview()
                })
            }
            blackHole.finish(headline: activity.headline, subtitle: item.subtitle(now: Int32(Date().timeIntervalSince1970)), font: .medium(.text), subtitleFont: .normal(.short), color: theme.colors.text, subtitleColor: theme.colors.grayText)
        } else if blackHole.isRunning {
            removeBlackHole(animated: animate)
        }
    }

    private func concealPendingEarlier() {
        guard concealsAfterBang else {
            return
        }
        concealsAfterBang = false
        if let item = item as? ChatActivityRowItem {
            concealEarlier(item)
        }
    }

    private func removeBlackHole(animated: Bool) {
        concealPendingEarlier()
        guard let blackHole else {
            return
        }
        blackHole.onBang = nil
        blackHoleLift?.land()
        blackHoleLift = nil
        self.blackHole = nil
        banging = false
        blackHole.onFinished = nil
        blackHole.setRunning(false)
        for view in bangStatics {
            view.alphaValue = 1
            view.layer?.opacity = 1
        }
        performSubviewRemoval(blackHole, animated: animated)
    }

    private func playHandoff(_ handoff: ChatThinkingHandoff) {
        let ghost = TextView()
        ghost.userInteractionEnabled = false
        ghost.isSelectable = false
        ghost.update(handoff.layout)
        ghost.frame = handoff.frame
        let host = container.superview ?? self
        host.addSubview(ghost)
        let target = host.convert(flowHeadline.frame.origin, from: container)
        let shift = NSMakePoint(handoff.frame.minX - target.x, handoff.frame.minY - target.y)
        ghost.layer?.animatePosition(from: .zero, to: NSMakePoint(-shift.x, -shift.y), duration: 0.45, timingFunction: .spring, removeOnCompletion: false, additive: true)
        ghost.layer?.animateAlpha(from: 1, to: 0, duration: 0.3, removeOnCompletion: false, completion: { [weak ghost] _ in
            ghost?.removeFromSuperview()
        })
        for view in [headline, flowHeadline] as [NSView] {
            view.layer?.animatePosition(from: shift, to: .zero, duration: 0.45, timingFunction: .spring, additive: true)
            view.layer?.animateAlpha(from: 0, to: 1, duration: 0.3)
        }
        spinner?.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
        spinner?.layer?.animateScaleSpring(from: 0.2, to: 1, duration: 0.5, bounce: true)
        subtitle.layer?.animateAlpha(from: 0, to: 1, duration: 0.3)
        subtitle.layer?.animatePosition(from: shift, to: .zero, duration: 0.45, timingFunction: .spring, additive: true)
        for view in [toggle, details, action] where !view.isHidden {
            view.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
        }
    }

    private func configure(_ button: ImageButton, symbol: String, color: NSColor, size: CGFloat, weight: NSFont.Weight, visible: Bool, animate: Bool) {
        if let image = ChatInputChipsView.symbol(symbol, color: color, size: size, weight: weight) {
            button.set(image: image, for: .Normal)
        }
        button.set(background: theme.colors.grayForeground, for: .Normal)
        button.setFrameSize(NSMakeSize(ChatActivityRowItem.buttonSize, ChatActivityRowItem.buttonSize))
        if animate, visible, button.isHidden {
            button.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            button.layer?.animateScaleSpring(from: 0.4, to: 1, duration: 0.4, bounce: true)
        }
        button.isHidden = !visible
    }

    private func tick(animated: Bool = false) {
        guard let item = item as? ChatActivityRowItem else {
            return
        }
        let now = Int32(Date().timeIntervalSince1970)
        let text = item.subtitle(now: now)
        let value = DynamicCounterTextView.make(for: text, count: text, font: .normal(.short), textColor: theme.colors.grayText, width: item.subtitleWidth, kerned: true, rolling: true)
        subtitle.update(value, animated: animated && window != nil && !ChatActivityRowView.reducesMotion)
        if item.isOneLine, subtitle.frame.width != value.size.width {
            needsLayout = true
        }
        subtitle.setFrameSize(value.size)
        subtitleBaseline = value.values.first?.0.lines.first?.frame.minY ?? 0
        if item.activity.state == .running, item.activity.compaction != nil, let blackHole, blackHole.isRunning {
            blackHole.update(text: item.activity.headline, subtitle: text, font: .medium(.text), subtitleFont: .normal(.short), color: theme.colors.text, subtitleColor: theme.colors.grayText)
        }
        for (index, view) in steps.enumerated() where index < item.activity.steps.count {
            let step = item.activity.steps[index]
            let layout = item.stepLayouts[index]
            view.update(icon: layout.icon, step: layout, time: item.stepTime(step, now: now), finished: step.finished, animated: animated)
            view.onToggle = { [weak item] in
                item?.toggleStep(layout.key)
            }
        }
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatActivityRowItem else {
            return
        }
        let earlier = item.earlierHeight
        earlierControl.frame = earlier > 12 ? NSMakeRect(0, 0, item.contentSize.width, earlier).insetBy(dx: 0, dy: 6) : .zero
        earlierText.center()
        container.frame = NSRect(x: 0, y: earlier, width: item.contentSize.width, height: item.contentSize.height - earlier)
        let size = ChatActivityRowItem.iconSize
        let header = item.currentHeaderHeight
        let iconFrame = NSMakeRect(0, floor((header - size) / 2), size, size)
        let spinnerFrame = iconFrame.insetBy(dx: -ChatActivityRowItem.spinnerOverflow, dy: -ChatActivityRowItem.spinnerOverflow)
        if let spinnerLift {
            spinnerLift.place(spinnerFrame)
        } else {
            spinner?.frame = spinnerFrame
        }
        finishingSpinner?.frame = iconFrame.insetBy(dx: -ChatActivityRowItem.spinnerOverflow, dy: -ChatActivityRowItem.spinnerOverflow)
        badge.frame = iconFrame
        badgeIcon.center()
        let textX = ChatActivityRowItem.textInset
        let textHeight = item.isOneLine ? headline.frame.height : headline.frame.height + subtitle.frame.height
        let top = floor((header - textHeight) / 2)
        headline.setFrameOrigin(NSMakePoint(textX, top))
        let available = max(0, container.frame.width - textX - item.buttonsWidth)
        if item.isOneLine {
            let headlineBaseline = item.headlineLayout.lines.first?.frame.minY ?? subtitleBaseline
            let running = item.activity.state == .running
            let lineWidth = running ? min(flowHeadline.naturalWidth, max(0, available - subtitle.frame.width - ChatActivityRowItem.oneLineGap)) : headline.frame.width
            if running || !settlingHeadline {
                let flowY = top + headlineBaseline - flowHeadline.baseline(height: headline.frame.height)
                flowHeadline.frame = NSMakeRect(textX, flowY, lineWidth, headline.frame.height)
            }
            subtitle.setFrameOrigin(NSMakePoint(textX + lineWidth + ChatActivityRowItem.oneLineGap, top + round(headlineBaseline - subtitleBaseline)))
        } else {
            subtitle.setFrameOrigin(NSMakePoint(textX, headline.frame.maxY))
            flowHeadline.frame = NSMakeRect(textX, top, available, headline.frame.height)
        }
        var x = container.frame.width
        for button in [action, details, toggle] where !button.isHidden {
            x -= button.frame.width
            button.setFrameOrigin(NSMakePoint(x, floor((header - button.frame.height) / 2)))
            x -= ChatActivityRowItem.buttonSpacing
        }
        if let blackHole {
            let bleed = ChatActivityRowItem.blackHoleBleed
            let holeFrame = container.bounds.insetBy(dx: -bleed, dy: -bleed)
            if let blackHoleLift {
                blackHoleLift.place(holeFrame)
            } else {
                blackHole.frame = holeFrame
            }
            blackHole.holeCenter = NSMakePoint(iconFrame.midX + bleed, iconFrame.midY + bleed)
            blackHole.badgeRadius = size / 2
            blackHole.textWidth = max(40, container.frame.width - textX - item.buttonsWidth)
            blackHole.textOrigin = NSMakePoint(textX + bleed, top + bleed)
            blackHole.subtitleOrigin = NSMakePoint(textX + bleed, top + headline.frame.height + bleed)
        }
        self.headerControl.frame = NSMakeRect(0, 0, max(0, container.frame.width - item.buttonsWidth), header)
        var y = header + 2
        if !taskTitle.isHidden {
            taskTitle.setFrameOrigin(NSMakePoint(textX, y + floor((ChatActivityRowItem.stepHeight - taskTitle.frame.height) / 2)))
            y += ChatActivityRowItem.stepHeight
        }
        if !summary.isHidden {
            summary.setFrameOrigin(NSMakePoint(textX, y + ChatActivityRowItem.summaryPadding))
            y += summary.frame.height + ChatActivityRowItem.summaryPadding * 2
        }
        if !more.isHidden {
            more.setFrameOrigin(NSMakePoint(textX, y + floor((ChatActivityRowItem.stepHeight - more.frame.height) / 2)))
            y += ChatActivityRowItem.stepHeight
        }
        for (index, view) in steps.enumerated() {
            let height = index < item.stepLayouts.count ? ChatActivityRowItem.height(of: item.stepLayouts[index]) : ChatActivityRowItem.stepHeight
            view.frame = NSMakeRect(textX - 2, y, container.frame.width - textX + 2, height)
            y += height
        }
        if !settleMoves.isEmpty {
            playSettle()
        }
        if let handoff = pendingHandoff {
            pendingHandoff = nil
            playHandoff(handoff)
        }
    }
}
