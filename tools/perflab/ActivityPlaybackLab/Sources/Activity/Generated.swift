import AppKit
import TGUIKit
public struct ActivitiesTheme : Equatable {
    public let textColor:NSColor
    public let backgroundColor:NSColor
    public init(textColor:NSColor, backgroundColor:NSColor) {
        self.textColor = textColor
        self.backgroundColor = backgroundColor
    }
    
    public static func ==(lhs: ActivitiesTheme, rhs: ActivitiesTheme) -> Bool {
        return lhs.textColor.argb == rhs.textColor.argb && lhs.backgroundColor.argb == rhs.backgroundColor.argb
    }
}


fileprivate let minDiameter: CGFloat = 3.5
fileprivate let maxDiameter: CGFloat = 8.0

public func interpolate(from: CGFloat, to: CGFloat, value: CGFloat) -> CGFloat {
    return (1.0 - value) * from + value * to
}

public func radiusFunction(_ value: CGFloat, timeOffset: CGFloat) -> CGFloat {
    var clampedValue: CGFloat = value + timeOffset
    if clampedValue > 1.0 {
        clampedValue = clampedValue - floor(clampedValue)
    }
    if clampedValue < 0.4 {
        return interpolate(from: minDiameter, to: maxDiameter, value: clampedValue / 0.4)
    }
    else if clampedValue < 0.8 {
        return interpolate(from: maxDiameter, to: minDiameter, value: (clampedValue - 0.4) / 0.4)
    }
    else {
        return minDiameter
    }
}

public struct ActivityDotFrame {
    public let rect: CGRect
    public let alpha: CGFloat
}

public func typingDotsFrame(_ animationValue: CGFloat) -> [ActivityDotFrame] {
    let leftPadding: CGFloat = 5.0
    let topPadding: CGFloat = 7
    let distance: CGFloat = 12.0 / 2.0
    let minAlpha: CGFloat = 0.75
    let deltaAlpha: CGFloat = 1.0 - minAlpha
    var dots: [ActivityDotFrame] = []
    for (index, timeOffset) in [CGFloat(0.4), 0.2, 0.0].enumerated() {
        var radius = radiusFunction(animationValue, timeOffset: timeOffset)
        radius = (max(minDiameter, radius) - minDiameter) / (maxDiameter - minDiameter)
        radius = radius * 1.5
        let rect = NSMakeRect(leftPadding + distance * CGFloat(index) - minDiameter / 2.0 - radius / 2.0, topPadding - minDiameter / 2.0 - radius / 2.0, minDiameter + radius, minDiameter + radius)
        dots.append(ActivityDotFrame(rect: rect, alpha: radius * deltaAlpha + minAlpha))
    }
    return dots
}

private func generateTextAnimatedImage(_ animationValue:CGFloat, color:UInt32) -> CGImage {
    return generateImage(NSMakeSize(26, 20), contextGenerator: { (size, context) in
        context.clear(NSMakeRect(0,0,size.width, size.height))
        for dot in typingDotsFrame(animationValue) {
            context.setFillColor(NSColor(color, dot.alpha).cgColor)
            context.fillEllipse(in: dot.rect)
        }
    })!
    
}

public struct ActivityArcFrame {
    public let radius: CGFloat
    public let alpha: CGFloat
}

public let recordingActivityArcCenter = NSMakePoint(4, 7)
public let recordingActivityArcAngle = CGFloat(18.0 * .pi / 180.0)

public func recordingArcsFrame(_ animationValue: CGFloat) -> [ActivityArcFrame] {
    let delta: CGFloat = 5.0
    let value: CGFloat = animationValue * delta
    var arcs: [ActivityArcFrame] = []
    var radius = value
    var alpha = radius / (3 * delta)
    alpha = 1.0 - pow(cos(alpha * (CGFloat.pi / 2)), 50)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    radius = value + delta
    alpha = radius / (3.0 * delta)
    alpha = 1.0 - pow(cos(alpha * CGFloat.pi), 10)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    radius = value + delta * 2
    alpha = radius / (3.0 * delta)
    alpha = 1.0 - pow(cos(alpha * CGFloat.pi), 10)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    return arcs
}

