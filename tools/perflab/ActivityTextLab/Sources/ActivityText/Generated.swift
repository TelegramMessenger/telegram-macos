import AppKit
import TGUIKit
import SwiftSignalKit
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

public enum PeerInputActivity: Comparable {
    case typingText
    case uploadingFile(progress: Int32)
    case recordingVoice
    case uploadingPhoto(progress: Int32)
    case uploadingVideo(progress: Int32)
    case playingGame
    case recordingInstantVideo
    case uploadingInstantVideo(progress: Int32)
    case speakingInGroupCall(timestamp: Int32)
    case choosingSticker
    case interactingWithEmoji(emoticon: String, messageId: MessageId, interaction: EmojiInteraction?)
    case seeingEmojiInteraction(emoticon: String)
    
    public var key: Int32 {
        switch self {
            case .typingText:
                return 0
            case .speakingInGroupCall:
                return 1
            case .uploadingFile:
                return 2
            case .recordingVoice:
                return 3
            case .uploadingPhoto:
                return 4
            case .uploadingVideo:
                return 5
            case .recordingInstantVideo:
                return 6
            case .uploadingInstantVideo:
                return 7
            case .playingGame:
                return 8
            case .choosingSticker:
                return 9
            case .interactingWithEmoji:
                return 10
            case .seeingEmojiInteraction:
                return 11
        }
    }
    
    public static func <(lhs: PeerInputActivity, rhs: PeerInputActivity) -> Bool {
        return lhs.key < rhs.key
    }
}

public enum ChatActivityAnimation {
    case none
    case text
    case uploading
    case recording
    case choosingSticker
}



final class ChatActivityIndicatorLayer: SimpleLayer {
    private struct Shape {
        let layer: CAShapeLayer
        let path: (CGFloat) -> CGPath
        let opacity: ((CGFloat) -> CGFloat)?
    }
    
    private var shapes: [Shape] = []
    private(set) var frameCount: Int = 0
    private(set) var loopDuration: Double = 0
    
