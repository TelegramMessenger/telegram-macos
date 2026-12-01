import Cocoa
import TGUIKit
import Localization
import TelegramCore

import Postbox
import SwiftSignalKit
import ImageCanvasUI
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import InlineMediaGrid
import AvatarEditorUI
import ChatUI

class MediaGroupPreviewRowItem: TableRowItem {
    fileprivate let context: any AccountContextProtocol
    private let _stableId: UInt32 = arc4random()
    fileprivate let layout: GroupedLayout
    fileprivate let reorder:(URL, URL)->Void
    fileprivate var urls: [URL]
    fileprivate let editedData: [URL: EditedImageData]
    fileprivate let renderingPreviews: [URL: CGImage]
    fileprivate let edit:(URL)->Void
    fileprivate let paint:(URL)->Void
    fileprivate let delete:(URL)->Void
    fileprivate var parameters:[ChatMediaLayoutParameters]
    fileprivate let payAmount: Int64?
    init(_ initialSize: NSSize, messages: [Message], urls: [URL], editedData: [URL : EditedImageData], renderingPreviews: [URL : CGImage] = [:], isSpoiler: Bool, payAmount: Int64?, edit: @escaping(URL)->Void, paint: @escaping(URL)->Void, delete:@escaping(URL)->Void, context: any AccountContextProtocol, reorder:@escaping(URL, URL)->Void) {
        layout = GroupedLayout(messages)
        self.editedData = editedData
        self.renderingPreviews = renderingPreviews
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.urls = urls
        self.reorder = reorder
        self.context = context
        self.payAmount = payAmount
        self.parameters = messages.map {
            let param = ChatMediaLayoutParameters(presentation: .empty, media: $0.media[0])
            param.forceSpoiler = isSpoiler || payAmount != nil
            return param
        }
        super.init(initialSize)
        _ = makeSize(initialSize.width, oldWidth: 0)
    }
    
    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let success = super.makeSize(width, oldWidth: oldWidth)
        layout.measure(NSMakeSize(width, width), preview: true)
        return success
    }
    
    override var height: CGFloat {
        return layout.dimensions.height + 12
    }
    
    override var stableId: AnyHashable {
        return _stableId
    }

    
    
    override func viewClass() -> AnyClass {
        return MediaGroupPreviewRowView.self
    }

    override var accessibilityLabel: String? {
        return layout.messages.compactMap { $0.media.first }.map { previewSenderAccessibilityLabel(for: $0) }.joined(separator: ", ")
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard layout.count == 1, let media = layout.messages.first?.media.first, let url = urls.first else {
            return nil
        }
        var actions: [NSAccessibilityCustomAction] = []
        if media is TelegramMediaImage || canEditPreviewVideo(media) {
            actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonEdit, handler: { [weak self] in
                self?.edit(url)
                return self != nil
            }))
        }
        if media is TelegramMediaImage {
            actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonDraw, handler: { [weak self] in
                self?.paint(url)
                return self != nil
            }))
        }
        actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonDelete, handler: { [weak self] in
            self?.delete(url)
            return self != nil
        }))
        return actions
    }
    
}

class MediaGroupPreviewRowView : TableRowView, ModalPreviewRowViewProtocol {
    private var contents: [ChatMediaContentView] = []
    private var startPoint: NSPoint = NSZeroPoint
    private(set) var draggingIndex: Int? = nil
    private var paidView: PaidContentView?
    
    private let editControl = MediaPreviewEditControl()
    
    
    func fileAtPoint(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        
        guard let item = item as? MediaGroupPreviewRowItem else { return nil }
        
        for i in 0 ..< item.layout.count {
            if NSPointInRect(point, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                let contentNode = contents[i]
                if contentNode is VideoStickerContentView {
                    if let file = contentNode.media as? TelegramMediaFile {
                        let reference = contentNode.parent != nil ? FileMediaReference.message(message: MessageReference(contentNode.parent!), media: file) : FileMediaReference.standalone(media: file)
                        return (.file(reference, GifPreviewModalView.self), contentNode)
                    }
                } else if contentNode is ChatInteractiveContentView {
                    if let image = contentNode.media as? TelegramMediaImage {
                        let reference = contentNode.parent != nil ? ImageMediaReference.message(message: MessageReference(contentNode.parent!), media: image) : ImageMediaReference.standalone(media: image)
                        return (.image(reference, ImagePreviewModalView.self), contentNode)
                    }
                }
            }
        }
        return nil
    }

    override func updateColors() {
        super.updateColors()
        for content in contents {
            content.backgroundColor = .clear
        }
    }
    