private func generateRecordingAnimatedImage(_ animationValue:CGFloat, color:UInt32) -> CGImage {
    return generateImage(NSMakeSize(26, 20), contextGenerator: { (size, context) in
        context.clear(NSMakeRect(0,0,size.width, size.height))
        context.setStrokeColor(NSColor(color).cgColor)
        context.setLineCap(.round)
        context.setLineWidth(3)
        for arc in recordingArcsFrame(animationValue) {
            context.setAlpha(arc.alpha)
            context.beginPath()
            context.addArc(center: recordingActivityArcCenter, radius: arc.radius, startAngle: -recordingActivityArcAngle, endAngle: recordingActivityArcAngle, clockwise: false)
            context.strokePath()
        }
    })!
    
}

public struct ChoosingStickerFrame {
    public let leftEye: CGRect
    public let rightEye: CGRect
    public let leftPupil: CGRect
    public let rightPupil: CGRect
}

public let choosingStickerActivitySize = NSMakeSize(24, 20)

public func choosingStickerFrame(_ animationValue: CGFloat) -> ChoosingStickerFrame {
    let size = choosingStickerActivitySize
    var heightProgress: CGFloat = animationValue * 4.0
    if heightProgress > 3.0 {
        heightProgress = 4.0 - heightProgress
    } else if heightProgress > 2.0 {
        heightProgress = heightProgress - 2.0
        heightProgress *= heightProgress
    } else if heightProgress > 1.0 {
        heightProgress = 2.0 - heightProgress
    } else {
        heightProgress *= heightProgress
    }
    
    var pupilProgress: CGFloat = animationValue * 4.0
    if pupilProgress > 2.0 {
        pupilProgress = 3.0 - pupilProgress
    }
    pupilProgress = min(1.0, max(0.0, pupilProgress))
    pupilProgress *= pupilProgress
    
    var positionProgress: CGFloat = animationValue * 2.0
    if positionProgress > 1.0 {
        positionProgress = 2.0 - positionProgress
    }
    
    let eyeWidth: CGFloat = 6.0
    let eyeHeight: CGFloat = 11.0 - 2.0 * heightProgress

    let eyeOffset: CGFloat = -1.0 + positionProgress * 2.0
    let leftCenter = CGPoint(x: size.bounds.width / 2.0 - eyeWidth - 1.0 + eyeOffset, y: size.bounds.height / 2.0)
    let rightCenter = CGPoint(x: size.bounds.width / 2.0 + 1.0 + eyeOffset, y: size.bounds.height / 2.0)
    
    let pupilSize: CGFloat = 4.0
    let pupilCenter = CGPoint(x: -1.0 + pupilProgress * 2.0, y: 0.0)
    
    return ChoosingStickerFrame(
        leftEye: CGRect(x: leftCenter.x - eyeWidth / 2.0, y: leftCenter.y - eyeHeight / 2.0, width: eyeWidth, height: eyeHeight),
        rightEye: CGRect(x: rightCenter.x - eyeWidth / 2.0, y: rightCenter.y - eyeHeight / 2.0, width: eyeWidth, height: eyeHeight),
        leftPupil: CGRect(x: leftCenter.x - pupilSize / 2.0 + pupilCenter.x * eyeWidth / 4.0, y: leftCenter.y - pupilSize / 2.0, width: pupilSize, height: pupilSize),
        rightPupil: CGRect(x: rightCenter.x - pupilSize / 2.0 + pupilCenter.x * eyeWidth / 4.0, y: rightCenter.y - pupilSize / 2.0, width: pupilSize, height: pupilSize)
    )
}

private func generateChoosingStickerAnimatedImage(_ animationValue:CGFloat, color:NSColor) -> CGImage {
    return generateImage(choosingStickerActivitySize, contextGenerator: { (size, context) in
        context.clear(size.bounds)
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        let frame = choosingStickerFrame(animationValue)
        context.strokeEllipse(in: frame.leftEye)
        context.fillEllipse(in: frame.leftPupil)
        context.strokeEllipse(in: frame.rightEye)
        context.fillEllipse(in: frame.rightPupil)
    })!
    
}

public let uploadingActivityTrack = CGRect(x: 7.0, y: 4.0, width: 26.0 / 2.0, height: 10.0 / 2.0)

public func uploadingBarFrame(_ animationValue: CGFloat) -> CGRect {
    let track = uploadingActivityTrack
    let progress = interpolate(from: 0.0, to: track.width * 2.0, value: animationValue)
    return CGRect(x: track.minX - track.width + progress, y: track.minY, width: track.width, height: track.height)
}

