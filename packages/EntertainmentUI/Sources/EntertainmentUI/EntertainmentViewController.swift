import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore

import Postbox
import InAppSettings
import Localization
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import ChatModeTypes
import InlineStickerLayer
import PremiumStatusUI
import InputDataUI
import AppAnalytics
import LoomCore
import LoomUI

public enum EntertainmentStickerDrag {
    case moved(NSPoint)
    case ended(NSPoint)
}

public enum EntertainmentDragItem {
    case file(TelegramMediaFile)
    case emoji(String)
}

public final class EntertainmentInteractions {
    
    public var current:EntertainmentState = .emoji
    
    public var sendEmoji:(String, CGRect?) ->Void = { _,_ in }
    public var sendAnimatedEmoji:(StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) ->Void = { _, _, _, _, _ in}
    public var sendLargeReaction:((StickerPackItem, NSRect?) ->Void)?
    public var sendSticker:(TelegramMediaFile, Bool, Bool, ItemCollectionId?) ->Void = { _, _, _, _ in}
    public var sendGIF:(TelegramMediaFile, Bool, Bool) ->Void = { _, _, _ in}
    public var dragItem: ((EntertainmentDragItem, CGImage?, EntertainmentStickerDrag) -> Void)?
    
    public var close:()->Void = {}

    public var showStickerPremium:(TelegramMediaFile, NSView)->Void = { _, _ in }
    
    public let peerId:PeerId
    
    public init(_ defaultState: EntertainmentState, peerId:PeerId) {
        current = defaultState
        self.peerId = peerId
    }
}

public final class EntertainmentView : View {
    fileprivate static let tabsAreaHeight: CGFloat = 56

    private var panel: NSView?
    var didChangeTabsEdge: ((Bool) -> Void)?
    var didChangeGlassBackground: ((Bool) -> Void)?

    var showsTabsEdge: Bool = true {
        didSet {
            if oldValue != showsTabsEdge {
                didChangeTabsEdge?(showsTabsEdge)
            }
        }
    }

    var showsGlassBackground: Bool = true {
        didSet {
            if oldValue != showsGlassBackground {
                didChangeGlassBackground?(showsGlassBackground)
            }
        }
    }
    
    func set(panel view: NSView) {
        panel?.removeFromSuperview()
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        panel = view
    }
    
    public override func layout() {
        super.layout()
        self.panel?.frame = bounds
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
}

public enum EntertainmentViewControllerMode {
    case common
    case selectAvatar
    case stories
    case intro
}

public class EntertainmentViewController<Context: AccountContextProtocol>: TelegramGenericViewController<EntertainmentView, Context> {
    public override var defaultBarTitle: String {
        return localizedString("Telegram.EntertainmentViewController")
    }
    private let languageDisposable:MetaDisposable = MetaDisposable()

    public private(set) weak var chatInteraction: (any ChatInteractionProtocol)?
    public private(set) var interactions:EntertainmentInteractions?
    
    private struct PanelSection {
        let state: EntertainmentState
        let controller: LoomScreenController
    }

    private let sections: [PanelSection]
    private let lifecycle: EntertainmentSectionsLifecycle
    private var pageControls: [Int: EntertainmentHostedPageControl] = [:]
    private var pendingIndex: Int?
    private let pendingDisposable = MetaDisposable()
    private var pagerWheelRejected = false

    private let preparationDisposable = MetaDisposable()
    private let tabsState = ValuePromise<Value>(ignoreRepeated: true)
    private let shellState = ValuePromise<Value>(ignoreRepeated: true)
    private let premiumState = ValuePromise<Value>(ignoreRepeated: true)
    private lazy var premiumPreview = StickerPremiumPreview(account: context.account)
    private var premiumShown = false
    private var panelScreen: LoomScreenController?
    private var glassSettingObserver: NSObjectProtocol?
    private var tabsTheme: PresentationTheme?
    public typealias Mode = EntertainmentViewControllerMode
    
    private let mode: Mode
    private let emoji: LoomScreenController?
    private let emojiPanel = EmojiesPanel()
    private let stickers: LoomScreenController?
    private let stickersChat = StickersPanelChat()
    private let gifs: LoomScreenController?
    private let gifChat = GifPanelChat()
    
    private var selectedController: LoomScreenController {
        return sections[lifecycle.selectedIndex].controller
    }

