import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import InlineStickerLayer
import InputDataUI

final class PeerMediaLoomTabsBar: TitledBarView, LoomSectionsBar {
    enum Tabs {
        case visible(Account)
        case hidden
    }

    private static let horizontalInset: CGFloat = 30
    static let contentTabsInset: CGFloat = 12
    private static let contentCornerRadius: CGFloat = 20
    let tabsView = GlassTabsView(frame: .zero)
    private let dragBlocker = WindowDragBlocker()
    private let account: Account?
    var select: ((Int) -> Void)?
    var selectProfileTab: ((Int) -> Void)?
    var tabPressed: (() -> Void)?
    var positionChanged: (() -> Void)?
    var scrollPage: ((NSEvent) -> Bool)?
    var profileAppearance: PeerInfoCardAppearance?
    private(set) var titles: [String] = []
    private let inContent: Bool
    private let isProfileIntended: Bool
    private let headerEdgeView: EdgeEffectView?
    private var showsTabs: Bool { account != nil }
    private weak var sectionsContainer: NSView?
    private var selected = 0
    private var appliedPosition: CGFloat?
    private var giftTabIndex: Int?
    private var giftIcons: [GlassTabsView.Icon] = []

    var attachedPageViews: [NSView] { sectionsContainer?.subviews.filter { !$0.isHidden } ?? [] }

    var headerOverflow: CGFloat? {
        didSet {
            sectionsContainer?.layer?.cornerRadius = headerOverflow == nil ? Self.contentCornerRadius : 0
            if headerOverflow != oldValue { updateHeaderEdge(theme: theme) }
        }
    }

    var isHeaderPinned = false {
        didSet {
            if isHeaderPinned != oldValue { updateHeaderEdge(theme: theme) }
        }
    }

    var contentHeight: CGFloat? {
        guard inContent else { return nil }
        return showsTabs ? Self.contentTabsInset * 2 + GlassTabsView.height : 0
    }

    var searchBandStyle: LoomSearchBandStyle? {
        guard inContent, showsTabs else { return nil }
        let cancel = theme.icons.dismissPinned
        let search = theme.search
        let customSearch = profileAppearance.map { appearance in
            let ink = appearance.mediaInk
            return type(of: search).init(appearance.fill, search.searchImage.highlight(color: ink.accent), search.clearImage.highlight(color: ink.accent), search.placeholder, ink.text, ink.accent)
        }
        return LoomSearchBandStyle(
            background: profileAppearance?.fill ?? theme.colors.background,
            search: customSearch,
            cancel: profileAppearance.map { cancel.highlight(color: $0.mediaInk.accent) } ?? cancel,
            cornerRadius: GlassTabsView.height / 2
        )
    }

