import Cocoa
import TGUIKit
import Localization
import TelegramTheme

class SearchSettingsEmptyItem: TableRowItem {
    let textLayout:TextViewLayout
    override init(_ initialSize:NSSize) {
        textLayout = TextViewLayout(.initialize(string: strings().settingsSearchEmptyItem, color: theme.colors.grayText, font: .normal(.title)), alignment: .center)
        super.init(initialSize)
    }
    
    override var height: CGFloat {
        if let table = table {
            return table.frame.height
        } else {
            return initialSize.height
        }
    }
    
    override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        return true
    }
    
    override func viewClass() -> AnyClass {
        return SearchSettingsEmptyView.self
    }
    
    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(textLayout.attributedString)
    }
    
    override var accessibilityRole: NSAccessibility.Role? {
        return .staticText
    }
    
    override var accessibilityIncludesChildren: Bool {
        return false
    }
}

class SearchSettingsEmptyView : TableRowView {
    private let textView:TextView = TextView()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        textView.isSelectable = false
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func updateColors() {
        super.updateColors()
    }
    
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }
    
    override func layout() {
        super.layout()
        if let item = item as? SearchSettingsEmptyItem {
            item.textLayout.measure(width: frame.width - 60)
            textView.update(item.textLayout)
            textView.center()
        }
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        needsLayout = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
