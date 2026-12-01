import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore

import Postbox
import TGModernGrowingTextView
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


public enum ESearchCommand {
    case loading
    case normal
    case close
    case clearText
    case apply(String)
}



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
    
    public var showEntertainment:(EntertainmentState, Bool)->Void = { _,_  in}
    public var close:()->Void = {}

    public var toggleSearch:()->Void = { }
    
    public var showStickerPremium:(TelegramMediaFile, NSView)->Void = { _, _ in }
    
    public let peerId:PeerId
    
    public init(_ defaultState: EntertainmentState, peerId:PeerId) {
        current = defaultState
        self.peerId = peerId
    }
}

public final class EntertainmentView : View {
    fileprivate static let tabsAreaHeight: CGFloat = 56

    static let glassTintAlpha: CGFloat = 0.55
    static let panelBackingAlpha: CGFloat = 0.6

    fileprivate var sectionView: NSView
    private let contentHost = View()
    private let glassView = LiquidGlassView(frame: NSZeroRect, cornerRadius: 18, hasShadow: false, hasBorder: true, tintAlpha: 0, forceBlur: true)
    private let edgeView = ShadowView()
    private let tabs = GlassSegmentView(frame: NSZeroRect)
    private var tabStates: [EntertainmentState] = []
    fileprivate private(set) var selectedState: EntertainmentState?
    fileprivate var didSelectState: ((EntertainmentState) -> Void)?

    var showsTabsEdge: Bool = true {
        didSet {
            edgeView.isHidden = !showsTabsEdge
        }
    }

    private var menuGlass: NSView?
    private var menuRim: CALayer?
    private var menuHairline: CALayer?
    private var menuVeil: View?
    private var glassSettingObserver: NSObjectProtocol?
    var didChangeGlassBackground: ((Bool) -> Void)?

    var showsGlassBackground: Bool = true {
        didSet {
            glassView.isHidden = !showsGlassBackground || menuGlass != nil
            menuGlass?.isHidden = !showsGlassBackground
            menuRim?.isHidden = !showsGlassBackground
            menuHairline?.isHidden = !showsGlassBackground
            if oldValue != showsGlassBackground {
                placeContent()
                didChangeGlassBackground?(showsGlassBackground)
            }
        }
    }
    
    private var premiumView: StickerPremiumHolderView?
    private let tabAccessibilityCells = EntertainmentAccessibilityCells()
    private let tabAccessibilityGroup = EntertainmentAccessibilityGroupElement()