    static func size(for type: ChatActivityAnimation) -> NSSize {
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
    
    func configure(_ type: ChatActivityAnimation, theme: ActivitiesTheme) {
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

public class ChatActivitiesView : View {
    
    
    private let textView:TextView = TextView()
    private let animationView:NSView = NSView(frame: NSMakeRect(0,-4,30,20))
    let indicatorLayer = ChatActivityIndicatorLayer()
    private var isAnimating:Bool = false
    private var playbackObserver: AnimatableContentObserver?
    
    private var type:ChatActivityAnimation?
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
    
    public func layout(with params:(ChatActivityAnimation, TextViewLayout?), width:CGFloat, theme:ActivitiesTheme) -> Void {
        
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
    
    public func startAnimation(_ type:ChatActivityAnimation, theme:ActivitiesTheme) {
        guard type != .none else {
            stopAnimation()
            return
        }
        if self.type != type || theme != self.theme {
            self.type = type
            self.theme = theme
            animationView.setFrameSize(ChatActivityIndicatorLayer.size(for: type))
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




public class CurrentModel: Node {

    public private(set) var isActive:Bool = false
    private let activityView:ChatActivitiesView
    private let disposable:MetaDisposable = MetaDisposable()
    public private(set) var theme: ActivitiesTheme?
    private var cachedTextLayout: TextViewLayout?
    private var cachedTextScale: CGFloat = 0
    private var cachedTextColor: CGColor?
    private var cachedSelectionColor: CGColor?
    public func update(with activities:(PeerId, [(Peer, PeerInputActivity)]), for width:CGFloat, theme:ActivitiesTheme, layout:@escaping(Bool)->Void) {
        isActive = !activities.1.isEmpty
        self.theme = theme
        activityView.updateBackground(.clear)
        disposable.set(renderedActivities(activities, for: width, theme:theme).start(next: { [weak self] data in
            self?.activityView.layout(with: data, width: width, theme: theme)
            layout(data.1 != nil)
        }))
    }
    
    private func renderedActivities(_ activities:(PeerId, [(Peer, PeerInputActivity)]), for width:CGFloat, theme: ActivitiesTheme) -> Signal <(ChatActivityAnimation, TextViewLayout?), NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            

            if !activities.1.isEmpty {
                let layout:TextViewLayout
                var animation:ChatActivityAnimation = .text
                let text = NSMutableAttributedString()
                var sameActivity:Bool = true
                let isFew:Bool = activities.1.count > 1
                for (_, activity) in activities.1 {
                    if activity != activities.1[0].1 {
                        sameActivity = false
                        break
                    }
                    if case .typingText = activity {
                        sameActivity = false
                        break
                    }
                }
                
                if isFew {
                    let firstTitle: String = activities.1[0].0.displayTitle
                    if sameActivity {
                        let activity = activities.1[0].1
                        switch activity {
                            case .recordingVoice:
                                animation = .recording
                            _ = text.append(string:
                                                strings().peerActivityChatMultiRecordingAudio1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingFile:
                             animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingFile1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingPhoto:
                            animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingPhoto1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingVideo:
                            animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingVideo1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .recordingInstantVideo:
                            animation = .recording
                            _ = text.append(string: strings().peerActivityChatMultiRecordingVideo1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .choosingSticker:
                            animation = .choosingSticker
                            _ = text.append(string: strings().peerActivityChatMultiChoosingSticker1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .playingGame:
                            animation = .text
                            _ = text.append(string: strings().peerActivityChatMultiPlayingGame1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        default:
                            animation = .text
                            _ = text.append(string: strings().peerActivityChatMultiTypingText1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        }
                    } else {
                        animation = .text
                        if activities.1.count > 2 {
                            _ = text.append(string: strings().peerActivityChatMultiTypingText1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        } else {
                            let names = activities.1.map({$0.0.compactDisplayTitle}).joined(separator: ", ")
                            _ = text.append(string: names, color: theme.textColor, font: .normal(.text))
                        }
                    }
                } else {
                    let activity = activities.1[0].1
                    let peer = activities.1[0].0
                    switch activity {
                    case .recordingVoice:
                        animation = .recording
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserRecordingAudio, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatRecordingAudio(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingFile:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingFile, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingFile(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingVideo:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingVideo, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingVideo(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingPhoto:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingPhoto, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingPhoto(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .choosingSticker:
                        animation = .choosingSticker
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserChoosingSticker, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatChoosingSticker(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case let .seeingEmojiInteraction(emoticon):
                        animation = .choosingSticker
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserEnjoyingAnimations(emoticon), color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatEnjoyingAnimations(peer.compactDisplayTitle, emoticon), color: theme.textColor, font: .normal(.text))
                        }
                    case .recordingInstantVideo:
                        animation = .recording
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserRecordingVideo, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatRecordingVideo(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .playingGame:
                        animation = .text
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserPlayingGame, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatPlayingGame(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    default:
                        animation = .text
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserTypingText, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatTypingText(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    }
                }
                
                layout = self.activityTextLayout(text, width: width - 30, color: theme.textColor)
                subscriber.putNext((animation, layout))
                subscriber.putCompletion()
            } else {
                self.cachedTextLayout = nil
                self.cachedTextColor = nil
                self.cachedSelectionColor = nil
                subscriber.putNext((.none, nil))
                subscriber.putCompletion()
            }
            
            return EmptyDisposable
        } |> deliverOnMainQueue
    }

    func activityTextLayout(_ text: NSAttributedString, width: CGFloat, color: NSColor) -> TextViewLayout {
        let scale = System.backingScale
        let resolvedColor = color.cgColor
        let selectionColor = presentation.colors.selectText.cgColor
        if let layout = cachedTextLayout,
           layout.constrainedWidth == width,
           cachedTextScale == scale,
           cachedTextColor == resolvedColor,
           cachedSelectionColor == selectionColor,
           layout.attributedString.isEqual(to: text) {
            return layout
        }
        let layout = TextViewLayout(text, maximumNumberOfLines: 1)
        layout.measure(width: width)
        cachedTextLayout = layout
        cachedTextScale = scale
        cachedTextColor = resolvedColor
        cachedSelectionColor = selectionColor
        return layout
    }
    
    deinit {
        disposable.dispose()
    }
    
    public func clean() {
        disposable.set(nil)
        cachedTextLayout = nil
        cachedTextColor = nil
        cachedSelectionColor = nil
        activityView.stopAnimation()
    }
    
    public init() {
        self.activityView = ChatActivitiesView()
        super.init(activityView)
    }
    
}
public class ReferenceModel: Node {

    public private(set) var isActive:Bool = false
    private let activityView:ChatActivitiesView
    private let disposable:MetaDisposable = MetaDisposable()
    public private(set) var theme: ActivitiesTheme?
    public func update(with activities:(PeerId, [(Peer, PeerInputActivity)]), for width:CGFloat, theme:ActivitiesTheme, layout:@escaping(Bool)->Void) {
        isActive = !activities.1.isEmpty
        self.theme = theme
        activityView.updateBackground(.clear)
        disposable.set(renderedActivities(activities, for: width, theme:theme).start(next: { [weak self] data in
            self?.activityView.layout(with: data, width: width, theme: theme)
            layout(data.1 != nil)
        }))
    }
    
    private func renderedActivities(_ activities:(PeerId, [(Peer, PeerInputActivity)]), for width:CGFloat, theme: ActivitiesTheme) -> Signal <(ChatActivityAnimation, TextViewLayout?), NoError> {
        return Signal { subscriber in
            

            if !activities.1.isEmpty {
                let layout:TextViewLayout
                var animation:ChatActivityAnimation = .text
                let text = NSMutableAttributedString()
                var sameActivity:Bool = true
                let isFew:Bool = activities.1.count > 1
                for (_, activity) in activities.1 {
                    if activity != activities.1[0].1 {
                        sameActivity = false
                        break
                    }
                    if case .typingText = activity {
                        sameActivity = false
                        break
                    }
                }
                
                if isFew {
                    let firstTitle: String = activities.1[0].0.displayTitle
                    if sameActivity {
                        let activity = activities.1[0].1
                        switch activity {
                            case .recordingVoice:
                                animation = .recording
                            _ = text.append(string:
                                                strings().peerActivityChatMultiRecordingAudio1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingFile:
                             animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingFile1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingPhoto:
                            animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingPhoto1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .uploadingVideo:
                            animation = .uploading
                            _ = text.append(string: strings().peerActivityChatMultiSendingVideo1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .recordingInstantVideo:
                            animation = .recording
                            _ = text.append(string: strings().peerActivityChatMultiRecordingVideo1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .choosingSticker:
                            animation = .choosingSticker
                            _ = text.append(string: strings().peerActivityChatMultiChoosingSticker1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        case .playingGame:
                            animation = .text
                            _ = text.append(string: strings().peerActivityChatMultiPlayingGame1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        default:
                            animation = .text
                            _ = text.append(string: strings().peerActivityChatMultiTypingText1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        }
                    } else {
                        animation = .text
                        if activities.1.count > 2 {
                            _ = text.append(string: strings().peerActivityChatMultiTypingText1(firstTitle, activities.1.count - 1), color: theme.textColor, font: .normal(.text))
                        } else {
                            let names = activities.1.map({$0.0.compactDisplayTitle}).joined(separator: ", ")
                            _ = text.append(string: names, color: theme.textColor, font: .normal(.text))
                        }
                    }
                } else {
                    let activity = activities.1[0].1
                    let peer = activities.1[0].0
                    switch activity {
                    case .recordingVoice:
                        animation = .recording
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserRecordingAudio, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatRecordingAudio(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingFile:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingFile, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingFile(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingVideo:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingVideo, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingVideo(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .uploadingPhoto:
                        animation = .uploading
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserSendingPhoto, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatSendingPhoto(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .choosingSticker:
                        animation = .choosingSticker
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserChoosingSticker, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatChoosingSticker(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case let .seeingEmojiInteraction(emoticon):
                        animation = .choosingSticker
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            
                            _ = text.append(string: strings().peerActivityUserEnjoyingAnimations(emoticon), color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatEnjoyingAnimations(peer.compactDisplayTitle, emoticon), color: theme.textColor, font: .normal(.text))
                        }
                    case .recordingInstantVideo:
                        animation = .recording
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserRecordingVideo, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatRecordingVideo(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    case .playingGame:
                        animation = .text
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserPlayingGame, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatPlayingGame(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    default:
                        animation = .text
                        if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                            _ = text.append(string: strings().peerActivityUserTypingText, color: theme.textColor, font: .normal(.text))
                        } else {
                            _ = text.append(string: strings().peerActivityChatTypingText(peer.compactDisplayTitle), color: theme.textColor, font: .normal(.text))
                        }
                    }
                }
                
                layout = TextViewLayout(text, maximumNumberOfLines: 1)
                layout.measure(width: width - 30)
                subscriber.putNext((animation, layout))
                subscriber.putCompletion()
            } else {
                subscriber.putNext((.none, nil))
                subscriber.putCompletion()
            }
            
            return EmptyDisposable
        } |> deliverOnMainQueue
    }
    
    deinit {
        disposable.dispose()
    }
    
    public func clean() {
        disposable.set(nil)
        activityView.stopAnimation()
    }
    
    public init() {
        self.activityView = ChatActivitiesView()
        super.init(activityView)
    }
    
}

struct LabStrings {
    func peerActivityChatChoosingSticker(_ value: String) -> String { localize("peerActivityChatChoosingSticker", [value]) }
    func peerActivityChatEnjoyingAnimations(_ name: String, _ emoji: String) -> String { localize("peerActivityChatEnjoyingAnimations", [name, emoji]) }
    func peerActivityChatMultiChoosingSticker1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiChoosingSticker1", [name, String(count)]) }
    func peerActivityChatMultiPlayingGame1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiPlayingGame1", [name, String(count)]) }
    func peerActivityChatMultiRecordingAudio1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiRecordingAudio1", [name, String(count)]) }
    func peerActivityChatMultiRecordingVideo1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiRecordingVideo1", [name, String(count)]) }
    func peerActivityChatMultiSendingFile1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiSendingFile1", [name, String(count)]) }
    func peerActivityChatMultiSendingPhoto1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiSendingPhoto1", [name, String(count)]) }
    func peerActivityChatMultiSendingVideo1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiSendingVideo1", [name, String(count)]) }
    func peerActivityChatMultiTypingText1(_ name: String, _ count: Int) -> String { localize("peerActivityChatMultiTypingText1", [name, String(count)]) }
    func peerActivityChatPlayingGame(_ value: String) -> String { localize("peerActivityChatPlayingGame", [value]) }
    func peerActivityChatRecordingAudio(_ value: String) -> String { localize("peerActivityChatRecordingAudio", [value]) }
    func peerActivityChatRecordingVideo(_ value: String) -> String { localize("peerActivityChatRecordingVideo", [value]) }
    func peerActivityChatSendingFile(_ value: String) -> String { localize("peerActivityChatSendingFile", [value]) }
    func peerActivityChatSendingPhoto(_ value: String) -> String { localize("peerActivityChatSendingPhoto", [value]) }
    func peerActivityChatSendingVideo(_ value: String) -> String { localize("peerActivityChatSendingVideo", [value]) }
    func peerActivityChatTypingText(_ value: String) -> String { localize("peerActivityChatTypingText", [value]) }
    var peerActivityUserChoosingSticker: String { localize("peerActivityUserChoosingSticker", []) }
    func peerActivityUserEnjoyingAnimations(_ value: String) -> String { localize("peerActivityUserEnjoyingAnimations", [value]) }
    var peerActivityUserPlayingGame: String { localize("peerActivityUserPlayingGame", []) }
    var peerActivityUserRecordingAudio: String { localize("peerActivityUserRecordingAudio", []) }
    var peerActivityUserRecordingVideo: String { localize("peerActivityUserRecordingVideo", []) }
    var peerActivityUserSendingFile: String { localize("peerActivityUserSendingFile", []) }
    var peerActivityUserSendingPhoto: String { localize("peerActivityUserSendingPhoto", []) }
    var peerActivityUserSendingVideo: String { localize("peerActivityUserSendingVideo", []) }
    var peerActivityUserTypingText: String { localize("peerActivityUserTypingText", []) }
}
func strings() -> LabStrings { LabStrings() }
