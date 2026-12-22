import Foundation
import ChatCore
import LoomAppKit; import ColorEquality
import TelegramContext
import TelegramTheme
import InputDataUI
import ColorPalette
import LoomCore
import LoomUI

final class ChatInputStateProvider: ChatInputMorphPanel {
    private var facts = LoomRecord()
    private var additions: [(String, ChatState.AdditionAction)] = []

    private func read(_ state: ChatState) -> LoomRecord {
        var result: LoomRecord = ["kind": .string(ChatInputView.stateKind(state))]
        var sides: (ChatState.AdditionAction?, ChatState.AdditionAction?) = (nil, nil)
        switch state {
        case let .block(text), let .restricted(text): result["text"] = .string(text)
        case let .botStart(title, _): result["title"] = .string(title)
        case let .action(title, _, right, left, accent):
            result["title"] = .string(title)
            result["accent"] = .bool(accent)
            sides = (left, right)
        case let .newsChannel(_, right, left): sides = (left, right)
        case let .setup(panel):
            result["title"] = .string(panel.title)
            result["text"] = .string(panel.text)
            result["action"] = .string(panel.actionTitle)
            result["fraction"] = panel.progress.map(Value.double) ?? .null
        default: break
        }
        additions = [sides.0.map { ("left", $0) }, sides.1.map { ("right", $0) }].compactMap { $0 }
        for (side, action) in additions { result[side] = .string("\(action.icon)") }
        return result
    }

    private(set) weak var chatInteraction: ChatInteraction?
    private let context: any AccountContextProtocol
    private weak var document: ChatInputDocumentHost?
    private var panel: ChatInputPartScreen?
    private(set) var content: ChatState?
    private var chatTheme: TelegramPresentationTheme?
    private var size: NSSize = .zero
    private(set) var morphSlots: ChatInputGlassSlots?
    private var morphGlassHidden = false
    private var progressAnimates = false
    private var pendingMotion: Value?
    private var actionPending = false
    private var actionTapTime: TimeInterval = -.infinity
    private lazy var actionProgress = LoomSpinnerBinding { [weak self] active in
        guard let self, self.actionPending != active else { return }
        self.actionPending = active
        self.push(animated: false)
    }

    func beginAction() -> LoomSpinnerBinding? {
        let now = ProcessInfo.processInfo.systemUptime
        guard !actionProgress.isActive, now - actionTapTime >= LoomSpinnerBinding.control else { return nil }
        actionTapTime = now
        return actionProgress
    }
    private(set) var newsActions: ChatInputNewsChannelActions?
    private var newsAppliedPalette: ColorPalette?

    private var theme: TelegramPresentationTheme { chatTheme ?? TelegramTheme.theme }
    private var scale: CGFloat { document?.view.window?.backingScaleFactor ?? System.backingScale }
    private var isShown: Bool { panel?.isAttached == true && document?.view.window != nil }

