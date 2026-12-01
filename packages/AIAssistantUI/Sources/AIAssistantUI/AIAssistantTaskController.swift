import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import LocalAgent

private func duration(_ seconds: Int) -> String {
    let seconds = max(0, seconds)
    if seconds < 60 {
        return "\(seconds)s"
    }
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

private final class Arguments {
    let stop: () -> Void
    let retry: () -> Void
    init(stop: @escaping () -> Void, retry: @escaping () -> Void) {
        self.stop = stop
        self.retry = retry
    }
}

private struct State: Equatable {
    var task: LocalAgentTask
    var detail: LocalAgentTaskDetail?
    var error: String?
    var now: Int = Int(Date().timeIntervalSince1970)
}

private let _id_header = InputDataIdentifier("_id_header")
private let _id_action = InputDataIdentifier("_id_action")
private let _id_prompt = InputDataIdentifier("_id_prompt")
private let _id_result = InputDataIdentifier("_id_result")
private let _id_loading = InputDataIdentifier("_id_loading")
private func _id_entry(_ index: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_entry_\(index)")
}

private func subtitle(_ state: State) -> String {
    let task = state.detail?.task ?? state.task
    let seconds: Int
    if let detail = state.detail {
        let end = detail.ended.map { Int($0.timeIntervalSince1970) } ?? (task.status == .running ? state.now : Int(detail.started.timeIntervalSince1970) + task.seconds)
        seconds = end - Int(detail.started.timeIntervalSince1970)
    } else {
        seconds = task.seconds
    }
    var parts: [String] = []
    switch task.status {
    case .running:
        parts.append(strings().aiAssistantTaskControllerRunning(duration(seconds)))
    case .finished:
        parts.append(strings().aiAssistantTaskControllerDoneIn(duration(seconds)))
    case .failed:
        parts.append(strings().aiAssistantTaskControllerDidNotFinish(duration(seconds)))
    case .stopped:
        parts.append(strings().aiAssistantTaskControllerStoppedAfter(duration(seconds)))
    }
    if let steps = state.detail?.steps, steps > 0 {
        parts.append(strings().aiAssistantTaskControllerStepsOther(Int(steps)))
    }
    if let attempts = state.detail?.attempts, attempts > 1 {
        parts.append(strings().aiAssistantTaskControllerAttemptOther(Int(attempts)))
    }
    return parts.joined(separator: " · ")
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0
    let task = state.detail?.task ?? state.task

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let badge: AIAssistantTaskHeaderItem.Badge
    switch task.status {
    case .running:
        badge = .progress
    case .finished:
        badge = .symbol("checkmark", theme.colors.accent)
    case .failed:
        badge = .symbol("xmark", theme.colors.redUI)
    case .stopped:
        badge = .symbol("stop.fill", theme.colors.grayIcon)
    }
    let header = AIAssistantTaskHeaderItem.Content(title: task.title, subtitle: subtitle(state), badge: badge)
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable(header), comparable: nil, item: { initialSize, stableId in
        return AIAssistantTaskHeaderItem(initialSize, stableId: stableId, content: header, viewType: .firstItem)
    }))
    index += 1
    let running = task.status == .running
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_action, data: .init(name: running ? strings().aiAssistantTaskControllerStopTask : strings().aiAssistantTaskControllerRetryTask, color: running ? theme.colors.redUI : theme.colors.accent, type: .none, viewType: .lastItem, action: running ? arguments.stop : arguments.retry)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    guard let detail = state.detail else {
        if let error = state.error {
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(error), data: .init(color: theme.colors.redUI, viewType: .textTopItem)))
        } else {
            entries.append(.loading)
        }
        return entries
    }

    if !detail.prompt.isEmpty {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantTaskControllerTask), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let prompt = detail.prompt
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_prompt, equatable: InputDataEquatable(prompt), comparable: nil, item: { initialSize, stableId in
            return AIAssistantMarkdownRowItem(initialSize, stableId: stableId, viewType: .singleItem, markdown: prompt)
        }))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    }

    let transcript = detail.transcript
    let steps = detail.steps
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(steps > 0 ? strings().aiAssistantTaskControllerTranscriptStepsOther(Int(steps)) : strings().aiAssistantTaskControllerTranscript), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    if transcript.isEmpty {
        let text = running ? strings().aiAssistantTaskControllerAgentStarting : strings().aiAssistantTaskControllerNoSteps
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_entry(0), equatable: InputDataEquatable(text), comparable: nil, item: { initialSize, stableId in
            return GeneralBlockTextRowItem(initialSize, stableId: stableId, viewType: .singleItem, text: text, font: .normal(.text), color: theme.colors.grayText)
        }))
        index += 1
    }
    for (offset, entry) in transcript.enumerated() {
        let viewType = bestGeneralViewType(transcript, for: offset)
        let live = running && entry.ended == nil
        let seconds = entry.seconds ?? (live ? state.now - Int(entry.started.timeIntervalSince1970) : nil)
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_entry(offset), equatable: InputDataEquatable(AIAssistantTaskStepItem.Content(entry: entry, seconds: seconds, live: live)), comparable: nil, item: { initialSize, stableId in
            if entry.kind == .text {
                return AIAssistantMarkdownRowItem(initialSize, stableId: stableId, viewType: viewType, markdown: entry.text)
            }
            return AIAssistantTaskStepItem(initialSize, stableId: stableId, content: .init(entry: entry, seconds: seconds, live: live), viewType: viewType)
        }))
        index += 1
    }

    if let result = task.result, !result.isEmpty, !running {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(task.status == .finished ? strings().aiAssistantTaskControllerResult : strings().aiAssistantTaskControllerWhatHappened), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_result, equatable: InputDataEquatable(result), comparable: nil, item: { initialSize, stableId in
            return AIAssistantMarkdownRowItem(initialSize, stableId: stableId, viewType: .singleItem, markdown: result, color: task.status == .finished ? theme.colors.text : theme.colors.redUI)
        }))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    return entries
}

