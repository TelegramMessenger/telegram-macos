import Cocoa
import ChatActivityGeometry
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import LoomUI
import TelegramTheme

public enum ChatActivityAnimation: Int {
    case none
    case text
    case uploading
    case recording
    case choosingSticker
}



public final class ChatActivityIndicatorLayer: SimpleLayer {
    private struct Shape {
        let layer: CAShapeLayer
        let path: (CGFloat) -> CGPath
        let opacity: ((CGFloat) -> CGFloat)?
    }
    
    private var shapes: [Shape] = []
    private(set) var frameCount: Int = 0
    private(set) var loopDuration: Double = 0
    
    public static func size(for type: ChatActivityAnimation) -> NSSize {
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
    
    public func configure(_ type: ChatActivityAnimation, theme: ActivitiesTheme) {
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
    
    public func startAnimating() {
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
    
    
    private let textView: TextView?
    private let animationView:NSView = NSView(frame: NSMakeRect(0,-4,30,20))
    let indicatorLayer = ChatActivityIndicatorLayer()
    private var isAnimating:Bool = false
    private var playbackObserver: AnimatableContentObserver?
    
    private var type:ChatActivityAnimation?
    private var theme:ActivitiesTheme?
    
    public override init() {
        let textView = TextView()
        self.textView = textView
        super.init()
        setUp(caption: textView)
    }

    #if !SHARE
    fileprivate init(caption: View) {
        textView = nil
        super.init()
        setUp(caption: caption)
    }
    #endif

    private func setUp(caption: View) {
        animationView.wantsLayer = true
        animationView.layer?.addSublayer(indicatorLayer)
        addSubview(caption)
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
        textView?.backgroundColor = background
        needsDisplay = true
    }
    
    public func layout(with params:(ChatActivityAnimation, TextViewLayout?), width:CGFloat, theme:ActivitiesTheme) -> Void {
        guard let textView else { return }
        textView.userInteractionEnabled = false
        layoutActivity(params.0, captionSize: params.1?.layoutSize, theme: theme) { origin in
            textView.update(params.1, origin: origin)
        }
    }

    fileprivate func layoutActivity(_ animation: ChatActivityAnimation, captionSize: NSSize?, theme: ActivitiesTheme, placeCaption: (NSPoint) -> Void) {
        if animation == .none {
            stopAnimation()
        } else {
            startAnimation(animation, theme: theme)
        }
        let indicatorWidth = animationView.frame.width
        if let captionSize {
            setFrameSize(captionSize.width + indicatorWidth, captionSize.height)
        }
        placeCaption(NSPoint(x: indicatorWidth, y: 0))
        if let type {
            animationView.setFrameOrigin(NSPoint(x: 0, y: type == .choosingSticker ? -1 : -4))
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
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}




#if !SHARE
public final class GroupMemberActivityView: ChatActivitiesView {
    private let caption: GroupMemberActivityCaption

    public override init() {
        let caption = GroupMemberActivityCaption(frame: .zero)
        self.caption = caption
        super.init(caption: caption)
    }

    public required init(frame frameRect: NSRect) { fatalError() }

    public required init?(coder: NSCoder) { fatalError() }

    public func update(activity: ChatActivityPresentation, width: CGFloat, font: NSFont, theme: ActivitiesTheme) {
        let text = NSAttributedString.initialize(string: activity.text, color: theme.textColor, font: font)
        caption.update(text, width: max(width - 30, .leastNonzeroMagnitude))
        updateBackground(.clear)
        layoutActivity(activity.animation, captionSize: caption.frame.size, theme: theme) { origin in
            caption.setFrameOrigin(origin)
        }
    }
}

private final class GroupMemberActivityCaption: Control {
    private let ink = SimpleLayer()
    private var textLayout: LoomHostTextLayout?
    private var spokenText: String?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.addSublayer(ink)
        ink.onDraw = { [weak self] _, context in self?.drawCaption(in: context) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ text: NSAttributedString, width: CGFloat) {
        textLayout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural, lineLimit: 1)
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        spokenText = spoken.isEmpty ? nil : spoken
        setFrameSize(textLayout?.size ?? .zero)
        ink.setNeedsDisplay()
    }

    override func layout() {
        super.layout()
        ink.frame = bounds
        ink.bounds = bounds.insetBy(dx: -2, dy: -3)
        ink.setNeedsDisplay()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        ink.contentsScale = backingScaleFactor
        ink.setNeedsDisplay()
    }

    private func drawCaption(in context: CGContext) {
        guard let layout = textLayout else { return }
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSmoothing(backingScaleFactor == 1)
        context.setShouldSmoothFonts(backingScaleFactor == 1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (line, origin) in zip(layout.lines, layout.origins) {
            drawShapedTextLine(line, in: context, at: origin)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress), TGUIKitAccessibility.isEnabled {
            return false
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
#endif

public struct ChatActivityPresentation {
    public let animation: ChatActivityAnimation
    public let text: String
    fileprivate let compactTitle: String?
    fileprivate let fallbackActivity: PeerInputActivity
    fileprivate let isGroup: Bool

    public static func resolve(_ activities: (PeerId, [(Peer, PeerInputActivity)]), includesCompactTitle: Bool = false) -> Self? {
        guard !activities.1.isEmpty else { return nil }
        var animation: ChatActivityAnimation = .text
        let text: String
        var compactMultiTitle: String?
        var sameActivity: Bool = true
        let isFew: Bool = activities.1.count > 1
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
            let first = activities.1[0].0
            let others = activities.1.count - 1
            let format: ((String, Int) -> String)?
            if sameActivity {
                switch activities.1[0].1 {
                case .recordingVoice:
                    animation = .recording
                    format = L.peer.activityChatMultiRecordingAudio1
                case .uploadingFile:
                    animation = .uploading
                    format = L.peer.activityChatMultiSendingFile1
                case .uploadingPhoto:
                    animation = .uploading
                    format = L.peer.activityChatMultiSendingPhoto1
                case .uploadingVideo:
                    animation = .uploading
                    format = L.peer.activityChatMultiSendingVideo1
                case .recordingInstantVideo:
                    animation = .recording
                    format = L.peer.activityChatMultiRecordingVideo1
                case .choosingSticker:
                    animation = .choosingSticker
                    format = L.peer.activityChatMultiChoosingSticker1
                case .playingGame:
                    format = L.peer.activityChatMultiPlayingGame1
                default:
                    format = L.peer.activityChatMultiTypingText1
                }
            } else {
                format = activities.1.count > 2 ? L.peer.activityChatMultiTypingText1 : nil
            }
            let displayTitle: String
            if let format {
                displayTitle = format(first.displayTitle, others)
                if includesCompactTitle && first.compactDisplayTitle != first.displayTitle {
                    compactMultiTitle = format(first.compactDisplayTitle, others)
                }
            } else {
                displayTitle = activities.1.map { $0.0.compactDisplayTitle }.joined(separator: ", ")
            }
            text = displayTitle
        } else {
            let activity = activities.1[0].1
            let peer = activities.1[0].0
            switch activity {
            case .recordingVoice:
                animation = .recording
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                    text = L.peer.activityUserRecordingAudio
                } else {
                    text = L.peer.activityChatRecordingAudio(peer.compactDisplayTitle)
                }
            case .uploadingFile:
                animation = .uploading
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {

                    text = L.peer.activityUserSendingFile
                } else {
                    text = L.peer.activityChatSendingFile(peer.compactDisplayTitle)
                }
            case .uploadingVideo:
                animation = .uploading
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {

                    text = L.peer.activityUserSendingVideo
                } else {
                    text = L.peer.activityChatSendingVideo(peer.compactDisplayTitle)
                }
            case .uploadingPhoto:
                animation = .uploading
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {

                    text = L.peer.activityUserSendingPhoto
                } else {
                    text = L.peer.activityChatSendingPhoto(peer.compactDisplayTitle)
                }
            case .choosingSticker:
                animation = .choosingSticker
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {

                    text = L.peer.activityUserChoosingSticker
                } else {
                    text = L.peer.activityChatChoosingSticker(peer.compactDisplayTitle)
                }
            case let .seeingEmojiInteraction(emoticon):
                animation = .choosingSticker
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {

                    text = L.peer.activityUserEnjoyingAnimations(emoticon)
                } else {
                    text = L.peer.activityChatEnjoyingAnimations(peer.compactDisplayTitle, emoticon)
                }
            case .recordingInstantVideo:
                animation = .recording
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                    text = L.peer.activityUserRecordingVideo
                } else {
                    text = L.peer.activityChatRecordingVideo(peer.compactDisplayTitle)
                }
            case .playingGame:
                animation = .text
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                    text = L.peer.activityUserPlayingGame
                } else {
                    text = L.peer.activityChatPlayingGame(peer.compactDisplayTitle)
                }
            default:
                animation = .text
                if activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat {
                    text = L.peer.activityUserTypingText
                } else {
                    text = L.peer.activityChatTypingText(peer.compactDisplayTitle)
                }
            }
        }
        return Self(animation: animation, text: text, compactTitle: compactMultiTitle,
                    fallbackActivity: !isFew || sameActivity ? activities.1[0].1 : .typingText, isGroup: isFew)
    }
}

public class ChatActivitiesModel: Node {

    private let fitsAvailableWidth: Bool
    public private(set) var preferredWidth: CGFloat = 0
    public private(set) var fullActivityText: String?
    public private(set) var isActive:Bool = false
    public private(set) var rendered: (animation: ChatActivityAnimation, layout: TextViewLayout?) = (.none, nil)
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
            self?.rendered = data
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
            

            if let activity = ChatActivityPresentation.resolve(activities, includesCompactTitle: self.fitsAvailableWidth) {
                let animation = activity.animation
                let text = NSAttributedString.initialize(string: activity.text, color: theme.textColor, font: .normal(.text))
                if self.fitsAvailableWidth {
                    let indicatorWidth = ChatActivityIndicatorLayer.size(for: animation).width
                    let naturalWidth = ceil(text.size().width) + 1
                    self.preferredWidth = naturalWidth + indicatorWidth
                    self.fullActivityText = text.string
                    let textWidth = width - indicatorWidth
                    var layout: TextViewLayout?
                    if textWidth >= 1 {
                        if textWidth >= naturalWidth {
                            layout = self.activityTextLayout(text, width: textWidth, color: theme.textColor)
                        } else {
                            let fallback = self.compactActivityText(
                                activity.compactTitle, activity: activity.fallbackActivity,
                                isGroup: activity.isGroup, width: textWidth, color: theme.textColor
                            )
                            if fallback.size().width < textWidth {
                                layout = self.activityTextLayout(fallback, width: textWidth, color: theme.textColor)
                            }
                        }
                    }
                    subscriber.putNext((layout == nil ? .none : animation, layout))
                } else {
                    subscriber.putNext((animation, self.activityTextLayout(text, width: width - 30, color: theme.textColor)))
                }
                subscriber.putCompletion()
            } else {
                self.preferredWidth = 0
                self.fullActivityText = nil
                self.cachedTextLayout = nil
                self.cachedTextColor = nil
                self.cachedSelectionColor = nil
                subscriber.putNext((.none, nil))
                subscriber.putCompletion()
            }
            
            return EmptyDisposable
        } |> deliverOnMainQueue
    }

    private func compactActivityText(_ multiTitle: String?, activity: PeerInputActivity, isGroup: Bool,
                                     width: CGFloat, color: NSColor) -> NSAttributedString {
        if let multiTitle {
            let text = NSAttributedString.initialize(string: multiTitle, color: color, font: .normal(.text))
            if text.size().width < width {
                return text
            }
        }
        let activityText: String
        switch activity {
        case .recordingVoice: activityText = L.peer.activityUserRecordingAudio
        case .uploadingFile: activityText = L.peer.activityUserSendingFile
        case .uploadingVideo: activityText = L.peer.activityUserSendingVideo
        case .uploadingPhoto: activityText = L.peer.activityUserSendingPhoto
        case .recordingInstantVideo: activityText = L.peer.activityUserRecordingVideo
        case .choosingSticker: activityText = L.peer.activityUserChoosingSticker
        case let .seeingEmojiInteraction(emoticon) where !isGroup: activityText = L.peer.activityUserEnjoyingAnimations(emoticon)
        case .playingGame: activityText = L.peer.activityUserPlayingGame
        default: activityText = L.peer.activityUserTypingText
        }
        return .initialize(string: activityText, color: color, font: .normal(.text))
    }

    private func activityTextLayout(_ text: NSAttributedString, width: CGFloat, color: NSColor) -> TextViewLayout {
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
        rendered = (.none, nil)
        preferredWidth = 0
        fullActivityText = nil
        cachedTextLayout = nil
        cachedTextColor = nil
        cachedSelectionColor = nil
        activityView.stopAnimation()
    }
    
    public init(fitsAvailableWidth: Bool = false) {
        self.fitsAvailableWidth = fitsAvailableWidth
        self.activityView = ChatActivitiesView()
        super.init(activityView)
    }
    
}