    private var stickersSelected: Bool {
        guard let stickers else { return false }
        return selectedController === stickers
    }

    private var gifsSelected: Bool {
        guard let gifs else { return false }
        return selectedController === gifs
    }
    
    private var emojiSelected: Bool {
        guard let emoji else { return false }
        return selectedController === emoji
    }
    
    public func prepareForPresentation() {
        guard !self.isLoaded() else {
            self.prepareReleasedData(of: self.selectedController)
            self.warmShellMaterial()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isLoaded() else {
                return
            }
            self.loadViewIfNeeded(NSMakeRect(0, 0, 350, min(max(self.context.window.frame.height - 250, 300), 550)))
            self.warmShellMaterial()
            self.preparationDisposable.set((self.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in
                guard let self, self.view.window == nil, self.popover == nil else {
                    return
                }
                self.viewWillDisappear(false)
                self.viewDidDisappear(false)
            }))
        }
    }

    private func prepareReleasedData(of controller: ViewController) {
        if let emoji, controller === emoji {
            emoji.handle("prepare")
        } else if let stickers, controller === stickers {
            stickers.handle("prepare")
        } else if let gifs, controller === gifs {
            gifs.handle("prepare")
        }
    }

    private func prepareHiddenSections() {
        let selected = self.selectedController
        for section in self.sections where section.controller !== selected {
            self.prepareReleasedData(of: section.controller)
        }
    }

    public func update(with chatInteraction: any ChatInteractionProtocol) -> Void {
        self.chatInteraction = chatInteraction
        
        let context = self.context
        
        let state: EntertainmentState
        if mode == .selectAvatar {
            state = .stickers
        } else {
            state = FastSettings.entertainmentState
        }
        
        let interactions = EntertainmentInteractions(state, peerId: chatInteraction.peerId)

        interactions.close = { [weak self] in
            self?.closePopover()
        }
        interactions.sendSticker = { [weak self] file, silent, scheduled, collectionId in
            let cachedData = self?.chatInteraction?.presentationCachedData
            if let peer = self?.chatInteraction?.peer, let text = permissionText(from: peer, for: .banSendStickers, cachedData: cachedData) {
                showModalText(for: context.window, text: text)
            } else {
                let query = self?.stickersSelected == true ? self?.stickers?.currentState["query"]?.asString : self?.emojiQuery
                self?.chatInteraction?.sendFile(file, silent: silent, query: query, scheduled: scheduled, collectionId: collectionId)
            }
            self?.closePopover()
        }
        interactions.sendGIF = { [weak self] file, silent, scheduled in
            let cachedData = self?.chatInteraction?.presentationCachedData
            if let peer = self?.chatInteraction?.peer, let text = permissionText(from: peer, for: .banSendGifs, cachedData: cachedData) {
                showModalText(for: context.window, text: text)
            } else {
                let query = self?.gifsSelected == true ? self?.gifs?.currentState["query"]?.asString : self?.emojiQuery
                self?.chatInteraction?.sendFile(file, silent: silent, query: query, scheduled: scheduled, collectionId: nil)
            }
            self?.closePopover()
        }
        interactions.sendEmoji = { [weak self] emoji, fromRect in
            if self?.mode == .selectAvatar {
                _ = self?.chatInteraction?.sendPlainText(emoji)
                self?.closePopover()
            } else {
                let cachedData = self?.chatInteraction?.presentationCachedData
                if let peer = self?.chatInteraction?.peer, let text = permissionText(from: peer, for: .banSendText, cachedData: cachedData) {
                    showModalText(for: context.window, text: text)
                } else {
                    self?.chatInteraction?.appendAttributedText(.initialize(string: emoji))
                }
            }
        }
        
        interactions.sendAnimatedEmoji = { [weak self] sticker, _, info, _, fromRect in
            if self?.mode == .selectAvatar {
              
            } else {
                let cachedData = self?.chatInteraction?.presentationCachedData
                if let peer = self?.chatInteraction?.peer, let text = permissionText(from: peer, for: .banSendText, cachedData: cachedData) {
                    showModalText(for: context.window, text: text)
                } else {
                    let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? "😀").normalizedEmoji
                    self?.chatInteraction?.appendAttributedText(.makeAnimated(sticker.file._parse(), text: text, info: info?.id))
                }
            }
        }
        