func AIAssistantTaskController(task: LocalAgentTask, retry: @escaping (LocalAgentTask) -> Void, stopped: @escaping () -> Void, close: @escaping () -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let loadDisposable = MetaDisposable()
    actionsDisposable.add(loadDisposable)
    let service = AIAssistantService.shared

    let initialState = State(task: task)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var alive = true
    var load: (() -> Void)?
    load = {
        loadDisposable.set((service.perform { $0.taskDetail(id: task.id) } |> deliverOnMainQueue).start(next: { detail in
            updateState { current in
                var current = current
                current.detail = detail
                current.task = detail.task
                current.error = nil
                current.now = Int(Date().timeIntervalSince1970)
                return current
            }
            if detail.task.status == .running {
                Queue.mainQueue().after(1.5) {
                    if alive {
                        load?()
                    }
                }
            }
        }, error: { error in
            updateState { current in
                var current = current
                current.error = AIAssistantChatContents.describe(error)
                return current
            }
        }))
    }

    let arguments = Arguments(stop: {
        actionsDisposable.add((service.perform { $0.stopTask(id: task.id) } |> deliverOnMainQueue).start(completed: {
            stopped()
            load?()
        }))
    }, retry: {
        close()
        retry(stateValue.with { $0.task })
    })

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantTaskControllerTitle)

    controller.onDeinit = {
        alive = false
        load = nil
        actionsDisposable.dispose()
    }

    load?()
    return controller
}

func AIAssistantTaskModal(task: LocalAgentTask, retry: @escaping (LocalAgentTask) -> Void, stopped: @escaping () -> Void) -> InputDataModalController {
    var close: (() -> Void)? = nil
    let controller = AIAssistantTaskController(task: task, retry: retry, stopped: stopped, close: {
        close?()
    })
    let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantTaskControllerDone, accept: {
        close?()
    }, singleButton: true)
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(420, 0))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}