public enum CurrentChatActivityAnimation {
    case none
    case text
    case uploading
    case recording
    case choosingSticker
}



final class CurrentChatActivityIndicatorLayer: SimpleLayer {
    private struct Shape {
        let layer: CAShapeLayer
        let path: (CGFloat) -> CGPath
        let opacity: ((CGFloat) -> CGFloat)?
    }
    
    private var shapes: [Shape] = []
    private(set) var frameCount: Int = 0
    private(set) var loopDuration: Double = 0
    
    static func size(for type: CurrentChatActivityAnimation) -> NSSize {
        switch type {
        case .choosingSticker:
            return choosingStickerActivitySize
        default:
            return NSMakeSize(26, 20)
        }
    }
    
    private func shapeLayer(fill: NSColor?, stroke: NSColor?, lineWidth: CGFloat = 1) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.contentsScale = System.backingScale
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = lineWidth
        layer.actions = ["path": NSNull(), "opacity": NSNull()]
        return layer
    }
    
    private func ellipse(_ rect: CGRect) -> CGPath {
        return CGPath(ellipseIn: rect, transform: nil)
    }
    
    private func roundedRect(_ rect: CGRect) -> CGPath {
        return CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
    }
    
    func configure(_ type: CurrentChatActivityAnimation, theme: ActivitiesTheme) {
        self.sublayers?.forEach { $0.removeFromSuperlayer() }
        self.shapes = []
        let color = theme.textColor
        switch type {
        case .recording:
            self.frameCount = 42
            self.loopDuration = 0.7
            for index in 0 ..< 3 {
                let layer = shapeLayer(fill: nil, stroke: NSColor(rgb: color.rgb), lineWidth: 3)
                layer.lineCap = .round
                self.shapes.append(Shape(layer: layer, path: { value in
                    let path = CGMutablePath()
                    path.addArc(center: recordingActivityArcCenter, radius: recordingArcsFrame(value)[index].radius, startAngle: -recordingActivityArcAngle, endAngle: recordingActivityArcAngle, clockwise: false)
                    return path
                }, opacity: { value in
                    return recordingArcsFrame(value)[index].alpha
                }))
            }
        case .uploading:
            self.frameCount = 105
            self.loopDuration = 1.75
            let track = roundedRect(uploadingActivityTrack)
            let container = SimpleLayer()
            container.frame = self.bounds
            let mask = SimpleLayer()
            mask.frame = self.bounds
            for opacity in [Float(1.0), 0.3] {
                let fill = shapeLayer(fill: .black, stroke: nil)
                fill.frame = self.bounds
                fill.path = track
                fill.opacity = opacity
                mask.addSublayer(fill)
            }
            container.mask = mask
            let base = SimpleLayer()
            base.frame = self.bounds
            base.backgroundColor = NSColor(rgb: theme.backgroundColor.rgb).cgColor
            let overlay = SimpleLayer()
            overlay.frame = self.bounds
            overlay.backgroundColor = NSColor(rgb: color.rgb, alpha: 0.3).cgColor
            let bar = shapeLayer(fill: NSColor(rgb: color.rgb), stroke: nil)
            container.addSublayer(base)
            container.addSublayer(overlay)
            container.addSublayer(bar)
            self.addSublayer(container)
            self.shapes.append(Shape(layer: bar, path: { [unowned self] value in
                return self.roundedRect(uploadingBarFrame(value))
            }, opacity: nil))
        case .choosingSticker:
            self.frameCount = 120
            self.loopDuration = 2.0
            let parts: [(ChoosingStickerFrame) -> CGRect] = [{ $0.leftEye }, { $0.leftPupil }, { $0.rightEye }, { $0.rightPupil }]
            for (index, part) in parts.enumerated() {
                let isEye = index % 2 == 0
                let layer = shapeLayer(fill: isEye ? nil : color, stroke: isEye ? color : nil)
                self.shapes.append(Shape(layer: layer, path: { [unowned self] value in
                    return self.ellipse(part(choosingStickerFrame(value)))
                }, opacity: nil))
            }
        default:
            self.frameCount = 42
            self.loopDuration = 0.7
            for index in 0 ..< 3 {
                let layer = shapeLayer(fill: NSColor(rgb: color.rgb), stroke: nil)
                self.shapes.append(Shape(layer: layer, path: { [unowned self] value in
                    return self.ellipse(typingDotsFrame(value)[index].rect)
                }, opacity: { value in
                    return typingDotsFrame(value)[index].alpha
                }))
            }
        }
        for shape in self.shapes where shape.layer.superlayer == nil {
            self.addSublayer(shape.layer)
        }
        self.show(sample: 0)
    }
    
    func show(sample index: Int) {
        let value = CGFloat(index) / CGFloat(self.frameCount)
        for shape in self.shapes {
            shape.layer.frame = self.bounds
            shape.layer.path = shape.path(value)
            if let opacity = shape.opacity {
                shape.layer.opacity = Float(opacity(value))
            }
        }
    }
    
    func startAnimating() {
        let values = (0 ..< self.frameCount).map { CGFloat($0) / CGFloat(self.frameCount) }
        func add(_ layer: CALayer, keyPath: String, _ frameValues: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = frameValues
            animation.duration = self.loopDuration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: keyPath)
        }
        for shape in self.shapes {
            add(shape.layer, keyPath: "path", values.map { shape.path($0) })
            if let opacity = shape.opacity {
                add(shape.layer, keyPath: "opacity", values.map { NSNumber(value: Float(opacity($0))) })
            }
        }
    }
}

