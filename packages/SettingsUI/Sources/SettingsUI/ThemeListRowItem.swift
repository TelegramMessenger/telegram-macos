import Cocoa
import TGUIKit
import TelegramCore
import ColorPalette
import Postbox
import SwiftSignalKit
import Localization
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AlertsUI
import LocalAnimations
import TelegramIconsTheme
import FoundationUtils
import TelegramMediaUtils
import TelegramLinks
import ThemeSettings
import ChatHistoryModel
import FilePanels
import WallpaperUI


private final class HorizontalThemeFirstItem : GeneralRowItem {
    public override var width: CGFloat {
        return 5
    }
    public override var height: CGFloat {
        return 5
    }
    public override func viewClass() -> AnyClass {
        return HorizontalRowView.self
    }
    public override var accessibilityIsSpacer: Bool {
        return true
    }
}

private final class ThemeCachedItem {
    public let source: InstallThemeSource
    public init(source: InstallThemeSource) {
        self.source = source
    }
}

private let cache:NSCache<NSNumber, ThemeCachedItem> = NSCache()

private final class HorizontalThemeItem : GeneralRowItem {
    fileprivate let themeType: ThemeSource
    fileprivate let titleLayout: TextViewLayout
    fileprivate let selected: Bool
    fileprivate let theme: TelegramPresentationTheme
    fileprivate let context: any AccountContextProtocol
    fileprivate let togglePalette: (InstallThemeSource)->Void
    fileprivate let menuItems: (ThemeSource)->[ContextMenuItem]
    fileprivate let isNew: Bool
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, theme: TelegramPresentationTheme, themeType: ThemeSource, selected: Bool, isNew: Bool = false, togglePalette: @escaping(InstallThemeSource)->Void, menuItems: @escaping(ThemeSource)->[ContextMenuItem]) {
        self.themeType = themeType
        self.selected = selected
        self.isNew = isNew
        self.theme = theme
        self.menuItems = menuItems
        self.togglePalette = togglePalette
        self.context = context
        let attr: NSAttributedString
        switch themeType {
        case let .local(palette, _):
            attr = .initialize(string: localizedString("AppearanceSettings.ColorTheme.\(palette.name)"), color: selected ? theme.colors.accent : theme.colors.text, font: selected ? .medium(12) : .normal(12))
        case let .cloud(cloud):
            attr = .initialize(string: cloud.title, color: selected ? theme.colors.accent : theme.colors.text, font: selected ? .medium(12) : .normal(12))
        }
        self.titleLayout = TextViewLayout(attr, maximumNumberOfLines: 1, truncationType: .end, alignment: .center, alwaysStaticItems: true)
        self.titleLayout.measure(width: 80)
        super.init(initialSize, height: 90, stableId: stableId)
    }
    
    
    public override func viewClass() -> AnyClass {
        return HorizontalThemeView.self
    }
    
    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }
    
    public override var accessibilityRole: NSAccessibility.Role? {
        return .radioButton
    }
    
    public override var accessibilityToggleState: Bool? {
        return selected
    }
    
    public override var accessibilityIncludesChildren: Bool {
        return false
    }
    
    public override func accessibilityPerformPress() -> Bool {
        return (view as? HorizontalThemeView)?.accessibilityPressOverlay() ?? false
    }
    
    public override var width: CGFloat {
        return 100
    }
}

public struct LocalPaletteWithReference {
    public let palette: ColorPalette
    public let cloud: TelegramTheme?
    public init(palette: ColorPalette, cloud: TelegramTheme?) {
        self.palette = palette
        self.cloud = cloud
    }
    public func withAccentColor(_ color: PaletteAccentColor) -> LocalPaletteWithReference {
        return LocalPaletteWithReference(palette: self.palette.withAccentColor(color), cloud: self.cloud)
    }
}

