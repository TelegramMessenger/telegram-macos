import IdentifiedEquatable
import Cocoa
import HostedRows
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import ColorPalette

func bestPeerInfoViewType<T>(_ array: [T], for i: Int) -> PeerInfoViewType {
    if array.count <= 1 {
        return .singleItem
    } else if i == 0 {
        return .firstItem
    } else if i == array.count - 1 {
        return .lastItem
    } else {
        return .innerItem
    }
}

enum PeerInfoInteractedType: Equatable {
    case none
    case next
    case nextContext(String)
    case imageContext(CGImage, String)
    case nextImage(CGImage)
    case selectable(Bool)
    case switchable(Bool)
    case context(String)
    case contextColored(String, NSColor)
    case loading
    case badge(String, NSColor)
}

struct PeerInfoRowCorners: OptionSet {
    let rawValue: Int32

    static let topLeft = PeerInfoRowCorners(rawValue: 1 << 0)
    static let topRight = PeerInfoRowCorners(rawValue: 1 << 1)
    static let bottomLeft = PeerInfoRowCorners(rawValue: 1 << 2)
    static let bottomRight = PeerInfoRowCorners(rawValue: 1 << 3)
    static let all: PeerInfoRowCorners = [.topLeft, .topRight, .bottomLeft, .bottomRight]
}

enum PeerInfoRowPosition: String {
    case first
    case last
    case inner
    case single

    var corners: PeerInfoRowCorners {
        switch self {
        case .first:
            return [.topLeft, .topRight]
        case .inner:
            return []
        case .last:
            return [.bottomLeft, .bottomRight]
        case .single:
            return .all
        }
    }

    var border: Bool {
        guard theme.colors.listBackground != theme.colors.background else {
            return true
        }
        switch self {
        case .first, .inner:
            return true
        default:
            return false
        }
    }
}

enum PeerInfoViewType: Equatable {
    case legacy
    case modern(position: PeerInfoRowPosition, insets: NSEdgeInsets)

    var isPlainMode: Bool {
        return theme.colors.listBackground == theme.colors.background || self == .legacy
    }

    var innerInset: NSEdgeInsets {
        switch self {
        case .legacy:
            return NSEdgeInsetsMake(0, 0, 0, 0)
        case let .modern(_, insets):
            return insets
        }
    }

    var rowBackground: NSColor {
        switch self {
        case .legacy:
            return theme.colors.background
        case .modern:
            return .clear
        }
    }

    var corners: PeerInfoRowCorners {
        switch self {
        case .legacy:
            return []
        case let .modern(position, _):
            return isPlainMode ? [] : position.corners
        }
    }

    var hasBorder: Bool {
        switch self {
        case .legacy:
            return false
        case let .modern(position, _):
            return position.border
        }
    }

    var position: PeerInfoRowPosition {
        switch self {
        case .legacy:
            return .single
        case let .modern(position, _):
            return position
        }
    }

    func withUpdatedInsets(_ insets: NSEdgeInsets) -> PeerInfoViewType {
        switch self {
        case .legacy:
            return self
        case let .modern(position, _):
            return .modern(position: position, insets: insets)
        }
    }

    static let firstItem: PeerInfoViewType = .modern(position: .first, insets: NSEdgeInsetsMake(12, 14, 12, 14))
    static let innerItem: PeerInfoViewType = .modern(position: .inner, insets: NSEdgeInsetsMake(12, 14, 12, 14))
    static let lastItem: PeerInfoViewType = .modern(position: .last, insets: NSEdgeInsetsMake(12, 14, 12, 14))
    static let singleItem: PeerInfoViewType = .modern(position: .single, insets: NSEdgeInsetsMake(12, 14, 12, 14))
    static let textTopItem: PeerInfoViewType = .modern(position: .single, insets: NSEdgeInsetsMake(0, 14, 5, 0))
    static let textBottomItem: PeerInfoViewType = .modern(position: .single, insets: NSEdgeInsetsMake(5, 14, 0, 0))
    static let separator: PeerInfoViewType = .modern(position: .single, insets: NSEdgeInsetsMake(0, 0, 0, 0))
}

struct PeerInfoCardLayout: Equatable {
    let maxWidth: CGFloat
    let horizontalInset: CGFloat
    let cornerRadius: CGFloat

    func width(for width: CGFloat) -> CGFloat {
        return max(0, min(maxWidth, width - horizontalInset * 2))
    }
}

