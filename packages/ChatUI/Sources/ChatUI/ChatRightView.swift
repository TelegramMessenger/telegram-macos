import Cocoa
import TGUIKit

final class ChatRightIconLayer: SimpleLayer {
    var image: CGImage? {
        didSet {
            contents = image
        }
    }

    func sizeToFit() {
        if let image = image {
            bounds = CGRect(origin: .zero, size: image.backingSize)
        }
    }
}

final class ChatRightTextLayer: SimpleLayer {
    private let drawLayer = TextViewLayer()

    var textLayout: TextViewLayout? {
        return drawLayer.textLayout
    }

    override init() {
        super.init()
        anchorPoint = .zero
        zPosition = 1
        masksToBounds = false
        addSublayer(drawLayer)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ layout: TextViewLayout) {
        bounds = CGRect(origin: .zero, size: layout.layoutSize)
        drawLayer.update(layout, size: bounds.size)
        updateDrawLayer()
        drawLayer.setNeedsDisplay()
    }

    func updateDrawLayer() {
        if drawLayer.textSize != bounds.size {
            drawLayer.textSize = bounds.size
            drawLayer.setNeedsDisplay()
        }
        let drawingBounds = bounds.insetBy(dx: -2, dy: -3)
        let drawingPosition = CGPoint(x: bounds.midX, y: bounds.midY)
        if drawLayer.bounds != drawingBounds {
            drawLayer.bounds = drawingBounds
        }
        if drawLayer.position != drawingPosition {
            drawLayer.position = drawingPosition
        }
    }

    func updateScale(_ scale: CGFloat) {
        guard drawLayer.contentsScale != scale else { return }
        drawLayer.contentsScale = scale
        drawLayer.setNeedsDisplay()
    }
}

public class ChatRightView: View, ViewDisplayDelegate {
    public let contentLayer = SimpleLayer()
    public private(set) var isContentHosted = false

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentLayer.anchorPoint = .zero
        contentLayer.zPosition = 1
        contentLayer.frame = bounds
        layer?.addSublayer(contentLayer)
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func hostContent(in parent: CALayer) {
        if !isContentHosted {
            isContentHosted = true
            contentLayer.masksToBounds = true
            contentLayer.isOpaque = true
            contentLayer.edgeAntialiasingMask = []
            if #available(macOS 10.15, *) { contentLayer.cornerCurve = .continuous }
            syncHostedAppearance()
        }
        if contentLayer.superlayer !== parent {
            parent.addSublayer(contentLayer)
        }
    }

    public func restoreContent() {
        guard isContentHosted else { return }
        isContentHosted = false
        contentLayer.removeAllAnimations()
        contentLayer.masksToBounds = false
        contentLayer.isOpaque = false
        contentLayer.edgeAntialiasingMask = [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
        contentLayer.backgroundColor = nil
        contentLayer.cornerRadius = 0
        contentLayer.opacity = 1
        contentLayer.isHidden = false
        contentLayer.frame = bounds
        layer?.addSublayer(contentLayer)
    }

    public func setLayerCornerRadius(_ radius: CGFloat) {
        layer?.cornerRadius = radius
        if isContentHosted, contentLayer.cornerRadius != radius {
            contentLayer.cornerRadius = radius
        }
    }

    public func updateHostedFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        guard isContentHosted else { return }
        if self.frame != frame {
            self.frame = frame
        }
        transition.updateFrame(layer: contentLayer, frame: frame)
    }

    private func syncHostedAppearance() {
        guard isContentHosted, let layer else { return }
        contentLayer.backgroundColor = layer.backgroundColor
        contentLayer.cornerRadius = layer.cornerRadius
        contentLayer.opacity = layer.opacity
        contentLayer.isHidden = isHidden
    }

    public override var backgroundColor: NSColor {
        didSet {
            if isContentHosted {
                contentLayer.backgroundColor = layer?.backgroundColor
            }
        }
    }

    public override var isHidden: Bool {
        didSet {
            if isContentHosted, contentLayer.isHidden != isHidden {
                contentLayer.isHidden = isHidden
            }
        }
    }

    public override func change(opacity to: CGFloat, animated: Bool = true, _ save: Bool = true, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, completion: ((Bool) -> Void)? = nil) {
        super.change(opacity: to, animated: animated, save, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)
        guard isContentHosted, Float(to) != contentLayer.opacity else { return }
        if animated {
            var from = CGFloat(contentLayer.opacity)
            if let presentation = contentLayer.presentation(), contentLayer.animation(forKey: "opacity") != nil {
                from = CGFloat(presentation.opacity)
            }
            contentLayer.animateAlpha(from: from, to: to, duration: duration, timingFunction: timingFunction, removeOnCompletion: removeOnCompletion)
        } else {
            contentLayer.removeAnimation(forKey: "opacity")
        }
        if save {
            contentLayer.opacity = Float(to)
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if !isContentHosted, contentLayer.frame.size != newSize {
            contentLayer.frame = bounds
        }
    }

    static func makeTextLayer(_ frame: NSRect) -> ChatRightTextLayer {
        let layer = ChatRightTextLayer()
        layer.frame = frame
        return layer
    }

    static func makeIconLayer(_ frame: NSRect) -> ChatRightIconLayer {
        let layer = ChatRightIconLayer()
        layer.anchorPoint = .zero
        layer.zPosition = 1
        layer.masksToBounds = true
        layer.frame = frame
        return layer
    }

    static func removeIcon(_ layer: CALayer, animated: Bool) {
        if animated {
            let from = layer.presentation()?.opacity ?? layer.opacity
            layer.animateAlpha(from: CGFloat(from), to: 0, duration: 0.2, timingFunction: .easeOut, removeOnCompletion: false, completion: { [weak layer] _ in
                layer?.removeFromSuperlayer()
            })
            layer.animateScaleCenter(from: 1, to: 0.01, duration: 0.2, removeOnCompletion: false, timingFunction: .easeOut)
        } else {
            layer.removeFromSuperlayer()
        }
    }

    var stateView: ChatRightIconLayer?
    var readImageView: ChatRightIconLayer?
    var dateView: ChatRightTextLayer?

    func setPreview(date: TextViewLayout, state: CGImage?, read: CGImage?, frames: ChatCompactRowGeometry.RightFrames) {
        let dateLayer = dateView ?? ChatRightView.makeTextLayer(.zero)
        if dateView == nil {
            dateView = dateLayer
            contentLayer.addSublayer(dateLayer)
        }
        dateLayer.update(date)
        dateLayer.frame = frames.date ?? .zero
        dateLayer.updateDrawLayer()
        func updateIcon(_ layer: inout ChatRightIconLayer?, image: CGImage?, rect: CGRect?) {
            guard let image, let rect else {
                layer?.removeFromSuperlayer()
                layer = nil
                return
            }
            let icon = layer ?? ChatRightView.makeIconLayer(rect)
            if layer == nil {
                layer = icon
                contentLayer.addSublayer(icon)
            }
            icon.image = image
            icon.frame = rect
        }
        updateIcon(&stateView, image: state, rect: frames.state)
        updateIcon(&readImageView, image: read, rect: frames.read)
        if let window {
            updateTextScale(window.backingScaleFactor)
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            updateTextScale(window.backingScaleFactor)
        }
    }

    func updateTextScale(_ scale: CGFloat) {
        dateView?.updateScale(scale)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            updateTextScale(window.backingScaleFactor)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        superview?.mouseUp(with: event)
    }
}