final class AIAssistantTaskHeaderItem: GeneralRowItem {
    enum Badge: Equatable {
        case progress
        case symbol(String, NSColor)
    }

    struct Content: Equatable {
        let title: String
        let subtitle: String
        let badge: Badge
    }

    let content: Content
    let titleLayout: TextViewLayout
    let subtitleLayout: TextViewLayout

    init(_ initialSize: NSSize, stableId: AnyHashable, content: Content, viewType: GeneralViewType) {
        self.content = content
        self.titleLayout = TextViewLayout(.initialize(string: content.title, color: theme.colors.text, font: .medium(.title)), maximumNumberOfLines: 3)
        self.subtitleLayout = TextViewLayout(.initialize(string: content.subtitle, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1)
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = blockWidth - viewType.innerInset.left - viewType.innerInset.right - 36 - 12
        titleLayout.measure(width: textWidth)
        subtitleLayout.measure(width: textWidth)
        return true
    }

    override var height: CGFloat {
        return max(36, titleLayout.layoutSize.height + 2 + subtitleLayout.layoutSize.height) + viewType.innerInset.top + viewType.innerInset.bottom
    }

    override func viewClass() -> AnyClass {
        return AIAssistantTaskHeaderView.self
    }

    override var accessibilityLabel: String? {
        return content.title + ", " + content.subtitle
    }
}

private final class AIAssistantTaskHeaderView: GeneralContainableRowView {
    private let badge = View(frame: NSMakeRect(0, 0, 36, 36))
    private let symbol = ImageView()
    private var progress: ProgressIndicator?
    private let titleView = TextView()
    private let subtitleView = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        badge.layer?.cornerRadius = 18
        symbol.isAccessibilityDecorative = true
        badge.addSubview(symbol)
        addSubview(badge)
        addSubview(titleView)
        addSubview(subtitleView)
        titleView.isSelectable = false
        subtitleView.isSelectable = false
        titleView.userInteractionEnabled = false
        subtitleView.userInteractionEnabled = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantTaskHeaderItem else {
            return
        }
        titleView.update(item.titleLayout)
        subtitleView.update(item.subtitleLayout)
        switch item.content.badge {
        case .progress:
            badge.backgroundColor = theme.colors.grayBackground
            symbol.isHidden = true
            if progress == nil {
                let indicator = ProgressIndicator(frame: NSMakeRect(0, 0, 20, 20))
                badge.addSubview(indicator)
                progress = indicator
            }
            progress?.progressColor = theme.colors.accent
        case let .symbol(name, color):
            progress?.removeFromSuperview()
            progress = nil
            symbol.isHidden = false
            badge.backgroundColor = color
            if #available(macOS 11.0, *) {
                symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .bold))?.precomposed(theme.colors.underSelectedColor)
            }
            symbol.sizeToFit()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAssistantTaskHeaderItem else {
            return
        }
        let inset = item.viewType.innerInset
        let textHeight = titleView.frame.height + 2 + subtitleView.frame.height
        let contentHeight = max(36, textHeight)
        badge.setFrameOrigin(NSMakePoint(inset.left, inset.top + (contentHeight - 36) / 2))
        symbol.center()
        progress?.center()
        let x = badge.frame.maxX + 12
        let y = inset.top + (contentHeight - textHeight) / 2
        titleView.setFrameOrigin(NSMakePoint(x, y))
        subtitleView.setFrameOrigin(NSMakePoint(x, titleView.frame.maxY + 2))
    }
}

final class AIAssistantTaskStepItem: GeneralRowItem {
    struct Content: Equatable {
        let entry: LocalAgentTaskDetail.Entry
        let seconds: Int?
        let live: Bool
    }

    let content: Content
    let titleLayout: TextViewLayout
    let detailLayout: TextViewLayout?
    let timeLayout: TextViewLayout?