        interactions.showStickerPremium = { [weak self] file, _ in
            guard let self else { return }
            self.previewPremium(file)
        }
        self.interactions = interactions
        
        emojiPanel.update(with: interactions, chatInteraction: chatInteraction)
        stickersChat.update(interactions: interactions, chatInteraction: chatInteraction)
        gifChat.interactions = interactions
        gifChat.chatInteraction = chatInteraction
        gifs?.handle("chatUpdated")
    }
    

    private var presentation: TelegramPresentationTheme? = nil
    private let initialTab: EntertainmentState?
    
    public convenience init(size:NSSize, context:Context, mode: Mode = .common, presentation: TelegramPresentationTheme? = nil) {
        self.init(size: size, context: context, mode: mode, presentation: presentation, initialTab: nil)
    }

    init(size: NSSize, context: Context, mode: Mode, presentation: TelegramPresentationTheme?, initialTab: EntertainmentState?) {
        self.mode = mode
        self.presentation = presentation
        self.initialTab = initialTab
        if mode == .common || mode == .stories {
            self.emoji = EmojiesController(context, mode: mode == .stories ? .stories : .emoji, panel: emojiPanel, presentation: presentation, glass: true, bottomInset: EntertainmentView.tabsAreaHeight, defersFullSetUntilShown: true)
            self.emoji?.analyticsScreen = .chatInputEmoji
        } else {
            self.emoji = nil
        }
        self.stickers = StickersPanelController(context, mode: mode, chat: stickersChat, bottomInset: EntertainmentView.tabsAreaHeight)
        self.gifs = GifKeyboardController(context, mode: mode, chat: gifChat, bottomInset: EntertainmentView.tabsAreaHeight)

        
        
        var built: [PanelSection] = []
        if let emoji {
            built.append(PanelSection(state: .emoji, controller: emoji))
        }
        if let stickers {
            built.append(PanelSection(state: .stickers, controller: stickers))
        }
        if let gifs {
            built.append(PanelSection(state: .gifs, controller: gifs))
        }

        let index: Int
        if mode == .selectAvatar {
            index = 0
        } else {
            index = max(0, min(Int((initialTab ?? FastSettings.entertainmentState).rawValue), built.count - 1))
        }
        self.sections = built
        self.lifecycle = EntertainmentSectionsLifecycle(controllers: built.map { $0.controller }, selected: index)
        super.init(context)
        _frameRect = size.bounds
        bar = .init(height: 0)
    }


    public override var popoverBackgroundColor: NSColor {
        return .clear
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.view.background = .clear
        self.applyGlassStyle()
        self.tabsTheme = theme
        self.updateTabsState()
    }

    private func applyGlassStyle() {
        let usesMenuPanel = isLoaded() ? genericView.showsGlassBackground : true
        emoji?.set("menuPanel", .bool(usesMenuPanel))
        stickers?.set("menuPanel", .bool(usesMenuPanel))
        gifs?.set("menuPanel", .bool(usesMenuPanel))
    }
    
    deinit {
        if let glassSettingObserver {
            NotificationCenter.default.removeObserver(glassSettingObserver)
        }
        languageDisposable.dispose()
        preparationDisposable.dispose()
        pendingDisposable.dispose()
    }

    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        emoji?.handle("hostWillAppear")
        stickers?.handle("hostWillAppear")
        gifs?.handle("hostWillAppear")
        lifecycle.willAppear(animated)
        updateLocalizationAndTheme(theme: presentation ?? theme)
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelPendingSelect()
        lifecycle.willDisappear(animated)
        emoji?.handle("hostWillDisappear")
        stickers?.handle("hostWillDisappear")
        gifs?.handle("hostWillDisappear")
        window?.removeAllHandlers(for: self)
    }

    
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        lifecycle.didAppear(animated)
        installPagingHandlers()
        prepareHiddenSections()
    }
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        lifecycle.didDisappear(animated)
        closePremium()
        LoomCaches.relieveAllocatorSoon()
    }
    
    public override func initializer() -> EntertainmentView {
        let rect = NSMakeRect(self._frameRect.minX, self._frameRect.minY, self._frameRect.width, self._frameRect.height - self.bar.height)
        return EntertainmentView(frame: rect)
    }

    private var emojiQuery: String? {
        guard emojiSelected else { return nil }
        return emoji?.currentState["query"]?.asString
    }

    public override func firstResponder() -> NSResponder? {
        if popover == nil {
            return nil
        }
        if gifsSelected {
            return gifs?.firstResponder()
        }
        if stickersSelected {
            return stickers?.firstResponder()
        }
        if emojiSelected {
            return emoji?.firstResponder()
        }
        return nil
    }
    
    public override func becomeFirstResponder() -> Bool? {
        return nil
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        if premiumShown {
            closePremium()
            return .invoked
        }
        if stickersSelected, stickers?.loomView?.handleTaking("key", [.string("escape")]) == true {
            return .invoked
        }
        if emojiSelected, emoji?.loomView?.handleTaking("key", [.string("escape")]) == true {
            return .invoked
        }
        let result = self.selectedController.escapeKeyAction()
        if result == .rejected {
            return super.escapeKeyAction()
        }
        return result
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()

        genericView.didChangeGlassBackground = { [weak self] _ in
            self?.updateShellState()
            self?.applyGlassStyle()
        }

        prepare(selectedController)
        lifecycle.attachSelected()
        pageControl(at: lifecycle.selectedIndex)
        self.installPanel()
        self.applyGlassStyle()

        self.ready.set(selectedController.ready.get())

        languageDisposable.set((combineLatest(appearanceSignal, ready.get() |> filter {$0} |> take(1))).start(next: { [weak self] _ in
            self?.updateLocalizationAndTheme(theme: self?.presentation ?? theme)
        }))
    }

    private var tabs: [EntertainmentState] {
        return sections.map { $0.state }
    }

    private func prepare(_ controller: LoomScreenController) {
        guard !controller.isLoaded() else {
            return
        }
        controller._frameRect = genericView.bounds
        controller.loadViewIfNeeded()
    }

    @discardableResult
    private func pageControl(at index: Int) -> EntertainmentHostedPageControl? {
        if let control = pageControls[index] {
            return control
        }
        guard sections.indices.contains(index) else {
            return nil
        }
        let controller = sections[index].controller
        prepare(controller)
        let control = EntertainmentHostedPageControl(hosting: controller.view)
        pageControls[index] = control
        return control
    }

    private func page(named name: String) -> LoomNativeControl? {
        guard let state = EntertainmentPanelLoomLibrary.state(name), let index = sections.firstIndex(where: { $0.state == state }) else {
            return nil
        }
        return pageControl(at: index)
    }

    public func show(_ state: EntertainmentState) {
        guard let index = sections.firstIndex(where: { $0.state == state }) else {
            return
        }
        select(index)
    }

    private func select(_ index: Int) {
        guard sections.indices.contains(index), index != pendingIndex else {
            return
        }
        cancelPendingSelect()
        guard index != lifecycle.selectedIndex else {
            return
        }
        let controller = sections[index].controller
        prepare(controller)
        pendingIndex = index
        lifecycle.prepareAppearing(index)
        pendingDisposable.set((controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in
            guard let self, self.pendingIndex == index else {
                return
            }
            self.pendingIndex = nil
            _ = self.panelScreen?.handle("pick", [.int(index)])
        }))
    }

    private func cancelPendingSelect() {
        guard let index = pendingIndex else {
            return
        }
        pendingIndex = nil
        pendingDisposable.set(nil)
        lifecycle.cancelAppearing(index)
    }

    private func didSelect(_ index: Int) {
        guard sections.indices.contains(index), index != lifecycle.selectedIndex else {
            return
        }
        if pendingIndex == index {
            pendingIndex = nil
            pendingDisposable.set(nil)
        } else {
            cancelPendingSelect()
        }
        lifecycle.commit(index)
        let state = sections[index].state
        if mode == .common || mode == .stories {
            FastSettings.changeEntertainmentState(state)
        }
        chatInteraction?.setIsEmojiSection(state == .emoji)
        applyGlassStyle()
    }

    private func didPage(position: Double, animated: Bool) {
        if animated {
            lifecycle.settled()
            return
        }
        cancelPendingSelect()
        lifecycle.track(position: CGFloat(position))
    }

    private func showNextSection() {
        select((lifecycle.selectedIndex + 1) % sections.count)
    }

    private func installPagingHandlers() {
        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.sections.count > 1 else {
                return .rejected
            }
            self.showNextSection()
            return .invoked
        }, with: self, for: .Tab, priority: .high)
        window?.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            return self?.handlePagerWheel(event) ?? .rejected
        }, with: self, for: .scrollWheel, priority: .modal)
    }

    private func handlePagerWheel(_ event: NSEvent) -> KeyHandlerResult {
        guard !premiumShown, sections.count > 1, let loomView = panelScreen?.loomView, loomView.window === event.window else {
            return .rejected
        }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            pagerWheelRejected = !canPage(with: event, in: loomView)
        }
        guard !pagerWheelRejected else {
            return .rejected
        }
        return loomView.pagerWheel(event) ? .invoked : .rejected
    }

    private func canPage(with event: NSEvent, in loomView: LoomView) -> Bool {
        guard selectedController.supportSwipes,
              let contentView = event.window?.contentView,
              loomView.bounds.contains(loomView.convert(event.locationInWindow, from: nil)),
              let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)),
              let page = pageControls[lifecycle.selectedIndex]?.view,
              hit.isDescendant(of: page) else {
            return false
        }
        return selectedController.loomView?.ownsHorizontalSwipe(atWindowPoint: event.locationInWindow, edgeZone: { _ in 0 }) != true
    }

    private func updateTabsState() {
        guard isLoaded() else {
            return
        }
        let appearance = presentation.map { $0.colors.isDark ? "dark" : "light" } ?? ""
        let current = tabsTheme ?? presentation ?? theme
        tabsState.set(EntertainmentPanelLoomLibrary.record(tabs: tabs, edge: genericView.showsTabsEdge, backing: current.colors.background, appearance: appearance, dark: current.colors.isDark))
    }

    private func previewPremium(_ file: TelegramMediaFile) {
        premiumShown = true
        premiumState.set(premiumPreview.record(file: file, width: genericView.frame.width, dark: theme.colors.isDark))
    }

    private func closePremium() {
        guard premiumShown else {
            return
        }
        premiumShown = false
        premiumState.set(.null)
        premiumPreview.reset()
    }

    private func updateShellState() {
        guard isLoaded() else {
            return
        }
        shellState.set(.string(shellMaterial))
    }

    private func warmShellMaterial() {
        guard shellMaterial == "menu" else {
            return
        }
        LoomMaterialWarmup.warm("menu", dark: (tabsTheme ?? presentation ?? theme).colors.isDark)
    }

    private var shellMaterial: String {
        guard genericView.showsGlassBackground else {
            return "off"
        }
        if #available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable, !TelegramUtilsHooks.shared.isLite(.blur) {
            return "glass"
        }
        if System.blurEnabled, !TelegramUtilsHooks.shared.isLite(.blur) {
            return "menu"
        }
        return "plain"
    }

    private func installPanel() {
        updateTabsState()
        updateShellState()
        genericView.didChangeTabsEdge = { [weak self] _ in
            self?.updateTabsState()
        }
        glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateShellState()
        }
        let context = self.context
        let actions = EntertainmentPanelLoomLibrary.Actions(show: { [weak self] state in
            self?.show(state)
        }, closePremium: { [weak self] in
            self?.closePremium()
        }, premiumBoarding: { [weak self] in
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
            self?.closePremium()
        }, scrollUp: { [weak self] state in
            switch state {
            case .emoji:
                self?.emoji?.handle("scrollup")
            case .stickers:
                self?.stickers?.handle("scrollup")
            case .gifs:
                self?.gifs?.handle("scrollup")
            }
        }, selected: { [weak self] index in
            self?.didSelect(index)
        }, paging: { [weak self] position, animated in
            self?.didPage(position: position, animated: animated)
        })
        let libraries = EntertainmentPanelLoomLibrary.make(state: tabsState.get(), shell: shellState.get(), premium: premiumState.get(), actions: actions)
        let layers: LoomHostedLayerFactory = { [weak self] element in
            self?.premiumPreview.hostedLayer(for: element)
        }
        let initial = EntertainmentPanelLoomLibrary.initialState(index: lifecycle.selectedIndex)
        guard let screen = EntertainmentPanelLoomController(context: context, libraries: libraries, layers: layers, state: initial, page: { [weak self] name in
            self?.page(named: name)
        }) else {
            return
        }
        screen.isEmbeddedPage = true
        screen.loadViewIfNeeded(genericView.bounds)
        panelScreen = screen
        genericView.set(panel: screen.view)
    }
}
