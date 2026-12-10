import Cocoa
import HostedRows
import TGUIKit
import Localization
import TelegramCore

import Postbox
import SwiftSignalKit
import ChatHistoryModel
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import TelegramMediaImages
import StickerPreview
import MediaSenderTypes
import LottiePlayer
import InputView
import InlineStickerLayer
import TelegramMediaResources
import LoomCore
import LoomUI

private final class EmptyPreviewSenderGroupedLayout: PreviewSenderGroupedLayoutHost {
    let messages: [Message]
    var count: Int { 0 }
    var dimensions: NSSize { .zero }
    init(_ messages: [Message]) { self.messages = messages }
    func measure(_ size: NSSize, preview: Bool) {}
    func frame(at index: Int) -> NSRect { .zero }
    func moveItemIfNeeded(at index: Int, point: NSPoint) -> Int? { nil }
}

class MediaGroupPreviewRowItem: HostedRowItem {
    fileprivate let context: any AccountContextProtocol
    private let _stableId: UInt32 = arc4random()
    fileprivate let layout: any PreviewSenderGroupedLayoutHost
    fileprivate let reorder:(URL, URL)->Void
    fileprivate var urls: [URL]
    fileprivate let editedData: [URL: OpaqueEditedImageData]
    fileprivate let renderingPreviews: [URL: CGImage]
    fileprivate let edit:(URL)->Void
    fileprivate let paint:(URL)->Void
    fileprivate let delete:(URL)->Void
    fileprivate var parameters: [(any PreviewSenderMediaParametersHost)?]
    fileprivate let payAmount: Int64?
    init(_ initialSize: NSSize, messages: [Message], urls: [URL], editedData: [URL : OpaqueEditedImageData], renderingPreviews: [URL : CGImage] = [:], spoilers: [Bool], payAmount: Int64?, edit: @escaping(URL)->Void, paint: @escaping(URL)->Void, delete:@escaping(URL)->Void, context: any AccountContextProtocol, reorder:@escaping(URL, URL)->Void) {
        let layout = PreviewSenderChatHooks.shared.makeGroupedLayout(messages) ?? EmptyPreviewSenderGroupedLayout(messages)
        self.layout = layout
        self.editedData = editedData
        self.renderingPreviews = renderingPreviews
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.reorder = reorder
        self.context = context
        self.payAmount = payAmount
        let attachmentCount = min(messages.count, urls.count, spoilers.count)
        let positions = layout.messages.compactMap { shown in
            messages.prefix(attachmentCount).firstIndex(where: { $0.id == shown.id })
        }
        let order = positions.count == layout.messages.count ? positions : Array(0 ..< min(attachmentCount, layout.messages.count))
        self.urls = order.map { urls[$0] }
        self.parameters = order.map {
            PreviewSenderChatHooks.shared.makeGroupMediaParameters(messages[$0].media[0], spoilers[$0] || payAmount != nil)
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
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonEdit, handler: { [weak self] in
                self?.edit(url)
                return self != nil
            }))
        }
        if media is TelegramMediaImage {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDraw, handler: { [weak self] in
                self?.paint(url)
                return self != nil
            }))
        }
        actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDelete, handler: { [weak self] in
            self?.delete(url)
            return self != nil
        }))
        return actions
    }
    
}

class MediaGroupPreviewRowView : HostedRowView, ModalPreviewRowViewProtocol {
    private var contents: [any PreviewSenderMediaContentViewHost] = []
    private(set) var draggingIndex: Int? = nil
    private var paidView: PreviewSenderPaidPricePill?
    
    private let editControl = MediaPreviewEditControl()
    
    
    func fileAtPoint(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        
        guard let item = item as? MediaGroupPreviewRowItem else { return nil }
        
        for i in 0 ..< min(item.layout.count, contents.count) {
            if NSPointInRect(point, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                return contents[i].quickPreviewMedia(includeExtendedTypes: false)
            }
        }
        return nil
    }

    func attachmentUrl(at point: NSPoint) -> URL? {
        guard let item = item as? MediaGroupPreviewRowItem else { return nil }
        for i in 0 ..< min(item.layout.count, item.urls.count) {
            if NSPointInRect(point, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                return item.urls[i]
            }
        }
        return nil
    }

    override func showContextMenu(_ event: NSEvent) {
        nextResponder?.rightMouseDown(with: event)
    }

    override func updateColors() {
        super.updateColors()
        for content in contents {
            content.setBackgroundColor(.clear)
        }
    }
    
    private var offset: NSPoint {
        guard let item = item as? MediaGroupPreviewRowItem else { return NSZeroPoint }
        return NSMakePoint((frame.width - item.layout.dimensions.width) / 2, 6)
    }
    