    init(_ initialSize: NSSize, stableId: AnyHashable, content: Content, viewType: GeneralViewType) {
        self.content = content
        let status = content.entry.kind == .status
        self.titleLayout = TextViewLayout(.initialize(string: content.entry.title, color: status ? theme.colors.grayText : theme.colors.text, font: status ? .normal(.short) : .medium(.short)), maximumNumberOfLines: 2)
        self.detailLayout = content.entry.text.isEmpty ? nil : TextViewLayout(.initialize(string: content.entry.text, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 6)
        let time = content.seconds.map { $0 < 1 && !content.live ? "" : duration($0) } ?? ""
        self.timeLayout = time.isEmpty ? nil : TextViewLayout(.initialize(string: time, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1)
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        timeLayout?.measure(width: 60)
        let textWidth = blockWidth - viewType.innerInset.left - viewType.innerInset.right - 28 - 10 - (timeLayout.map { $0.layoutSize.width + 10 } ?? 0)
        titleLayout.measure(width: textWidth)
        detailLayout?.measure(width: textWidth)
        return true
    }

    override var height: CGFloat {
        let text = titleLayout.layoutSize.height + (detailLayout.map { $0.layoutSize.height + 2 } ?? 0)
        return max(28, text) + 20
    }

    override func viewClass() -> AnyClass {
        return AIAssistantTaskStepView.self
    }

    override var accessibilityLabel: String? {
        return [content.entry.title, content.entry.text].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private final class AIAssistantTaskStepView: GeneralContainableRowView {
    private let iconView = View(frame: NSMakeRect(0, 0, 28, 28))
    private let emojiView = TextView()
    private let titleView = TextView()
    private let detailView = TextView()
    private let timeView = TextView()
    private let separator = View()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.layer?.cornerRadius = 9
        iconView.addSubview(emojiView)
        addSubview(iconView)
        addSubview(titleView)
        addSubview(detailView)
        addSubview(timeView)
        addSubview(separator)
        for view in [emojiView, titleView, timeView] {
            view.isSelectable = false
            view.userInteractionEnabled = false
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantTaskStepItem else {
            return
        }
        iconView.backgroundColor = theme.colors.grayBackground
        let emoji = TextViewLayout(.initialize(string: item.content.entry.emoji, font: .normal(14)), maximumNumberOfLines: 1)
        emoji.measure(width: 28)
        emojiView.update(emoji)
        titleView.update(item.titleLayout)
        detailView.isHidden = item.detailLayout == nil
        detailView.update(item.detailLayout)
        timeView.isHidden = item.timeLayout == nil
        timeView.update(item.timeLayout)
        separator.backgroundColor = theme.colors.border
        separator.isHidden = !item.viewType.hasBorder
        if item.content.live {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.45
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            if iconView.layer?.animation(forKey: "pulse") == nil {
                iconView.layer?.add(pulse, forKey: "pulse")
            }
        } else {
            iconView.layer?.removeAnimation(forKey: "pulse")
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAssistantTaskStepItem else {
            return
        }
        let inset = item.viewType.innerInset
        let textHeight = titleView.frame.height + (detailView.isHidden ? 0 : detailView.frame.height + 2)
        let contentHeight = max(28, textHeight)
        let top = (containerView.frame.height - contentHeight) / 2
        iconView.setFrameOrigin(NSMakePoint(inset.left, top + (contentHeight - 28) / 2))
        emojiView.center()
        let x = iconView.frame.maxX + 10
        titleView.setFrameOrigin(NSMakePoint(x, top + (contentHeight - textHeight) / 2))
        detailView.setFrameOrigin(NSMakePoint(x, titleView.frame.maxY + 2))
        timeView.setFrameOrigin(NSMakePoint(containerView.frame.width - inset.right - timeView.frame.width, top + (contentHeight - timeView.frame.height) / 2))
        separator.frame = NSMakeRect(x, containerView.frame.height - .borderSize, containerView.frame.width - x, .borderSize)
    }
}
