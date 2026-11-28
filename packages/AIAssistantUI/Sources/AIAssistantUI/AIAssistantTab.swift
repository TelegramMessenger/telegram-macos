import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import InputDataUI
import LocalAnimations

public final class AIAssistantTabBadgeNode: Node {
    private let disposable = MetaDisposable()
    private var textLayout: (TextNodeLayout, TextNode)?
    public private(set) var count: Int = 0

    public init(count: Signal<Int, NoError>) {
        super.init(View())
        disposable.set((count |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.apply(value)
        }))
    }

    deinit {
        disposable.dispose()
    }

    private func apply(_ value: Int) {
        count = value
        if value > 0 {
            let string = NSAttributedString.initialize(string: value > 99 ? "99+" : "\(value)", color: .white, font: .bold(.small))
            let layout = TextNode.layoutText(maybeNode: nil, string, nil, 1, .middle, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
            textLayout = layout
            size = NSMakeSize(max(layout.0.size.width + 8, layout.0.size.height + 7), layout.0.size.height + 7)
        } else {
            textLayout = nil
            size = .zero
        }
        if let superview = view?.superview as? View {
            superview.customHandler.layout = { [weak self] view in
                guard let self else {
                    return
                }
                let center = view.focus(self.size)
                let x = min(view.frame.width - self.size.width - 4, floorToScreenPixels(System.backingScale, center.midX))
                self.frame = NSMakeRect(x, 4, self.size.width, self.size.height)
            }
        }
        setNeedDisplay()
        view?.superview?.needsLayout = true
    }

    public override func draw(_ layer: CALayer, in ctx: CGContext) {
        guard let view, let textLayout else {
            return
        }
        ctx.setFillColor(theme.colors.redUI.cgColor)
        ctx.round(size, size.height / 2)
        ctx.fill(layer.bounds)
        textLayout.1.draw(view.focus(textLayout.0.size), in: ctx, backingScaleFactor: view.backingScaleFactor, backgroundColor: view.backgroundColor)
    }
}

final class AIAssistantTabFooter: View {
    static let height: CGFloat = 48

    static var visibleHeight: CGFloat {
        return hidden ? 0 : height
    }

    static var hidden: Bool {
        return AIFloatingAssistant.isShown || !AIFloatingAssistant.isAvailable
    }

    private let titleView = TextView()
    private let borderView = View()
    let toggle = SwitchView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        toggle.setFrameSize(SwitchView.preferredSize)
        toggle.setAccessibilityLabel(strings().aiAssistantTabFloatingAssistant)
        toggle.stateChanged = { [weak self] in
            guard let self else {
                return
            }
            AIFloatingAssistant.isShown = self.toggle.isOn
        }
        addSubview(borderView)
        addSubview(titleView)
        addSubview(toggle)
        sync(animated: false)
        updateLocalizationAndTheme(theme: theme)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func sync(animated: Bool) {
        if toggle.isOn != AIFloatingAssistant.isShown {
            toggle.setIsOn(AIFloatingAssistant.isShown, animated: animated)
        }
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        backgroundColor = .clear
        borderView.backgroundColor = theme.colors.border
        let layout = TextViewLayout(.initialize(string: strings().aiAssistantTabFloatingAssistant, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1, truncationType: .end)
        layout.measure(width: max(frame.width, 300) - 40 - SwitchView.preferredSize.width - 12)
        titleView.update(layout)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        borderView.frame = NSMakeRect(0, 0, frame.width, .borderSize)
        titleView.setFrameOrigin(NSMakePoint(20, floorToScreenPixels(backingScaleFactor, (frame.height - titleView.frame.height) / 2)))
        toggle.setFrameOrigin(NSMakePoint(frame.width - 20 - toggle.frame.width, floorToScreenPixels(backingScaleFactor, (frame.height - toggle.frame.height) / 2)))
    }
}

final class AIAssistantTabView: View {
    static let statusHeight: CGFloat = 50
    static let headerHeight: CGFloat = 90