    override func set(item: HostedRowItem, animated: Bool) {
        
        guard let item = item as? MediaGroupPreviewRowItem else {return}
        
        if contents.count > item.layout.count {
            let contentCount = contents.count
            let layoutCount = item.layout.count
            
            for i in layoutCount ..< contentCount {
                contents[i].view.removeFromSuperview()
            }
            contents = Array(contents.prefix(layoutCount))
        } else if contents.count < item.layout.count {
            let contentCount = contents.count
            for _ in contentCount ..< item.layout.count {
                if let host = PreviewSenderChatHooks.shared.makeInteractiveContentView() {
                    contents.append(host)
                }
            }
        }
                
        for i in 0 ..< contents.count {
            let content = contents[i]
            addSubview(content.view)
        }
        
        let count = min(contents.count, item.layout.count)
        for i in 0 ..< count {
            contents[i].update(with: item.layout.messages[i].media[0], size: item.layout.frame(at: i).size, context: item.context, parameters: i < item.parameters.count ? item.parameters[i] : nil, animated: false, positionFlags: nil)
            updateMediaPreviewRendering(i < item.urls.count ? item.renderingPreviews[item.urls[i]] : nil, in: contents[i].view, animated: animated)
        }
        super.set(item: item, animated: animated)
        
        
        if let payAmount = item.payAmount {
            let current: PreviewSenderPaidPricePill
            if let view = self.paidView {
                current = view
            } else {
                current = PreviewSenderPaidPricePill(frame: NSMakeRect(0, 0, 100, 30))
                self.paidView = current
            }
            current.update(amount: payAmount, context: item.context)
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
        for i in 0 ..< min(item.layout.count, contents.count) {
            if NSPointInRect(point, item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)) {
                self.draggingIndex = i
                addSubview(contents[i].view)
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
            for i in 0 ..< min(item.layout.count, contents.count) {
                let rect = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)
                contents[i].view.frame = rect
            }
        }
        
        draggingIndex = nil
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

        item.reorder(from, to)

        set(item: item, animated: true)
        for i in 0 ..< min(item.layout.count, contents.count) {
            let rect = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y)
            contents[i].view.frame = rect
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
            element.setAccessibilityValue(L.voiceOver.commonItemOf(i + 1, count))
            element.setAccessibilityFrameInParentSpace(item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y))
            var actions: [NSAccessibilityCustomAction] = []
            if media is TelegramMediaImage || canEditPreviewVideo(media) {
                actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonEdit, handler: { [weak item] in
                    item?.edit(url)
                    return item != nil
                }))
            }
            if media is TelegramMediaImage {
                actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDraw, handler: { [weak item] in
                    item?.paint(url)
                    return item != nil
                }))
            }
            if i > 0 {
                actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonMoveEarlier, handler: { [weak self] in
                    return self?.accessibilityMove(url: url, offset: -1) ?? false
                }))
            }
            if i < count - 1 {
                actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonMoveLater, handler: { [weak self] in
                    return self?.accessibilityMove(url: url, offset: 1) ?? false
                }))
            }
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDelete, handler: { [weak item] in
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
       
        if let index = draggingIndex, index < contents.count {
            let draggedView = contents[index].view
            let past = draggedView.frame

            var current = draggedView.frame.origin
            current.x += (point.x - previous.x)
            current.y += (point.y - previous.y)
            
            
            let size = draggedView.frame.size.fitted(NSMakeSize(150, 150))
            current.x -= (size.width - past.width) * ((point.x - past.minX) / past.width)
            current.y -= (size.height - past.height) * ((point.y - past.minY) / past.height)
            
            
            if size != draggedView.frame.size {
                draggedView.setFrameSize(size)
            }
            draggedView.setFrameOrigin(current)


            
            previous = point
            
            
            
            
            if let layout = PreviewSenderChatHooks.shared.makeGroupedLayout(item.layout.messages) {
                layout.measure(NSMakeSize(frame.width, frame.width), preview: false)
                
                if layout.moveItemIfNeeded(at: index, point: point) != nil {
                    
                    for i in 0 ..< min(layout.count, contents.count) {
                        let current = item.layout.frame(at: i).offsetBy(dx: offset.x, dy: offset.y).origin
                        if i != index {
                            contents[i].view.setFrameOrigin(current)
                        }
                    }
                } else {
                    for i in 0 ..< min(item.layout.count, contents.count) {
                        if i != index {
                            contents[i].view.setFrameOrigin(item.layout.frame(at: i).origin.offsetBy(dx: offset.x, dy: offset.y))
                        }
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
                content.setNeedsDisplay(newValue)
            }
        }
    }
    override var backgroundColor: NSColor {
        didSet {
            for content in contents {
                content.setBackgroundColor(backdorColor)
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
        
        for i in 0 ..< min(item.layout.count, contents.count) {
            let contentView = contents[i].view
            contentView.setFrameOrigin(item.layout.frame(at: i).origin.offsetBy(dx: offset.x, dy: offset.y))
            if let control = contentView.subviews.first(where: { $0 is MediaPreviewEditControl }) {
                control.setFrameOrigin(NSMakePoint(contentView.frame.width - control.frame.width - 10, contentView.frame.height - control.frame.height - 10))
            }
        }
        
        paidView?.center()
        
    }
}

private final class PreviewSenderPaidPricePill: NSVisualEffectView {
    private let caption = PreviewSenderPaidPriceCaption()

    required override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        material = .ultraDark
        blendingMode = .withinWindow
        state = .active
        addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(amount: Int64, context: any AccountContextProtocol) {
        caption.update(amount: amount, context: context)
        setFrameSize(CGSize(width: caption.frame.width + 20, height: 30))
    }

    override func layout() {
        super.layout()
        caption.centerY(x: 10)
    }
}

private final class PreviewSenderPaidPriceCaption: Control {
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.paddingH, .constant(.int(2))),
            Prop(.paddingV, .constant(.int(3))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let registry = LoomHostText(limit: 1)
    private let textView: LoomView
    private var sticker: InlineStickerItemLayer?
    private var observer: AnimatableContentObserver?
    private var isLite = false
    private var spokenText: String?

    override init() {
        textView = LoomView(document: Self.document, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: .zero)
        backgroundColor = .clear
        layer?.masksToBounds = false
        userInteractionEnabled = false
        textView.backgroundToken = "clear"
        textView.acceptsFocus = false
        addSubview(textView)
    }

    required init(frame: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static let starCurrencyFile: TelegramMediaFile = {
        let resource = LocalBundleResource(name: "star_currency_new", ext: "tgs")
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
    }()

    func update(amount: Int64, context: any AccountContextProtocol) {
        let attachment = NSAttributedString.embeddedAnimated(Self.starCurrencyFile)
        let markerRange = NSRange(location: 0, length: attachment.length)
        let text = NSMutableAttributedString(attributedString: attachment)
        text.append(string: " \(amount)", color: .white, font: .medium(.text))
        spokenText = TGUIKitAccessibility.spokenText(text)
        text.removeAttribute(TextInputAttributes.embedded, range: markerRange)
        text.removeAttribute(TGUIKitAccessibility.spokenTextAttribute, range: markerRange)
        text.addAttribute(.foregroundColor, value: NSColor.clear, range: markerRange)

        let shape = TextSystem.shapeAttributedParagraph(text, width: .greatestFiniteMagnitude, defaultFont: .normal(.text))
        let hosted = LoomHostTextLayout(lines: shape.lines.map(\.line), origins: shape.lines.map(\.frame.origin),
                                        size: shape.size, lineHeight: shape.lineHeight, string: text,
                                        paletteIdentity: textView.theme.identity, supported: true)
        let spans: [Value]
        if let hosted {
            let generation = registry.register("price", hosted)
            spans = [.record(["text": .string(text.string), "host": .string("price"), "gen": .int(Int(generation))])]
        } else {
            registry.unregister("price")
            spans = []
        }
        setFrameSize(shape.size)
        textView.performPresentationUpdate {
            textView.frame = bounds.insetBy(dx: -2, dy: -3)
            textView.runtime.set("spans", .list(spans))
            textView.updateNow()
        }

        isLite = context.isLite(.emoji)
        let marker = attachment.attribute(TextInputAttributes.embedded, at: 0, effectiveRange: nil) as? InlineStickerItem
        updateSticker(marker, frame: hosted?.embeddedRect(for: markerRange), context: context)
        updateAttachment()
    }

    private func updateSticker(_ item: InlineStickerItem?, frame: CGRect?, context: any AccountContextProtocol) {
        guard let item, case let .attribute(emoji) = item.source, let frame, frame.width > 10 else {
            sticker?.isPlayable = false
            sticker?.removeFromSuperlayer()
            sticker = nil
            return
        }
        if sticker?.fileId != emoji.fileId || sticker?.frame.size != frame.size {
            sticker?.isPlayable = false
            sticker?.removeFromSuperlayer()
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                               emoji: emoji, size: frame.size, playPolicy: item.playPolicy ?? .loop, textColor: .white)
            layer.superview = self
            self.layer?.addSublayer(layer)
            sticker = layer
        }
        sticker?.frame = frame
    }

    private func updateAttachment() {
        if window == nil || sticker == nil {
            observer = nil
        } else {
            let observer = observer ?? AnimatableContentObserver()
            observer.update(for: self, target: self, selector: #selector(updatePlayback), options: [.contentBounds, .documentFrame, .ownFrame])
            self.observer = observer
        }
        updatePlayback()
    }

    @objc private func updatePlayback() {
        guard let sticker else { return }
        updateInlineStickerPlayback([sticker], window: window, isLite: isLite)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAttachment()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateAttachment()
    }

    override func layout() {
        super.layout()
        updatePlayback()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
