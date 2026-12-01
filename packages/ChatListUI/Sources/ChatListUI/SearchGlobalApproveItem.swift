import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import GeneralRows
import LocalAnimations
import StarsUI
import InlineStickerLayer
import InputDataUI

public final class SearchGlobalApproveItem : GeneralRowItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let postState: TelegramGlobalPostSearchState?
    fileprivate let isPremium: Bool
    

    fileprivate let titleLayout: TextViewLayout
    fileprivate let infoLayout: TextViewLayout
    fileprivate let descLayout: TextViewLayout?
    
    
    fileprivate private(set) var approveState: SearchGlobalApproveView.ApproveView.State
    
    fileprivate let approve:(String, StarsAmount?)->Void
    
    private var remainingTimer: SwiftSignalKit.Timer?
    
    private let disposable = MetaDisposable()
    fileprivate let query: String
    
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, query: String, postState: TelegramGlobalPostSearchState?, isPremium: Bool, approve:@escaping(String, StarsAmount?)->Void) {
        self.context = context
        self.postState = postState
        self.isPremium = isPremium
        self.approve = approve
        self.query = query
        
        if let state = postState {
            
            var remainingTime: Int32? = nil
            if let unlockTimestamp = state.unlockTimestamp {
                remainingTime = unlockTimestamp - context.timestamp
            }
            approveState = .limited(count: state.remainingFreeSearches, maxCount: state.totalFreeSearches, query: query, price: state.price, remainingTimestamp: remainingTime)
        } else {
            approveState = .requiredPremium
        }
        
        let descText: String?
        let title: String
        let info: String

        switch approveState {
        case .requiredPremium:
            descText = strings().globalSearchEmptyDescPremiumRequired
            title = strings().globalSearchEmptyTitlePremium
            info = strings().globalSearchEmptyInfoPremium

        case .limited(let count, let maxCount, _, _, _):
            if count > 0 {
                title = strings().globalSearchEmptyTitlePremium
                info = strings().globalSearchEmptyInfoPremium
                descText = strings().globalSearchEmptyDescRemainingOther(Int(count))
            } else {
                title = strings().globalSearchEmptyTitleLimitReached
                info = strings().globalSearchEmptyInfoLimitReachedOther(Int(maxCount))
                descText = nil
            }
        }

        if let descText {
            self.descLayout = .init(.initialize(string: descText, color: theme.colors.grayText, font: .normal(.text)))
        } else {
            self.descLayout = nil
        }
        
        self.titleLayout = .init(.initialize(string: title, color: theme.colors.text, font: .medium(.header)), maximumNumberOfLines: 1, alignment: .center)
        
        self.infoLayout = .init(.initialize(string: info, color: theme.colors.grayText, font: .normal(.text)), alignment: .center)

        
        super.init(initialSize, stableId: stableId)
        
        
        switch approveState {
        case let .limited(count, maxCount, query, price, remainingTimestamp):
            if var remainingTimestamp {
                self.remainingTimer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    remainingTimestamp -= 1
                    self.approveState = .limited(count: count, maxCount: maxCount, query: query, price: price, remainingTimestamp: remainingTimestamp)
                    self.redraw(animated: true)
                    
                    if remainingTimestamp <= 0 {
                        self.refresh()
                    }
                    
                }, queue: .mainQueue())
                
                self.remainingTimer?.start()

            }
        default:
            break
        }
    }
    
    private func refresh() {
        disposable.set(context.engine.messages.refreshGlobalPostSearchState().startStrict())
    }
    
    deinit {
        self.remainingTimer?.invalidate()
        disposable.dispose()
    }
    
    public func invoke() {
        let context = self.context
        
        switch approveState {
        case .requiredPremium:
            FeatureNavigationHooks.shared.showPremiumBoarding(context, context.window, .settings, false, nil)
        case let .limited(count, _, query, price, _):
            if count <= 0 {
                let balance = context.starsContext.state |> take(1) |> deliverOnMainQueue
                _ = balance.startStandalone(next: { [weak self] state in
                    if let state, state.balance.value >= price.value {
                        self?.approve(query, price)
                    } else {
                        FeatureNavigationHooks.shared.showStarsPurchase(context, context.window, .stars, "global_search", price.value)
                    }
                })
            } else {
                approve(query, nil)
            }
        }
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        infoLayout.measure(width: width - 40)
        titleLayout.measure(width: width - 40)
        descLayout?.measure(width: width - 40)
        
        return true
    }
    
    public override var height: CGFloat {
        if let table = table {
            var basic:CGFloat = 0
            table.enumerateItems(with: { [weak self] item in
                if let strongSelf = self {
                    if item.index < strongSelf.index {
                        basic += item.height
                    }
                }
                return true
            })
            return table.frame.height - basic
        } else {
            return initialSize.height
        }
    }
    
    public override var reloadOnTableHeightChanged: Bool {
        return true
    }
    
    public override func viewClass() -> AnyClass {
        return SearchGlobalApproveView.self
    }
    
    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }
    
    public override var accessibilityValue: String? {
        return [TGUIKitAccessibility.spokenText(infoLayout.attributedString), descLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText)].compactMap { $0 }.joined(separator: "\n")
    }
}


