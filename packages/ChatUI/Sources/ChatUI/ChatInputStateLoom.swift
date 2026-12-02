import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import ChatModeTypes
import ColorPalette
import Localization
import LoomCore
import LoomUI

struct ChatInputStateLoomRecord {
    let value: Value
    let interactive: Bool
}

final class ChatInputStateLoomHost {
    final class Container: View {
        var interactive: Bool = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            interactive ? super.hitTest(point) : nil
        }

        override func isAccessibilityElement() -> Bool {
            false
        }
    }

    let screen: ChatInputPartScreen
    let container = Container()
    private var last: Value
    private var lastPressed = false

    init?(context: any AccountContextProtocol, record: Value, frame: NSRect, document: String = "chat.input.state", libraries: LoomLibraries, images: LoomImageSource? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let bounds = NSRect(origin: .zero, size: frame.size)
        guard let screen = ChatInputPartScreen(.bundled(id: document, bundle: .module), environment: environment, account: nil, frame: bounds, state: ["s": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        last = record
        container.frame = frame
        container.addSubview(screen.view)
    }

    func layout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: container, frame: frame)
        transition.updateFrame(view: screen.view, frame: NSRect(origin: .zero, size: frame.size))
    }

    func update(_ record: Value, animated: Bool) {
        guard record != last else { return }
        last = record
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [record])
        CATransaction.commit()
    }

    func press(_ pressed: Bool) {
        guard pressed != lastPressed else { return }
        lastPressed = pressed
        _ = screen.handle("press", [.bool(pressed)])
    }
}

enum ChatInputStateLoomContent {
    private static var measured: (text: String, font: NSFont, size: NSSize)?

    static func color(_ color: NSColor) -> String {
        ChatInputAccessoryLoomContent.color(color)
    }

