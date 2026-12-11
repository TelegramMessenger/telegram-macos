import Cocoa

private final class AIDuckBubbleLayerHost: NSView {
    init(hosting hosted: CALayer) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(hosted)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

final class AIDuckChatBubbleView: NSView {
    let renderer = AIDuckChatBubbleRenderer()
    private let backHost: AIDuckBubbleLayerHost
    private let frontHost: AIDuckBubbleLayerHost
    private var neural: (any AIAssistantActivityView)?
    var onPress: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?
    var passesThrough: (() -> Bool)?
    var neuralColor: NSColor = NSColor(red: 0.62, green: 0.8, blue: 1, alpha: 1) {
        didSet {
            neural?.color = neuralColor
        }
    }

    var isPaused = false {
        didSet {
            updateNeural()
        }
    }

    override init(frame frameRect: NSRect) {
        backHost = AIDuckBubbleLayerHost(hosting: renderer.back)
        frontHost = AIDuckBubbleLayerHost(hosting: renderer.front)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(backHost)
        addSubview(frontHost)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return false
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

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backHost.frame = bounds
        frontHost.frame = bounds
        renderer.back.frame = bounds
        renderer.front.frame = bounds
        renderer.setContentsScale(window?.backingScaleFactor ?? 2)
        CATransaction.commit()
    }

    var front: Bool {
        return renderer.physics?.front ?? false
    }

    func advance(_ elapsed: Double) {
        renderer.advance(elapsed)
        updateNeural()
    }

    func render() {
        renderer.render()
        updateNeural()
    }

    private func updateNeural() {
        guard let core = renderer.core else {
            return
        }
        let visible = core.level > 0.02 && !isPaused && !isHidden
        if !visible {
            if let neural, !neural.isHidden {
                neural.isHidden = true
            }
            return
        }
        let view: any AIAssistantActivityView
        if let neural {
            view = neural
        } else {
            guard let activity = AIAssistantActivityHooks.makeView(NSRect(x: 0, y: 0, width: 30, height: 30)) else { return }
            view = activity
            view.color = neuralColor
            addSubview(view, positioned: .above, relativeTo: backHost)
            neural = view
        }
        let side = max(4, round(AIDuckBubblePhysics.Layout.coreRadius * 2 * 2.6))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if view.frame.size != NSSize(width: side, height: side) {
            view.setFrameSize(NSSize(width: side, height: side))
        }
        view.setFrameOrigin(NSPoint(x: core.center.x - side / 2, y: core.center.y - side / 2))
        view.layer?.opacity = Float(min(1, core.level * 1.2))
        CATransaction.commit()
        if view.isHidden {
            view.isHidden = false
        }
    }

    static func angle(for center: CGPoint, in bounds: CGRect) -> Double {
        let horizontal: Double = center.x > bounds.midX ? -1 : 1
        let vertical: Double = center.y > bounds.maxY - 190 ? -1 : 1
        return atan2(vertical, horizontal)
    }
}