    public override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        let otherViews = subviews.filter { $0 !== contentHost && $0 !== menuGlass }
        var children = NSAccessibility.unignoredChildren(from: contentHost.subviews.filter { $0 !== tabs } + otherViews)
        let frames = tabs.itemFrames
        var cells: [EntertainmentAccessibilityCell] = []
        for (index, title) in tabs.titles.enumerated() where index < frames.count && index < tabStates.count {
            let state = tabStates[index]
            let rect = tabs.convert(frames[index], to: self)
            cells.append(EntertainmentAccessibilityCell(id: AnyHashable(index), label: title, frame: rect, isSelected: state == selectedState, role: .radioButton, press: { [weak self] in
                self?.didSelectState?(state)
            }))
        }
        guard !cells.isEmpty, !tabs.isHidden else {
            return children
        }
        let tabElements = tabAccessibilityCells.elements(for: cells, in: self)
        tabAccessibilityGroup.view = self
        tabAccessibilityGroup.frameInView = tabs.convert(tabs.bounds, to: self)
        tabAccessibilityGroup.setAccessibilityParent(self)
        tabAccessibilityGroup.setAccessibilityRole(.tabGroup)
        tabAccessibilityGroup.setAccessibilityLabel(strings().voiceOverEntertainmentTabs)
        for case let element as NSAccessibilityElement in tabElements {
            element.setAccessibilityParent(tabAccessibilityGroup)
        }
        tabAccessibilityGroup.setAccessibilityChildren(tabElements)
        children.append(tabAccessibilityGroup)
        return children
    }

    public init(sectionView: NSView, frame: NSRect) {
        self.sectionView = sectionView
        super.init(frame: frame)
        self.addSubview(self.glassView)
        self.contentHost.layer?.isOpaque = false
        self.contentHost.addSubview(self.sectionView)
        self.contentHost.addSubview(self.edgeView)
        self.contentHost.addSubview(self.tabs)
        self.installMenuBackground(retheme: false)

        self.edgeView.direction = .vertical(true)
        self.edgeView.isEventLess = true

        self.glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.installMenuBackground(retheme: true)
        }

        self.tabs.didSelect = { [weak self] index in
            guard let self, index < self.tabStates.count else {
                return
            }
            self.didSelectState?(self.tabStates[index])
        }
    }
    
    deinit {
        if let glassSettingObserver {
            NotificationCenter.default.removeObserver(glassSettingObserver)
        }
    }

    private var currentTheme: PresentationTheme?

    private func placeContent() {
        if #available(macOS 26.0, *), let glass = menuGlass as? NSGlassEffectView, showsGlassBackground {
            if glass.contentView !== contentHost {
                contentHost.removeFromSuperview()
                glass.contentView = contentHost
            }
            contentHost.layer?.cornerRadius = glass.cornerRadius
            if #available(macOS 10.15, *) {
                contentHost.layer?.cornerCurve = .continuous
            }
            contentHost.backgroundColor = (currentTheme ?? theme).colors.background.withAlphaComponent(Self.panelBackingAlpha)
        } else {
            contentHost.layer?.cornerRadius = 0
            contentHost.backgroundColor = .clear
            if #available(macOS 26.0, *), let glass = menuGlass as? NSGlassEffectView, glass.contentView === contentHost {
                glass.contentView = nil
            }
            if contentHost.superview !== self {
                contentHost.removeFromSuperview()
                addSubview(contentHost, positioned: .above, relativeTo: menuGlass ?? glassView)
            }
        }
        needsLayout = true
    }

    private func installMenuBackground(retheme: Bool) {
        if #available(macOS 26.0, *), let glass = menuGlass as? NSGlassEffectView, glass.contentView === contentHost {
            glass.contentView = nil
        }
        menuGlass?.removeFromSuperview()
        menuRim?.removeFromSuperlayer()
        menuHairline?.removeFromSuperlayer()
        menuGlass = nil
        menuVeil = nil
        menuRim = nil
        menuHairline = nil
        if #available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable, !TelegramUtilsHooks.shared.isLite(.blur) {
            let glass = NSGlassEffectView(frame: .zero)
            glass.style = .regular
            glass.cornerRadius = 18
            glass.tintColor = nil
            menuGlass = glass
        } else if System.blurEnabled, !TelegramUtilsHooks.shared.isLite(.blur) {
            let blur = NSVisualEffectView(frame: .zero)
            blur.wantsLayer = true
            blur.material = .menu
            blur.blendingMode = .withinWindow
            blur.state = .active
            blur.layer?.cornerRadius = 18
            if #available(macOS 10.15, *) {
                blur.layer?.cornerCurve = .continuous
            }
            blur.layer?.masksToBounds = true
            let veil = View(frame: blur.bounds)
            veil.layer?.isOpaque = false
            veil.autoresizingMask = [.width, .height]
            blur.addSubview(veil)
            menuVeil = veil
            menuGlass = blur
            let rim = CALayer()
            rim.borderWidth = 1
            let hairline = CALayer()
            hairline.borderWidth = 0.5
            for layer in [rim, hairline] {
                layer.cornerRadius = 18
                if #available(macOS 10.15, *) {
                    layer.cornerCurve = .continuous
                }
                layer.zPosition = 1
                self.layer?.addSublayer(layer)
            }
            menuRim = rim
            menuHairline = hairline
        }
        if let menuGlass {
            addSubview(menuGlass, positioned: .above, relativeTo: glassView)
        }
        contentHost.removeFromSuperview()
        placeContent()
        glassView.isHidden = !showsGlassBackground || menuGlass != nil
        menuGlass?.isHidden = !showsGlassBackground
        menuRim?.isHidden = !showsGlassBackground
        menuHairline?.isHidden = !showsGlassBackground
        if retheme {
            updateLocalizationAndTheme(theme: currentTheme ?? theme)
        }
        needsLayout = true
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.currentTheme = theme
        let panelBacking = theme.colors.background.withAlphaComponent(Self.panelBackingAlpha)
        if contentHost.superview !== self {
            contentHost.updateLocalizationAndTheme(theme: theme)
            contentHost.backgroundColor = panelBacking
        }
        self.edgeView.shadowBackground = theme.colors.background.withAlphaComponent(0.6)
        self.glassView.customTint = theme.colors.background.withAlphaComponent(EntertainmentView.glassTintAlpha)
        self.glassView.updateLocalizationAndTheme(theme: theme)
        self.menuGlass?.appearance = NSAppearance.themed(isDark: theme.colors.isDark)
        self.menuVeil?.backgroundColor = panelBacking
        self.menuRim?.borderColor = NSColor.white.withAlphaComponent(theme.colors.isDark ? 0.1 : 0.5).cgColor
        self.menuHairline?.borderColor = NSColor.black.withAlphaComponent(theme.colors.isDark ? 0.85 : 0.2).cgColor
        self.updateTabs(animated: false)
    }
    
    public func toggleSearch(_ signal:ValuePromise<SearchState>) {

    }
    
    public func updateSelected(_ state: EntertainmentState, mode: EntertainmentViewController.Mode, animated: Bool) {
        self.tabStates = mode == .selectAvatar ? [.stickers, .gifs] : [.emoji, .stickers, .gifs]
        self.selectedState = state
        self.updateTabs(animated: animated)
    }
    
    fileprivate func updateSelectionPosition(_ position: CGFloat, animated: Bool) {
        self.tabs.setSelection(position: position, animated: animated)
    }
    
    private func updateTabs(animated: Bool) {
        let titles: [String] = self.tabStates.map { state in
            switch state {
            case .emoji:
                return strings().entertainmentEmojiNew
            case .stickers:
                return strings().entertainmentStickersNew
            case .gifs:
                return strings().entertainmentGIFNew
            }
        }
        let selected = self.selectedState.flatMap { self.tabStates.firstIndex(of: $0) }
        self.tabs.set(titles: titles, selected: selected, animated: animated)
        needsLayout = true
    }
    
    public func previewPremium(_ file: TelegramMediaFile, context: any AccountContextProtocol, view: NSView, animated: Bool) {
        let current: StickerPremiumHolderView
        if let view = premiumView {
            current = view
        } else {
            current = StickerPremiumHolderView(frame: bounds)
            self.premiumView = current
            addSubview(current)
            
            if animated {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        current.set(file: file, context: context, callback: { [weak self] in
            FeatureNavigationHooks.shared.showPremiumBoarding(context, context.window, .premiumStickers, false, nil)
            self?.closePremium()
        })
        current.close = { [weak self] in
            self?.closePremium()
        }
    }
    
    public var isPremium: Bool {
        return self.premiumView != nil
    }
    
    public func closePremium() {
        if let view = premiumView {
            performSubviewRemoval(view, animated: true)
            self.premiumView = nil
        }
    }
    
    
    
    public override func layout() {
        super.layout()
        let tabsAreaHeight = EntertainmentView.tabsAreaHeight
        self.glassView.frame = bounds
        self.glassView.updateLayout(size: bounds.size, transition: .immediate)
        self.menuGlass?.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.menuRim?.frame = bounds
        self.menuHairline?.frame = bounds.insetBy(dx: -0.5, dy: -0.5)
        self.menuHairline?.cornerRadius = 18.5
        CATransaction.commit()
        self.contentHost.frame = bounds
        self.sectionView.frame = bounds
        self.edgeView.frame = NSMakeRect(0, frame.height - tabsAreaHeight, frame.width, tabsAreaHeight)
        let tabsSize = self.tabs.contentSize
        self.tabs.frame = NSMakeRect(floorToScreenPixels((frame.width - tabsSize.width) / 2), frame.height - tabsAreaHeight + (tabsAreaHeight - tabsSize.height) / 2, tabsSize.width, tabsSize.height)
        self.premiumView?.frame = bounds
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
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
    
    private let section: SectionViewController

    private var disposable:MetaDisposable = MetaDisposable()
    private let preparationDisposable = MetaDisposable()
    public typealias Mode = EntertainmentViewControllerMode
    
    private let mode: Mode

    private let emoji:EmojiesController<Context>
    private let stickers:NStickersViewController<Context>
    private let gifs:GifKeyboardController<Context>
    
    private var effectiveSearchView: SearchView? {
        let controller = self.section.selectedSection.controller
        if controller === self.gifs {
            return self.gifs.genericView.searchView
        }
        if controller === self.emoji {
            return self.emoji.genericView.searchView
        }
        if controller === self.stickers {
            return self.stickers.genericView.searchView
        }
        return nil
    }
    
    public func prepareForPresentation() {
        guard !self.isLoaded() else {
            self.prepareReleasedData(of: self.section.selectedSection.controller)
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isLoaded() else {
                return
            }
            self.loadViewIfNeeded(NSMakeRect(0, 0, 350, min(max(self.context.window.frame.height - 250, 300), 550)))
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
        if controller === self.emoji {
            self.emoji.prepareReleasedData()
        } else if controller === self.stickers {
            self.stickers.prepareReleasedData()
        } else if controller === self.gifs {
            self.gifs.prepareReleasedData()
        }
    }

    private func prepareHiddenSections() {
        let selected = self.section.selectedSection.controller
        let controllers: [ViewController] = [self.emoji, self.stickers, self.gifs]
        for controller in controllers where controller !== selected {
            self.prepareReleasedData(of: controller)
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
                self?.chatInteraction?.sendFile(file, silent: silent, query: self?.effectiveSearchView?.query, scheduled: scheduled, collectionId: collectionId)
            }
            self?.closePopover()
        }
        interactions.sendGIF = { [weak self] file, silent, scheduled in
            let cachedData = self?.chatInteraction?.presentationCachedData
            if let peer = self?.chatInteraction?.peer, let text = permissionText(from: peer, for: .banSendGifs, cachedData: cachedData) {
                showModalText(for: context.window, text: text)
            } else {
                self?.chatInteraction?.sendFile(file, silent: silent, query: self?.effectiveSearchView?.query, scheduled: scheduled, collectionId: nil)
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
        
        interactions.showStickerPremium = { [weak self] file, view in
            self?.genericView.previewPremium(file, context: context, view: view, animated: true)
        }
        
        interactions.toggleSearch = { [weak self] in
            guard let `self` = self else {
                return
            }
            self.toggleSearch()
        }
        self.interactions = interactions
        
        emoji.update(with: interactions, chatInteraction: chatInteraction)
        stickers.update(with: interactions, chatInteraction: chatInteraction)
        gifs.update(with: interactions, chatInteraction: chatInteraction)
    }
    

    private var presentation: TelegramPresentationTheme? = nil
    
    public init(size:NSSize, context:Context, mode: Mode = .common, presentation: TelegramPresentationTheme? = nil) {
        self.mode = mode
        self.presentation = presentation
        self.emoji = EmojiesController(context, mode: mode == .stories ? .stories : .emoji, presentation: presentation)
        self.emoji.isGlass = true
        self.emoji.defersFullSetUntilShown = true
        if mode == .common || mode == .stories {
            self.emoji.analyticsScreen = .chatInputEmoji
        }
        self.stickers = NStickersViewController(context, presentation: presentation)
        self.gifs = GifKeyboardController(context, presentation: presentation)

        
        self.stickers.mode = mode
        self.gifs.mode = mode
        
        var items:[SectionControllerItem] = []
        if mode == .common || mode == .stories {
            items.append(SectionControllerItem(title:{strings().entertainmentEmoji.uppercased()}, controller: emoji))
        }
        items.append(SectionControllerItem(title: {strings().entertainmentStickers.uppercased()}, controller: stickers))
        items.append(SectionControllerItem(title: {strings().entertainmentGIF.uppercased()}, controller: gifs))

        

        let index: Int
        if mode == .selectAvatar {
            index = 0
        } else {
            index = Int(FastSettings.entertainmentState.rawValue)
        }
        self.section = SectionViewController(sections: items, selected: index)
        super.init(context)
        _frameRect = size.bounds
        bar = .init(height: 0)
    }


    public override var popoverBackgroundColor: NSColor {
        return .clear
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.section.updateLocalizationAndTheme(theme: theme)
        self.view.background = .clear
        self.applyGlassStyle()
    }

    private func applyGlassStyle() {
        if self.section.genericView._backgroundColor != .clear {
            self.section.genericView._backgroundColor = .clear
        }
        let usesMenuPanel = isLoaded() ? genericView.showsGlassBackground : true
        emoji.usesMenuPanel = usesMenuPanel
        if emoji.isLoaded() {
            emoji.view.background = .clear
        }
        if stickers.isLoaded() {
            stickers.view.background = .clear
            stickers.genericView.isGlass = true
            stickers.genericView.usesMenuPanel = usesMenuPanel
        }
        if gifs.isLoaded() {
            gifs.view.background = .clear
            gifs.genericView.isGlass = true
            gifs.genericView.usesMenuPanel = usesMenuPanel
        }
    }
    
    deinit {
        languageDisposable.dispose()
        disposable.dispose()
        preparationDisposable.dispose()
    }

    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        emoji.dataHostWillAppear()
        stickers.dataHostWillAppear()
        gifs.dataHostWillAppear()
        section.viewWillAppear(animated)
        updateLocalizationAndTheme(theme: presentation ?? theme)
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        section.viewWillDisappear(animated)
        emoji.dataHostWillDisappear()
        stickers.dataHostWillDisappear()
        gifs.dataHostWillDisappear()
        window?.removeAllHandlers(for: self)
    }

    
    
    private func toggleSearch() {
        if let searchView = self.effectiveSearchView {
            if searchView.state == .Focus {
                searchView.setString("")
                searchView.cancel(true)
            } else {
                searchView.change(state: .Focus, true)
            }
        }
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        section.viewDidAppear(animated)
        prepareHiddenSections()
        
        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard self != nil else {
                return .rejected
            }
            return .rejected
        }, with: self, for: .F, priority: .modal, modifierFlags: .command)

    }
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        section.viewDidDisappear(animated)
        genericView.closePremium()
    }
    
    public override func initializer() -> EntertainmentView {
        let rect = NSMakeRect(self._frameRect.minX, self._frameRect.minY, self._frameRect.width, self._frameRect.height - self.bar.height)
        self.section._frameRect = rect
        return EntertainmentView(sectionView: self.section.view, frame: rect)
    }

    private func updateSectionsBottomInset() {
        let insets = NSEdgeInsets(bottom: EntertainmentView.tabsAreaHeight)
        var tables: [TableView] = []
        if emoji.isLoaded() {
            tables.append(emoji.genericView.tableView)
        }
        if stickers.isLoaded() {
            tables.append(stickers.genericView.tableView)
        }
        if gifs.isLoaded() {
            tables.append(gifs.genericView.tableView)
        }
        for table in tables {
            if table.contentInsets != insets {
                table.contentInsets = insets
            }
            if table.scrollerInsets.bottom != 0 {
                table.scrollerInsets.bottom = 0
            }
        }
    }

    public override func firstResponder() -> NSResponder? {
        if popover == nil {
            return nil
        }
        return effectiveSearchView//genericView.searchView?.input
    }
    
    public override func becomeFirstResponder() -> Bool? {
        return nil
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        if genericView.isPremium {
            genericView.closePremium()
            return .invoked
        }
        let result = self.section.selectedSection.controller.escapeKeyAction()
        if result == .rejected {
            return super.escapeKeyAction()
        }
        return result
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()

        genericView.didChangeGlassBackground = { [weak self] _ in
            self?.applyGlassStyle()
        }

        let state:EntertainmentState
        if mode == .selectAvatar {
            state = .stickers
        } else {
            state = FastSettings.entertainmentState
        }
        
        
        
        self.genericView.updateSelected(state, mode: mode, animated: false)
        self.updateSectionsBottomInset()
        self.applyGlassStyle()

        
        let callSearchCmd:(ESearchCommand, SearchView)->Void = { command, view in
            switch command {
            case .clearText:
                view.setString("")
            case .loading:
                view.isLoading = true
            case .normal:
                view.isLoading = false
            case .close:
                view.cancel(true)
            case let .apply(value):
                view.setString(value)
            }
        }
        
        self.stickers.makeSearchCommand = { [weak self] command in
            if self?.stickers.view.superview != nil, let view = self?.stickers.genericView.searchView  {
                callSearchCmd(command, view)
            }
        }
                
        self.gifs.makeSearchCommand = { [weak self] command in
            if self?.gifs.view.superview != nil, let view = self?.gifs.genericView.searchView  {
                callSearchCmd(command, view)
            }
        }
        
        self.emoji.makeSearchCommand = { [weak self] command in
            if self?.emoji.view.superview != nil, let view = self?.emoji.genericView.searchView  {
                callSearchCmd(command, view)
            }
        }
        
        
        let e_index: Int = 0
        let s_index: Int = mode == .selectAvatar ? 0 : 1
        let g_index: Int = mode == .selectAvatar ? 1 : 2

        self.genericView.didSelectState = { [weak self] state in
            guard let `self` = self else {
                return
            }
            let isSelected = self.genericView.selectedState == state
            switch state {
            case .emoji:
                if isSelected {
                    self.emoji.scrollup()
                }
                self.section.select(e_index, true)
            case .stickers:
                if isSelected {
                    self.stickers.scrollup()
                }
                self.section.select(s_index, true)
            case .gifs:
                if isSelected {
                    self.gifs.scrollup()
                }
                self.section.select(g_index, true)
            }
        }
        

        
        let mode = self.mode
        
        section.selectorPositionHandler = { [weak self] position, animated in
            self?.genericView.updateSelectionPosition(position, animated: animated)
        }
        
        section.selectionUpdateHandler = { [weak self] index in
            var index = index
            if mode == .selectAvatar {
                index += 1
            }
            
            let state = EntertainmentState(rawValue: Int32(index))!
            if mode == .common || mode == .stories {
                FastSettings.changeEntertainmentState(state)
            }
            self?.chatInteraction?.setIsEmojiSection(state == .emoji)
            self?.genericView.updateSelected(state, mode: mode, animated: true)
            self?.updateSectionsBottomInset()
            self?.applyGlassStyle()
        }

        self.ready.set(section.ready.get())
        
        languageDisposable.set((combineLatest(appearanceSignal, ready.get() |> filter {$0} |> take(1))).start(next: { [weak self] _ in
            self?.updateLocalizationAndTheme(theme: self?.presentation ?? theme)
        }))
    }
    
}

