import Foundation
import TGUIKit
import TelegramCore
import AppKit
import SwiftSignalKit
import Postbox
import ObjcUtils
import Accelerate
import TelegramMedia
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import LocalAnimations
import GeneralRows
import PremiumStatusUI
import InputView
import InlineStickerLayer

private let largeReactionHoldDuration: Double = 0.8

private func isSameEmojiEntry(_ lhs: EmojiesSectionRowItem.Item?, _ rhs: EmojiesSectionRowItem.Item?) -> Bool {
    guard let lhs, let rhs, lhs.rect == rhs.rect else {
        return false
    }
    switch (lhs, rhs) {
    case let (.item(_, lhsItem, _, _), .item(_, rhsItem, _, _)):
        return lhsItem.file.fileId == rhsItem.file.fileId
    case (.more, .more):
        return true
    default:
        return false
    }
}

public final class EmojiesSectionRowItem : GeneralRowItem {
    
    public enum Item : Equatable {
        case item(rect: NSRect, item: StickerPackItem, lock: Bool, selected: SelectedItem.Selection?)
        case more(rect: NSRect, count: Int)
        case placeholder(rect: NSRect)
        
        public var rect: NSRect {
            switch self {
            case let .item(rect, _, _, _):
                return rect
            case let .more(rect, _):
                return rect
            case let .placeholder(rect):
                return rect
            }
        }
        
        public var isPlaceholder: Bool {
            if case .placeholder = self {
                return true
            }
            return false
        }
        
        public var lock: Bool {
            switch self {
            case let .item(_, _, lock, _):
                return lock
            default:
                return false
            }
        }
        
        public var selection: SelectedItem.Selection? {
            switch self {
            case let .item(_, _, _, selection):
                return selection
            default:
                return nil
            }
        }
        
        public var item: StickerPackItem? {
            switch self {
            case let .item(_, item, _, _):
                return item
            default:
                return nil
            }
        }
    }
    
    public struct SelectedItem : Equatable {
        public enum Selection : Equatable {
            case normal
            case transparent
        }
        public enum Source : Equatable {
            case builtin(String)
            case custom(Int64)
        }
        public let source : Source
        public let type: Selection
        public let index: Int?
        public init(source: Source, type: Selection, index: Int? = nil) {
            self.source = source
            self.type = type
            self.index = index
        }
        
        public func isEqual(to file: TelegramMediaFile) -> Bool {
            switch self.source {
            case let .custom(fileId):
                return file.fileId.id == fileId
            case let .builtin(emoji):
                return file.stickerText == emoji
            }
        }
    }
    
