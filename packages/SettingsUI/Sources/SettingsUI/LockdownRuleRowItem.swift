import Cocoa
import GeneralRows
import TGUIKit
import TelegramTheme

final class LockdownRuleRowItem: GeneralRowItem {
    fileprivate let title: String
    fileprivate let subtitle: String
    fileprivate let titles: [String]
    fileprivate let selectedIndex: Int
    fileprivate let select: (Int) -> Void
    fileprivate let titleLayout: TextViewLayout
    fileprivate let subtitleLayout: TextViewLayout
    fileprivate let segmentWidth: CGFloat
    fileprivate var stacked = false

    init(_ initialSize: NSSize, stableId: AnyHashable, title: String, subtitle: String, titles: [String], selectedIndex: Int, viewType: GeneralViewType, select: @escaping (Int) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.titles = titles
        self.selectedIndex = selectedIndex
        self.select = select
        self.titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .normal(.title)), maximumNumberOfLines: 2)
        self.subtitleLayout = TextViewLayout(.initialize(string: subtitle, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 2)
        self.segmentWidth = CGFloat(titles.count) * 68 + 6
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let insets = viewType.innerInset
        let available = max(0, blockWidth - insets.left - insets.right)
        stacked = available - segmentWidth - 16 < 180
        let textWidth = max(0, stacked ? available : available - segmentWidth - 16)
        titleLayout.measure(width: textWidth)
        subtitleLayout.measure(width: textWidth)
        return result
    }

    fileprivate var textHeight: CGFloat {
        return titleLayout.layoutSize.height + 4 + subtitleLayout.layoutSize.height
    }

    override var height: CGFloat {
        let contentHeight = stacked ? textHeight + 12 + FilledGlassSegmentView.compactHeight : max(textHeight, FilledGlassSegmentView.compactHeight)
        return viewType.innerInset.top + contentHeight + viewType.innerInset.bottom
    }

    override func viewClass() -> AnyClass {
        return LockdownRuleRowView.self
    }

    override var accessibilityLabel: String? {
        return title
    }

    override var accessibilityValue: String? {
        return titles.indices.contains(selectedIndex) ? titles[selectedIndex] : nil
    }

    override var accessibilityHelp: String? {
        return subtitle
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .radioGroup
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        let select = self.select
        return titles.enumerated().filter { $0.offset != selectedIndex }.map { index, title in
            NSAccessibilityCustomAction(name: title) {
                select(index)
                return true
            }
        }
    }
}

private final class LockdownRuleRowView: GeneralContainableRowView {
    private let titleView = TextView()
    private let subtitleView = TextView()
    private let segments = FilledGlassSegmentView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [titleView, subtitleView] {
            view.isSelectable = false
            view.userInteractionEnabled = false
            view.isAccessibilityDecorative = true
            addSubview(view)
        }
        segments.isCompact = true
        addSubview(segments)
        segments.didSelect = { [weak self] index in
            (self?.item as? LockdownRuleRowItem)?.select(index)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? LockdownRuleRowItem else {
            return
        }
        titleView.update(item.titleLayout)
        subtitleView.update(item.subtitleLayout)
        segments.update(titles: item.titles, selectedIndex: item.selectedIndex, animated: animated)
        needsLayout = true
    }

    override func updateColors() {
        super.updateColors()
        segments.updateLocalizationAndTheme(theme: theme)
    }

    override func layout() {
        super.layout()
        guard let item = item as? LockdownRuleRowItem else {
            return
        }
        let insets = item.viewType.innerInset
        let textY = item.stacked ? insets.top : floorToScreenPixels(backingScaleFactor, (containerView.frame.height - item.textHeight) / 2)
        titleView.update(item.titleLayout, origin: NSMakePoint(insets.left, textY))
        subtitleView.update(item.subtitleLayout, origin: NSMakePoint(insets.left, titleView.frame.maxY + 4))
        let width = min(item.segmentWidth, max(0, containerView.frame.width - insets.left - insets.right))
        let segmentY = item.stacked ? subtitleView.frame.maxY + 12 : floorToScreenPixels(backingScaleFactor, (containerView.frame.height - FilledGlassSegmentView.compactHeight) / 2)
        segments.frame = NSMakeRect(containerView.frame.width - insets.right - width, segmentY, width, FilledGlassSegmentView.compactHeight)
    }
}
