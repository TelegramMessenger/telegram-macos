import Cocoa
import TGUIKit
struct ChatTopicIconIdentity: Equatable {
    private enum Content: Equatable {
        case custom(Int64, NSColor)
        case generated(String, Int32)
        case general(NSColor)
        case unavailable(Int64)
    }

    private let account: ObjectIdentifier
    private let content: Content

    init(account: AnyObject, fileId: Int64?, title: String?, iconColor: Int32, isGeneral: Bool, generalColor: NSColor, customColor: NSColor, fallbackId: Int64 = 0) {
        self.account = ObjectIdentifier(account)
        if let fileId, fileId != 0 {
            content = .custom(fileId, customColor)
        } else if let title {
            if isGeneral {
                content = .general(generalColor)
            } else {
                content = .generated(String(title.prefix(1)), iconColor)
            }
        } else {
            content = .unavailable(fallbackId)
        }
    }
}

func fixtureGeneratedIconId(_ file: FixtureFile, _ threadData: FixtureTopicInfo) -> Int64 { file.fileId.id }
final class NativeTopicView : Control {
    private let textView = TextView()
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        scaleOnClick = true
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(item: TopicReplyItemLayout, animated: Bool) {
        textView.update(item.text)
        updateInlineStickers(context: item.context, view: textView, textLayout: item.text)
    }
    
    func updateInlineStickers(context: any AccountContextProtocol, view textView: TextView, textLayout: TextViewLayout) {
        var validIds: [InlineStickerItemLayer.Key] = []
        var index: Int = textView.hashValue

        for item in textLayout.embeddedItems {
            if let stickerItem = item.value as? InlineStickerItem, case let .attribute(emoji) = stickerItem.source {
                
                let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index)
                validIds.append(id)
                
                
                var rect: NSRect
                rect = item.rect.insetBy(dx: 2, dy: 2)

                rect = rect.offsetBy(dx: 6, dy: 2)

                
                let view: InlineStickerItemLayer
                if let current = self.inlineStickerItemViews[id], current.frame.size == rect.size {
                    view = current
                } else {
                    self.inlineStickerItemViews[id]?.removeFromSuperlayer()
                    view = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, playPolicy: .playCount(2))
                    self.inlineStickerItemViews[id] = view
                    view.superview = textView
                    textView.addEmbeddedLayer(view)
                }
                index += 1
                view.frame = rect
            }
        }
        
        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in self.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            self.inlineStickerItemViews.removeValue(forKey: key)
        }
        updateAnimatableContent()
    }
    
    func updateAnimatableContent() -> Void {
        for (_, value) in inlineStickerItemViews {
            if let superview = value.superview {
                var isKeyWindow: Bool = false
                if let window = self.window {
                    if !window.canBecomeKey {
                        isKeyWindow = true
                    } else {
                        isKeyWindow = window.isKeyWindow
                    }
                }
                value.isPlayable = NSIntersectsRect(value.frame, superview.visibleRect) && isKeyWindow
            }
        }
    }

    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: textView, frame: textView.centerFrameX(y: 0))
    }
}

extension NativeTopicView {
var iconsForTesting: [InlineStickerItemLayer] { Array(inlineStickerItemViews.values) }
var textFrameForTesting: CGRect { textView.frame }
}
final class PreIdentityTopicView: Control {
    private let textLayer = TextViewLayer()
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textLayer.anchorPoint = .zero
        textLayer.position = NSPoint(x: -2, y: -3)
        layer?.addSublayer(textLayer)
        scaleOnClick = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var accessibilityDefaultLabel: String? {
        let text = textLayer.textLayout?.attributedString.string
        return text?.isEmpty == false ? text : nil
    }

    func update(item: TopicReplyItemLayout, animated: Bool) {
        textLayer.update(item.text)
        let drawingBounds = CGRect(origin: .zero, size: textLayer.textSize).insetBy(dx: -2, dy: -3)
        if textLayer.bounds != drawingBounds { textLayer.bounds = drawingBounds }
        updateInlineStickers(context: item.context, textLayout: item.text)
        updateScale()
        updateAnimatableContent()
    }