    private var offset: NSPoint {
        guard let item = item as? MediaGroupPreviewRowItem else { return NSZeroPoint }
        return NSMakePoint((frame.width - item.layout.dimensions.width) / 2, 6)
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        
        guard let item = item as? MediaGroupPreviewRowItem else {return}
        
        if contents.count > item.layout.count {
            let contentCount = contents.count
            let layoutCount = item.layout.count
            
            for i in layoutCount ..< contentCount {
                contents[i].removeFromSuperview()
            }
            contents = contents.subarray(with: NSMakeRange(0, layoutCount))
        } else if contents.count < item.layout.count {
            let contentCount = contents.count
            for _ in contentCount ..< item.layout.count {
                contents.append(ChatInteractiveContentView(frame: NSZeroRect))
                contents.last?.userInteractionEnabled = false
            }
        }
                
        for i in 0 ..< contents.count {
            let content = contents[i]
            addSubview(content)
        }
        
        assert(contents.count == item.layout.count)
        
        for i in 0 ..< item.layout.count {
            contents[i].update(with: item.layout.messages[i].media[0], size: item.layout.frame(at: i).size, context: item.context, parent: nil, table: item.table, parameters: item.parameters[i], animated: false, positionFlags: nil)
            updateMediaPreviewRendering(i < item.urls.count ? item.renderingPreviews[item.urls[i]] : nil, in: contents[i], animated: animated)
        }
        super.set(item: item, animated: animated)
        
        
        if let payAmount = item.payAmount {
            let current: PaidContentView
            if let view = self.paidView {
                current = view
            } else {
                current = PaidContentView(frame: NSMakeRect(0, 0, 100, 30))
                self.paidView = current
            }
            current.update(amount: payAmount, context: item.context, short: true)
            current.layer?.cornerRadius = current.frame.height / 2
            addSubview(current)
            current.center()
        } else if let view = self.paidView {
            performSubviewRemoval(view, animated: false)
            self.paidView = nil
        }
        
        needsLayout = true
        
        updateMouse(animated: animated)
    }
    
    override func forceClick(in location: NSPoint) {
        guard let item = item as? MediaGroupPreviewRowItem else {return}

        for i in 0 ..< item.layout.count {
            if NSPointInRect(location, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                _ = contents[i].previewMediaIfPossible()
                break
            }
        }
    }
    
    override func updateMouse(animated: Bool) {
        updateControl()
    }
    
    override func mouseDown(with event: NSEvent) {
        guard let item = item as? MediaGroupPreviewRowItem else {return}
        let point = convert(event.locationInWindow, from: nil)
        draggingIndex = nil
        previous = point
        for i in 0 ..< item.layout.count {
            if NSPointInRect(point, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                self.startPoint = point
                self.draggingIndex = i
                addSubview(contents[i])
                break
            }
        }
        updateControl()
        super.mouseDown(with: event)
    }
    
    override func mouseUp(with event: NSEvent) {
        
        guard let item = item as? MediaGroupPreviewRowItem else {return}

        var point = convert(event.locationInWindow, from: nil)
        point = NSMakePoint(min(max(0, point.x), frame.width - 10), min(max(0, point.y), frame.height - 10))
        if let index = draggingIndex, let newIndex = item.layout.moveItemIfNeeded(at: index, point: point) {
            applyMove(from: index, to: newIndex, item: item)
        } else {
            for i in 0 ..< item.layout.count {
                let rect = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)
                contents[i].frame = rect
            }
        }
        