public class CurrentChatActivitiesView : View {
    
    
    private let textView:TextView = TextView()
    private let animationView:NSView = NSView(frame: NSMakeRect(0,-4,30,20))
    let indicatorLayer = CurrentChatActivityIndicatorLayer()
    private var isAnimating:Bool = false
    private var playbackObserver: AnimatableContentObserver?
    
    private var type:CurrentChatActivityAnimation?
    private var theme:ActivitiesTheme?
    
    public override init() {
        super.init()
        animationView.wantsLayer = true
        animationView.layer?.addSublayer(indicatorLayer)
        addSubview(textView)
        addSubview(animationView)
        layer?.disableActions()
        postsFrameChangedNotifications = true
        postsBoundsChangedNotifications = true
        updatePlayback()
    }
    
    public override func layout() {
        super.layout()
        updatePlayback()
    }
    
    public func updateBackground(_ background:NSColor) {
        self.backgroundColor = background
        self.textView.backgroundColor = background
        needsDisplay = true
    }
    
    public func layout(with params:(CurrentChatActivityAnimation, TextViewLayout?), width:CGFloat, theme:ActivitiesTheme) -> Void {
        
        textView.userInteractionEnabled = false
        if params.0 == .none {
            stopAnimation()
        } else {
            startAnimation(params.0, theme:theme)
        }
        if let layout = params.1 {
            setFrameSize(layout.layoutSize.width + animationView.frame.width, layout.layoutSize.height)
        }
        textView.update(params.1, origin:NSMakePoint(animationView.frame.width , 0))
        
        if let type = type {
            switch type {
            case .choosingSticker:
                animationView.setFrameOrigin(NSMakePoint(0, -1))
            default:
                animationView.setFrameOrigin(NSMakePoint(0, -4))
            }
        }
        updatePlayback()
    }
    