    public private(set) var items: [Item] = []
    private(set) var cellGrid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 1, count: 0)
    private let _items: [StickerPackItem]
    public internal(set) var selectedItems: [SelectedItem]
    public let stickerItems: [StickerPackItem]
    public let context: any AccountContextProtocol
    public let callback:(StickerPackItem, StickerPackCollectionInfo?, Int32?, NSRect?)->Void
    public let largeCallback: (() -> ((StickerPackItem, NSRect?) -> Void)?)?
    public let drag: ((StickerPackItem, EntertainmentStickerDrag) -> Bool)?
    public let itemSize: NSSize
    public let info: StickerPackCollectionInfo?
    public let viewSet: ((StickerPackCollectionInfo)->Void)?
    
    public let nameLayout: TextViewLayout?
    public private(set) var sectionLayout: TextViewLayout?

    public let isPremium: Bool
    public let revealed: Bool
    public let showAllItems:(()->Void)?
    
    public let installed: Bool
    
    public let unlockText: (String, Bool, Bool)?
    
    public let openPremium:(()->Void)?
    public let installPack:((StickerPackCollectionInfo, [StickerPackItem])->Void)?

    public enum Mode {
        case panel
        case preview
        case reactions
        case statuses
        case topic
        case backgroundIcon
        case channelReactions
        case channelStatus
        case defaultTags
        case messageEffects
    }
    public let mode: Mode
    public let color: NSColor?
    public let uniqueGifts: [StarGift.UniqueGift]
    public let removeRecent: ((MediaId) -> Void)?
    let totalCount: Int?
    private let windowBase: EmojiPanelWindowRef?
    private(set) var windowRef: EmojiPanelWindowRef?
    private let emojiStatusAction = EmojiStatusMenuAction()
    public convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, revealed: Bool, installed: Bool, info: StickerPackCollectionInfo?, items: [StickerPackItem], isBig: Bool = false, groupEmojiPack: Bool = false, mode: Mode = .panel, selectedItems:[SelectedItem] = [], color: NSColor? = nil, callback:@escaping(StickerPackItem, StickerPackCollectionInfo?, Int32?, NSRect?)->Void, largeCallback: (() -> ((StickerPackItem, NSRect?) -> Void)?)? = nil, drag: ((StickerPackItem, EntertainmentStickerDrag) -> Bool)? = nil, viewSet:((StickerPackCollectionInfo)->Void)? = nil, showAllItems:(()->Void)? = nil, openPremium:(()->Void)? = nil, installPack:((StickerPackCollectionInfo, [StickerPackItem])->Void)? = nil, ignorePremium: Bool = false, uniqueGifts: [StarGift.UniqueGift] = [], removeRecent: ((MediaId) -> Void)? = nil) {
        self.init(initialSize, stableId: stableId, context: context, revealed: revealed, installed: installed, info: info, items: items, totalCount: nil, hasPremium: nil, windowRef: nil, isBig: isBig, groupEmojiPack: groupEmojiPack, mode: mode, selectedItems: selectedItems, color: color, callback: callback, largeCallback: largeCallback, drag: drag, viewSet: viewSet, showAllItems: showAllItems, openPremium: openPremium, installPack: installPack, ignorePremium: ignorePremium, uniqueGifts: uniqueGifts, removeRecent: removeRecent)
    }
    
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, revealed: Bool, installed: Bool, info: StickerPackCollectionInfo?, items: [StickerPackItem], totalCount: Int?, hasPremium: Bool?, windowRef: EmojiPanelWindowRef?, isBig: Bool = false, groupEmojiPack: Bool = false, mode: Mode = .panel, selectedItems:[SelectedItem] = [], color: NSColor? = nil, callback:@escaping(StickerPackItem, StickerPackCollectionInfo?, Int32?, NSRect?)->Void, largeCallback: (() -> ((StickerPackItem, NSRect?) -> Void)?)? = nil, drag: ((StickerPackItem, EntertainmentStickerDrag) -> Bool)? = nil, viewSet:((StickerPackCollectionInfo)->Void)? = nil, showAllItems:(()->Void)? = nil, openPremium:(()->Void)? = nil, installPack:((StickerPackCollectionInfo, [StickerPackItem])->Void)? = nil, ignorePremium: Bool = false, uniqueGifts: [StarGift.UniqueGift] = [], removeRecent: ((MediaId) -> Void)? = nil) {
        self.totalCount = totalCount.map { max($0, items.count) }
        self.windowBase = windowRef
        self.windowRef = windowRef
        self.itemSize = isBig ? NSMakeSize(66, 60) : NSMakeSize(40, 34)
        self.info = info
        self.mode = mode
        self.color = color
        self.uniqueGifts = uniqueGifts
        self.removeRecent = removeRecent
        self._items = items
        self.viewSet = viewSet
        self.installed = installed
        self.revealed = revealed
        self.selectedItems = selectedItems
        self.stickerItems = items
        self.showAllItems = showAllItems
        self.openPremium = openPremium
        self.installPack = installPack
        self.isPremium = (hasPremium ?? items.contains(where: { $0.file.isPremiumEmoji })) && stableId != AnyHashable(0) && mode != .channelReactions && !groupEmojiPack && !ignorePremium
       
        
        self.context = context
        self.callback = callback
        self.largeCallback = largeCallback
        self.drag = drag
        
        if !uniqueGifts.isEmpty {
            let layout = TextViewLayout(.initialize(string: strings().emojiCollectibles, color: theme.colors.grayText, font: .normal(12)), maximumNumberOfLines: 1, alwaysStaticItems: true)
            self.nameLayout = layout
        } else if stableId != AnyHashable(0), let info = info, !info.title.isEmpty {
            let text = info.title.uppercased()
            if groupEmojiPack {
                sectionLayout = .init(.initialize(string: strings().emojiSectionGroupEmoji, color: theme.colors.grayText, font: .normal(12)), maximumNumberOfLines: 1, alignment: .center, alwaysStaticItems: true)
            }
            let layout = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .normal(12)), maximumNumberOfLines: 1, alwaysStaticItems: true)
            self.nameLayout = layout
        } else {
            self.nameLayout = nil
        }
        
        if let _ = info {
            switch mode {
            case .panel, .reactions, .statuses, .topic, .backgroundIcon, .defaultTags:
                if isPremium && !context.isPremium {
                    if installed {
                        self.unlockText = (strings().emojiPackRestore, true, true)
                    } else {
                        self.unlockText = (strings().emojiPackUnlock, true, true)
                    }
                } else if !installed {
                    self.unlockText = (strings().emojiPackAdd, false, true)
                } else {
                    self.unlockText = nil
                }
            case .channelReactions, .channelStatus, .messageEffects:
                self.unlockText = nil
            case .preview:
                if stableId != AnyHashable(0) {
                    if installed {
                        self.unlockText = (strings().emojiPackAdded, false, false)
                    } else {
                        self.unlockText = (strings().emojiPackAdd, false, true)
                    }
                } else {
                    self.unlockText = nil
                }
            }
            
        } else {
            self.unlockText = nil
        }
        

        
        
        super.init(initialSize, stableId: stableId)
        
        _ = makeSize(initialSize.width)
    }
    
    public override func viewClass() -> AnyClass {
        return EmojiesSectionRowView.self
    }
    
    public override var accessibilityLabel: String? {
        if !uniqueGifts.isEmpty {
            return strings().emojiCollectibles
        }
        if let title = info?.title, !title.isEmpty {
            return title
        }
        return strings().voiceOverCommonEmoji
    }
    
    public override var instantlyResize: Bool {
        return true
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        
        let perline: Int = PanelCellGrid.emojiPerLine(width: width, cellWidth: itemSize.width)
        
        var mapped: [Item] = []
        var point = NSMakePoint(10, 0)
        
        if let totalCount = self.totalCount {
            let collapsible = isPremium && !context.isPremium || !installed
            let statusCap = mode == .statuses && info == nil
            let shown = EmojiPanelRowGeometry.shown(count: totalCount, perLine: perline, collapsible: collapsible, revealed: revealed, statusCap: statusCap)
            let collapsed = collapsible && !revealed && !statusCap && shown.more > 0
            self.windowRef = self.windowBase.map { $0.withWant($0.prefixable && collapsed ? shown.cells : nil) }
            let loaded = Array(_items.prefix(shown.cells))
            for item in loaded {
                let isLocked = mode == .reactions && !context.isPremium && info == nil && item.file._parse().stickerText == nil && item.getStringRepresentationsOfIndexKeys().isEmpty
                let selected = selectedItems.first(where: { $0.isEqual(to: item.file._parse()) })?.type
                let inset: NSPoint = selected != nil ? NSMakePoint(8, 5) : NSMakePoint(2, 2)
                mapped.append(.item(rect: CGRect(origin: point, size: itemSize).insetBy(dx: inset.x, dy: inset.y), item: item, lock: isLocked, selected: selected))
                point.x += itemSize.width
                if mapped.count % perline == 0 {
                    point.y += itemSize.height
                    point.x = 10
                }
            }
            while mapped.count < shown.cells {
                mapped.append(.placeholder(rect: CGRect(origin: point, size: itemSize).insetBy(dx: 2, dy: 2)))
                point.x += itemSize.width
                if mapped.count % perline == 0 {
                    point.y += itemSize.height
                    point.x = 10
                }
            }
            if shown.more > 0 {
                mapped.append(.more(rect: CGRect(origin: point, size: itemSize).insetBy(dx: -5, dy: 0), count: shown.more))
            }
            self.items = mapped
            self.cellGrid = PanelCellGrid.emojiRow(width: width, cellSize: itemSize, count: shown.cells)
            self.measureTitle()
            return true
        }
        
        var optimized = (isPremium && !context.isPremium || !installed) && !revealed && _items.count > 3 * perline ? Array(_items.prefix(3 * perline - 1)) : _items
        if mode == .statuses, info == nil, !revealed {
            optimized = Array(_items.prefix(min(_items.count, perline * 5 - 1)))
        }
        for item in optimized {
            
            let isLocked = mode == .reactions && !context.isPremium && info == nil && item.file._parse().stickerText == nil && item.getStringRepresentationsOfIndexKeys().isEmpty
            
            let selected = selectedItems.first(where: { $0.isEqual(to: item.file._parse()) })?.type
            
            let inset: NSPoint
            if selected != nil {
                inset = NSMakePoint(8, 5)
            } else {
                inset = NSMakePoint(2, 2)
            }
            mapped.append(.item(rect: CGRect(origin: point, size: itemSize).insetBy(dx: inset.x, dy: inset.y), item: item, lock: isLocked, selected: selected))
            point.x += itemSize.width
            if mapped.count % perline == 0 {
                point.y += itemSize.height
                point.x = 10
            }
        }
        
        if optimized.count != _items.count {
            mapped.append(.more(rect: CGRect(origin: point, size: itemSize).insetBy(dx: -5, dy: 0), count: _items.count - optimized.count))
        }
        
        self.items = mapped
        self.cellGrid = PanelCellGrid.emojiRow(width: width, cellSize: itemSize, count: optimized.count)
        
        self.measureTitle()
        return true
    }
    
    private func measureTitle() {
        sectionLayout?.measure(width: unlockText != nil ? 200 : 300)

        var name_w: CGFloat = (unlockText != nil ? 200 : 300)
        if let sectionLayout {
            name_w -= (sectionLayout.layoutSize.width + 10)
        }
        nameLayout?.measure(width: name_w)
    }

    
    public override var height: CGFloat {
        var height: CGFloat = 0
        
        if let nameLayout = nameLayout {
            height += nameLayout.layoutSize.height + (unlockText != nil ? 15 : 5)
        }
        
        let perline: CGFloat = floor(max(300, width - 20) / itemSize.width)

        
        height += self.itemSize.height * CGFloat(ceil(CGFloat(items.count) / perline))
        
        if let _ = nameLayout {
            height += 7
        }

        
        return height
    }
    
    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        var items: [ContextMenuItem] = []
        
        let info = self.info
        let context = self.context
        
        var copyItem: ContextMenuItem?
        var setStatus: ContextMenuItem?
        if let view = self.view as? EmojiesSectionRowView, let file = view.itemUnderMouse?.0.file {
            let input: ChatTextInputState
            if let bundle = file.stickerText {
                input = .init(inputText: bundle, selectionRange: 0..<bundle.length, attributes: [])
            } else {
                let text = file.customEmojiText ?? file.stickerText ?? ""
                input = .init(inputText: text, selectionRange: 0..<text.length, attributes: [.animated(0..<text.length, text, file.fileId.id, file, info?.id)])
            }
            copyItem = ContextMenuItem(strings().contextCopy, handler: {
                copyToClipboard(input)
            }, itemImage: MenuAnimation.menu_copy.value)
            
            
        }
        
        if context.isPremium {
            if let view = self.view as? EmojiesSectionRowView, let file = view.itemUnderMouse?.0.file, file.isCustomEmoji {
                switch mode {
                case .panel, .preview:
                    setStatus = .init(strings().emojiContextSetStatus, handler: { [weak self] in
                        guard let self else { return }
                        let window = self.context.window
                        self.emojiStatusAction.perform(context: self.context, file: file, window: window, canPresent: { [weak self, weak window] in
                            guard let self, let window else { return false }
                            return self.context.window === window
                        })
                    }, itemImage: MenuAnimation.menu_smile.value)
                default:
                    setStatus = nil
                }
                
            }
        }
        
        if let view = self.view as? EmojiesSectionRowView, let file = view.itemUnderMouse?.0.file {
            if NSApp.currentEvent?.modifierFlags.contains(.control) == true {
                if file.isAnimatedSticker, let data = MediaBoxContent.read(path: context.account.postbox.mediaBox.resourceStoragePath(file.resource)) {
                    items.append(ContextMenuItem("Copy thumbnail (Dev.)", handler: {
                    _ = getAnimatedStickerThumb(data: data).start(next: { path in
                            if let path = path {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.writeObjects([NSURL(fileURLWithPath: path)])
                            }
                        })
                    }, itemImage: MenuAnimation.menu_copy_media.value))
                }
            }
        }
        
        switch mode {
        case .reactions:
            if let view = self.view as? EmojiesSectionRowView, let file = view.itemUnderMouse?.0.file {
                
                let value: MessageReaction.Reaction
                if let bundle = file.stickerText {
                    value = .builtin(bundle)
                } else {
                    value = .custom(file.fileId.id)
                }
                items.append(ContextMenuItem(strings().chatContextReactionQuick, handler: {
                    context.reactions.updateQuick(value)
                }, itemImage: MenuAnimation.menu_add_to_favorites.value))
                
                if let copyItem = copyItem {
                    items.append(copyItem)
                }
                if let setStatus = setStatus {
                    items.append(setStatus)
                }
            }
            return .single(items)
        case .statuses:
            if let view = self.view as? EmojiesSectionRowView, let item = view.itemUnderMouse {
                if let sticker = item.1.item, let window = view.window {
                    if !sticker.file._parse().mimeType.hasPrefix("bundle") {
                        let hours: [Int32] = [60 * 60,
                                              60 * 60 * 2,
                                              60 * 60 * 8,
                                              60 * 60 * 24 * 1,
                                              60 * 60 * 24 * 2]

                        let wrect = view.contentView.convert(item.1.rect, to: nil)
                        let srect = window.convertToScreen(wrect)
                        
                        let lrect = context.window.convertFromScreen(srect)
                        
                        
                        for hour in hours {
                            items.append(ContextMenuItem(strings().customStatusMenuTimer(timeIntervalString(Int(hour))), handler: { [weak self] in
                                self?.callback(sticker, self?.info, hour, lrect)
                            }))
                        }
                        #if DEBUG
                        if #available(macOS 13, *) {
                            items.append(ContextSeparatorItem())
                            //TODO LANG
                            items.append(ContextMenuItem("Apply for Focus Filter", handler: {
                                _ = updateSomeSettingsInteractively(postbox: context.account.postbox, { current in
                                    var current = current
                                    current.focusIntentStatusActive = sticker.file.fileId.id
                                    return current
                                }).startStandalone()
                                showModalText(for: context.window, text: "This emoji will be used for system Focus Mode")
                            }))
                        }
                        #endif
                    }
                }
            }
            
            return .single(items)
        case .preview:
            if let copyItem = copyItem {
                items.append(copyItem)
            }
            if let setStatus = setStatus {
                items.append(setStatus)
            }
            return .single(items)
        default:
            break
        }
        
        
        
        if let setStatus = setStatus {
            items.append(setStatus)
        }
        
        if let removeRecent = removeRecent, let view = self.view as? EmojiesSectionRowView, let file = view.item(at: location)?.file {
            items.append(ContextMenuItem(strings().searchRemoveFromRecent, handler: {
                removeRecent(file.fileId)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }

        if stableId == AnyHashable(0) || self.viewSet == nil {
            return .single(items)
        }
        
        
        if let info = info, mode == .panel {
            items.append(ContextMenuItem(strings().contextViewEmojiSet, handler: { [weak self] in
                self?.viewSet?(info)
            }, itemImage: MenuAnimation.menu_view_sticker_set.value))
            
            if let copyItem = copyItem {
                items.append(copyItem)
            }
        }
       
      
        
        
//        items.append(ContextMenuItem(strings().emojiContextRemove, handler: {
//            _ = context.engine.stickers.removeStickerPackInteractively(id: info.id, option: .delete).start()
//        }, itemImage: MenuAnimation.menu_delete.value))
//
        return .single(items)
    }
    
    public func animateAppearance(delay: Double, duration: Double, initialPlayers: [Int: LottiePlayerView]) {
        (self.view as? EmojiesSectionRowView)?.animateAppearance(delay: delay, duration: duration, initialPlayers: initialPlayers)
    }
    
    public func invokeLockAction() {
        if let info = info {
            switch mode {
            case .panel, .reactions, .statuses, .topic, .backgroundIcon:
                if isPremium && !context.isPremium {
                    self.openPremium?()
                } else if !installed {
                    self.installPack?(info, self.stickerItems)
                }
            case .channelReactions:
                self.installPack?(info, self.stickerItems)
            case .defaultTags:
                self.installPack?(info, self.stickerItems)
            case .preview:
                self.installPack?(info, self.stickerItems)
            case .channelStatus:
                self.installPack?(info, self.stickerItems)
            case .messageEffects:
                break
            }
            
        }
    }
}



private final class EmojiesSectionRowView : TableRowView, ModalPreviewRowViewProtocol {
    

    
    func fileAtPoint(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        if let item = itemUnderMouse?.1, let file = item.item?.file {
            let emojiReference = file._parse().emojiReference ?? file._parse().stickerReference
            if let emojiReference = emojiReference {
                let reference = FileMediaReference.stickerPack(stickerPack: emojiReference, media: file._parse())
                if file.isVideoSticker && !file._parse().isWebm {
                    return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.gif)), nil)
                } else if file.isAnimatedSticker || file._parse().isWebm || file.isCustomEmoji {
                    return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.animatedSticker)), nil)
                } else if file.isStaticSticker  {
                    return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.sticker)), nil)
                }
            }
        }
        return nil
    }
    
    
    fileprivate final class UnlockView : Control {
        private let gradient: PremiumGradientView = PremiumGradientView(frame: .zero)
        private let textView = TextView()
        private let container = View()
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(gradient)
            container.addSubview(textView)
            addSubview(container)
            scaleOnClick = true
            
            textView.userInteractionEnabled = false
            textView.isSelectable = false
        }
        
        override func layout() {
            super.layout()
            gradient.frame = bounds
            container.center()
            textView.centerY(x: 0)
        }
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(name: String, width: CGFloat, context: any AccountContextProtocol, table: TableView?) -> NSSize {
            let layout = TextViewLayout(.initialize(string: name, color: NSColor.white, font: .medium(12)))
            layout.measure(width: .greatestFiniteMagnitude)
            textView.update(layout)
            
            container.setFrameSize(NSMakeSize(layout.layoutSize.width, layout.layoutSize.height))
            let size = NSMakeSize(container.frame.width + 20, layout.layoutSize.height + 10)
            

            needsLayout = true
            
            return size
        }
    }
    

    fileprivate var unlock: Control?

    
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
    private var locks:[InlineStickerItemLayer.Key : InlineStickerLockLayer] = [:]
    private var selectedLayers:[InlineStickerItemLayer.Key : SimpleLayer] = [:]
    private var orderBadgeLayers:[InlineStickerItemLayer.Key : SimpleLayer] = [:]
    
    private var starsLayer: [InlineStickerItemLayer.Key: StarsEffectLayer] = [:]
    private var placeholderLayers: [Int: EmojiPanelPlaceholderLayer] = [:]
    private var hadPlaceholders: Bool = false
    private var rowHasPlaceholders: Bool = false

    
    fileprivate let contentView = EntertainmentGridControl()
    
    private var nameView: TextView?
    private var sectionTextView: TextView?

    private var lockView: ImageView?
    private let container = View()
    
    private var reveal: TextButton?
    
    private struct AppearanceHandoff {
        weak var view: NSView?
        weak var layer: InlineStickerItemLayer?
        let key: InlineStickerItemLayer.Key
    }

    private var appearanceViews: [AppearanceHandoff] = []
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        addSubview(contentView)
        
        container.layer?.masksToBounds = false
        
        contentView.accessibilityCells = { [weak self] in
            return self?.accessibilityCells() ?? []
        }
        
        contentView.set(handler: { [weak self] _ in
            self?.updateDown()
        }, for: .Down)
        
        contentView.set(handler: { [weak self] _ in
            self?.updateDragging()
        }, for: .MouseDragging)
        
        contentView.set(handler: { [weak self] _ in
            self?.updateUp()
        }, for: .Up)
        
        contentView.set(handler: { [weak self] _ in
            if self?.largeHoldTimer != nil || self?.largeInvoked == true {
                return
            }
            let item = self?.item as? EmojiesSectionRowItem
            let table = item?.table
            let window = self?.window as? Window
            if let item = item, let table = table, let window = window {
                startModalPreviewHandle(table, window: window, context: item.context)
            }
        }, for: .LongMouseDown)
        
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    private var currentDownItem: (InlineStickerItemLayer, EmojiesSectionRowItem.Item, Bool)?
    private var largeHoldTimer: SwiftSignalKit.Timer?
    private var largeInvoked: Bool = false

    private func startLargeHold(_ current: (InlineStickerItemLayer, EmojiesSectionRowItem.Item, Bool), send: @escaping(StickerPackItem, NSRect?)->Void) {
        let layer = current.0
        layer.zPosition = 1
        layer.animateScale(from: layer.transform.m11, to: layer.transform.m11 * 1.5, duration: largeReactionHoldDuration, removeOnCompletion: false)
        largeHoldTimer = SwiftSignalKit.Timer(timeout: largeReactionHoldDuration, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.largeHoldTimer = nil
            if isSameEmojiEntry(self.itemUnderMouse?.1, current.1), let sticker = current.1.item, let window = self.window, let item = self.item as? EmojiesSectionRowItem {
                self.largeInvoked = true
                let wrect = self.contentView.convert(current.1.rect, to: nil)
                let srect = window.convertToScreen(wrect)
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                send(sticker, item.context.window.convertFromScreen(srect))
            } else {
                self.cancelLargeHold()
            }
        }, queue: .mainQueue())
        largeHoldTimer?.start()
    }

    private func cancelLargeHold() {
        largeHoldTimer?.invalidate()
        largeHoldTimer = nil
        if let layer = currentDownItem?.0 {
            layer.animateScale(from: layer.presentation()?.transform.m11 ?? layer.transform.m11, to: layer.transform.m11, duration: 0.18, removeOnCompletion: true)
            layer.zPosition = 0
        }
    }

    private let dragTracker = EntertainmentDragTracker()
    private func updateDown() {
        largeInvoked = false
        if let item = itemUnderMouse {
            self.currentDownItem = (item.0, item.1, true)
            self.dragTracker.down(in: window)
        }
        if let current = self.currentDownItem, current.1.item != nil, let send = (self.item as? EmojiesSectionRowItem)?.largeCallback?() {
            startLargeHold(current, send: send)
        } else if let itemUnderMouse = self.currentDownItem {
            itemUnderMouse.0.animateScale(from: itemUnderMouse.0.presentation()?.transform.m11 ?? itemUnderMouse.0.transform.m11, to: itemUnderMouse.0.transform.m11 * 0.85, duration: 0.12, removeOnCompletion: false)
        }
    }
    private func updateDragging() {
        if largeHoldTimer != nil {
            if !isSameEmojiEntry(self.itemUnderMouse?.1, self.currentDownItem?.1) {
                cancelLargeHold()
                self.currentDownItem = nil
            }
            return
        }
        if let current = self.currentDownItem, let item = item as? EmojiesSectionRowItem, let drag = item.drag, let stickerItem = current.1.item, dragTracker.dragged(in: window, begin: { point in
            guard drag(stickerItem, .moved(point)) else {
                return false
            }
            if current.2 {
                current.0.animateScale(from: current.0.presentation()?.transform.m11 ?? current.0.transform.m11 * 0.85, to: current.0.transform.m11, duration: 0.18, removeOnCompletion: true)
                self.currentDownItem?.2 = false
            }
            return true
        }, move: { point in
            _ = drag(stickerItem, .moved(point))
        }) {
            return
        }
        if let current = self.currentDownItem {
            if self.itemUnderMouse?.1 != current.1, current.2  {
                current.0.animateScale(from: current.0.presentation()?.transform.m11 ?? current.0.transform.m11 * 0.85, to: current.0.transform.m11, duration: 0.18, removeOnCompletion: true)
                self.currentDownItem?.2 = false
            } else if !current.2, self.itemUnderMouse?.1 == current.1 {
                current.0.animateScale(from: current.0.presentation()?.transform.m11 ?? current.0.transform.m11, to: current.0.transform.m11 * 0.85, duration: 0.12, removeOnCompletion: false)
                self.currentDownItem?.2 = true
            }
        }
            
    }
    private func updateUp() {
        if largeInvoked {
            self.currentDownItem = nil
            return
        }
        if largeHoldTimer != nil {
            cancelLargeHold()
            if isSameEmojiEntry(self.currentDownItem?.1, self.itemUnderMouse?.1) {
                self.click()
            }
            self.currentDownItem = nil
            return
        }
        if let current = self.currentDownItem, let item = item as? EmojiesSectionRowItem, let stickerItem = current.1.item, dragTracker.up(in: window, end: { point in
            _ = item.drag?(stickerItem, .ended(point))
        }) {
            self.currentDownItem = nil
            return
        }
        if let itemUnderMouse = self.currentDownItem {
            if itemUnderMouse.1 == self.itemUnderMouse?.1 {
                itemUnderMouse.0.animateScale(from: itemUnderMouse.0.presentation()?.transform.m11 ?? itemUnderMouse.0.transform.m11 * 0.85, to: itemUnderMouse.0.transform.m11, duration: 0.18, removeOnCompletion: true)
                self.click()
            }
        }
        self.currentDownItem = nil
    }
    
    override func layout() {
        super.layout()
    }
    
    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        
        var containerSize = NSZeroSize
        if let nameView = self.nameView {
            containerSize = NSMakeSize(nameView.frame.width, nameView.frame.height)
        }
        if let lockView = lockView, let nameView = nameView {
            containerSize.width += lockView.frame.width
            containerSize.height = max(nameView.frame.height, lockView.frame.height)
        }

        transition.updateFrame(view: container, frame: CGRect(origin: NSMakePoint(20, 5), size: containerSize))
        
        
        if let lockView = lockView {
            transition.updateFrame(view: lockView, frame: lockView.centerFrameY(x: 0))
            if let nameView = nameView {
                transition.updateFrame(view: nameView, frame: nameView.centerFrameY(x: lockView.frame.maxX))
            }
        } else {
            if let nameView = nameView {
                transition.updateFrame(view: nameView, frame: nameView.centerFrame())
            }
        }
        if let sectionTextView = sectionTextView {
            transition.updateFrame(view: sectionTextView, frame: sectionTextView.centerFrameY(x: (nameView?.frame.maxX ?? 0) + 4))
        }
        
        var contentRect = bounds
        if let nameView = nameView {
            contentRect = contentRect.offsetBy(dx: 0, dy: nameView.frame.height + (unlock != nil ? 15 : 7))
        }
        transition.updateFrame(view: contentView, frame: contentRect)
        
        if let unlock = unlock {
            transition.updateFrame(view: unlock, frame: CGRect(origin: CGPoint(x: size.width - unlock.frame.width - 15, y: 0), size: unlock.frame.size))
        }
    }
    
    fileprivate func item(at point: NSPoint) -> StickerPackItem? {
        let point = contentView.convert(point, from: self)
        guard contentView.bounds.contains(point), let item = self.item as? EmojiesSectionRowItem else {
            return nil
        }
        return item.items.first(where: { $0.rect.contains(point) })?.item
    }

    fileprivate var itemUnderMouse: (InlineStickerItemLayer, EmojiesSectionRowItem.Item)? {
        guard let window = self.window, let item = self.item as? EmojiesSectionRowItem else {
            return nil
        }
        let point = self.contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)

        guard let index = item.items.firstIndex(where: { NSPointInRect(point, $0.rect) }) else {
            return nil
        }
        let entry = item.items[index]
        guard let layer = self.cellLayer(at: index, entry: entry, item: item) else {
            return nil
        }
        return (layer, entry)
    }

    private func cellLayer(at index: Int, entry: EmojiesSectionRowItem.Item, item: EmojiesSectionRowItem) -> InlineStickerItemLayer? {
        guard let current = entry.item, let color = self.previousColor else {
            return nil
        }
        let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: color)
        if let layer = self.inlineStickerItemViews[id] {
            return layer
        }
        let visibleRect = self.contentView.visibleRect
        guard self.virtualLayers, entry.rect.intersects(visibleRect) else {
            return nil
        }
        var lockIds = Set<InlineStickerItemLayer.Key>()
        var selectedIds = Set<InlineStickerItemLayer.Key>()
        self.updateCell(id: id, entry: entry, current: current, context: item.context, color: color, contentView: self.contentView, selected: item.selectedItems, animated: false, uniqueGifts: item.uniqueGifts, validLockIds: &lockIds, validSelectedIds: &selectedIds)
        guard let layer = self.inlineStickerItemViews[id] else {
            return nil
        }
        self.applyPlayback(layer, visibleRect: self.playbackVisibleRect(in: self.contentView), isKeyWindow: self.playbackIsKeyWindow, isScrolling: self.playbackIsScrolling)
        return layer
    }
    
    private func accessibilityCells() -> [EntertainmentAccessibilityCell] {
        guard let item = self.item as? EmojiesSectionRowItem else {
            return []
        }
        var cells: [EntertainmentAccessibilityCell] = []
        let placeholders = item.items.filter(\.isPlaceholder)
        if let first = placeholders.first, let last = placeholders.last {
            let title = item.info?.title ?? strings().voiceOverCommonEmoji
            //TODOLANG
            cells.append(EntertainmentAccessibilityCell(id: AnyHashable("placeholders"), label: "\(title), \(placeholders.count) \(strings().voiceOverCommonEmoji)", frame: first.rect.union(last.rect), role: .group, press: {}))
        }
        for (index, entry) in item.items.enumerated() {
            guard let current = entry.item else {
                continue
            }
            let file = current.file._parse()
            let label = file.customEmojiText ?? file.stickerText ?? strings().voiceOverCommonEmoji
            cells.append(EntertainmentAccessibilityCell(id: AnyHashable(index), label: label, frame: entry.rect, isSelected: entry.selection != nil, press: { [weak self, weak item] in
                guard let self = self, let item = item, let window = self.window else {
                    return
                }
                let wrect = self.contentView.convert(entry.rect, to: nil)
                let srect = window.convertToScreen(wrect)
                item.callback(current, item.info, nil, item.context.window.convertFromScreen(srect))
            }))
        }
        return cells
    }
    
    private func click() {
        
        guard let item = self.item as? EmojiesSectionRowItem else {
            return
        }
        if let first = currentDownItem, let current = first.1.item, let window = self.window {
            let wrect = self.contentView.convert(first.1.rect, to: nil)
            let srect = window.convertToScreen(wrect)
            
            item.callback(current, item.info, nil, item.context.window.convertFromScreen(srect))
        }
    }
    
    func animateAppearance(delay delay_t: Double, duration: Double, initialPlayers: [Int: LottiePlayerView]) {
        var delay_t = delay_t
        let itemDelay = duration / Double(inlineStickerItemViews.count)
        for (key, value) in inlineStickerItemViews {
            if initialPlayers[key.index] == nil {
                value.animateScale(from: 0.1, to: 1, duration: duration, timingFunction: .spring, delay: itemDelay)
                locks[key]?.animateScale(from: 0.1, to: 1, duration: duration, timingFunction: .spring, delay: itemDelay)
                selectedLayers[key]?.animateScale(from: 0.1, to: 1, duration: duration, timingFunction: .spring, delay: itemDelay)
                delay_t += itemDelay
            } else if let selected = selectedLayers[key] {
                selected.animate(from: NSNumber(value: selected.frame.height / 2), to: NSNumber(value: 10), keyPath: "cornerRadius", timingFunction: .easeOut, duration: 0.2, forKey: "cornerRadius")
            }
            if let view = initialPlayers[key.index], view.currentState == .playing {
                view.frame = value.frame
                value.superview?.addSubview(view)
                value.stopped = true
                value.reset()
                value.opacity = 0
                appearanceViews.append(AppearanceHandoff(view: view, layer: value, key: key))
                view.contextAnimation?.triggerOn = (.last, { [weak view, weak value] in
                    if let value = value {
                        value.triggerNextState = { [weak value] _ in
                            view?.removeFromSuperview()
                            value?.opacity = 1
                        }
                        value.stopped = false
                        value.apply()
                    } else {
                        view?.removeFromSuperview()
                    }
                }, {})
            }
        }
    }

    
    override func set(item: TableRowItem, animated: Bool = false) {
        self.isConfiguring = true
        defer {
            self.isConfiguring = false
        }
        super.set(item: item, animated: animated)
        
        guard let item = item as? EmojiesSectionRowItem else {
            return
        }
        
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        
        if !item.context.isPremium && item.isPremium {
            let current: ImageView
            if let view = self.lockView {
                current = view
            } else {
                current = ImageView()
                current.isAccessibilityDecorative = true
                self.lockView = current
                container.addSubview(current)
            }
            current.image = theme.icons.premium_emoji_lock
            current.sizeToFit()
        } else if let view = self.lockView {
            performSubviewRemoval(view, animated: animated)
            self.lockView = nil
        }
        
        if let layout = item.nameLayout {
            let current: TextView
            if let view = self.nameView {
                current = view
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                current.isAccessibilityDecorative = true
                self.nameView = current
                container.addSubview(current)
            }
            current.update(layout)
        } else if let view = self.nameView {
            performSubviewRemoval(view, animated: animated)
            self.nameView = nil
        }
        
        if let layout = item.sectionLayout {
            let current: TextView
            if let view = self.sectionTextView {
                current = view
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                self.sectionTextView = current
                container.addSubview(current)
            }
            current.update(layout)
            current.backgroundColor = theme.colors.grayIcon.withAlphaComponent(0.2)
            current.setFrameSize(NSMakeSize(layout.layoutSize.width + 12, layout.layoutSize.height + 2))
            current.layer?.cornerRadius = current.frame.height * 0.5
        } else if let view = self.sectionTextView {
            performSubviewRemoval(view, animated: animated)
            self.sectionTextView = nil
        }
        
        
        if case let .more(rect, count) = item.items.last {
            let current: TextButton
            if let view = self.reveal {
                current = view
            } else {
                current = TextButton()
                self.reveal = current
                contentView.addSubview(current)
            }
            current.set(font: .avatar(12), for: .Normal)
            current.set(color: theme.colors.accent, for: .Normal)
            current.set(background: theme.colors.accent.withAlphaComponent(0.1), for: .Normal)
            current.set(text: "+\(count)", for: .Normal)
            current.sizeToFit(.zero, NSMakeSize(rect.width - 10, 25), thatFit: true)
            current.autoSizeToFit = false
            current.scaleOnClick = true
            current.layer?.cornerRadius = current.frame.height / 2
            current.setFrameOrigin(rect.origin.offsetBy(dx: 2, dy: 4))
            
            current.removeAllHandlers()
            current.set(handler: { [weak item] _ in
                item?.showAllItems?()
            }, for: .Click)
        } else if let view = self.reveal {
            performSubviewRemoval(view, animated: animated)
            self.reveal = nil
        }
        
        
        if let unlockText = item.unlockText {
            if unlockText.1 {
                let isNew: Bool
                let current: UnlockView
                if let view = self.unlock as? UnlockView {
                    current = view
                    isNew = false
                } else {
                    if let view = unlock {
                        performSubviewRemoval(view, animated: animated)
                    }
                    current = UnlockView(frame: rect)
                    current.layer?.cornerRadius = 10
                    self.unlock = current
                    self.addSubview(current)
                    isNew = true
                }
                let size = current.update(name: unlockText.0, width: frame.width - 30, context: item.context, table: item.table)
                current.setAccessibilityLabel(unlockText.0)
                let rect = CGRect(origin: NSMakePoint(frame.width - size.width - 15, 0), size: size)
                if isNew {
                    current.frame = rect
                } else {
                    transition.updateFrame(view: current, frame: rect)
                }
                current.removeAllHandlers()
                current.set(handler: { [weak item] _ in
                    item?.invokeLockAction()
                }, for: .Click)
            } else {
                let current: TextButton
                let isNew: Bool
                if let view = self.unlock as? TextButton {
                    current = view
                    isNew = false
                } else {
                    if let view = unlock {
                        performSubviewRemoval(view, animated: animated)
                    }
                    current = TextButton(frame: .zero)
                    current.autohighlight = false
                    current.scaleOnClick = true
                    current.layer?.cornerRadius = 10
                    self.unlock = current
                    self.addSubview(current)
                    isNew = true
                }
                let primaryColor = item.color ?? theme.colors.accent
                
                current.set(background: unlockText.2 ? primaryColor : primaryColor.withAlphaComponent(0.6), for: .Normal)
                current.set(font: .medium(12), for: .Normal)
                current.set(color: theme.colors.underSelectedColor, for: .Normal)
                current.set(text: unlockText.0, for: .Normal)
                current.sizeToFit(NSMakeSize(10, 10), .zero, thatFit: false)
                current.userInteractionEnabled = unlockText.2
                                
                let rect = CGRect(origin: NSMakePoint(frame.width - current.frame.size.width - 15, 0), size: current.frame.size)
                if isNew {
                    current.frame = rect
                } else {
                    transition.updateFrame(view: current, frame: rect)
                }
                
                current.removeAllHandlers()
                current.set(handler: { [weak item] _ in
                    item?.invokeLockAction()
                }, for: .Click)
            }
            
        } else if let view = self.unlock {
            performSubviewRemoval(view, animated: animated)
            self.unlock = nil
        }
        
        if let unlock = unlock {
            unlock.layer?.cornerRadius = unlock.frame.height / 2
        }
        
        self.updateLayout(size: frame.size, transition: transition)
        
        let color: NSColor
        if let c = item.color {
            color = c
        } else {
            let isPanel = item.mode == .panel || item.mode == .preview
            color = isPanel ? theme.colors.text : theme.colors.accent
        }
        
        self.virtualLayers = EntertainmentVirtualRowLayers.isEnabled
        self.isConfiguring = false
        let hasPlaceholders = item.items.contains(where: \.isPlaceholder)
        self.rowHasPlaceholders = hasPlaceholders
        self.updateClipFrameObserver()
        self.updateInlineStickers(context: item.context, color: color, contentView: contentView, items: item.items, selected: item.selectedItems, animated: animated, uniqueGifts: item.uniqueGifts)
        
        if self.hadPlaceholders, !hasPlaceholders, TGUIKitAccessibility.isEnabled {
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        self.hadPlaceholders = hasPlaceholders

        appearanceViews = appearanceViews.filter { handoff in
            guard let view = handoff.view, view.superview != nil else {
                return false
            }
            if let layer = handoff.layer, layer.superlayer != nil, self.inlineStickerItemViews[handoff.key] === layer {
                return true
            }
            view.removeFromSuperview()
            return false
        }
    }
    
   
    
    override func updateAnimatableContent() -> Void {
        if self.virtualLayers {
            self.updateLayerWindow()
        } else if self.rowHasPlaceholders || !self.placeholderLayers.isEmpty, !self.isConfiguring, let item = self.item as? EmojiesSectionRowItem {
            self.updatePlaceholders(items: item.items, plan: .empty)
        }
        self.updatePlayback()
    }
    
    private var playbackIsKeyWindow: Bool {
        guard let window = self.window else {
            return false
        }
        return !window.canBecomeKey || window.isKeyWindow
    }

    private func playbackVisibleRect(in view: NSView) -> NSRect {
        guard let clipView = self.enclosingScrollView?.contentView else {
            return view.visibleRect
        }
        return view.bounds.intersection(view.convert(clipView.bounds, from: clipView))
    }

    private var playbackIsScrolling: Bool {
        guard let table = self.item?.table else {
            return false
        }
        return table.liveScrolling || table.clipView.isAnimateScrolling || NSApp.currentEvent?.type == .scrollWheel
    }

    private func applyPlayback(_ layer: InlineStickerItemLayer, visibleRect: NSRect, isKeyWindow: Bool, isScrolling: Bool) {
        let playback = PanelCellPlayback.resolve(frame: layer.frame, visibleRect: visibleRect, isKeyWindow: isKeyWindow, wasPlayable: layer.isPlayable == true, isScrolling: isScrolling)
        if let skipsStartDelay = playback.skipsStartDelay {
            layer.noDelayBeforeplay = skipsStartDelay
        }
        layer.isVisibleForFetching = playback.isVisible
        layer.isPlayable = playback.isPlayable
    }

    private func updatePlayback() {
        let isKeyWindow = self.playbackIsKeyWindow
        let isScrolling = self.playbackIsScrolling
        var cachedVisibleRect: (NSView, NSRect)?
        for (_, value) in self.inlineStickerItemViews {
            if let superview = value.superview {
                let visibleRect: NSRect
                if let cached = cachedVisibleRect, cached.0 === superview {
                    visibleRect = cached.1
                } else {
                    visibleRect = self.playbackVisibleRect(in: superview)
                    cachedVisibleRect = (superview, visibleRect)
                }
                self.applyPlayback(value, visibleRect: visibleRect, isKeyWindow: isKeyWindow, isScrolling: isScrolling)
            }
        }
    }
    
    private var previousColor: NSColor? = nil
    private var virtualLayers: Bool = false
    private var layerWindow = PanelLayerWindowState()
    private let clipFrameObserver = PanelClipFrameObserver()
    private var isConfiguring: Bool = false
    
    private func layerPlan(for item: EmojiesSectionRowItem) -> PanelLayerWindowPlan? {
        guard self.virtualLayers else {
            return .full(count: item.cellGrid.count)
        }
        guard self.window != nil else {
            return nil
        }
        guard let scrollView = self.enclosingScrollView else {
            return .full(count: item.cellGrid.count)
        }
        let clipView = scrollView.contentView
        let bounds = clipView.bounds
        let clipRect = self.contentView.convert(bounds, from: clipView)
        let presented = scrollView.documentView.map { self.contentView.convert($0.visibleRect, from: $0) }
        let direction = self.layerWindow.observe(offset: bounds.minY, threshold: bounds.height * 0.1)
        return EntertainmentVirtualRowLayers.policy.plan(grid: item.cellGrid, viewport: PanelLayerViewport(clip: clipRect, presented: presented), direction: direction)
    }
    
    private func updateClipFrameObserver() {
        if self.virtualLayers, self.window != nil {
            self.clipFrameObserver.update(self.enclosingScrollView?.contentView, handler: { [weak self] in
                self?.updateAnimatableContent()
            })
        } else {
            self.clipFrameObserver.remove()
        }
    }
    
    private let previewReleaser = PanelPreviewReleaser()

    override func viewDidMoveToWindow() {
        if self.window != nil {
            self.previewReleaser.cancel()
            for (_, layer) in self.inlineStickerItemViews {
                layer.restorePreview()
            }
        }
        super.viewDidMoveToWindow()
        self.updateClipFrameObserver()
        if self.window == nil {
            self.previewReleaser.schedule({ [weak self] in
                guard let self, self.window == nil, let root = self.layer else {
                    return []
                }
                return self.inlineStickerItemViews.values.filter { $0.isDescendant(of: root) }
            })
        }
    }
    
    private func updateLayerWindow() {
        guard !self.isConfiguring, let item = self.item as? EmojiesSectionRowItem, self.previousColor != nil, let plan = self.layerPlan(for: item) else {
            return
        }
        switch self.layerWindow.decide(plan) {
        case .none:
            break
        case .applyNow:
            self.applyLayerWindow(plan, item: item)
        case .schedule:
            DispatchQueue.main.async { [weak self] in
                self?.flushLayerWindow()
            }
        }
    }
    
    private func flushLayerWindow() {
        self.layerWindow.didFlush()
        guard self.virtualLayers, let item = self.item as? EmojiesSectionRowItem, self.previousColor != nil, let plan = self.layerPlan(for: item), self.layerWindow.needsApply(plan) else {
            return
        }
        self.applyLayerWindow(plan, item: item)
        self.updatePlayback()
    }
    
    private func applyLayerWindow(_ plan: PanelLayerWindowPlan, item: EmojiesSectionRowItem) {
        guard let color = self.previousColor else {
            return
        }
        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, _) in self.inlineStickerItemViews where !plan.keep.contains(key.index) {
            removeKeys.append(key)
        }
        for key in removeKeys {
            self.removeCell(key)
        }
        var lockIds = Set<InlineStickerItemLayer.Key>()
        var selectedIds = Set<InlineStickerItemLayer.Key>()
        let items = item.items
        for index in plan.create where index < items.count {
            let entry = items[index]
            guard let current = entry.item else {
                continue
            }
            let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: color)
            if self.inlineStickerItemViews[id] == nil {
                self.updateCell(id: id, entry: entry, current: current, context: item.context, color: color, contentView: self.contentView, selected: item.selectedItems, animated: false, uniqueGifts: item.uniqueGifts, validLockIds: &lockIds, validSelectedIds: &selectedIds)
            }
        }
        self.updatePlaceholders(items: items, plan: plan)
        self.layerWindow.didApply(plan)
    }
    
    private func placeholderPlan(_ plan: PanelLayerWindowPlan) -> PanelLayerWindowPlan {
        if self.virtualLayers {
            return plan
        }
        guard self.window != nil, let item = self.item as? EmojiesSectionRowItem, let scrollView = self.enclosingScrollView else {
            return .empty
        }
        let clipView = scrollView.contentView
        let clipRect = self.contentView.convert(clipView.bounds, from: clipView)
        return EntertainmentVirtualRowLayers.policy.plan(grid: item.cellGrid, viewport: PanelLayerViewport(clip: clipRect, presented: nil), direction: .none)
    }
    
    private func updatePlaceholders(items: [EmojiesSectionRowItem.Item], plan: PanelLayerWindowPlan) {
        if !self.rowHasPlaceholders, self.placeholderLayers.isEmpty {
            return
        }
        let plan = self.placeholderPlan(plan)
        var valid = Set<Int>()
        let color = theme.colors.grayIcon
        for (index, entry) in items.enumerated() {
            guard case let .placeholder(rect) = entry else {
                continue
            }
            let materialize = plan.create.contains(index) || (plan.keep.contains(index) && self.placeholderLayers[index] != nil)
            guard materialize else {
                continue
            }
            valid.insert(index)
            let side = max(1, min(rect.width, rect.height) - 4)
            let frame = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
            let layer: EmojiPanelPlaceholderLayer
            if let current = self.placeholderLayers[index] {
                layer = current
            } else {
                layer = EmojiPanelPlaceholderLayer()
                self.contentView.layer?.addSublayer(layer)
                self.placeholderLayers[index] = layer
            }
            layer.update(frame: frame, color: color)
        }
        for (index, layer) in self.placeholderLayers where !valid.contains(index) {
            layer.removeFromSuperlayer()
            self.placeholderLayers.removeValue(forKey: index)
        }
    }
    
    private func removeCell(_ key: InlineStickerItemLayer.Key) {
        self.inlineStickerItemViews.removeValue(forKey: key)?.removeFromSuperlayer()
        self.locks.removeValue(forKey: key)?.removeFromSuperlayer()
        self.selectedLayers.removeValue(forKey: key)?.removeFromSuperlayer()
        self.orderBadgeLayers.removeValue(forKey: key)?.removeFromSuperlayer()
        self.starsLayer.removeValue(forKey: key)?.removeFromSuperlayer()
    }
    
    func updateInlineStickers(context: any AccountContextProtocol, color: NSColor, contentView: NSView, items: [EmojiesSectionRowItem.Item], selected: [EmojiesSectionRowItem.SelectedItem], animated: Bool, uniqueGifts: [StarGift.UniqueGift]) {
        var validIds = Set<InlineStickerItemLayer.Key>()
        var validLockIds = Set<InlineStickerItemLayer.Key>()
        var validSelectedIds = Set<InlineStickerItemLayer.Key>()
        
        let plan: PanelLayerWindowPlan
        if let item = self.item as? EmojiesSectionRowItem, let computed = self.layerPlan(for: item) {
            plan = computed
        } else if self.virtualLayers {
            plan = .empty
        } else {
            plan = .full(count: items.count)
        }
        
        var index: Int = 0
        
        let animated = animated && previousColor == color

        for item in items {
            if let current = item.item {
                let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: color)
                let materialize = plan.create.contains(index) || (plan.keep.contains(index) && self.inlineStickerItemViews[id] != nil)
                index += 1
                if materialize {
                    validIds.insert(id)
                    self.updateCell(id: id, entry: item, current: current, context: context, color: color, contentView: contentView, selected: selected, animated: animated, uniqueGifts: uniqueGifts, validLockIds: &validLockIds, validSelectedIds: &validSelectedIds)
                }
            }
        }

        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in self.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                if previousColor != color {
                    delay(0.1, closure: {
                        performSublayerRemoval(itemLayer, animated: animated, scale: true)
                    })
                } else {
                    performSublayerRemoval(itemLayer, animated: animated, scale: true)
                }
                
            }
        }
        for key in removeKeys {
            self.inlineStickerItemViews.removeValue(forKey: key)
            self.starsLayer.removeValue(forKey: key)?.removeFromSuperlayer()
        }
        
        var removeLockKeys: [InlineStickerItemLayer.Key] = []
        for (key, view) in self.locks {
            if !validLockIds.contains(key) {
                removeLockKeys.append(key)
                performSublayerRemoval(view, animated: animated)
            }
        }
        for key in removeLockKeys {
            self.locks.removeValue(forKey: key)
        }
        
        var removeSelectionKeys: [InlineStickerItemLayer.Key] = []
        for (key, view) in self.selectedLayers {
            if !validSelectedIds.contains(key) {
                removeSelectionKeys.append(key)
                performSublayerRemoval(view, animated: animated)
            }
        }
        for key in removeSelectionKeys {
            self.selectedLayers.removeValue(forKey: key)
            if let badge = self.orderBadgeLayers.removeValue(forKey: key) {
                badge.removeFromSuperlayer()
            }
        }
        self.previousColor = color
        self.updatePlaceholders(items: items, plan: plan)
        if self.virtualLayers, self.window != nil {
            self.layerWindow.didApply(plan)
        } else {
            self.layerWindow.reset()
        }
        self.updateAnimatableContent()
    }
    
    private func updateCell(id: InlineStickerItemLayer.Key, entry item: EmojiesSectionRowItem.Item, current: StickerPackItem, context: any AccountContextProtocol, color: NSColor, contentView: NSView, selected: [EmojiesSectionRowItem.SelectedItem], animated: Bool, uniqueGifts: [StarGift.UniqueGift], validLockIds: inout Set<InlineStickerItemLayer.Key>, validSelectedIds: inout Set<InlineStickerItemLayer.Key>) {
        let rect = item.rect
        
        if let selection = item.selection {
            let order = selected.first(where: { $0.isEqual(to: current.file._parse()) })?.index
            let current: SimpleLayer
            if let view = self.selectedLayers[id] {
                current = view
            } else {
                current = SimpleLayer()
                current.masksToBounds = true
                current.frame = NSMakeRect(rect.minX - floorToScreenPixels(4.5), rect.minY - floorToScreenPixels(4.5), 34, 33)
                current.cornerRadius = 10
                if #available(macOS 10.15, *) {
                    current.cornerCurve = .continuous
                }
                contentView.layer?.addSublayer(current)
                self.selectedLayers[id] = current
            }
            
            
            
            switch selection {
            case .normal:
                current.backgroundColor = color.withAlphaComponent(0.2).cgColor
            case .transparent:
                current.backgroundColor = theme.colors.vibrant.mixedWith(NSColor(0x000000), alpha: 0.1).cgColor
            }
            
            if let order {
                current.frame = NSMakeRect(rect.midX - emojiSelectionOrderCircleSide / 2, rect.midY - emojiSelectionOrderCircleSide / 2, emojiSelectionOrderCircleSide, emojiSelectionOrderCircleSide)
                current.cornerRadius = emojiSelectionOrderCircleSide / 2
                let badge: SimpleLayer
                if let view = self.orderBadgeLayers[id] {
                    badge = view
                } else {
                    badge = SimpleLayer()
                    badge.zPosition = 10
                    contentView.layer?.addSublayer(badge)
                    self.orderBadgeLayers[id] = badge
                }
                badge.contents = emojiSelectionOrderBadge(order, color: theme.colors.accent)
                badge.frame = emojiSelectionOrderBadgeFrame(selection: current.frame)
            } else {
                current.frame = NSMakeRect(rect.minX - floorToScreenPixels(4.5), rect.minY - floorToScreenPixels(4.5), 34, 33)
                current.cornerRadius = 10
                if let badge = self.orderBadgeLayers.removeValue(forKey: id) {
                    badge.removeFromSuperlayer()
                }
            }
            
            validSelectedIds.insert(id)
                                
        } else {
            if let layer = self.selectedLayers[id] {
                performSublayerRemoval(layer, animated: animated)
                self.selectedLayers.removeValue(forKey: id)
            }
            if let badge = self.orderBadgeLayers.removeValue(forKey: id) {
                badge.removeFromSuperlayer()
            }
        }

        let cellSize = (self.item as? EmojiesSectionRowItem)?.itemSize ?? rect.size
        let renderSize = CGSize(width: cellSize.width - 4, height: cellSize.height - 4)
        let view: InlineStickerItemLayer
        if let current = self.inlineStickerItemViews[id], current.bounds.size == renderSize {
            view = current
        } else {
            if let layer = self.inlineStickerItemViews[id] {
                performSublayerRemoval(layer, animated: animated, scale: true)
            }
            
            let uniqueStarAnimation: NSColor? = uniqueGifts.first(where: {
                $0.file?.fileId == current.file.fileId
            })?.backdrop?.first
            
            let fetchMode: InlineStickerItemLayer.FetchMode
            #if DEBUG
            fetchMode = EmojiPanelLab.fetchMode
            #else
            fetchMode = .whileVisible
            #endif
            view = InlineStickerItemLayer(account: context.account, file: current.file._parse(), size: renderSize, playPolicy: isEmojiLite ? .framesCount(1) : .loop, textColor: color, uniqueStarAnimation: uniqueStarAnimation, fetchMode: fetchMode)
            self.inlineStickerItemViews[id] = view
            view.superview = contentView
            
            
            if let uniqueStarAnimation {
                let starsLayer: StarsEffectLayer
                if let current = self.starsLayer[id] {
                    starsLayer = current
                } else {
                    starsLayer = StarsEffectLayer()
                    contentView.layer?.insertSublayer(starsLayer, at: 0)
                    self.starsLayer[id] = starsLayer
                }
                let availableSize = rect.size
                let side = floor(availableSize.width * 1.25)
                let starsFrame = rect.focus(CGSize(width: side, height: side))
                starsLayer.frame = rect
                starsLayer.update(color: uniqueStarAnimation, size: starsFrame.size)
            } else if let starsLayer = self.starsLayer[id] {
                self.starsLayer.removeValue(forKey: id)
                starsLayer.removeFromSuperlayer()
            }
            
            contentView.layer?.addSublayer(view)
            
            if animated {
                view.animateScale(from: 0.1, to: 1, duration: 0.3, timingFunction: .spring)
                view.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        
        if #available(macOS 10.15, *) {
            view.cornerCurve = .continuous
        }
        view.masksToBounds = true
        view.cornerRadius = item.selection != nil ? 4 : 0
        
        if item.lock {
            let current: InlineStickerLockLayer
            if let view = self.locks[id] {
                current = view
            } else {
                current = InlineStickerLockLayer(frame: CGRect(origin: rect.origin.offsetBy(dx: rect.width - 15, dy: rect.height - 15), size: NSMakeSize(15, 15)))
                contentView.layer?.addSublayer(current)
                self.locks[id] = current
            }
            validLockIds.insert(id)
            
            current.tieToLayer(view)
            
        } else {
            if let lockView = self.locks[id] {
                performSublayerRemoval(lockView, animated: animated)
                self.locks.removeValue(forKey: id)
            }
        }
        
       
        
        let scale: CGFloat = item.selection == nil ? 1.0 : 0.8
        let previousScale = view.presentation()?.transform.m11 ?? view.transform.m11
        let scaleChanged = view.transform.m11 != scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.bounds = CGRect(origin: .zero, size: renderSize)
        view.position = CGPoint(x: rect.midX, y: rect.midY)
        view.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        if animated, scaleChanged {
            view.animateScale(from: previousScale, to: scale, duration: 0.18, timingFunction: .easeOut)
        }
    }
    
    override var isEmojiLite: Bool {
        if let item = item as? EmojiesSectionRowItem {
            if item.mode == .topic || item.mode == .backgroundIcon {
                return true
            }
            return item.context.isLite(.emoji)
        }
        
        return super.isEmojiLite
    }
    
    deinit {
        var bp = 0
        bp += 1
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class EmojiPanelPlaceholderLayer: SimpleLayer {
    private static var images: [String: CGImage] = [:]
    private static var animations: [CGFloat: CAAnimation] = [:]
    private static let baseAlpha: CGFloat = 0.2
    private static let peakAlpha: CGFloat = 0.2 + 0.35 * (1.0 - 0.2)

    static var cachedImages: Int {
        return self.images.count
    }

    private var currentKey: String?

    private static func image(size: CGSize, color: NSColor) -> (String, CGImage?) {
        let scale = System.backingScale
        let resolved = (color.usingColorSpace(.deviceRGB) ?? color).withAlphaComponent(1.0)
        let key = "\(size.width)x\(size.height)@\(scale)#\(Int(resolved.redComponent * 255)),\(Int(resolved.greenComponent * 255)),\(Int(resolved.blueComponent * 255))"
        if let image = self.images[key] {
            return (key, image)
        }
        let image = generateImage(size, scale: scale, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(resolved.cgColor)
            let path = CGMutablePath()
            path.addRoundedRect(in: CGRect(origin: CGPoint(), size: size), cornerWidth: min(min(4, size.height / 2), size.width / 2), cornerHeight: min(min(size.height / 2, 4), size.height / 2))
            context.addPath(path)
            context.fillPath()
        })
        if self.images.count > 32 {
            self.images.removeAll()
        }
        self.images[key] = image
        return (key, image)
    }

    private static func animation(width: CGFloat) -> CAAnimation {
        if let animation = self.animations[width] {
            return animation
        }
        let gradientWidth: CGFloat = 320.0
        let travel = width + gradientWidth
        let center = width / 2.0
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [baseAlpha, baseAlpha, peakAlpha, baseAlpha, baseAlpha].map { NSNumber(value: Float($0)) }
        animation.keyTimes = [0.0, center / travel, (center + gradientWidth / 2.0) / travel, (center + gradientWidth) / travel, 1.0].map { NSNumber(value: Float($0)) }
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.duration = 1.5
        animation.repeatCount = Float.infinity
        animation.beginTime = 1.0
        let k = Float(NSView.animationDurationFactor())
        if k != 0 && k != 1 {
            animation.speed = 1.0 / k
        }
        self.animations[width] = animation
        return animation
    }

    func update(frame: CGRect, color: NSColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        self.opacity = Float(EmojiPanelPlaceholderLayer.baseAlpha)
        let (key, image) = EmojiPanelPlaceholderLayer.image(size: frame.size, color: color)
        if self.currentKey != key {
            self.currentKey = key
            self.contents = image
        }
        CATransaction.commit()
        if self.animation(forKey: "shimmer") == nil {
            self.add(EmojiPanelPlaceholderLayer.animation(width: frame.width), forKey: "shimmer")
        }
    }
}