private final class HorizontalThemeView : HorizontalRowView {
    private let containerView = View(frame: NSMakeRect(0, 26, 100, 74))
    private let holderView: View = View()
    private let selectionView: View = View()
    private let imageView = TransformImageView(frame: NSMakeRect(0, 0, 80, 60))
    private let nameView: TextView = TextView()
    private let overlay: Control = Control()
    private let progressIndicator = ProgressIndicator(frame: NSMakeRect(0, 0, 20, 20))
    private let disposable = MetaDisposable()
    private var newBadge: ImageView?
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(containerView)
        nameView.userInteractionEnabled = false
        nameView.isSelectable = false
        containerView.addSubview(nameView)
        containerView.addSubview(holderView)
        containerView.addSubview(imageView)
        containerView.addSubview(selectionView)
        containerView.addSubview(overlay)
        holderView.addSubview(progressIndicator)
        selectionView.layer?.cornerRadius = 10
        selectionView.layer?.borderWidth = 2.5
        holderView.layer?.cornerRadius = 10
    }
    
    fileprivate func accessibilityPressOverlay() -> Bool {
        overlay.send(event: .Click)
        return true
    }
    
    public override func set(item: TableRowItem, animated: Bool) {
        
        
        super.set(item: item, animated: animated)
        
        guard let item = item as? HorizontalThemeItem else {
            return
        }
        
        overlay.removeAllHandlers()
        overlay.setAccessibilityLabel(TGUIKitAccessibility.spokenText(item.titleLayout.attributedString))
        let key = PhotoCacheKeyEntry.theme(item.themeType, item.theme.bubbled, .general)
        var cachedData: InstallThemeSource? = cache.object(forKey: .init(value: key.hashValue))?.source
        
        overlay.set(handler: { [weak item] _ in
            if let cachedData = cachedData {
                item?.togglePalette(cachedData)
            }
        }, for: .Click)
        
        overlay.contextMenu = { [weak item] in
            if let item = item {
                let items = item.menuItems(item.themeType)
                let menu = ContextMenu()
                for item in items {
                    menu.addItem(item)
                }
                return menu
            } else {
                return nil
            }
        }
        
        progressIndicator.progressColor = item.theme.colors.grayIcon
        
        let signal = themeAppearanceThumbAndData(context: item.context, bubbled: item.theme.bubbled, parent: item.theme.colors, source: item.themeType) |> deliverOnMainQueue
        
        self.imageView.setSignal(signal: cachedThemeThumb(source: item.themeType, bubbled: item.theme.bubbled), clearInstantly: false)

        var animated: Bool = !self.imageView.hasImage
        
        switch item.themeType {
        case .local:
            progressIndicator.isHidden = true
            animated = false
            self.imageView.layer?.contentsGravity = .resize
        case let .cloud(cloud):
            progressIndicator.isHidden = self.imageView.hasImage
            self.imageView.layer?.contentsGravity = cloud.file != nil ? .resize : .center
        }
        
        disposable.set(signal.start(next: { [weak self] image, data in
            self?.imageView.setSignal(signal: .single(image), clearInstantly: true, animate: animated)
            self?.progressIndicator.isHidden = true
            cacheThemeThumb(image, source: item.themeType, bubbled: item.theme.bubbled)
            let key = PhotoCacheKeyEntry.theme(item.themeType, item.theme.bubbled, .general)
            cache.setObject(ThemeCachedItem(source: data), forKey: .init(value: key.hashValue))
            cachedData = data
        }))
        
        
        selectionView.layer?.borderWidth = item.selected ? 2 : 1

        if item.isNew {
            let badge = self.newBadge ?? ImageView()
            if self.newBadge == nil {
                badge.isEventLess = true
                containerView.addSubview(badge, positioned: .below, relativeTo: overlay)
                self.newBadge = badge
            }
            badge.image = generateTextIcon_NewBadge(bgColor: item.theme.colors.accent, textColor: item.theme.colors.underSelectedColor)
            badge.sizeToFit()
        } else if let badge = self.newBadge {
            performSubviewRemoval(badge, animated: animated, scale: true)
            self.newBadge = nil
        }

        nameView.update(item.titleLayout)
        needsLayout = true
    }
    
    public override var backdorColor: NSColor {
        guard let item = item as? HorizontalThemeItem else {
            return theme.colors.background
        }
        return item.theme.colors.background
    }
    
    public override func updateColors() {
        guard let item = item as? HorizontalThemeItem else {
            return
        }
        backgroundColor = backdorColor
        selectionView.layer?.borderColor = item.selected ? item.theme.colors.accentSelect.cgColor : item.theme.colors.border.cgColor
        containerView.backgroundColor = backdorColor
        switch item.themeType {
        case .local:
            holderView.backgroundColor = item.theme.colors.grayBackground
        case let .cloud(cloud):
            holderView.backgroundColor = cloud.file != nil ? item.theme.colors.grayBackground : item.theme.colors.background
        }
        containerView.backgroundColor = backdorColor
    }
    
    public override func layout() {
        super.layout()
        holderView.frame = NSMakeRect(10, 0, 80, 55)
        selectionView.frame = NSMakeRect(10, 0, 80, 55)
        imageView.frame = NSMakeRect(11, 1, 78, 53)
        overlay.frame = NSMakeRect(10, 0, 80, 55)
        if let badge = newBadge {
            badge.setFrameOrigin(NSMakePoint(90 - badge.frame.width - 4, 4))
        }
        nameView.centerX(y: containerView.frame.height - nameView.frame.height)
        progressIndicator.center()
    }
    
    
    deinit {
        disposable.dispose()
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}