struct PeerInfoRowTheme: Equatable {
    let cardLayout: PeerInfoCardLayout?
    let backgroundColor: NSColor
    let grayForeground: NSColor
    let highlightColor: NSColor
    let borderColor: NSColor
    let accentColor: NSColor
    let secondaryColor: NSColor
    let textColor: NSColor
    let grayTextColor: NSColor
    let underSelectedColor: NSColor
    let redColor: NSColor
    let indicatorColor: NSColor
    let unselectedImage: CGImage
    let selectedImage: CGImage

    static func initialize(_ theme: TelegramPresentationTheme) -> PeerInfoRowTheme {
        return .init(backgroundColor: theme.colors.background,
                     grayForeground: theme.colors.grayForeground,
                     highlightColor: theme.colors.grayHighlight,
                     borderColor: theme.colors.border,
                     accentColor: theme.colors.accent,
                     secondaryColor: theme.colors.grayUI,
                     textColor: theme.colors.text,
                     grayTextColor: theme.colors.grayText,
                     underSelectedColor: theme.colors.underSelectedColor,
                     redColor: theme.colors.redUI,
                     indicatorColor: theme.colors.indicatorColor,
                     unselectedImage: theme.icons.chatToggleUnselected,
                     selectedImage: theme.icons.chatToggleSelected)
    }

    init(backgroundColor: NSColor = theme.colors.background,
         grayForeground: NSColor = theme.colors.grayForeground,
         highlightColor: NSColor = theme.colors.grayHighlight,
         borderColor: NSColor = theme.colors.border,
         accentColor: NSColor = theme.colors.accent,
         secondaryColor: NSColor = theme.colors.grayText,
         textColor: NSColor = theme.colors.text,
         grayTextColor: NSColor = theme.colors.grayText,
         underSelectedColor: NSColor = theme.colors.underSelectedColor,
         redColor: NSColor = theme.colors.redUI,
         indicatorColor: NSColor = theme.colors.indicatorColor,
         unselectedImage: CGImage = theme.icons.chatToggleUnselected,
         selectedImage: CGImage = theme.icons.chatToggleSelected,
         cardLayout: PeerInfoCardLayout? = nil) {
        self.cardLayout = cardLayout
        self.backgroundColor = backgroundColor
        self.grayForeground = grayForeground
        self.highlightColor = highlightColor
        self.borderColor = borderColor
        self.accentColor = accentColor
        self.secondaryColor = secondaryColor
        self.textColor = textColor
        self.grayTextColor = grayTextColor
        self.underSelectedColor = underSelectedColor
        self.redColor = redColor
        self.indicatorColor = indicatorColor
        self.unselectedImage = unselectedImage
        self.selectedImage = selectedImage
    }
}

class PeerInfoRowItem: HostedRowItem {
    let enabled: Bool
    var _height: CGFloat
    override var height: CGFloat {
        return _height
    }

    private let _stableId: AnyHashable
    override var stableId: AnyHashable {
        return _stableId
    }

    private let _inset: NSEdgeInsets
    var inset: NSEdgeInsets {
        return _inset
    }

    private(set) var action: () -> Void
    var type: PeerInfoInteractedType
    let backgroundColor: NSColor
    private(set) var viewType: PeerInfoViewType
    let customTheme: PeerInfoRowTheme?
    private(set) var cardLayout: PeerInfoCardLayout?

    override var backdorColor: NSColor {
        return customTheme?.backgroundColor ?? super.backdorColor
    }

    init(_ initialSize: NSSize, height: CGFloat = 40.0, stableId: AnyHashable = arc4random(), type: PeerInfoInteractedType = .none, viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, inset: NSEdgeInsets = NSEdgeInsets(left: 20, right: 20), enabled: Bool = true, backgroundColor: NSColor? = nil, customTheme: PeerInfoRowTheme? = nil) {
        self.type = type
        _height = height
        _stableId = stableId
        self._inset = inset
        self.customTheme = customTheme
        self.cardLayout = customTheme?.cardLayout
        self.backgroundColor = backgroundColor ?? viewType.rowBackground
        self.action = action
        self.enabled = enabled
        self.viewType = viewType
        super.init(initialSize)
        _ = self.makeSize(initialSize.width)
    }

    var hasBorder: Bool {
        return viewType.hasBorder
    }

    override var instantlyResize: Bool {
        return true
    }

    override var canBeAnchor: Bool {
        return false
    }