    public func startAnimation(_ type:CurrentChatActivityAnimation, theme:ActivitiesTheme) {
        guard type != .none else {
            stopAnimation()
            return
        }
        if self.type != type || theme != self.theme {
            self.type = type
            self.theme = theme
            animationView.setFrameSize(CurrentChatActivityIndicatorLayer.size(for: type))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.frame = animationView.bounds
            indicatorLayer.configure(type, theme: theme)
            indicatorLayer.startAnimating()
            CATransaction.commit()
        }
        isAnimating = true
        updatePlaybackObserver()
        updatePlayback()
    }
    
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePlaybackObserver()
        updatePlayback()
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updatePlaybackObserver()
        updatePlayback()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        updatePlayback()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        updatePlayback()
    }
    
    var isIndicatorPlaying: Bool {
        return !indicatorLayer.isTimelineFrozen
    }
    
    private func updatePlaybackObserver() {
        guard isAnimating, window != nil else {
            playbackObserver = nil
            return
        }
        if playbackObserver == nil {
            playbackObserver = AnimatableContentObserver()
        }
        playbackObserver?.update(for: self, target: self, selector: #selector(updatePlayback), options: [.contentBounds, .documentFrame, .ownFrame, .ownBounds])
    }

    @objc private func updatePlayback() {
        let playing = isAnimating && WindowKeyObserver.isKey(window) && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
        indicatorLayer.setTimelineFrozen(!playing)
    }
    
    public func stopAnimation(_ realyStop:Bool = true) {
        if realyStop {
            isAnimating = false
        }
        updatePlaybackObserver()
        updatePlayback()
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}




public enum ReferenceChatActivityAnimation {
    case none
    case text
    case uploading
    case recording
    case choosingSticker
}



final class ReferenceChatActivityIndicatorLayer: SimpleLayer {
    private struct Shape {
        let layer: CAShapeLayer
        let path: (CGFloat) -> CGPath
        let opacity: ((CGFloat) -> CGFloat)?
    }
    
    private var shapes: [Shape] = []
    private(set) var frameCount: Int = 0
    private(set) var loopDuration: Double = 0
    
    static func size(for type: ReferenceChatActivityAnimation) -> NSSize {
        switch type {
        case .choosingSticker:
            return choosingStickerActivitySize
        default:
            return NSMakeSize(26, 20)
        }
    }
    
    private func shapeLayer(fill: NSColor?, stroke: NSColor?, lineWidth: CGFloat = 1) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.contentsScale = System.backingScale
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = lineWidth
        layer.actions = ["path": NSNull(), "opacity": NSNull()]
        return layer
    }
    
    private func ellipse(_ rect: CGRect) -> CGPath {
        return CGPath(ellipseIn: rect, transform: nil)
    }
    
    private func roundedRect(_ rect: CGRect) -> CGPath {
        return CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
    }
    
    func configure(_ type: ReferenceChatActivityAnimation, theme: ActivitiesTheme) {
        self.sublayers?.forEach { $0.removeFromSuperlayer() }
        self.shapes = []
        let color = theme.textColor
        switch type {
        case .recording:
            self.frameCount = 42
            self.loopDuration = 0.7
            for index in 0 ..< 3 {
                let layer = shapeLayer(fill: nil, stroke: NSColor(rgb: color.rgb), lineWidth: 3)
                layer.lineCap = .round
                self.shapes.append(Shape(layer: layer, path: { value in
                    let path = CGMutablePath()
                    path.addArc(center: recordingActivityArcCenter, radius: recordingArcsFrame(value)[index].radius, startAngle: -recordingActivityArcAngle, endAngle: recordingActivityArcAngle, clockwise: false)
                    return path
                }, opacity: { value in
                    return recordingArcsFrame(value)[index].alpha
                }))
            }
        case .uploading:
            self.frameCount = 105
            self.loopDuration = 1.75
            let track = roundedRect(uploadingActivityTrack)
            let container = SimpleLayer()
            container.frame = self.bounds
            let mask = SimpleLayer()
            mask.frame = self.bounds
            for opacity in [Float(1.0), 0.3] {
                let fill = shapeLayer(fill: .black, stroke: nil)
                fill.frame = self.bounds
                fill.path = track
                fill.opacity = opacity
                mask.addSublayer(fill)
            }
            container.mask = mask
            let base = SimpleLayer()
            base.frame = self.bounds
            base.backgroundColor = NSColor(rgb: theme.backgroundColor.rgb).cgColor
            let overlay = SimpleLayer()
            overlay.frame = self.bounds
            overlay.backgroundColor = NSColor(rgb: color.rgb, alpha: 0.3).cgColor
            let bar = shapeLayer(fill: NSColor(rgb: color.rgb), stroke: nil)
            container.addSublayer(base)
            container.addSublayer(overlay)
            container.addSublayer(bar)
            self.addSublayer(container)
            self.shapes.append(Shape(layer: bar, path: { [unowned self] value in
                return self.roundedRect(uploadingBarFrame(value))
            }, opacity: nil))
        case .choosingSticker:
            self.frameCount = 120
            self.loopDuration = 2.0
            let parts: [(ChoosingStickerFrame) -> CGRect] = [{ $0.leftEye }, { $0.leftPupil }, { $0.rightEye }, { $0.rightPupil }]
            for (index, part) in parts.enumerated() {
                let isEye = index % 2 == 0
                let layer = shapeLayer(fill: isEye ? nil : color, stroke: isEye ? color : nil)
                self.shapes.append(Shape(layer: layer, path: { [unowned self] value in
                    return self.ellipse(part(choosingStickerFrame(value)))
                }, opacity: nil))
            }
        default:
            self.frameCount = 42
            self.loopDuration = 0.7
            for index in 0 ..< 3 {
                let layer = shapeLayer(fill: NSColor(rgb: color.rgb), stroke: nil)
                self.shapes.append(Shape(layer: layer, path: { [unowned self] value in
                    return self.ellipse(typingDotsFrame(value)[index].rect)
                }, opacity: { value in
                    return typingDotsFrame(value)[index].alpha
                }))
            }
        }
        for shape in self.shapes where shape.layer.superlayer == nil {
            self.addSublayer(shape.layer)
        }
        self.show(sample: 0)
    }
    
    func show(sample index: Int) {
        let value = CGFloat(index) / CGFloat(self.frameCount)
        for shape in self.shapes {
            shape.layer.frame = self.bounds
            shape.layer.path = shape.path(value)
            if let opacity = shape.opacity {
                shape.layer.opacity = Float(opacity(value))
            }
        }
    }
    
    func startAnimating() {
        let values = (0 ..< self.frameCount).map { CGFloat($0) / CGFloat(self.frameCount) }
        func add(_ layer: CALayer, keyPath: String, _ frameValues: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = frameValues
            animation.duration = self.loopDuration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: keyPath)
        }
        for shape in self.shapes {
            add(shape.layer, keyPath: "path", values.map { shape.path($0) })
            if let opacity = shape.opacity {
                add(shape.layer, keyPath: "opacity", values.map { NSNumber(value: Float(opacity($0))) })
            }
        }
    }
}