public class ThemeListRowItem: GeneralRowItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let theme: TelegramPresentationTheme
    fileprivate let cloudThemes:[TelegramTheme]
    fileprivate let local:[LocalPaletteWithReference]
    fileprivate let togglePalette: (InstallThemeSource)->Void
    fileprivate let menuItems: (ThemeSource)->[ContextMenuItem]
    fileprivate let selected: ThemeSource
    fileprivate let newPaletteName: String?
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, theme: TelegramPresentationTheme, selected: ThemeSource, local:[LocalPaletteWithReference], cloudThemes:[TelegramTheme], viewType: GeneralViewType, newPaletteName: String? = nil, togglePalette: @escaping(InstallThemeSource)->Void, menuItems: @escaping(ThemeSource)->[ContextMenuItem]) {
        self.newPaletteName = newPaletteName
        self.context = context
        self.theme = theme
        self.local = local
        self.selected = selected
        self.cloudThemes = cloudThemes
        self.togglePalette = togglePalette
        self.menuItems = menuItems
        super.init(initialSize, height: 74 + viewType.innerInset.top + viewType.innerInset.bottom, stableId: stableId, viewType: viewType)
    }
    
    public override func viewClass() -> AnyClass {
        return ThemeListRowView.self
    }
    
    public override var accessibilityLabel: String? {
        return strings().voiceOverCommonTheme
    }
}


private final class ThemeListRowView : GeneralContainableRowView {
    private let tableView = HorizontalTableView(frame: NSZeroRect)
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.addSubview(self.tableView)
    }
    
    
   
    public override var backdorColor: NSColor {
        guard let item = item as? ThemeListRowItem else {
            return theme.colors.background
        }
        return item.theme.colors.background
    }
    
    public override func layout() {
        super.layout()
        guard let item = item as? ThemeListRowItem else {
            return
        }
        
        let innerInset = item.viewType.innerInset
        
        self.tableView.frame = NSMakeRect(0, innerInset.top, self.containerView.frame.width, self.containerView.frame.height - innerInset.bottom - innerInset.top)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func set(item: TableRowItem, animated: Bool = false) {
        
        let previous: ThemeListRowItem? = self.item as? ThemeListRowItem
        super.set(item: item, animated: animated)
        
        guard let item = item as? ThemeListRowItem else {
            return
        }
        
        self.tableView.getBackgroundColor = {
            item.theme.colors.background
        }
                
        self.layout()
        
        if previous?.cloudThemes == item.cloudThemes && previous?.theme == item.theme && item.selected == previous?.selected && previous?.newPaletteName == item.newPaletteName {
            return
        }
        
        let reloadAnimated = animated && previous?.cloudThemes.count != item.cloudThemes.count

        tableView.beginTableUpdates()
        tableView.removeAll(animation: reloadAnimated ? .effectFade : .none)
        _ = tableView.addItem(item: HorizontalThemeFirstItem(tableView.frame.size), animation: reloadAnimated ? .effectFade : .none)
        
        let localPalettes:[LocalPaletteWithReference] = item.local
        var scrollItem:HorizontalThemeItem? = nil
        for palette in localPalettes {
            let selected: Bool
            switch item.selected {
            case let .local(local, _):
                selected = local.parent == palette.palette.parent
            default:
                selected = false
            }
            let item = HorizontalThemeItem(tableView.frame.size, stableId: palette.palette.name, context: item.context, theme: item.theme, themeType: .local(palette.palette, palette.cloud), selected: selected, isNew: palette.palette.name == item.newPaletteName, togglePalette: item.togglePalette, menuItems: item.menuItems)
            _ = tableView.addItem(item: item)
            if item.selected && scrollItem == nil {
                scrollItem = item
            }
        }
        
        for cloud in item.cloudThemes {
            let selected: Bool
            switch item.selected {
            case let .cloud(theme):
                selected = theme.id == cloud.id
            default:
                selected = false
            }
            let item = HorizontalThemeItem(tableView.frame.size, stableId: cloud.id, context: item.context, theme: item.theme, themeType: .cloud(cloud), selected: selected, togglePalette: item.togglePalette, menuItems: item.menuItems)
            _ = tableView.addItem(item: item, animation: reloadAnimated ? .effectFade : .none)
            if item.selected && scrollItem == nil {
                scrollItem = item
            }
        }
        
        _ = tableView.addItem(item: HorizontalThemeFirstItem(tableView.frame.size), animation: reloadAnimated ? .effectFade : .none)
        _ = tableView.addItem(item: HorizontalThemeFirstItem(tableView.frame.size), animation: reloadAnimated ? .effectFade : .none)
        tableView.endTableUpdates()
        
        if let item = scrollItem {
            self.tableView.scroll(to: .center(id: item.stableId, innerId: nil, animated: reloadAnimated, focus: .init(focus: false), inset: 0), toVisible: true)
        }
    }
}