private final class SearchGlobalApproveView : GeneralRowView {
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    fileprivate final class ApproveView : Control {
        private let glass = LiquidGlassView(frame: .zero, cornerRadius: 23, hasShadow: true, hasBorder: true)
        private let titleView = InteractiveTextView()
        private let queryView = SearchQueryMorphView(frame: .zero)
        private var usesQueryView = false
        private var appearing: Set<ObjectIdentifier> = []
        private var searchView: ImageView?
        private var chevronView: ImageView?
        private var timeoutView: TextView?
        enum State {
            case requiredPremium
            case limited(count: Int32, maxCount: Int32, query: String, price: StarsAmount, remainingTimestamp: Int32?)
        }
        
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(glass)
            addSubview(titleView)
            addSubview(queryView)
            titleView.userInteractionEnabled = false
            glass.isEventLess = true
            self.layer?.masksToBounds = false
        }
        
        override var accessibilityDefaultLabel: String? {
            if usesQueryView {
                return [strings().globalSearchEmptyTitleSearchPrefix, queryView.query].filter { !$0.isEmpty }.joined(separator: " ")
            }
            return titleView.textView.textLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText)
        }
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(state: State, enabled: Bool, animated: Bool, context: any AccountContextProtocol) {
            let animated = animated || window != nil
            var query: String?
            self.backgroundColor = .clear
            glass.customTint = theme.colors.accent
            
            let title = NSMutableAttributedString()

            switch state {
            case .requiredPremium:
                if let searchView {
                    performSubviewRemoval(searchView, animated: animated)
                    self.searchView = nil
                }
                if let chevronView {
                    performSubviewRemoval(chevronView, animated: animated)
                    self.chevronView = nil
                }
                if let timeoutView {
                    performSubviewRemoval(timeoutView, animated: animated)
                    self.timeoutView = nil
                }
                
                title.append(
                    string: strings().globalSearchEmptyTitlePremiumRequired,
                    color: theme.colors.underSelectedColor,
                    font: .medium(.header)
                )

            case let .limited(count, _, queryText, price, remainingTimestamp):

               
                if count <= 0, let remainingTimestamp {
                    if let searchView {
                        performSubviewRemoval(searchView, animated: animated)
                        self.searchView = nil
                    }
                    if let chevronView {
                        performSubviewRemoval(chevronView, animated: animated)
                        self.chevronView = nil
                    }

                    title.append(
                        string: strings().globalSearchEmptyTitleSearchWithPrice(clown, price.value.formattedWithSeparator),
                        color: theme.colors.underSelectedColor,
                        font: .medium(.header)
                    )
                    title.insertEmbedded(
                        .embeddedAnimated(LocalAnimatedSticker.star_currency_mono.file, color: theme.colors.underSelectedColor),
                        for: clown
                    )

                    let current: TextView
                    if let view = self.timeoutView {
                        current = view
                    } else {
                        current = TextView()
                        current.isEventLess = true
                        self.timeoutView = current
                        self.addSubview(current)
                    }

                    let layout = TextViewLayout(
                        .initialize(
                            string: strings().globalSearchEmptyTitleFreeUnlocksIn(timerText(Int(max(remainingTimestamp, 0)))),
                            color: theme.colors.underSelectedColor.withAlphaComponent(0.6),
                            font: .normal(.text)
                        )
                    )
                    layout.measure(width: .greatestFiniteMagnitude)
                    current.update(layout)

                } else {
                    if let timeoutView {
                        performSubviewRemoval(timeoutView, animated: animated)
                        self.timeoutView = nil
                    }

                    query = queryText

                    if !enabled {
                        if let searchView {
                            performSubviewRemoval(searchView, animated: animated)
                            self.searchView = nil
                        }
                        if let chevronView {
                            performSubviewRemoval(chevronView, animated: animated)
                            self.chevronView = nil
                        }
                    }
                    else {
                        do {
                            let current: ImageView
                            if let view = self.searchView {
                                current = view
                            } else {
                                current = ImageView()
                                current.isEventLess = true
                                current.isAccessibilityDecorative = true
                                self.searchView = current
                                self.addSubview(current)
                                appearing.insert(ObjectIdentifier(current))
                            }
                            current.image = TelegramThemeHooks.shared.image(.iconGlobalSearch).precomposed(theme.colors.underSelectedColor)
                            current.sizeToFit()
                        }

                        do {
                            let current: ImageView
                            if let view = self.chevronView {
                                current = view
                            } else {
                                current = ImageView()
                                current.isEventLess = true
                                current.isAccessibilityDecorative = true
                                self.chevronView = current
                                self.addSubview(current)
                                appearing.insert(ObjectIdentifier(current))
                            }
                            current.image = TelegramThemeHooks.shared.image(.iconGlobalSearchChevron).precomposed(theme.colors.underSelectedColor)
                            current.sizeToFit()
                        }
                    }
                }
            }

            
            self.isEnabled = enabled
            self.userInteractionEnabled = enabled
            if let query {
                let wasUsing = usesQueryView
                usesQueryView = true
                titleView.isHidden = true
                queryView.isHidden = false
                queryView.update(
                    prefix: strings().globalSearchEmptyTitleSearchPrefix,
                    prefixStyle: .init(font: .medium(.header), color: theme.colors.underSelectedColor),
                    query: query,
                    queryStyle: .init(font: .normal(.header), color: theme.colors.underSelectedColor.withAlphaComponent(0.6)),
                    animated: animated && wasUsing
                )
            } else {
                usesQueryView = false
                titleView.isHidden = false
                queryView.isHidden = true
                let titleLayout = TextViewLayout(title, maximumNumberOfLines: 1)
                self.titleView.set(text: titleLayout, context: context)
            }
            if frame.width > 0 {
                updateLayout(transition: animated ? .animated(duration: 0.3, curve: .spring) : .immediate)
            }
            needsLayout = true
        }
        
        override func layout() {
            super.layout()
            updateLayout(transition: .immediate)
        }

        private func updateLayout(transition: ContainedViewLayoutTransition) {
            glass.frame = bounds
            glass.cornerRadius = frame.height / 2

            let spacing: CGFloat = 5
            var maxWidth: CGFloat = frame.width - 20
            if let searchView {
                maxWidth -= (searchView.frame.width + spacing)
            }
            if let chevronView {
                maxWidth -= (chevronView.frame.width + spacing)
            }

            let textSize: NSSize
            if usesQueryView {
                textSize = NSMakeSize(min(queryView.contentWidth, max(0, maxWidth)), queryView.viewHeight)
            } else {
                self.titleView.resize(maxWidth)
                textSize = titleView.frame.size
            }
            let textView: NSView = usesQueryView ? queryView : titleView

            var width: CGFloat = textSize.width
            if let searchView {
                width += searchView.frame.width + spacing
                if let chevronView {
                    width += chevronView.frame.width + spacing
                }
            }

            let center = focus(NSMakeSize(width, frame.height))
            var x = center.minX
            let place: (NSView, NSRect) -> Void = { [weak self] view, rect in
                guard let self else {
                    return
                }
                if self.appearing.remove(ObjectIdentifier(view)) != nil {
                    view.frame = rect
                    if transition.isAnimated {
                        view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        view.layer?.animateScaleSpring(from: 0.5, to: 1, duration: 0.3, bounce: false)
                    }
                } else {
                    transition.updateFrame(view: view, frame: rect)
                }
            }
            if let searchView {
                place(searchView, NSMakeRect(x, floor((frame.height - searchView.frame.height) / 2), searchView.frame.width, searchView.frame.height))
                x += searchView.frame.width + spacing
            }
            if let timeoutView, !usesQueryView {
                self.titleView.centerX(y: 6)
                timeoutView.centerX(y: frame.height - timeoutView.frame.height - 6)
            } else {
                transition.updateFrame(view: textView, frame: NSMakeRect(x, floor((frame.height - textSize.height) / 2), textSize.width, textSize.height))
                if usesQueryView {
                    queryView.layoutContent(animated: transition.isAnimated)
                }
            }
            x += textSize.width
            if let chevronView {
                place(chevronView, NSMakeRect(x + spacing, floor((frame.height - chevronView.frame.height) / 2), chevronView.frame.width, chevronView.frame.height))
            }
        }
    }
    
    private let container = View()
    private let titleView = TextView()
    private let infoView = TextView()
    private let descView = TextView()
    
    private let approveView = ApproveView(frame: NSMakeRect(0, 0, 100, 46))
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        container.addSubview(titleView)
        container.addSubview(infoView)
        container.addSubview(approveView)
        container.addSubview(descView)
        approveView.scaleOnClick = true
        
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        
        infoView.userInteractionEnabled = false
        infoView.isSelectable = false
        
        descView.userInteractionEnabled = false
        descView.isSelectable = false
        
        titleView.isAccessibilityDecorative = true
        infoView.isAccessibilityDecorative = true
        descView.isAccessibilityDecorative = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    override func layout() {
        super.layout()
        let insets = (item?.table?.contentInsets).map { $0.top + $0.bottom } ?? 0
        let available = max(container.frame.height, frame.height - insets)
        container.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (frame.width - container.frame.width) / 2), floorToScreenPixels(backingScaleFactor, (available - container.frame.height) / 2)))
        
        titleView.centerX(y: 0)
        infoView.centerX(y: titleView.frame.maxY + 10)
        approveView.frame = NSMakeRect(20, infoView.frame.maxY + 20, frame.width - 40, 46)
        descView.centerX(y: approveView.frame.maxY + 10)
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? SearchGlobalApproveItem else {
            return
        }
        
        

        
        titleView.update(item.titleLayout)
        infoView.update(item.infoLayout)
        descView.update(item.descLayout)
        approveView.update(state: item.approveState, enabled: !item.query.isEmpty, animated: animated, context: item.context)
        
        approveView.setSingle(handler: { [weak item] _ in
            item?.invoke()
        }, for: .Click)
        
        container.setFrameSize(NSMakeSize(frame.width, titleView.frame.height + 10 + infoView.frame.height + 20 + approveView.frame.height + 10 + descView.frame.height))
        
        needsLayout = true
    }
}