    func setCardLayout(_ layout: PeerInfoCardLayout) {
        let previousWidth = blockWidth
        cardLayout = layout
        if blockWidth != previousWidth {
            _ = makeSize(width)
        }
    }

    var cardCorners: PeerInfoRowCorners {
        if cardLayout != nil, case let .modern(position, _) = viewType {
            return position.corners
        }
        return viewType.corners
    }

    var blockWidth: CGFloat {
        switch self.viewType {
        case .legacy:
            return self.width - self.inset.left - self.inset.right
        case .modern:
            if let card = cardLayout {
                return card.width(for: width)
            }
            return min(600, self.width - self.inset.left - self.inset.right)
        }
    }

    override var accessibilityIsSpacer: Bool {
        return Swift.type(of: self) == PeerInfoRowItem.self
    }

    override func viewClass() -> AnyClass {
        return PeerInfoRowView.self
    }
}

class PeerInfoRowView: HostedRowView {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var firstResponder: NSResponder? {
        return nil
    }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        self.needsDisplay = true
        self.needsLayout = true
    }

    override func layout() {
    }

    override var backdorColor: NSColor {
        return (item as? PeerInfoRowItem)?.backgroundColor ?? .clear
    }

    override var mouseDownCanMoveWindow: Bool {
        if type(of: self) == PeerInfoRowView.self {
            return item?.owner != nil ? false : super.mouseDownCanMoveWindow
        }
        return false
    }
}

class PeerInfoActionRowItem: PeerInfoRowItem {
    private let titleText: NSAttributedString
    private let titleSelectionColor: NSColor
    private let titleSpoilerColor: NSColor
    private let titleLayoutLock = NSLock()
    private var measuredTitleWidth: CGFloat = 0
    private var titleLayout: TextViewLayout?

    var nameLayout: TextViewLayout {
        titleLayoutLock.lock()
        defer { titleLayoutLock.unlock() }
        if let layout = titleLayout {
            return layout
        }
        let layout = TextViewLayout(titleText, maximumNumberOfLines: 1, selectText: titleSelectionColor, spoilerColor: titleSpoilerColor)
        layout.measure(width: measuredTitleWidth)
        titleLayout = layout
        return layout
    }

    let name: String
    let descLayout: TextViewLayout?
    let nameStyle: ControlStyle
    let icon: CGImage?
    let disabledAction: (() -> Void)?
    let afterNameImage: CGImage?
    private let menuItems: (() -> [ContextMenuItem])?

    var nameWidth: CGFloat {
        let insets = viewType.innerInset
        var width = viewType == .legacy ? size.width - (inset.left + inset.right) : blockWidth - (insets.left + insets.right)
        switch type {
        case .switchable:
            width -= SwitchView.preferredSize.width + 8
        case .context, .contextColored, .selectable:
            width -= 40
        default:
            break
        }
        if let icon {
            width -= icon.systemSize.width + 20
        }
        return width
    }