    init(chatInteraction: ChatInteraction, document: ChatInputDocumentHost) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.interactionContext
        self.document = document
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        push(animated: false)
    }

    func update(_ next: ChatState?, animated: Bool) {
        let initial = content == nil
        content = next
        guard let next else {
            morphSlots = nil
            facts = [:]
            additions = []
            removePanel(animated: false)
            newsActions = nil
            return
        }
        let previous = facts
        facts = read(next)
        let change = ChatInputRootPlanner.shared.resolve("stateChange", [.record(previous), .record(facts), .bool(animated)], document: document)
        facts["key"] = change["key"]
        if change["reuse"] != .bool(true) {
            removePanel(animated: animated)
            newsActions = nil
        }
        if case let .newsChannel(data, _, _) = next {
            let created = makePanelIfNeeded(kind: "news", animated: animated && initial)
            if newsActions == nil {
                newsActions = ChatInputNewsChannelActions()
                newsActions?.onChange = { [weak self] in guard let self else { return }; self.push(animated: self.isShown) }
            }
            if let chatInteraction { newsActions?.bind(data: data, chatInteraction: chatInteraction) }
            push(animated: animated && !created)
        } else {
            makePanelIfNeeded(kind: "state", animated: animated && initial)
            pendingMotion = change["motion"]
            progressAnimates = change["progress"] == .bool(true)
            push(animated: change["animate"] == .bool(true))
            progressAnimates = false
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        guard let screen = panel else { return }
        if screen.isAttached { screen.roleFrame = NSRect(origin: .zero, size: size) }
        push(animated: transition.isAnimated, layout: transition)
    }

    @discardableResult
    private func makePanelIfNeeded(kind: String, animated: Bool) -> Bool {
        if let panel, panel.kind == kind { return false }
        removePanel(animated: false)
        guard let document, let environment = (context as? LoomUIContextProviding)?.loomUI else { return false }
        let images = ChatInputLoomImageMap(prefix: "chatInputStateChrome", unique: true)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: kind == "news" ? "chat.input.news" : "chat.input.state", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: frame, images: images) else { return false }
        screen.onEvent = { [weak self, weak screen] name, args in
            guard let self, let screen, self.panel === screen, let interaction = self.chatInteraction else { return }
            switch name {
            case "partAddition": if let side = args.last?.asString { self.addition(side) }
            case "partMenu": self.newsActions?.showMenu(screen)
            case "partPremium" where self.facts["kind"] == "block":
                let context = interaction.interactionContext
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, nil, nil))
            case "partTap":
                switch self.content {
                case let .action(_, action, _, _, _)?, let .botStart(_, action)?:
                    guard let progress = self.beginAction() else { return }
                    LoomSpinnerBinding.during(progress) { action(interaction) }
                case let .frozen(action)?: action(interaction)
                case let .setup(setup)?: setup.action()
                case .newsChannel?: self.newsActions?.addToNews()
                default: break
                }
            default: break
            }
        }
        panel = screen
        screen.attach(to: document, role: "state", frame: frame, animated: animated)
        return true
    }

    private func removePanel(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        panel.detach(fade: animated ? 0.2 : 0)
    }

    private func addition(_ side: String) {
        guard let panel, let chatInteraction, let presenter = panel.presenter else { return }
        guard let data = additions.first(where: { $0.0 == side })?.1, !data.showsHelp else { return }
        let id = "addition.\(side).\(data.icon)"
        guard presenter.view.element(id: presenter.prefix + id) != nil else { return }
        data.action(chatInteraction) { [weak self, weak panel, weak view = presenter.view] in
            guard let panel, self?.panel === panel, let region = panel.elementRegion(id, skipHidden: true), region.view === view else { return nil }
            return ModalMorphRegion(view: region.view, rect: region.rect)
        }
    }

    private func push(animated: Bool, layout: ContainedViewLayoutTransition? = nil, expired: Double = 0) {
        guard let panel, let images = panel.images as? ChatInputLoomImageMap, size.width > 0, size.height > 0 else { return }
        let colors = theme.colors
        let palette: Value = [
            "text": .string(ChatInputAccessoryLoomContent.color(colors.text)), "secondary": .string(ChatInputAccessoryLoomContent.color(colors.grayText)),
            "accent": .string(ChatInputAccessoryLoomContent.color(colors.accent)), "accentText": .string(ChatInputAccessoryLoomContent.color(colors.underSelectedColor)),
            "red": .string(ChatInputAccessoryLoomContent.color(colors.redUI))
        ]
        let style: Value = [
            "width": loomD(size.width), "height": loomD(size.height), "palette": palette, "standard": .bool(colors == TelegramTheme.theme.colors),
            "background": ChatInputRootGlassLoomHost.tintValue(colors.background.withAlphaComponent(0.4)),
            "accent": ChatInputRootGlassLoomHost.tintValue(colors.accent), "appearance": .string(ChatInputRootGlassLoomHost.appearance(theme)),
            "hidden": .bool(morphGlassHidden), "pending": .bool(actionPending), "menuPending": .bool(newsActions?.menuPending == true),
            "motion": pendingMotion ?? ["duration": 0], "progress": .bool(progressAnimates)
        ]
        pendingMotion = nil
        let icons: [Value] = additions.map { side, action in
            let image = action.icon.resolve(theme)
            return ["side": .string(side), "kind": .string("\(action.icon)"), "help": .bool(action.showsHelp),
                    "icon": images.replaceSlot(side, image), "iconW": loomD(image.systemSize.width), "iconH": loomD(image.systemSize.height)]
        }
        let time = newsActions != nil && animated ? ProcessInfo.processInfo.systemUptime : 0
        var input: Value = .null
        if let actions = newsActions, let data = actions.data {
            input = ["member": .bool(data.isMember), "muted": .bool(data.isMuted), "inNews": .bool(data.isInNews),
                     "adding": .bool(actions.isAddingToNews), "joining": .bool(actions.joining), "time": .double(time), "expired": .double(expired),
                     "refresh": .bool(newsAppliedPalette != colors), "scale": loomD(scale),
                     "motion": layout.map(ChatInputButtonsLoomMotion.record) ?? .null]
        } else if panel.kind == "news" { return }
        let plan = ChatInputRootPlanner.shared.resolve("stateLayout", [
            .record(facts), style, .list(icons), .record(newsActions?.news ?? [:]), input
        ], document: document, cache: false)
        guard let value = plan["panel"], let box = ChatInputRootPlanner.rect(plan["container"]) else { return }
        if let actions = newsActions, case let .record(news)? = plan["news"] {
            newsAppliedPalette = colors
            actions.news = news
            if let delay = news["delay"]?.asDouble {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak actions, animate = news["animateExpiry"] == .bool(true)] in
                    guard let self, let actions, self.newsActions === actions else { return }
                    self.push(animated: animate, expired: time)
                }
            }
        }
        morphSlots = plan["bot"] == .bool(true) ? nil : ChatInputGlassSlots(
            attach: ChatInputRootPlanner.rect(plan["left"]) ?? box, text: box, voice: ChatInputRootPlanner.rect(plan["right"]) ?? box
        )
        inCATransaction(animated: animated) { panel.handle("update", [value]) }
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        guard morphGlassHidden != hidden else { return }
        morphGlassHidden = hidden
        push(animated: false)
    }
}