    private let titleView = TextView()
    let compose = ImageButton()
    let searchView = SearchView(frame: NSMakeRect(10, 0, 0, 0))
    private let borderView = View()
    let contentView = View()
    let footer = AIAssistantTabFooter(frame: .zero)
    private var visibilityObserver: NSObjectProtocol?
    var bottomInset: CGFloat = 0 {
        didSet {
            if bottomInset != oldValue {
                needsLayout = true
            }
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        compose.autohighlight = false
        compose.animates = false
        compose.scaleOnClick = true
        compose.layer?.cornerRadius = .cornerRadius
        searchView.externalScroll = { [weak self] event in
            self?.contentView.subviews.first?.scrollWheel(with: event)
        }
        addSubview(contentView)
        addSubview(titleView)
        addSubview(compose)
        addSubview(searchView)
        addSubview(borderView)
        addSubview(footer)
        footer.isHidden = AIAssistantTabFooter.hidden
        visibilityObserver = NotificationCenter.default.addObserver(forName: AIFloatingAssistant.visibilityChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateFooter(animated: true)
        }
        updateLocalizationAndTheme(theme: theme)
    }

    deinit {
        if let visibilityObserver {
            NotificationCenter.default.removeObserver(visibilityObserver)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateFooter(animated: Bool) {
        let hidden = AIAssistantTabFooter.hidden
        footer.sync(animated: animated && !hidden)
        guard footer.isHidden != hidden else {
            return
        }
        if animated, window != nil {
            footer.isHidden = false
            footer.layer?.animateAlpha(from: hidden ? 1 : 0, to: hidden ? 0 : 1, duration: 0.2, removeOnCompletion: false, completion: { [weak self] completed in
                guard let self, completed else {
                    return
                }
                self.footer.isHidden = AIAssistantTabFooter.hidden
                self.footer.layer?.removeAllAnimations()
            })
        } else {
            footer.isHidden = hidden
        }
        needsLayout = true
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        backgroundColor = .clear
        borderView.backgroundColor = theme.colors.border
        compose.set(image: theme.icons.composeNewChat, for: .Normal)
        compose.set(image: theme.icons.composeNewChat, for: .Hover)
        searchView.searchTheme = .init(theme.colors.background, theme.search.searchImage, theme.search.clearImage, theme.search.placeholder, theme.search.textColor, theme.search.placeholderColor)
        searchView.layer?.borderWidth = 1
        searchView.layer?.borderColor = theme.colors.border.withAlphaComponent(0.75).cgColor
        let layout = TextViewLayout(.initialize(string: strings().aiAssistantTabTitle, color: theme.colors.text, font: .medium(.title)), maximumNumberOfLines: 1)
        layout.measure(width: max(frame.width, 300) - 120)
        titleView.update(layout)
        needsLayout = true
    }

    func setSearchFocused(_ focused: Bool) {
        borderView.change(opacity: focused ? 0 : 1, animated: true)
    }

    override func layout() {
        super.layout()
        let size = frame.size
        let header = AIAssistantTabView.headerHeight
        let status = AIAssistantTabView.statusHeight
        titleView.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (size.width - titleView.frame.width) / 2), floorToScreenPixels(backingScaleFactor, (status - titleView.frame.height) / 2) - 2))
        compose.frame = NSMakeRect(size.width - 14 - 30, floorToScreenPixels(backingScaleFactor, (status - 30) / 2), 30, 30)
        let searchRect = NSMakeRect(10, status, size.width - 20, 30)
        searchView.frame = searchRect
        searchView.updateLayout(size: searchRect.size, transition: .immediate)
        borderView.frame = NSMakeRect(0, header - .borderSize, size.width, .borderSize)
        let footerHeight = AIAssistantTabFooter.height
        footer.frame = NSMakeRect(0, max(header, size.height - bottomInset - footerHeight), size.width, footerHeight)
        let contentBottom = AIAssistantTabFooter.hidden ? size.height - bottomInset : footer.frame.minY
        contentView.frame = NSMakeRect(0, header, size.width, max(0, contentBottom - header))
        for subview in contentView.subviews {
            subview.frame = contentView.bounds
        }
    }
}

final class AIAssistantTabController: GenericViewController<AIAssistantTabView> {
    private let chats: AIAssistantChats
    private let actions = AIAssistantSidebarTabActions()
    private lazy var content: InputDataController = AIAssistantSidebarController(context: chats.context, chats: chats, tab: actions, close: {})