public class ReferenceChatActivitiesView : View {
    
    
    private let textView:TextView = TextView()
    private let animationView:NSView = NSView(frame: NSMakeRect(0,-4,30,20))
    let indicatorLayer = ReferenceChatActivityIndicatorLayer()
    private var isAnimating:Bool = false
    private lazy var keyObserver = WindowKeyObserver(update: { [weak self] in
        self?.updatePlayback()
    })
    
    private var type:ReferenceChatActivityAnimation?
    private var theme:ActivitiesTheme?
    
    public override init() {
        super.init()
        animationView.wantsLayer = true
        animationView.layer?.addSublayer(indicatorLayer)
        addSubview(textView)
        addSubview(animationView)
        layer?.disableActions()
    }
    
    public override func layout() {
        super.layout()
        
    }
    
    public func updateBackground(_ background:NSColor) {
        self.backgroundColor = background
        self.textView.backgroundColor = background
        needsDisplay = true
    }
    
    public func layout(with params:(ReferenceChatActivityAnimation, TextViewLayout?), width:CGFloat, theme:ActivitiesTheme) -> Void {
        
        textView.userInteractionEnabled = false
        if params.0 == .none {
            stopAnimation()
        } else {
            startAnimation(params.0, theme:theme)
        }
        if let layout = params.1 {
            setFrameSize(layout.layoutSize.width + animationView.frame.width, layout.layoutSize.height)
        }
        textView.update(params.1, origin:NSMakePoint(animationView.frame.width , 0))
        
        if let type = type {
            switch type {
            case .choosingSticker:
                animationView.setFrameOrigin(NSMakePoint(0, -1))
            default:
                animationView.setFrameOrigin(NSMakePoint(0, -4))
            }
        }
    }
    
    public func startAnimation(_ type:ReferenceChatActivityAnimation, theme:ActivitiesTheme) {
        if self.type != type || theme != self.theme {
            self.type = type
            self.theme = theme
            isAnimating = true
            animationView.setFrameSize(ReferenceChatActivityIndicatorLayer.size(for: type))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.frame = animationView.bounds
            indicatorLayer.configure(type, theme: theme)
            indicatorLayer.startAnimating()
            CATransaction.commit()
        }
    }
    
    public override func viewDidMoveToWindow() {
        if window == nil {
            self.stopAnimation(false)
        } else {
            if isAnimating, let type = type, let theme = theme {
                startAnimation(type, theme: theme)
            }
        }
        keyObserver.observe(window)
        updatePlayback()
    }
    
    var isIndicatorPlaying: Bool {
        return !indicatorLayer.isTimelineFrozen
    }
    
    private func updatePlayback() {
        indicatorLayer.setTimelineFrozen(!WindowKeyObserver.isKey(window))
    }
    
    public func stopAnimation(_ realyStop:Bool = true) {
        if realyStop {
            isAnimating = false
        }
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}