        draggingIndex = nil
        startPoint = NSZeroPoint
        updateControl()
    }
    private func applyMove(from index: Int, to newIndex: Int, item: MediaGroupPreviewRowItem) {
        let from = item.urls[index]
        let to = item.urls[newIndex]
        let current = contents[index]
        contents.remove(at: index)
        contents.insert(current, at: newIndex)
        item.urls.move(at: index, to: newIndex)
        item.parameters.move(at: index, to: newIndex)

        _ = item.makeSize(frame.width, oldWidth: 0)
        item.table?.noteHeightOfRow(item.index, true)

        item.reorder(from, to)

        set(item: item, animated: true)
        for i in 0 ..< item.layout.count {
            let rect = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)
            contents[i].frame = rect
        }
    }

    private func accessibilityMove(url: URL, offset: Int) -> Bool {
        guard let item = item as? MediaGroupPreviewRowItem, draggingIndex == nil,
              let index = item.urls.firstIndex(of: url) else {
            return false
        }
        let newIndex = index + offset
        guard item.urls.indices.contains(newIndex) else {
            return false
        }
        let target = item.layout.frame(at: newIndex)
        guard item.layout.moveItemIfNeeded(at: index, point: NSMakePoint(target.midX, target.midY)) == newIndex else {
            return false
        }
        applyMove(from: index, to: newIndex, item: item)
        updateControl()
        return true
    }

    private var accessibilityMediaElements: [NSAccessibilityElement] = []

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, let item = item as? MediaGroupPreviewRowItem, item.layout.count > 1 else {
            return super.accessibilityChildren()
        }
        let count = item.layout.count
        while accessibilityMediaElements.count > count {
            accessibilityMediaElements.removeLast()
        }
        while accessibilityMediaElements.count < count {
            accessibilityMediaElements.append(NSAccessibilityElement())
        }
        for (i, element) in accessibilityMediaElements.enumerated() {
            let media = item.layout.messages[i].media[0]
            let url = item.urls[i]
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.image)
            element.setAccessibilityLabel(previewSenderAccessibilityLabel(for: media))
            element.setAccessibilityValue(strings().voiceOverCommonItemOf(i + 1, count))
            element.setAccessibilityFrameInParentSpace(item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y))
            var actions: [NSAccessibilityCustomAction] = []
            if media is TelegramMediaImage || canEditPreviewVideo(media) {
                actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonEdit, handler: { [weak item] in
                    item?.edit(url)
                    return item != nil
                }))
            }
            if media is TelegramMediaImage {
                actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonDraw, handler: { [weak item] in
                    item?.paint(url)
                    return item != nil
                }))
            }
            if i > 0 {
                actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonMoveEarlier, handler: { [weak self] in
                    return self?.accessibilityMove(url: url, offset: -1) ?? false
                }))
            }
            if i < count - 1 {
                actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonMoveLater, handler: { [weak self] in
                    return self?.accessibilityMove(url: url, offset: 1) ?? false
                }))
            }
            actions.append(NSAccessibilityCustomAction(name: strings().voiceOverCommonDelete, handler: { [weak item] in
                item?.delete(url)
                return item != nil
            }))
            element.setAccessibilityCustomActions(actions)
        }
        return accessibilityMediaElements
    }

    private var previous: NSPoint = NSZeroPoint
    override func mouseDragged(with event: NSEvent) {
        guard let item = item as? MediaGroupPreviewRowItem else {return}

        let point = convert(event.locationInWindow, from: nil)
       
        if let index = draggingIndex {
            let past = contents[index].frame

            var current = contents[index].frame.origin
            current.x += (point.x - previous.x)
            current.y += (point.y - previous.y)
            
            
            let size = contents[index].frame.size.fitted(NSMakeSize(150, 150))
            current.x -= (size.width - past.width) * ((point.x - past.minX) / past.width)
            current.y -= (size.height - past.height) * ((point.y - past.minY) / past.height)
            
            
            if size != contents[index].frame.size {
                contents[index].setFrameSize(size)
            }
            contents[index].setFrameOrigin(current)


            
            previous = point
            
            
            
            
            let layout = GroupedLayout(item.layout.messages)
            layout.measure(NSMakeSize(frame.width, frame.width))
            
            if layout.moveItemIfNeeded(at: index, point: point) != nil {
                
                for i in 0 ..< layout.count {
                    let current = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y).origin
                    if i != index {
                        contents[i].setFrameOrigin(current)
                    }
                }
            } else {
                for i in 0 ..< item.layout.count {
                    if i != index {
                        contents[i].setFrameOrigin(item.layout.frame(at: i).origin.offsetBy(dx: offset.x, dy: offset.y))
                    }
                }
            }
        }
        updateControl()
    }
    
    override var needsDisplay: Bool {
        get {
            return super.needsDisplay
        }
        set {
            super.needsDisplay = newValue
            for content in contents {
                content.needsDisplay = newValue
            }
        }
    }
    override var backgroundColor: NSColor {
        didSet {
            for content in contents {
                content.backgroundColor = backdorColor
            }
        }
    }
    
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        
        updateControl()
        
    }
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateControl()
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateControl()
    }
    
    
    func updateControl() {
        
        addSubview(editControl)
        if let paidView {
            addSubview(paidView)
        }
        
        
        guard let item = item as? MediaGroupPreviewRowItem else {
            return
        }
        
        let location = self.convert(self.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        
        var found = false
        for i in 0 ..< item.layout.count {
            let rect = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)
            if rect.contains(location) {
                self.editControl.isVideo = canEditPreviewVideo(item.layout.messages[i].media[0])
                self.editControl.canEdit = item.layout.messages[i].media[0] is TelegramMediaImage || self.editControl.isVideo
                
                self.editControl.set(edit: { [weak item] in
                    guard let item = item else {return}
                    item.edit(item.urls[i])
                }, paint: { [weak item] in
                    guard let item = item else {return}
                    item.paint(item.urls[i])
                }, delete: { [weak item] in
                    guard let item = item else {return}
                    item.delete(item.urls[i])
                }, editedData: item.editedData[item.urls[i]])
                
                self.editControl.setFrameOrigin(NSMakePoint(rect.maxX - editControl.frame.width - 5, rect.maxY - editControl.frame.height - 5))
                found = true
                break
            }
        }
        
        self.editControl.isHidden = self.draggingIndex != nil || !found
        
        
    }
    
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            for content in contents {
                content.willRemove()
            }
        }
    }

    
    override var backdorColor: NSColor {
        return .clear
    }
    
    
    override func layout() {
        super.layout()
        guard let item = item as? MediaGroupPreviewRowItem else {return}
        
        assert(contents.count == item.layout.count)
        
        if let _ = draggingIndex {
            return
        }
        
        for i in 0 ..< item.layout.count {
            contents[i].setFrameOrigin(item.layout.frame(at: i).origin.offsetBy(dx: offset.x, dy: offset.y))
            if let control = contents[i].subviews.first(where: { $0 is MediaPreviewEditControl }) {
                control.setFrameOrigin(NSMakePoint(contents[i].frame.width - control.frame.width - 10, contents[i].frame.height - control.frame.height - 10))
            }
        }
        
        paidView?.center()
        
    }
}