    init(chats: AIAssistantChats) {
        self.chats = chats
        super.init(frame: NSMakeRect(0, 0, 380, 600))
        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()
    }

    override var containerCornerRadius: CGFloat {
        return 0
    }

    override var wantsContainerGlass: Bool {
        return false
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        if isLoaded() {
            genericView.bottomInset = insets.bottom
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        content._frameRect = genericView.contentView.bounds
        genericView.contentView.addSubview(content.view)
        genericView.needsLayout = true
        updateContainerContentInsets(containerContentInsets, transition: .immediate)
        let actions = self.actions
        genericView.searchView.searchInteractions = SearchInteractions({ [weak self] state, _ in
            self?.genericView.setSearchFocused(state.state == .Focus)
        }, { state in
            actions.updateSearch(state)
        })
        genericView.compose.setAccessibilityLabel(strings().aiAssistantTabNewChat)
        genericView.compose.contextMenu = { [weak self] in
            let menu = ContextMenu()
            menu.addItem(ContextMenuItem(strings().aiAssistantTabNewChat, handler: {
                actions.newChat()
            }, itemImage: MenuAnimation.menu_edit.value))
            menu.addItem(ContextMenuItem(AIAssistantChats.newTemporaryChatTitle, handler: {
                actions.newTemporaryChat()
            }, itemImage: MenuAnimation.menu_secret_chat.value))
            menu.addItem(ContextMenuItem(strings().aiAssistantTabNewProject, handler: {
                actions.newProject()
            }, itemImage: MenuAnimation.menu_folder_add.value))
            if AIAssistantChats.groupsSupported {
                menu.addItem(ContextMenuItem(strings().aiAssistantTabNewGroup, handler: {
                    actions.newGroup()
                }, itemImage: MenuAnimation.menu_create_group.value))
            }
            menu.addItem(ContextMenuItem(strings().aiAssistantTabShortcuts, handler: { [weak self] in
                actions.openShortcuts(self?.genericView.compose)
            }, itemImage: MenuAnimation.menu_folder_flash.value))
            return menu
        }
        readyOnce()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chats.tabShown = true
        genericView.updateFooter(animated: false)
        content.viewWillAppear(animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        content.viewDidAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        chats.tabShown = false
        content.viewWillDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        content.viewDidDisappear(animated)
    }

    override func escapeKeyAction() -> KeyHandlerResult {
        if genericView.searchView.state == .Focus {
            genericView.searchView.cancel(true)
            return .invoked
        }
        return super.escapeKeyAction()
    }
}

extension AIAssistantChats {
    public static var tabFooterHeight: CGFloat {
        return AIAssistantTabFooter.visibleHeight
    }

    public func makeTabController() -> ViewController {
        pruneEmptyChats()
        return AIAssistantTabController(chats: self)
    }

    public static func tabIcons(size: NSSize) -> (normal: CGImage, selected: CGImage)? {
        guard #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: floor(size.height * 0.62), weight: .medium)) else {
            return nil
        }
        func render(_ color: NSColor) -> CGImage? {
            let glyph = symbol.precomposed(color, flipVertical: true)
            return generateImage(size, rotatedContext: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                let glyphSize = NSMakeSize(glyph.backingSize.width, glyph.backingSize.height)
                ctx.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
            })
        }
        guard let normal = render(theme.colors.text), let selected = render(theme.colors.accentIcon) else {
            return nil
        }
        return (normal, selected)
    }
}