    private func updateInlineStickers(context: any AccountContextProtocol, textLayout: TextViewLayout) {
        var validIds: [InlineStickerItemLayer.Key] = []
        var index = hashValue
        for item in textLayout.embeddedItems {
            if let stickerItem = item.value as? InlineStickerItem, case let .attribute(emoji) = stickerItem.source {
                let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index)
                validIds.append(id)
                let rect = item.rect.insetBy(dx: 2, dy: 2).offsetBy(dx: 6, dy: 2)
                let icon: InlineStickerItemLayer
                if let current = inlineStickerItemViews[id], current.frame.size == rect.size {
                    icon = current
                } else {
                    inlineStickerItemViews[id]?.isPlayable = false
                    inlineStickerItemViews[id]?.removeFromSuperlayer()
                    icon = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, playPolicy: .playCount(2))
                    inlineStickerItemViews[id] = icon
                    icon.superview = self
                    textLayer.addSublayer(icon)
                }
                index += 1
                icon.frame = rect
            }
        }
        let obsolete = inlineStickerItemViews.keys.filter { !validIds.contains($0) }
        for key in obsolete {
            if let icon = inlineStickerItemViews.removeValue(forKey: key) {
                icon.isPlayable = false
                icon.removeFromSuperlayer()
            }
        }
    }

    func updateAnimatableContent() {
        guard !inlineStickerItemViews.isEmpty else { return }
        let canPlay = window.map { !$0.canBecomeKey || $0.isKeyWindow } ?? false
        let textFrame = textLayer.frame.insetBy(dx: 2, dy: 3)
        let visibleText = visibleRect.intersection(textFrame)
        for icon in inlineStickerItemViews.values {
            let iconFrame = icon.frame.offsetBy(dx: textFrame.minX, dy: textFrame.minY)
            icon.isPlayable = canPlay && NSIntersectsRect(iconFrame, visibleText)
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let origin = CGPoint(x: CGFloat(roundf(Float((frame.width - textLayer.textSize.width) / 2))), y: 0)
        let drawingBounds = CGRect(origin: .zero, size: textLayer.textSize).insetBy(dx: -2, dy: -3)
        let position = CGPoint(x: origin.x - 2, y: origin.y - 3)
        switch transition {
        case .immediate:
            if textLayer.bounds != drawingBounds { textLayer.bounds = drawingBounds }
            if textLayer.position != position { textLayer.position = position }
        case let .animated(duration, curve):
            if textLayer.bounds != drawingBounds {
                let previous = textLayer.presentation()?.bounds ?? textLayer.bounds
                textLayer.bounds = drawingBounds
                textLayer.animateBounds(from: previous, to: drawingBounds, duration: duration, timingFunction: curve.timingFunction)
            }
            if textLayer.position != position {
                let previous = textLayer.presentation()?.position ?? textLayer.position
                textLayer.position = position
                textLayer.animatePosition(from: previous, to: position, duration: duration, timingFunction: curve.timingFunction)
            }
        }
        updateScale()
        updateAnimatableContent()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        updateAnimatableContent()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateAnimatableContent()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    private func updateScale() {
        if textLayer.contentsScale != backingScaleFactor {
            textLayer.contentsScale = backingScaleFactor
            textLayer.setNeedsDisplay()
        }
    }
}

extension PreIdentityTopicView {
var iconsForTesting: [InlineStickerItemLayer] { Array(inlineStickerItemViews.values) }
var textFrameForTesting: CGRect { textLayer.frame.insetBy(dx: 2, dy: 3) }
}
final class CandidateTopicView: Control {
    private let textLayer = TextViewLayer()
    private var iconIdentity: ChatTopicIconIdentity?
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textLayer.anchorPoint = .zero
        textLayer.position = NSPoint(x: -2, y: -3)
        layer?.addSublayer(textLayer)
        scaleOnClick = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var accessibilityDefaultLabel: String? {
        let text = textLayer.textLayout?.attributedString.string
        return text?.isEmpty == false ? text : nil
    }

    func update(item: TopicReplyItemLayout, animated: Bool) {
        if iconIdentity != item.iconIdentity {
            for icon in inlineStickerItemViews.values {
                icon.isPlayable = false
                icon.removeFromSuperlayer()
            }
            inlineStickerItemViews.removeAll(keepingCapacity: true)
            iconIdentity = item.iconIdentity
        }
        textLayer.update(item.text)
        let drawingBounds = CGRect(origin: .zero, size: textLayer.textSize).insetBy(dx: -2, dy: -3)
        if textLayer.bounds != drawingBounds { textLayer.bounds = drawingBounds }
        updateInlineStickers(context: item.context, textLayout: item.text)
        updateScale()
        updateAnimatableContent()
    }

    private func updateInlineStickers(context: any AccountContextProtocol, textLayout: TextViewLayout) {
        var validIds: [InlineStickerItemLayer.Key] = []
        var index = hashValue
        for item in textLayout.embeddedItems {
            if let stickerItem = item.value as? InlineStickerItem, case let .attribute(emoji) = stickerItem.source {
                let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index)
                validIds.append(id)
                let rect = item.rect.insetBy(dx: 2, dy: 2).offsetBy(dx: 6, dy: 2)
                let icon: InlineStickerItemLayer
                if let current = inlineStickerItemViews[id], current.frame.size == rect.size {
                    icon = current
                } else {
                    inlineStickerItemViews[id]?.isPlayable = false
                    inlineStickerItemViews[id]?.removeFromSuperlayer()
                    icon = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, playPolicy: .playCount(2))
                    inlineStickerItemViews[id] = icon
                    icon.superview = self
                    textLayer.addSublayer(icon)
                }
                index += 1
                icon.frame = rect
            }
        }
        let obsolete = inlineStickerItemViews.keys.filter { !validIds.contains($0) }
        for key in obsolete {
            if let icon = inlineStickerItemViews.removeValue(forKey: key) {
                icon.isPlayable = false
                icon.removeFromSuperlayer()
            }
        }
    }

    func updateAnimatableContent() {
        guard !inlineStickerItemViews.isEmpty else { return }
        let canPlay = window.map { !$0.canBecomeKey || $0.isKeyWindow } ?? false
        let textFrame = textLayer.frame.insetBy(dx: 2, dy: 3)
        let visibleText = visibleRect.intersection(textFrame)
        for icon in inlineStickerItemViews.values {
            let iconFrame = icon.frame.offsetBy(dx: textFrame.minX, dy: textFrame.minY)
            icon.isPlayable = canPlay && NSIntersectsRect(iconFrame, visibleText)
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let origin = CGPoint(x: CGFloat(roundf(Float((frame.width - textLayer.textSize.width) / 2))), y: 0)
        let drawingBounds = CGRect(origin: .zero, size: textLayer.textSize).insetBy(dx: -2, dy: -3)
        let position = CGPoint(x: origin.x - 2, y: origin.y - 3)
        switch transition {
        case .immediate:
            if textLayer.bounds != drawingBounds { textLayer.bounds = drawingBounds }
            if textLayer.position != position { textLayer.position = position }
        case let .animated(duration, curve):
            if textLayer.bounds != drawingBounds {
                let previous = textLayer.presentation()?.bounds ?? textLayer.bounds
                textLayer.bounds = drawingBounds
                textLayer.animateBounds(from: previous, to: drawingBounds, duration: duration, timingFunction: curve.timingFunction)
            }
            if textLayer.position != position {
                let previous = textLayer.presentation()?.position ?? textLayer.position
                textLayer.position = position
                textLayer.animatePosition(from: previous, to: position, duration: duration, timingFunction: curve.timingFunction)
            }
        }
        updateScale()
        updateAnimatableContent()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        updateAnimatableContent()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateAnimatableContent()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    private func updateScale() {
        if textLayer.contentsScale != backingScaleFactor {
            textLayer.contentsScale = backingScaleFactor
            textLayer.setNeedsDisplay()
        }
    }
}

extension CandidateTopicView {
var iconsForTesting: [InlineStickerItemLayer] { Array(inlineStickerItemViews.values) }
var textFrameForTesting: CGRect { textLayer.frame.insetBy(dx: 2, dy: 3) }
}