extension EmojiesSectionRowView: EmojiesPurgeableRowView {
    func purgeContent() {
        for (_, layer) in self.inlineStickerItemViews {
            layer.removeFromSuperlayer()
        }
        for (_, layer) in self.locks {
            layer.removeFromSuperlayer()
        }
        for (_, layer) in self.selectedLayers {
            layer.removeFromSuperlayer()
        }
        for (_, layer) in self.orderBadgeLayers {
            layer.removeFromSuperlayer()
        }
        for (_, layer) in self.starsLayer {
            layer.removeFromSuperlayer()
        }
        for (_, layer) in self.placeholderLayers {
            layer.removeFromSuperlayer()
        }
        self.placeholderLayers.removeAll()
        self.inlineStickerItemViews.removeAll()
        self.locks.removeAll()
        self.selectedLayers.removeAll()
        self.orderBadgeLayers.removeAll()
        self.starsLayer.removeAll()
        self.previousColor = nil
        self.layerWindow.reset()
    }
}

#if DEBUG
extension EmojiesSectionRowView: PanelLayerWindowLabRow {
    var labLiveLayers: Int {
        return self.inlineStickerItemViews.count
    }
    func labVisibleEmptyCells() -> Int {
        guard self.window != nil, let clipView = self.enclosingScrollView?.contentView else {
            return 0
        }
        let visibleRect = self.contentView.bounds.intersection(self.contentView.convert(clipView.bounds, from: clipView))
        return self.inlineStickerItemViews.values.reduce(0) { $0 + ($1.frame.intersects(visibleRect) && $1.contents == nil && !$1.showsPlaceholder ? 1 : 0) }
    }
    var labCellCount: Int {
        return (self.item as? EmojiesSectionRowItem)?.cellGrid.count ?? 0
    }
    func labVisiblePlaceholders() -> Int {
        guard let item = self.item as? EmojiesSectionRowItem, self.window != nil else {
            return 0
        }
        let visibleRect = self.contentView.visibleRect
        guard !visibleRect.isEmpty else {
            return 0
        }
        return item.items.reduce(0) { $0 + ($1.isPlaceholder && $1.rect.intersects(visibleRect) ? 1 : 0) }
    }
    func labVisibleCoverage() -> (cells: Int, missing: Int) {
        guard let item = self.item as? EmojiesSectionRowItem, self.window != nil else {
            return (0, 0)
        }
        let visibleRect = self.contentView.visibleRect
        guard !visibleRect.isEmpty else {
            return (0, 0)
        }
        var cells = 0
        var missing = 0
        for (index, entry) in item.items.enumerated() {
            guard let current = entry.item, entry.rect.intersects(visibleRect) else {
                continue
            }
            cells += 1
            let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: self.previousColor)
            if self.inlineStickerItemViews[id]?.superlayer == nil {
                missing += 1
            }
        }
        return (cells, missing)
    }
    func labVisiblePlayback() -> (cells: Int, notPlayable: Int, notPlaying: Int) {
        guard let item = self.item as? EmojiesSectionRowItem, self.window != nil, !self.isEmojiLite else {
            return (0, 0, 0)
        }
        let visibleRect = self.contentView.visibleRect
        guard !visibleRect.isEmpty else {
            return (0, 0, 0)
        }
        var cells = 0
        var notPlayable = 0
        var notPlaying = 0
        for (index, entry) in item.items.enumerated() {
            guard let current = entry.item, entry.rect.intersects(visibleRect) else {
                continue
            }
            let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: self.previousColor)
            guard let layer = self.inlineStickerItemViews[id], layer.superlayer != nil else {
                cells += 1
                notPlayable += 1
                notPlaying += 1
                continue
            }
            guard let file = layer.file, file.isAnimatedSticker || file.isVideoSticker || (file.isCustomEmoji && (file.isSticker || file.isVideo)) else {
                continue
            }
            cells += 1
            if layer.isPlayable != true {
                notPlayable += 1
            }
            if layer.playerState != .playing {
                notPlaying += 1
            }
        }
        return (cells, notPlayable, notPlaying)
    }
    func labVisibleTimelines() -> [InlineStickerItemLayer.PlaybackTimeline?] {
        guard let item = self.item as? EmojiesSectionRowItem, self.window != nil, !self.isEmojiLite else {
            return []
        }
        let visibleRect = self.contentView.visibleRect
        guard !visibleRect.isEmpty else {
            return []
        }
        var result: [InlineStickerItemLayer.PlaybackTimeline?] = []
        for (index, entry) in item.items.enumerated() {
            guard let current = entry.item, entry.rect.intersects(visibleRect) else {
                continue
            }
            let id = InlineStickerItemLayer.Key(id: current.file.fileId.id, index: index, color: self.previousColor)
            if let layer = self.inlineStickerItemViews[id], layer.superlayer != nil {
                guard let file = layer.file, file.isAnimatedSticker || file.isVideoSticker || (file.isCustomEmoji && (file.isSticker || file.isVideo)) else {
                    continue
                }
                result.append(layer.playbackTimeline)
            } else {
                result.append(nil)
            }
        }
        return result
    }
}
#endif
