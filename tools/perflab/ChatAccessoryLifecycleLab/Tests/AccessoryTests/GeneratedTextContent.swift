import Cocoa
import TGUIKit
final class ChatAccessoryTextContent {
    private(set) var nativeView: TextView?
    private(set) var textLayout: TextViewLayout?
    private(set) var frame: NSRect = .zero
    private(set) var drawingLayer: TextViewLayer?

    func update(_ layout: TextViewLayout?, in host: View) {
        textLayout = layout
        let needsNative = layout.map {
            !$0.embeddedItems.isEmpty || Self.hasSpoiler($0.attributedString) || !$0.toolTipRects.isEmpty
                || $0.hasBlockQuotes || $0.hasBlock || $0.maskBlockImage.1 != nil
        } ?? false
        if needsNative {
            drawingLayer?.removeFromSuperlayer()
            drawingLayer = nil
            let view: TextView
            if let current = nativeView {
                view = current
            } else {
                view = TextView()
                view.userInteractionEnabled = false
                view.isSelectable = false
                view.frame = frame
                view.layer?.zPosition = 1
                host.addSubview(view)
                nativeView = view
            }
            view.update(layout)
            frame = view.frame
        } else {
            nativeView?.removeFromSuperview()
            nativeView = nil
            if let layout {
                let drawing: TextViewLayer
                if let current = drawingLayer {
                    drawing = current
                } else {
                    drawing = TextViewLayer()
                    drawing.anchorPoint = .zero
                    drawing.zPosition = 1
                    host.layer?.addSublayer(drawing)
                    drawingLayer = drawing
                }
                drawing.update(layout)
                frame.size = drawing.textSize
                updateDrawingGeometry(transition: .immediate)
            } else {
                frame.size = .zero
                drawingLayer?.removeFromSuperlayer()
                drawingLayer = nil
            }
        }
        updateScale(host.backingScaleFactor)
    }

    func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        self.frame = frame
        if let nativeView { transition.updateFrame(view: nativeView, frame: frame) }
        updateDrawingGeometry(transition: transition)
    }

    func updateScale(_ scale: CGFloat) {
        if let drawingLayer, drawingLayer.contentsScale != scale {
            drawingLayer.contentsScale = scale
            drawingLayer.setNeedsDisplay()
        }
    }

    private static func hasSpoiler(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private func updateDrawingGeometry(transition: ContainedViewLayoutTransition) {
        guard let drawingLayer else { return }
        let drawingBounds = CGRect(origin: .zero, size: frame.size).insetBy(dx: -2, dy: -3)
        let drawingPosition = CGPoint(x: frame.minX - 2, y: frame.minY - 3)
        switch transition {
        case .immediate:
            if drawingLayer.bounds != drawingBounds { drawingLayer.bounds = drawingBounds }
            if drawingLayer.position != drawingPosition { drawingLayer.position = drawingPosition }
        case let .animated(duration, curve):
            if drawingLayer.bounds != drawingBounds {
                let previous = drawingLayer.presentation()?.bounds ?? drawingLayer.bounds
                drawingLayer.bounds = drawingBounds
                drawingLayer.animateBounds(from: previous, to: drawingBounds, duration: duration, timingFunction: curve.timingFunction)
            }
            if drawingLayer.position != drawingPosition {
                let previous = drawingLayer.presentation()?.position ?? drawingLayer.position
                drawingLayer.position = drawingPosition
                drawingLayer.animatePosition(from: previous, to: drawingPosition, duration: duration, timingFunction: curve.timingFunction)
            }
        }
    }
}

final class ChatAccessoryIconLayer: SimpleLayer {
    override init() {
        super.init()
        anchorPoint = .zero
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ image: CGImage) {
        contents = image
        if bounds.size != image.backingSize { bounds.size = image.backingSize }
        zPosition = 2
    }
}

