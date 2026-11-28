import Cocoa
import TGUIKit
import TelegramTheme
import GeneralRows

public final class WalletTabsRowItem: GeneralRowItem {
    fileprivate let titles: [String]
    fileprivate let selectedIndex: Int
    fileprivate let callback: (Int) -> Void

    public init(_ initialSize: NSSize, stableId: AnyHashable, titles: [String], selectedIndex: Int, viewType: GeneralViewType, callback: @escaping (Int) -> Void) {
        self.titles = titles
        self.selectedIndex = selectedIndex
        self.callback = callback
        super.init(initialSize, height: FilledGlassSegmentView.height, stableId: stableId, viewType: viewType)
    }

    public override func viewClass() -> AnyClass {
        return WalletTabsRowView.self
    }

    public override var accessibilityLabel: String? {
        guard titles.indices.contains(selectedIndex) else {
            return titles.joined(separator: ", ")
        }
        return titles[selectedIndex]
    }

    public override var accessibilityIncludesChildren: Bool {
        return false
    }

    public override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        let callback = self.callback
        return titles.enumerated().map { index, title in
            return NSAccessibilityCustomAction(name: title, handler: {
                callback(index)
                return true
            })
        }
    }
}

private final class WalletTabsRowView: GeneralRowView {
    private let tabsView = FilledGlassSegmentView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.zPosition = 1
        addSubview(tabsView)

        tabsView.didSelect = { [weak self] index in
            (self?.item as? WalletTabsRowItem)?.callback(index)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)

        guard let item = item as? WalletTabsRowItem else {
            return
        }
        tabsView.update(titles: item.titles, selectedIndex: item.selectedIndex, animated: animated)
        needsLayout = true
    }

    override func updateColors() {
        super.updateColors()
        tabsView.updateLocalizationAndTheme(theme: theme)
    }

    override func layout() {
        super.layout()
        guard let item = item as? GeneralRowItem else {
            return
        }
        tabsView.frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (frame.width - item.blockWidth) / 2), 0, item.blockWidth, FilledGlassSegmentView.height)
    }
}
