import Cocoa
import NeuralActivityViews

final class AIDuckChatBubbleView: NSView {
    private static let neuralColor = NSColor(red: 0.62, green: 0.8, blue: 1, alpha: 1)
    private static let neuralSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let renderer = AIDuckChatBubbleRenderer()
    private var neural: ChatNeuralActivitySurface?
    private var neuralPlaying = false
    private weak var neuralWindow: NSWindow?
    var onPress: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?
    var passesThrough: (() -> Bool)?
    var isPaused = false {
        didSet {
            updateNeural()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        renderer.back.zPosition = -1
        renderer.front.zPosition = 1
        layer?.addSublayer(renderer.back)
        layer?.addSublayer(renderer.front)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard passesThrough?() != true, !isHidden, (layer?.opacity ?? 1) > 0.5, let superview else {
            return nil
        }
        let local = convert(point, from: superview)
        return renderer.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onPress?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        onRelease?(event)
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if layer?.sublayers?.last !== renderer.front {
            layer?.addSublayer(renderer.front)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.back.frame = bounds
        renderer.front.frame = bounds
        renderer.setContentsScale(window?.backingScaleFactor ?? 2)
        CATransaction.commit()
    }

    func appear() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer?.presentation()?.opacity ?? 0
        fade.toValue = 1
        fade.duration = 0.25
        layer?.opacity = 1
        layer?.add(fade, forKey: "duck.show")
    }

    func disappear(after delay: Double = 0) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = delay > 0 ? 1 : (layer?.presentation()?.opacity ?? 1)
        fade.toValue = 0
        fade.duration = 0.2
        if delay > 0 {
            fade.beginTime = CACurrentMediaTime() + delay
            fade.fillMode = .backwards
        }
        layer?.opacity = 0
        layer?.add(fade, forKey: "duck.hide")
    }

    var front: Bool {
        return renderer.physics?.front ?? false
    }

    func advance(_ elapsed: Double) {
        renderer.advance(elapsed)
        updateNeural()
    }

    private func updateNeural() {
        guard let core = renderer.core else {
            return
        }
        let visible = core.level > 0.02 && !isPaused && !isHidden
        if !visible {
            if let neural, !neural.layer.isHidden {
                neural.layer.isHidden = true
                setNeuralPlaying(false)
            }
            return
        }
        let surface: ChatNeuralActivitySurface
        if let neural {
            surface = neural
        } else {
            surface = ChatNeuralActivitySurface()
            surface.layer.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(surface.layer)
            neural = surface
        }
        let side = max(4, round(AIDuckBubblePhysics.Layout.coreRadius * 2 * 2.6))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer.frame = NSRect(x: core.center.x - side / 2, y: core.center.y - side / 2, width: side, height: side)
        surface.update(size: NSSize(width: side, height: side), scale: window?.backingScaleFactor ?? 2, color: AIDuckChatBubbleView.neuralColor, space: window?.colorSpace?.cgColorSpace ?? AIDuckChatBubbleView.neuralSpace)
        surface.layer.opacity = Float(min(1, core.level * 1.2))
        surface.layer.isHidden = false
        CATransaction.commit()
        setNeuralPlaying(window != nil)
    }

    private func setNeuralPlaying(_ playing: Bool) {
        guard playing != neuralPlaying || window !== neuralWindow else {
            return
        }
        neuralPlaying = playing
        neuralWindow = window
        neural?.setPlaying(playing, in: window)
    }
}