    init(controller: ViewController, tabs: Tabs, inContent: Bool = false, isProfileIntended: Bool = false, menuItems: @escaping (Int) -> [ContextMenuItem]) {
        switch tabs {
        case let .visible(account): self.account = account
        case .hidden: self.account = nil
        }
        self.inContent = inContent
        self.isProfileIntended = isProfileIntended
        self.headerEdgeView = isProfileIntended ? EdgeEffectView(frame: .zero) : nil
        super.init(controller: controller)
        if isProfileIntended {
            tabsView.makeCaption = { PeerMediaTabCaptionLoomLibrary() }
        }
        headerEdgeView?.isEventLess = true
        isHidden = !showsTabs
        addSubview(tabsView)
        tabsView.shouldAnimateSelection = { [weak self] in
            guard let window = self?.window else { return false }
            return window.screen != nil && window.occlusionState.contains(.visible)
        }
        tabsView.didSelect = { [weak self] id in
            guard let self else { return }
            self.tabPressed?()
            self.appliedPosition = CGFloat(id)
            (self.selectProfileTab ?? self.select)?(Int(id))
        }
        tabsView.menuItems = { _, index in menuItems(index) }
        updateLocalizationAndTheme(theme: theme)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    func set(titles: [String], selected: Int) {
        self.titles = titles
        self.selected = selected
        updateTabs(animated: false)
    }

    func setGiftIcons(_ icons: [GlassTabsView.Icon], at index: Int?, animated: Bool) {
        guard giftTabIndex != index || animated else { return }
        if icons.isEmpty && giftIcons.isEmpty {
            giftTabIndex = index
            return
        }
        giftIcons = icons
        giftTabIndex = index
        updateTabs(animated: animated)
    }

    private func updateTabs(animated: Bool) {
        guard let account else { return }
        let tabs = titles.enumerated().map { GlassTabsView.Tab(id: Int64($0.offset), title: $0.element, icons: $0.offset == giftTabIndex ? giftIcons : []) }
        tabsView.update(tabs: tabs, selected: Int64(selected), account: account, animated: animated)
        appliedPosition = CGFloat(selected)
        needsLayout = true
    }

    func set(selected: Int, animated: Bool) {
        self.selected = selected
        applyPosition(CGFloat(selected), animated: animated)
    }

    func set(position: CGFloat, animated: Bool) {
        applyPosition(position, animated: animated)
        positionChanged?()
    }

    private func applyPosition(_ position: CGFloat, animated: Bool) {
        guard !animated || appliedPosition != position else { return }
        appliedPosition = position
        tabsView.setSelection(position: position, animated: animated)
    }

    func set(label: String?) {
        tabsView.groupAccessibilityLabel = label
    }

    override func scrollWheel(with event: NSEvent) {
        if scrollPage?(event) != true {
            super.scrollWheel(with: event)
        }
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if inContent {
            backgroundColor = .clear
        }
        tabsView.updateLocalizationAndTheme(theme: theme)
        updateHeaderEdge(theme: theme)
    }

    private func blockWidth(_ width: CGFloat) -> CGFloat {
        isProfileIntended ? PeerInfoCardAppearance.cardWidth(for: width) : max(0, min(600, width - 40))
    }

    func searchBandFrame(_ strip: NSRect) -> NSRect? {
        guard inContent, showsTabs else { return nil }
        let width = blockWidth(strip.width)
        let x = strip.minX + floorToScreenPixels(backingScaleFactor, (strip.width - width) / 2)
        return NSRect(x: x, y: strip.minY + Self.contentTabsInset, width: width, height: GlassTabsView.height)
    }

    func contentFrame(_ frame: NSRect) -> NSRect {
        let width = blockWidth(frame.width)
        let top = headerOverflow.map { -$0 } ?? frame.minY
        return NSRect(x: frame.minX + floorToScreenPixels(backingScaleFactor, (frame.width - width) / 2), y: top, width: width, height: max(0, frame.maxY - top))
    }

    func attach(container: NSView) {
        sectionsContainer = container
        (container as? SectionControllerView)?._backgroundColor = .clear
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.cornerRadius = headerOverflow == nil ? Self.contentCornerRadius : 0
        container.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        if let headerEdgeView {
            container.superview?.addSubview(headerEdgeView, positioned: .above, relativeTo: container)
            updateHeaderEdge(theme: theme)
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            headerEdgeView?.removeFromSuperview()
            sectionsContainer = nil
        }
    }

    private func updateHeaderEdge(theme: PresentationTheme) {
        guard let headerEdgeView, headerEdgeView.superview != nil else { return }
        guard let edge = PeerMediaProfileHeaderEdge(pageFrame: contentFrame(frame), headerOverflow: headerOverflow, pinned: isHeaderPinned, blurEnabled: System.blurEnabled) else {
            headerEdgeView.isHidden = true
            return
        }
        headerEdgeView.frame = edge.frame
        headerEdgeView.change(opacity: edge.opacity, animated: false)
        headerEdgeView.isHidden = false
        headerEdgeView.update(color: theme.colors.listBackground, blur: edge.blur, alpha: PeerMediaProfileHeaderEdge.gradientAlpha, edge: .bottom, edgeSize: PeerMediaProfileHeaderEdge.fadeHeight, rect: edge.frame, transition: .immediate)
    }

    override func layout() {
        super.layout()
        updateHeaderEdge(theme: theme)
        guard showsTabs else { return }
        let tabsSize = tabsView.size(fitting: inContent ? blockWidth(bounds.width) : max(0, bounds.width - Self.horizontalInset * 2))
        let x = floorToScreenPixels(backingScaleFactor, (bounds.width - tabsSize.width) / 2)
        let y = inContent ? Self.contentTabsInset : floorToScreenPixels(backingScaleFactor, (bounds.height - tabsSize.height) / 2)
        tabsView.apply(frame: NSRect(origin: NSPoint(x: x, y: y), size: tabsSize), transition: .immediate)
        if !inContent {
            dragBlocker.cover(NSRect(origin: NSPoint(x: x, y: y), size: tabsSize), in: self)
        }
    }
}