    init(_ initialSize: NSSize, stableId: AnyHashable = arc4random(), name: String, icon: CGImage? = nil, nameStyle: ControlStyle = ControlStyle(font: .normal(.title), foregroundColor: theme.colors.text), description: String? = nil, type: PeerInfoInteractedType = .none, viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, enabled: Bool = true, disabledAction: (() -> Void)? = nil, menuItems: (() -> [ContextMenuItem])? = nil, customTheme: PeerInfoRowTheme? = nil, afterNameImage: CGImage? = nil) {
        self.afterNameImage = afterNameImage
        self.name = name
        self.menuItems = menuItems
        self.descLayout = description.map { TextViewLayout(.initialize(string: $0, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 4) }
        self.nameStyle = nameStyle
        self.icon = icon
        self.disabledAction = disabledAction
        titleText = .initialize(string: name, color: enabled ? nameStyle.foregroundColor : theme.colors.grayText, font: nameStyle.font)
        titleSelectionColor = presentation.colors.selectText
        titleSpoilerColor = presentation.colors.text
        super.init(initialSize, height: 0, stableId: stableId, type: type, viewType: viewType, action: action, enabled: enabled, customTheme: customTheme)
        _ = makeSize(initialSize.width, oldWidth: 0)
    }

    override var height: CGFloat {
        height(usingTitleHeight: viewType == .legacy ? 0 : nameLayout.layoutSize.height)
    }

    func height(usingTitleHeight titleHeight: CGFloat) -> CGFloat {
        switch viewType {
        case .legacy:
            return super.height + 40 + (descLayout?.layoutSize.height ?? 0)
        case let .modern(_, insets):
            let height = super.height + insets.top + insets.bottom + titleHeight
            if let descLayout {
                return descLayout.lines.count > 1 ? height + descLayout.layoutSize.height - 10 : height + 8
            }
            return height
        }
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let nameWidth = self.nameWidth
        titleLayoutLock.lock()
        if nameWidth != 0 {
            measuredTitleWidth = nameWidth
        }
        titleLayout?.measure(width: nameWidth)
        titleLayoutLock.unlock()
        descLayout?.measure(width: nameWidth)
        return result
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if let menuItems {
            return .single(menuItems())
        }
        return super.menuItems(in: location)
    }

    override var accessibilityLabel: String? {
        return name.isEmpty ? nil : name
    }

    override var accessibilityValue: String? {
        switch type {
        case let .context(value), let .contextColored(value, _), let .nextContext(value), let .imageContext(_, value), let .badge(value, _):
            return value.isEmpty ? nil : value
        default:
            return nil
        }
    }

    override var accessibilityRole: NSAccessibility.Role? {
        switch type {
        case .switchable:
            return .checkBox
        case .selectable:
            return .radioButton
        case .loading:
            return .busyIndicator
        default:
            return .button
        }
    }

    override var accessibilityIsEnabled: Bool {
        return enabled
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        if enabled {
            action()
        } else {
            disabledAction?()
        }
        return true
    }
}

enum PeerInfoRowTextType: ValueEquatable {
    case plain(String)
    case attributed(NSAttributedString)
    case markdown(String, linkHandler: (String) -> Void)

    func isValueEqual(to rhs: PeerInfoRowTextType) -> Bool {
        let lhs = self
        switch (lhs, rhs) {
        case let (.plain(l), .plain(r)):
            return l == r
        case let (.attributed(l), .attributed(r)):
            return l == r
        case let (.markdown(l, _), .markdown(r, _)):
            return l == r
        default:
            return false
        }
    }
}

class PeerInfoContainableRowView: HostedRowView {
    let containerView = PeerInfoRowContainerView(frame: NSZeroRect)
    let borderView = SimpleLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        super.addSubview(self.containerView)
        borderView.anchorPoint = .zero
        containerView.layer?.insertSublayer(borderView, at: 0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.containerView.removeAllSubviews()
    }

    override var firstResponder: NSResponder? {
        return nil
    }

    override func addSubview(_ view: NSView) {
        self.containerView.addSubview(view)
    }

    override func addSubview(_ view: NSView, positioned place: NSWindow.OrderingMode, relativeTo otherView: NSView?) {
        self.containerView.addSubview(view, positioned: place, relativeTo: otherView)
    }

    override var backdorColor: NSColor {
        return theme.colors.background
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override var borderColor: NSColor {
        return theme.colors.border
    }

    override func updateColors() {
        guard let item = item as? PeerInfoRowItem else {
            return
        }
        self.backgroundColor = item.viewType.rowBackground
        self.containerView.backgroundColor = backdorColor
        self.borderView.backgroundColor = borderColor.cgColor
    }

    var maxBlockWidth: CGFloat {
        return 600
    }

    override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let item = item as? PeerInfoRowItem else {
            return
        }
        let blockWidth = item.cardLayout?.width(for: size.width) ?? min(item.viewType == .legacy ? size.width : maxBlockWidth, size.width - item.inset.left - item.inset.right)
        let rect = NSMakeRect(floorToScreenPixels(backingScaleFactor, (size.width - blockWidth) / 2), item.inset.top, blockWidth, size.height - item.inset.bottom - item.inset.top)
        transition.updateFrame(view: self.containerView, frame: rect)
        self.containerView.customCornerRadius = item.cardLayout?.cornerRadius
        self.containerView.setCorners(item.cardCorners, animated: transition.isAnimated, frame: rect)
        transition.updateFrame(layer: borderView, frame: NSMakeRect(item.viewType.innerInset.left + additionBorderInset, containerView.frame.height - .borderSize, containerView.frame.width - item.viewType.innerInset.left - item.viewType.innerInset.right - additionBorderInset, .borderSize))
    }

    var additionBorderInset: CGFloat {
        return 0
    }

    override func set(item: HostedRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? PeerInfoRowItem else {
            return
        }
        borderView.isHidden = !item.hasBorder
    }
}