    static func singleLine(_ text: String, font: NSFont) -> NSSize {
        if let measured, measured.text == text, measured.font == font {
            return measured.size
        }
        let layout = TextViewLayout(.initialize(string: text, color: .black, font: font), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        measured = (text, font, layout.layoutSize)
        return layout.layoutSize
    }

    private static func height(_ text: String, font: NSFont, lines: Int32, width: CGFloat) -> CGFloat {
        let layout = TextViewLayout(.initialize(string: text, color: .black, font: font), maximumNumberOfLines: lines, truncationType: .end)
        layout.measure(width: width)
        return layout.layoutSize.height
    }

    static func action(mode: String, title: String, key: Int, theme: TelegramPresentationTheme, titleSize: NSSize, container: NSRect, width: CGFloat) -> ChatInputStateLoomRecord {
        let colors = theme.colors
        let plain = mode == "plain"
        let inset: CGFloat = mode == "accent" ? 2 : 0
        let boxWidth = container.width - inset * 2
        let boxHeight = container.height - inset * 2
        let textWidth = min(titleSize.width, boxWidth)
        let x = container.minX + inset + round((boxWidth - textWidth) / 2)
        let y = inset + floor((boxHeight - titleSize.height) / 2)
        let value: Value = .record(LoomRecord([
            "kind": .string("action"),
            "mode": .string(mode),
            "title": .string(title),
            "key": .int(key),
            "weight": .string(plain ? "regular" : "medium"),
            "color": .string(color(plain ? colors.text : colors.underSelectedColor)),
            "accent": .string(color(colors.accent)),
            "accentPressed": .string(color(colors.accent.withAlphaComponent(0.8))),
            "x": .double(Double(x)),
            "y": .double(Double(y)),
            "tw": .double(Double(textWidth)),
            "cx": .double(Double(container.minX)),
            "cw": .double(Double(container.width)),
            "ch": .double(Double(container.height)),
            "w": .double(Double(width)),
            "h": .double(Double(container.height)),
        ]))
        return ChatInputStateLoomRecord(value: value, interactive: false)
    }

    static func block(text: String, theme: TelegramPresentationTheme, maxWidth: CGFloat, size: NSSize) -> ChatInputStateLoomRecord {
        let value: Value = .record(LoomRecord([
            "kind": .string("block"),
            "text": .string(text),
            "color": .string(color(theme.colors.grayText)),
            "maxW": .double(Double(max(0, maxWidth))),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        return ChatInputStateLoomRecord(value: value, interactive: true)
    }

    static func restricted(text: String, theme: TelegramPresentationTheme, maxWidth: CGFloat, size: NSSize) -> ChatInputStateLoomRecord {
        let value: Value = .record(LoomRecord([
            "kind": .string("restricted"),
            "text": .string(text),
            "color": .string(color(theme.colors.grayText)),
            "maxW": .double(Double(max(0, maxWidth))),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        return ChatInputStateLoomRecord(value: value, interactive: false)
    }

    static func frozen(title: String, details: String, theme: TelegramPresentationTheme, maxWidth: CGFloat, size: NSSize) -> ChatInputStateLoomRecord {
        let spans: Value = .list([
            .record(LoomRecord(["text": .string(title + "\n"), "weight": .string("medium"), "size": .int(13), "color": .string(color(theme.colors.redUI))])),
            .record(LoomRecord(["text": .string(details), "weight": .string("regular"), "size": .int(11), "color": .string(color(theme.colors.grayText))])),
        ])
        let value: Value = .record(LoomRecord([
            "kind": .string("frozen"),
            "spans": spans,
            "label": .string(title + ", " + details),
            "maxW": .double(Double(max(0, maxWidth))),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        return ChatInputStateLoomRecord(value: value, interactive: true)
    }

    static func setup(title: String, text: String, progress: Double?, actionTitle: String, key: Int, animated: Bool, theme: TelegramPresentationTheme, size: NSSize, verticalInset: CGFloat) -> ChatInputStateLoomRecord {
        let colors = theme.colors
        let inset: CGFloat = 16
        let actionFont = NSFont.medium(.text)
        let actionSize = singleLine(actionTitle, font: actionFont)
        let buttonWidth = ceil(actionSize.width) + 28
        let buttonHeight: CGFloat = 30
        let bx = size.width - inset + 4 - buttonWidth
        let by = floor((size.height - buttonHeight) / 2)
        let width = max(40, bx - inset * 2)
        let progressHeight: CGFloat = progress == nil ? 0 : 9
        let room = size.height - verticalInset * 2
        let titleHeight = height(title, font: .medium(.text), lines: 1, width: width)
        var lines: Int32 = 2
        var textHeight: CGFloat = 0
        for candidate: Int32 in [2, 1] {
            lines = candidate
            textHeight = height(text, font: .normal(.small), lines: candidate, width: width)
            if titleHeight + 2 + textHeight + progressHeight <= room {
                break
            }
        }
        let total = titleHeight + 2 + textHeight + progressHeight
        let titleY = floor((size.height - total) / 2)
        let textY = titleY + titleHeight + 2
        let trackY = textY + textHeight + 6
        let fraction = CGFloat(min(max(progress ?? 0, 0), 1))
        let motion: Value = .record(LoomRecord([
            "duration": .double(animated ? 0.3 : 0),
            "curve": .string("easeOut"),
        ]))
        let value: Value = .record(LoomRecord([
            "kind": .string("setup"),
            "key": .int(key),
            "title": .string(title),
            "text": .string(text),
            "lines": .int(Int(lines)),
            "titleColor": .string(color(colors.text)),
            "textColor": .string(color(colors.grayText)),
            "titleY": .double(Double(titleY)),
            "textY": .double(Double(textY)),
            "textW": .double(Double(width)),
            "progress": .bool(progress != nil),
            "track": .string(color(colors.grayText.withAlphaComponent(0.2))),
            "trackY": .double(Double(trackY)),
            "fillW": .double(Double(max(3, width * fraction))),
            "motion": motion,
            "action": .string(actionTitle),
            "actionColor": .string(color(colors.underSelectedColor)),
            "actionX": .double(Double(round((buttonWidth - actionSize.width) / 2))),
            "actionY": .double(Double(floor((buttonHeight - actionSize.height) / 2))),
            "accent": .string(color(colors.accent)),
            "accentPressed": .string(color(colors.accent.withAlphaComponent(0.8))),
            "bw": .double(Double(buttonWidth)),
            "bx": .double(Double(bx)),
            "by": .double(Double(by)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        return ChatInputStateLoomRecord(value: value, interactive: true)
    }
}

final class ChatInputPanelGroup: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}

final class ChatInputStateProvider {
    enum Content {
        case block(String)
        case action(text: String, action: (ChatInteraction) -> Void, isBot: Bool, right: ChatState.AdditionAction?, left: ChatState.AdditionAction?, accent: Bool)
        case news(ChatState.NewsChannelData, right: ChatState.AdditionAction?, left: ChatState.AdditionAction?)
        case frozen((ChatInteraction) -> Void)
        case setup(ChatCustomSetupPanel)
        case restricted(String)

        var kind: String {
            switch self {
            case .block: return "block"
            case .action: return "action"
            case .news: return "news"
            case .frozen: return "frozen"
            case .setup: return "setup"
            case .restricted: return "restricted"
            }
        }

        static func make(_ state: ChatState) -> Content? {
            switch state {
            case let .block(text):
                return text.isEmpty ? nil : .block(text)
            case let .action(text, action, right, left, accent):
                return .action(text: text, action: action, isBot: false, right: right, left: left, accent: accent)
            case let .newsChannel(data, right, left):
                return .news(data, right: right, left: left)
            case let .botStart(text, action):
                return .action(text: text, action: action, isBot: true, right: nil, left: nil, accent: false)
            case let .frozen(action):
                return .frozen(action)
            case let .setup(panel):
                return .setup(panel)
            case let .restricted(text):
                return .restricted(text)
            case .normal, .editing, .selecting, .recording:
                return nil
            }
        }
    }

    private final class Images: LoomImageSource {
        var icons: [String: CGImage] = [:]
        var extra: LoomImageSource?

        func handles(_ name: String) -> Bool {
            icons[name] != nil || extra?.handles(name) == true
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if let icon = icons[name] {
                update(icon, false)
                return nil
            }
            return extra?.loadImage(name, size: size, scale: scale, update: update)
        }
    }

    private final class Panel {
        let kind: String
        let screen: ChatInputPartScreen
        let images: Images
        let left = ChatInputPanelAnchor(frame: .zero)
        let right = ChatInputPanelAnchor(frame: .zero)
        var last: Value = .null

        init(kind: String, screen: ChatInputPartScreen, images: Images) {
            self.kind = kind
            self.screen = screen
            self.images = images
        }
    }

    private struct Chrome {
        var container: NSRect = .zero
        var left: NSRect?
        var right: NSRect?
        var bot = false
    }

    private(set) weak var chatInteraction: ChatInteraction?
    private let context: any AccountContextProtocol
    private let role: String
    private weak var document: ChatInputDocumentHost?
    let group = ChatInputPanelGroup(frame: .zero)
    private var panel: Panel?
    private(set) var content: Content?
    private var chatTheme: TelegramPresentationTheme?
    private var size: NSSize = .zero
    private var chrome = Chrome()
    private var morphGlassHidden = false
    private var titleKey = 0
    private var copyKey = 0
    private var progressAnimates = false
    private var pendingMotion: Value?
    private(set) var newsActions: ChatInputNewsChannelActions?
    private var newsModel: ChatInputNewsLoomModel?
    private var newsAppliedMode: ChatInputNewsChannelActions.Mode?
    private var newsAppliedPalette: ColorPalette?

    var view: NSView { group }
    var screen: ChatInputPartScreen? { panel?.screen }

    private var theme: TelegramPresentationTheme {
        chatTheme ?? TelegramTheme.theme
    }

    private var scale: CGFloat {
        group.window?.backingScaleFactor ?? document?.view.window?.backingScaleFactor ?? System.backingScale
    }

    private var isShown: Bool {
        group.window != nil || (panel?.screen.isAttached == true && document?.view.window != nil)
    }

    init(chatInteraction: ChatInteraction, role: String = "state") {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.interactionContext
        self.role = role
    }

    func attach(to document: ChatInputDocumentHost) {
        self.document = document
        if let panel, !panel.screen.isAttached {
            panel.screen.view.removeFromSuperview()
            panel.screen.attach(to: document, role: role, frame: NSRect(origin: .zero, size: size))
        }
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        if case .news = content, newsAppliedPalette != self.theme.colors {
            newsAppliedMode = nil
            applyNews(animated: false)
            return
        }
        push(animated: false)
    }

    func update(_ state: ChatState, animated: Bool) {
        update(Content.make(state), animated: animated)
    }

    func update(_ next: Content?, animated: Bool) {
        let previous = content
        guard let next else {
            content = nil
            removePanel(animated: false)
            newsActions = nil
            newsModel = nil
            newsAppliedMode = nil
            return
        }
        var reuse = false
        switch (previous, next) {
        case (.setup?, .setup):
            reuse = true
        case let (.action(_, _, wasBot, wasRight, wasLeft, wasAccent)?, .action(_, _, isBot, right, left, accent)):
            reuse = animated && !wasBot && !wasAccent && !isBot && !accent && wasRight?.icon == right?.icon && wasLeft?.icon == left?.icon
        case (.news?, .news):
            reuse = true
        default:
            reuse = false
        }
        content = next
        if !reuse {
            removePanel(animated: animated)
            titleKey = 0
            copyKey = 0
            if case .news = next {} else {
                newsActions = nil
                newsModel = nil
                newsAppliedMode = nil
            }
        }
        let created = makePanelIfNeeded(kind: next.kind == "news" ? "news" : "state", animated: animated && previous == nil)
        switch next {
        case let .action(text, _, _, _, _, _):
            if reuse, case let .action(previousText, _, _, _, _, _)? = previous, previousText != text {
                titleKey &+= 1
                pendingMotion = .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeInOut")]))
                push(animated: true)
            } else {
                push(animated: false)
            }
        case let .setup(setup):
            if reuse, case let .setup(previousSetup)? = previous {
                let titleChanged = animated && previousSetup.title != setup.title
                if titleChanged {
                    copyKey &+= 1
                }
                progressAnimates = animated && previousSetup.progress != nil
                push(animated: titleChanged || progressAnimates)
                progressAnimates = false
            } else {
                push(animated: false)
            }
        case let .news(data, _, _):
            let actions = newsActions ?? ChatInputNewsChannelActions()
            if newsActions == nil {
                newsActions = actions
                actions.onChange = { [weak self] in
                    guard let self else { return }
                    self.applyNews(animated: self.isShown)
                }
            }
            if newsModel == nil {
                let model = ChatInputNewsLoomModel()
                model.onExpire = { [weak self] in
                    self?.push(animated: false)
                }
                newsModel = model
                panel?.images.extra = model.images
            }
            if let chatInteraction {
                actions.bind(data: data, chatInteraction: chatInteraction)
            }
            applyNews(animated: animated && !created)
            push(animated: animated)
        default:
            push(animated: false)
        }
        if created, animated, document == nil, let layer = panel?.screen.view.layer {
            layer.animateAlpha(from: 0, to: 1, duration: 0.2)
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        if document != nil, panel == nil { return }
        if group.frame.size != size, group.superview == nil {
            group.frame = NSRect(origin: group.frame.origin, size: size)
        }
        for view in group.subviews {
            view.frame = NSRect(origin: .zero, size: size)
        }
        if let screen = panel?.screen, screen.isAttached, screen.roleFrame != NSRect(origin: .zero, size: size) {
            screen.roleFrame = NSRect(origin: .zero, size: size)
        }
        if case .news = content {
            layoutNews(transition: transition)
        }
        push(animated: transition.isAnimated)
    }

    @discardableResult
    private func makePanelIfNeeded(kind: String, animated: Bool) -> Bool {
        if let panel, panel.kind == kind { return false }
        removePanel(animated: false)
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return false }
        let images = Images()
        images.extra = kind == "news" ? newsModel?.images : nil
        let frame = NSRect(origin: .zero, size: size)
        weak var owner: ChatInputStateProvider?
        weak var made: Panel?
        let libraries = ChatInputStateLoomLibrary.provider {
            guard let owner, let made, owner.panel === made else { return nil }
            return owner
        }
        guard let screen = ChatInputPartScreen(.bundled(id: kind == "news" ? "chat.input.news" : "chat.input.state", bundle: .module), environment: environment, account: nil, frame: frame, libraries: libraries, images: images) else { return false }
        let panel = Panel(kind: kind, screen: screen, images: images)
        screen.role = role
        screen.view.wantsLayer = true
        screen.view.frame = frame
        owner = self
        made = panel
        self.panel = panel
        if let document {
            screen.attach(to: document, role: role, frame: frame, animated: animated)
        } else {
            group.addSubview(screen.view)
        }
        return true
    }

    private func removePanel(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        panel.left.removeFromSuperview()
        panel.right.removeFromSuperview()
        if panel.screen.isAttached {
            panel.screen.detach(fade: animated ? 0.2 : 0)
        } else {
            performSubviewRemoval(panel.screen.view, animated: animated)
        }
    }

    func addition(_ side: String?, right: ChatState.AdditionAction?, left: ChatState.AdditionAction?, chatInteraction: ChatInteraction) {
        guard let panel else { return }
        if side == "left", let data = left, let frame = chrome.left {
            ChatInputPanelAnchors.attach(panel.left, to: panel.screen, frame: frame)
            data.action(chatInteraction, panel.left)
        } else if side == "right", let data = right, let frame = chrome.right {
            ChatInputPanelAnchors.attach(panel.right, to: panel.screen, frame: frame)
            data.action(chatInteraction, panel.right)
        }
    }

    private var contentHeight: CGFloat {
        max(0, size.height - ChatInputView.inputBottomInset)
    }

    private var baseContainer: NSRect {
        let edge: CGFloat = 12
        return NSMakeRect(edge, 0, max(0, size.width - edge * 2), contentHeight)
    }

    private func additionFrames(right: ChatState.AdditionAction?, left: ChatState.AdditionAction?) -> (left: NSRect?, right: NSRect?) {
        let edge = ChatInputView.inputSideInset
        return (left.map { _ in NSMakeRect(edge, 0, 40, 40) }, right.map { _ in NSMakeRect(size.width - edge - 40, 0, 40, 40) })
    }

    private func additionRecords(right: ChatState.AdditionAction?, left: ChatState.AdditionAction?, images: Images) -> [Value] {
        var records: [Value] = []
        var names: [String: CGImage] = [:]
        let frames = additionFrames(right: right, left: left)
        for (side, data, frame) in [("left", left, frames.left), ("right", right, frames.right)] {
            guard let data, let frame else { continue }
            let image = data.icon.resolve(theme)
            let name = "chatInputStateChrome:\(side):\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
            names[name] = image
            let icon = image.systemSize
            records.append(.record(LoomRecord([
                "id": .string("\(side).\(data.icon)"),
                "side": .string(side),
                "icon": .string(name),
                "iconW": .double(Double(icon.width)),
                "iconH": .double(Double(icon.height)),
                "iconX": .double(Double((40 - icon.width) / 2)),
                "iconY": .double(Double((40 - icon.height) / 2)),
                "x": .double(Double(frame.minX)),
                "y": .double(Double(frame.minY)),
                "label": .string(data.icon.accessibilityLabel),
            ])))
        }
        images.icons = names
        return records
    }

    private func chromeRecord(container: NSRect, tint: NSColor?, interactive: Bool, press: Bool, menu: Bool, label: String, role: String, tooltip: String, additions: [Value], motion: Value) -> Value {
        .record(LoomRecord([
            "pw": .double(Double(size.width)),
            "ph": .double(Double(size.height)),
            "x": .double(Double(container.minX)),
            "y": .double(Double(container.minY)),
            "w": .double(Double(container.width)),
            "h": .double(Double(container.height)),
            "tint": tint.map(ChatInputRootGlassLoomHost.tintValue) ?? .null,
            "appearance": .string(ChatInputRootGlassLoomHost.appearance(theme)),
            "hidden": .bool(morphGlassHidden),
            "motion": motion,
            "interactive": .bool(interactive),
            "press": .bool(press),
            "menu": .bool(menu),
            "label": .string(label),
            "role": .string(role),
            "tooltip": .string(tooltip),
            "additions": .list(additions),
        ]))
    }

    private static func merged(_ record: Value, chrome: Value) -> Value {
        guard case let .record(base) = record else { return record }
        var fields: [String: Value] = [:]
        for key in base.keys {
            fields[key] = base[key] ?? .null
        }
        fields["chrome"] = chrome
        return .record(LoomRecord(fields))
    }

    private func push(animated: Bool) {
        guard let panel, let content, size.width > 0, size.height > 0 else { return }
        let motion = pendingMotion ?? .record(LoomRecord(["duration": .double(0)]))
        pendingMotion = nil
        let background = theme.colors.background.withAlphaComponent(0.4)
        let record: Value
        let chromeValue: Value
        var next = Chrome()
        switch content {
        case let .block(text):
            let container = baseContainer
            next.container = container
            record = ChatInputStateLoomContent.block(text: text, theme: theme, maxWidth: size.width - 80, size: container.size).value
            chromeValue = chromeRecord(container: container, tint: background, interactive: false, press: false, menu: false, label: "", role: "none", tooltip: "", additions: [], motion: motion)
        case let .restricted(text):
            let container = baseContainer
            next.container = container
            record = ChatInputStateLoomContent.restricted(text: text, theme: theme, maxWidth: size.width - 80, size: container.size).value
            chromeValue = chromeRecord(container: container, tint: theme.colors == TelegramTheme.theme.colors ? nil : background, interactive: false, press: false, menu: false, label: "", role: "none", tooltip: "", additions: [], motion: motion)
        case .frozen:
            let container = baseContainer
            next.container = container
            record = ChatInputStateLoomContent.frozen(title: L.freezeAccount.title, details: L.freezeAccount.clickDetails, theme: theme, maxWidth: container.width - 40, size: container.size).value
            chromeValue = chromeRecord(container: container, tint: background, interactive: false, press: false, menu: false, label: "", role: "none", tooltip: "", additions: [], motion: motion)
        case let .setup(setup):
            let container = baseContainer
            next.container = container
            record = ChatInputStateLoomContent.setup(title: setup.title, text: setup.text, progress: setup.progress, actionTitle: setup.actionTitle, key: copyKey, animated: progressAnimates, theme: theme, size: container.size, verticalInset: ChatInputSetupView.verticalInset).value
            let tooltip = setup.text.isEmpty ? setup.title : setup.title + "\n" + setup.text
            chromeValue = chromeRecord(container: container, tint: background, interactive: false, press: false, menu: false, label: "", role: "none", tooltip: tooltip, additions: [], motion: motion)
        case let .action(text, _, isBot, right, left, accent):
            let titleSize = ChatInputStateLoomContent.singleLine(text, font: isBot || accent ? .medium(.title) : .normal(.title))
            let container: NSRect
            if isBot {
                let botInset: CGFloat = 10
                container = NSMakeRect(botInset, 0, size.width - botInset * 2, contentHeight)
            } else {
                let containerWidth = titleSize.width + 80 + (accent ? 80 : 0)
                container = NSMakeRect((size.width - containerWidth) / 2, 0, containerWidth, contentHeight)
            }
            next.container = container
            next.bot = isBot
            let frames = additionFrames(right: right, left: left)
            next.left = frames.left
            next.right = frames.right
            let mode = isBot ? "bot" : accent ? "accent" : "plain"
            record = ChatInputStateLoomContent.action(mode: mode, title: text, key: titleKey, theme: theme, titleSize: titleSize, container: NSRect(origin: .zero, size: container.size), width: container.width).value
            chromeValue = chromeRecord(container: container, tint: isBot ? theme.colors.accent : background, interactive: true, press: true, menu: false, label: "", role: "none", tooltip: "", additions: additionRecords(right: right, left: left, images: panel.images), motion: motion)
        case let .news(_, right, left):
            guard let model = newsModel, let value = model.record() else { return }
            let frames = additionFrames(right: right, left: left)
            next.container = chrome.container
            next.left = frames.left
            next.right = frames.right
            record = value
            let mode = newsActions?.mode ?? .add
            let look = ChatInputNewsChannelActions.appearance(mode, theme: theme)
            chromeValue = chromeRecord(container: chrome.container, tint: background, interactive: true, press: true, menu: mode != .add, label: look.text, role: "button", tooltip: "", additions: additionRecords(right: right, left: left, images: panel.images), motion: newsMotion)
        }
        chrome = next
        let value = Self.merged(record, chrome: chromeValue)
        guard value != panel.last else { return }
        panel.last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = panel.screen.handle("update", [value])
        CATransaction.commit()
    }

    private var newsMotion: Value = .record(LoomRecord(["duration": .double(0)]))

    private func applyNews(animated: Bool) {
        guard let actions = newsActions, actions.data != nil, let model = newsModel else { return }
        let mode = actions.mode
        let previousMode = newsAppliedMode
        guard previousMode != mode else { return }
        newsAppliedMode = mode
        newsAppliedPalette = theme.colors
        let animated = animated && previousMode != nil
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: ChatInputNewsLoomModel.transitionDuration, curve: .spring) : .immediate
        let previousWidth = chrome.container.width
        let look = ChatInputNewsChannelActions.appearance(mode, theme: theme)
        let glareFrom: CGFloat? = previousMode == .add || mode == .add ? previousWidth : nil
        model.apply(text: look.text, font: look.font, color: look.textColor, icon: look.icon, iconSize: look.iconSize, chevron: look.chevron, accent: mode == .add, accentColor: theme.colors.accent, animated: animated, glareFrom: glareFrom)
        layoutNews(transition: transition)
        push(animated: animated)
    }

    private func layoutNews(transition: ContainedViewLayoutTransition) {
        guard let model = newsModel, model.applied, let actions = newsActions, size.width > 0 else { return }
        let scale = self.scale
        let titleSize = model.titleSize
        let contentWidth = model.iconWidth + titleSize.width + model.chevronWidth
        let container = ChatInputNewsChannelActions.containerFrame(size: size, contentWidth: contentWidth, mode: actions.mode, scale: scale)
        let contentFrame = NSMakeRect(floorToScreenPixels(scale, (container.width - contentWidth) / 2), 0, contentWidth, container.height)
        let titleFrame = NSMakeRect(model.iconWidth, floorToScreenPixels(scale, (contentFrame.height - titleSize.height) / 2), titleSize.width, titleSize.height)
        model.layout(size: size, container: container, content: contentFrame, title: titleFrame, transition: transition, scale: scale)
        chrome.container = container
        newsMotion = ChatInputButtonsLoomMotion.record(transition)
    }

    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard content != nil, !chrome.bot else { return nil }
        let text = chrome.container
        return ChatInputGlassSlots(attach: chrome.left ?? text, text: text, voice: chrome.right ?? text)
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        guard morphGlassHidden != hidden else { return }
        morphGlassHidden = hidden
        push(animated: false)
    }
}
