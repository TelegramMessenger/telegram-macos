import Foundation
import TGUIKit
import TelegramTheme
import Localization
import Cocoa


public final class EmojiTabsItem: TableRowItem {
    public let segments: [EmojiSegment]
    public let selected: EmojiSegment?
    public let select:(EmojiSegment)->Void
    private let _stableId: AnyHashable
    public let presentation: TelegramPresentationTheme?
    public let tint: NSColor?
    public init(_ initialSize: NSSize, stableId: AnyHashable, segments:[EmojiSegment], selected: EmojiSegment?, select:@escaping(EmojiSegment)->Void, presentation: TelegramPresentationTheme?, tint: NSColor? = nil) {
        self.tint = tint
        self._stableId = stableId
        self.segments = segments
        self.selected = selected
        self.select = select
        self.presentation = presentation
        super.init(initialSize)
    }
    
    public override var stableId: AnyHashable {
        return _stableId
    }
    
    public override var width: CGFloat {
        return 36
    }
    
    public override var height: CGFloat {
        return isSelected ? CGFloat(min(segments.count, 4)) * width : width
    }
    
    public override func viewClass() -> AnyClass {
        return EmojiTabsView.self
    }
    
    public override var accessibilityLabel: String? {
        return strings().voiceOverCommonEmoji
    }
}


private final class EmojiTabsView: HorizontalRowView {
    
    private final class SegmentsView : View {
        private let container = View()
        private var scrollOffset: CGFloat?

        override func scrollWheel(with event: NSEvent) {
            guard frame.width > frame.height else {
                super.scrollWheel(with: event)
                return
            }

            let direction: CGFloat = System.isScrollInverted ? -1 : 1
            let offset = (scrollOffset ?? container.frame.minX) + direction * (event.scrollingDeltaX + event.scrollingDeltaY)
            scrollOffset = min(0, max(offset, frame.width - container.frame.width))
            updateLayout(size: frame.size, transition: .immediate)
        }

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(container)
            container.layer?.cornerRadius = 18
            self.layer?.cornerRadius = 18
        }

        func update(item: EmojiTabsItem) {
            let theme = item.presentation ?? theme

            container.backgroundColor = .clear

            
            while container.subviews.count < item.segments.count {
                let button = ImageButton()
                for state: ControlState in [.Normal, .Hover, .Highlight] {
                    button.set(additionBackgroundMultiplier: 5.0 / 6.0, for: state)
                }
                button.set(cornerRadius: .half, for: .Highlight)
                container.addSubview(button)
            }
            
            while container.subviews.count > item.segments.count {
                container.subviews.last?.removeFromSuperview()
            }
            
            var tabIcons:[CGImage] = []
            tabIcons.append(theme.icons.emojiRecentTab)
            tabIcons.append(theme.icons.emojiSmileTab)
            tabIcons.append(theme.icons.emojiNatureTab)
            tabIcons.append(theme.icons.emojiFoodTab)
            tabIcons.append(theme.icons.emojiSportTab)
            tabIcons.append(theme.icons.emojiCarTab)
            tabIcons.append(theme.icons.emojiObjectsTab)
            tabIcons.append(theme.icons.emojiSymbolsTab)
            tabIcons.append(theme.icons.emojiFlagsTab)
            
            if let tint = item.tint {
                tabIcons = tabIcons.map { $0._NSImage.precomposed(tint) }
            }

            var tabIconsSelected:[CGImage] = []
            tabIconsSelected.append(theme.icons.emojiRecentTabActive)
            tabIconsSelected.append(theme.icons.emojiSmileTabActive)
            tabIconsSelected.append(theme.icons.emojiNatureTabActive)
            tabIconsSelected.append(theme.icons.emojiFoodTabActive)
            tabIconsSelected.append(theme.icons.emojiSportTabActive)
            tabIconsSelected.append(theme.icons.emojiCarTabActive)
            tabIconsSelected.append(theme.icons.emojiObjectsTabActive)
            tabIconsSelected.append(theme.icons.emojiSymbolsTabActive)
            tabIconsSelected.append(theme.icons.emojiFlagsTabActive)
            
            let selectionColor = pickerSelectionColor(theme: theme)
            let views = container.subviews.compactMap { $0 as? ImageButton }
            for (i, segment) in item.segments.enumerated() {
                let button = views[i]
                let isSelected = item.isSelected && (item.selected == segment || (item.selected == nil && i == 0))
                button.frame = NSMakeRect(CGFloat(i) * item.width, 0, item.width, item.width)
                button.set(image: tabIcons[segment.hashValue], for: .Normal)
                let selectedIcon = tabIconsSelected[segment.hashValue]._NSImage.precomposed(theme.colors.text)
                button.set(image: selectedIcon, for: .Highlight)
                button.setAccessibilityLabel(segment.localizedString)
                button.set(additionBackgroundColor: isSelected ? selectionColor : .clear, for: .Highlight)
                button.isSelected = isSelected
                button.userInteractionEnabled = item.isSelected
                button.removeAllHandlers()
                button.set(handler: { [weak item] _ in
                    item?.select(segment)
                }, for: .Click)
            }
            self.scrollOffset = nil
        }
        
        override func layout() {
            super.layout()
            updateLayout(size: self.frame.size, transition: .immediate)
        }
        
        func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            let contentWidth = container.subviewsWidthSize.width
            let selected = container.subviews.first(where: { ($0 as? ImageButton)?.isSelected == true })
            let offset = scrollOffset ?? selected.map { size.width / 2 - $0.frame.midX } ?? 0
            let snappedOffset = size.height > 0 ? (offset / size.height).rounded() * size.height : 0
            let x = min(0, max(snappedOffset, size.width - contentWidth))
            transition.updateFrame(view: container, frame: NSMakeRect(x, 0, contentWidth, size.height))
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    private var segments:SegmentsView = SegmentsView(frame: .zero)
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
        addSubview(segments)
    }
    
    
    override func layout() {
        super.layout()
        guard let item = item as? EmojiTabsItem else {
            return
        }
        segments.frame = NSMakeRect(0, 0, item.height, item.width)
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? EmojiTabsItem else {
            return
        }
        let transiton: ContainedViewLayoutTransition
        if animated {
            transiton = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transiton = .immediate
        }
        let rect = NSMakeRect(0, 0, item.height, item.width)
        
        self.segments.update(item: item)
        
        self.segments.updateLayout(size: rect.size, transition: transiton)
        transiton.updateFrame(view: self.segments, frame: rect)
        
    }
}
