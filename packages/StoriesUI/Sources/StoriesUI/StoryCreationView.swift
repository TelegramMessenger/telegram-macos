import AppKit
import AVFoundation
import ColorPalette
import InputTextView
import Localization
import TelegramMedia
import TelegramTheme
import TelegramMediaUtils
import TGUIKit

class StoryComposerButton: ImageButton {
    fileprivate let glyph = NSImageView(frame: .zero)
    private let inToolbar: Bool

    var image: NSImage? {
        didSet { updateGlyph() }
    }

    var glyphTintColor: NSColor = .white {
        didSet { updateGlyph() }
    }

    private func updateGlyph() {
        if #available(macOS 10.14, *) {
            glyph.contentTintColor = glyphTintColor
            glyph.image = image
        } else if let image, image.isTemplate {
            glyph.image = NSImage(cgImage: image.precomposed(glyphTintColor), size: image.size)
        } else {
            glyph.image = image
        }
    }

    override var isEnabled: Bool {
        didSet { updateHighlight() }
    }

    init(_ label: String, symbol: String, size: CGFloat = 17, inToolbar: Bool = false) {
        self.inToolbar = inToolbar
        super.init(frame: .zero)
        handleLongEvent = false
        layer?.cornerRadius = 18
        if !inToolbar {
            setGlassEffect(forceAppearance: .forceDark)
        }
        glyph.imageScaling = .scaleProportionallyDown
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        configure(label, symbol: symbol, size: size)
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    required convenience init?(coder: NSCoder) { return nil }

    override var acceptsFirstResponder: Bool { isEnabled && hasHandlers }

    override func keyDown(with event: NSEvent) {
        if isEnabled, event.charactersIgnoringModifiers == " ",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if !event.isARepeat {
                send(event: .Click)
            }
        } else {
            super.keyDown(with: event)
        }
    }

    func setStoryIcon(_ name: String) {
        if let artwork = NSImage(named: "Icon_StoryEditor" + name) {
            artwork.isTemplate = true
            image = artwork
        }
    }

    func configure(_ label: String, symbol: String, size: CGFloat = 17) {
        if #available(macOS 11.0, *) {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        } else {
            let artwork = Self.legacySymbolAssets[symbol].flatMap { NSImage(named: $0)?.copy() as? NSImage }
            artwork?.isTemplate = true
            image = artwork
        }
        toolTip = label
        setAccessibilityLabel(label)
    }

    private static let legacySymbolAssets = [
        "checkmark": "Icon_Check",
        "chevron.left": "Icon_NavigationBack",
        "clock.arrow.circlepath": "Icon_Poll_stopwatch",
        "link": "Icon_EditImageStoryLink",
        "music.note": "Icon_Sidebar_Music",
        "pause.fill": "Icon_StoryEditorPause",
        "photo.on.rectangle.angled": "Icon_AttachPhoto",
        "play.fill": "Icon_StoryEditorPlay",
        "speaker.slash": "Icon_StoryEditorMuteIcon",
        "speaker.wave.2": "Icon_InlinePlayer_VolumeOn",
        "stop.circle.fill": NSImage.touchBarRecordStopTemplateName,
        "video": "Icon_AttachCamera",
        "waveform": "Icon_Peer_Music_Waveform",
        "xmark": "Icon_StoryClose",
    ]

    override func layout() {
        super.layout()
        glyph.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override func stateDidUpdate(_ state: ControlState) {
        super.stateDidUpdate(state)
        updateHighlight()
    }

    private func updateHighlight() {
        let highlighted = isEnabled && controlState == .Highlight
        glyph.alphaValue = isEnabled ? (inToolbar && highlighted ? 0.74 : 1) : 0.42
        if inToolbar {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(highlighted ? 0.18 : 0).cgColor
        }
    }
}

private enum StoryComposerIcon: String {
    case playback = "anim_storyplayback"
    case mute = "anim_storymute"
    case save = "anim_storysave"

    func restingFrame(active: Bool, frameCount: Int) -> Int {
        switch self {
        case .playback: return active ? frameCount - 1 : frameCount / 2
        case .mute: return active ? frameCount / 2 : frameCount - 1
        case .save: return 0
        }
    }

    func transition(active: Bool, frameCount: Int) -> ClosedRange<Int> {
        let midpoint = frameCount / 2
        switch self {
        case .playback: return active ? midpoint ... (frameCount - 1) : 0 ... midpoint
        case .mute: return active ? 0 ... midpoint : midpoint ... (frameCount - 1)
        case .save: return 0 ... (frameCount - 1)
        }
    }
}

private final class StoryComposerIconFrames {
    let images: [CGImage]
    let fps: Int

    init?(icon: StoryComposerIcon, scale: Int) {
        guard let url = Bundle.module.url(forResource: icon.rawValue, withExtension: "tgs"),
              let data = try? Data(contentsOf: url) else { return nil }
        let size = CGSize(width: 30, height: 30)
        let animation = LottieAnimation(compressed: data,
            key: LottieAnimationEntryKey(key: .bundle(icon.rawValue), size: size, backingScale: scale),
            cachePurpose: .none, colors: [.init(keyPath: "", color: .white)])
        guard let renderer = animation.initialize(), renderer.endFrame > renderer.startFrame,
              renderer.mainFps > 0 else { return nil }
        var images: [CGImage] = []
        for index in renderer.startFrame ..< renderer.endFrame {
            guard let image = renderer.renderWaiting(at: index, timeout: 5.0)?.image else { return nil }
            images.append(image)
        }
        self.images = images
        fps = renderer.mainFps
    }
}

private final class StoryComposerAnimatedButton: StoryComposerButton {
    private let icon: StoryComposerIcon
    private let iconView = ImageView(frame: .zero)
    private var frames: StoryComposerIconFrames?
    private var requestedScale: Int?
    private var requestedActive = false
    private var displayedActive: Bool?
    private var animateStateChange = false
    private var isAnimatingIcon = false

    init(_ label: String, symbol: String, icon: StoryComposerIcon) {
        self.icon = icon
        super.init(label, symbol: symbol)
        iconView.contentGravity = .resizeAspect
        iconView.isEventLess = true
        iconView.isAccessibilityDecorative = true
        addSubview(iconView)
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    required convenience init?(coder: NSCoder) { return nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loadIconFrames()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        loadIconFrames()
    }

    override func layout() {
        super.layout()
        let side = min(30, bounds.width, bounds.height)
        iconView.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    override var isEnabled: Bool {
        didSet { iconView.alphaValue = glyph.alphaValue }
    }

    private func loadIconFrames() {
        guard let window else { return }
        let scale = max(1, Int(window.backingScaleFactor))
        guard scale != requestedScale else { return }
        requestedScale = scale
        let icon = self.icon
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let frames = StoryComposerIconFrames(icon: icon, scale: scale)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestedScale == scale, let frames else { return }
                self.frames = frames
                self.isAnimatingIcon = false
                self.displayedActive = nil
                self.iconView.layer?.removeAnimation(forKey: "storyIcon")
                self.applyIconState()
                self.glyph.isHidden = true
            }
        }
    }

    func setIconState(active: Bool, animated: Bool) {
        guard requestedActive != active else { return }
        requestedActive = active
        animateStateChange = animated
        applyIconState()
    }

    func replayIcon() {
        guard let frames, !isAnimatingIcon, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        animate(frames)
    }

    private func applyIconState() {
        guard let frames, !isAnimatingIcon, displayedActive != requestedActive else { return }
        let animated = displayedActive != nil && animateStateChange && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        displayedActive = requestedActive
        if animated {
            animate(frames)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            iconView.image = frames.images[icon.restingFrame(active: requestedActive, frameCount: frames.images.count)]
            CATransaction.commit()
        }
    }

    private func animate(_ frames: StoryComposerIconFrames) {
        guard let layer = iconView.layer else { return }
        let count = frames.images.count
        let range = icon.transition(active: requestedActive, frameCount: count)
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = Array(frames.images[range])
        animation.calculationMode = .discrete
        animation.duration = Double(range.count) / Double(frames.fps)
        isAnimatingIcon = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak frames] in
            guard let self, let frames, self.frames === frames else { return }
            self.isAnimatingIcon = false
            self.applyIconState()
        }
        iconView.image = frames.images[icon.restingFrame(active: requestedActive, frameCount: count)]
        layer.add(animation, forKey: "storyIcon")
        CATransaction.commit()
    }
}

struct StoryCameraDismissal {
    static func begins(with translation: CGPoint) -> Bool {
        return translation.x < -12 && abs(translation.x) > abs(translation.y)
    }

    static func progress(translation: CGFloat, width: CGFloat) -> CGFloat {
        return min(1, max(0, -translation / max(1, width)))
    }

    static func completes(progress: CGFloat, cancelled: Bool) -> Bool {
        return progress > 0.3 && !cancelled
    }
}

enum StoryEditorDismissal {
    case dismiss
    case confirmDraft

    static func begins(with translation: CGPoint) -> Bool {
        abs(translation.y) > 10 && abs(translation.y) > abs(translation.x)
    }

    private static let draftThreshold: CGFloat = 20

    func offset(_ translation: CGFloat, height: CGFloat) -> CGFloat {
        let limit = self == .confirmDraft ? Self.draftThreshold : height
        return min(limit, max(-limit, translation))
    }

    func requestsDraftConfirmation(translation: CGFloat) -> Bool {
        return self == .confirmDraft && abs(translation) > Self.draftThreshold
    }

    func completes(translation: CGFloat, velocity: CGFloat, height: CGFloat, cancelled: Bool) -> Bool {
        guard self == .dismiss, !cancelled else { return false }
        return abs(translation) > height * 0.33 || (abs(translation) > 10 && translation * velocity > 0 && abs(velocity) > 1000)
    }
}

private final class StoryCollageTileLayer: CALayer {
    let poster = CALayer()
    var mediaSize = CGSize.zero
    var framing = StoryCollageFraming()
}

final class StoryCreationView: View, NSGestureRecognizerDelegate {
    private static let previewInset: CGFloat = 10
    static let previewCornerRadius: CGFloat = 19
    private static let cameraFooterHeight: CGFloat = 78

    static func preferredSize(in availableSize: CGSize) -> CGSize {
        let height = min(790, max(360, availableSize.height - 28))
        let previewWidth = (height - cameraFooterHeight - previewInset) * StoryCreationRendering.aspectRatio
        let width = min(max(260, availableSize.width - 24), max(260, previewWidth + 2 * previewInset))
        let fittingHeight = (width - 2 * previewInset) / StoryCreationRendering.aspectRatio + cameraFooterHeight + previewInset
        return CGSize(width: width, height: min(height, fittingHeight))
    }

    let preview = ImageView(frame: .zero)
    let batchNavigation = NSSegmentedControl(labels: ["‹", "›"], trackingMode: .momentary, target: nil, action: nil)
    let batchPosition = NSTextField(labelWithString: "")
    let gallery = StoryComposerButton(strings().storyCreationViewChooseMedia, symbol: "photo.on.rectangle.angled")
    let audio = StoryComposerButton(strings().storyCreationViewAudio, symbol: "music.note", size: 21, inToolbar: true)
    let audioTimeline = VideoScrubberView(frame: .zero)
    let audioDone = StoryComposerButton(strings().navigationDone, symbol: "checkmark")
    let audioCancel = StoryComposerButton(strings().alertCancel, symbol: "xmark")
    let audioVolume = NSSlider(value: 1, minValue: 0, maxValue: 1.5, target: nil, action: nil)
    let audioTitle = NSTextField(labelWithString: "")
    let link = StoryComposerButton(strings().storyCreationViewLink, symbol: "link", inToolbar: true)
    let drafts = StoryComposerButton(strings().storyCreationViewDrafts, symbol: "clock.arrow.circlepath")
    let edit = StoryComposerButton(strings().storyCreationViewDraw, symbol: "paintbrush.pointed", inToolbar: true)
    let text = StoryComposerButton(strings().storyCreationViewText, symbol: "textformat", inToolbar: true)
    let stickers = StoryComposerButton(strings().storyCreationViewStickers, symbol: "face.smiling", inToolbar: true)
    let adjustments = StoryComposerButton(strings().storyCreationViewAdjustments, symbol: "slider.horizontal.3", inToolbar: true)
    let crop = StoryComposerButton(strings().storyCreationViewCrop, symbol: "crop")
    let timer = StoryComposerButton(strings().storyCreationViewStoryDuration, symbol: "timer", inToolbar: true)
    let next = TextButton()
    let closeButton = StoryComposerButton(strings().alertCancel, symbol: "xmark")
    let camera = StoryComposerButton(strings().storyCreationViewEnableCamera, symbol: "video")
    let shutter = StoryCaptureButton(frame: .zero)
    let recordingHUD = StoryRecordingHUD(frame: .zero)
    let flip = StoryComposerButton(strings().storyCreationViewSwitchCamera, symbol: "arrow.triangle.2.circlepath.camera")
    let cameraMode = FilledGlassSegmentView(frame: .zero)
    let dual = StoryComposerButton(strings().storyCreationViewDualCamera, symbol: "pip")
    let collageContinue = StoryComposerButton(strings().navigationNext, symbol: "checkmark", size: 23)
    let collageTimeline = VideoScrubberView(frame: .zero)
    let collageClipPlay = StoryComposerButton(strings().storyCreationViewPlayClip, symbol: "play.fill", size: 11, inToolbar: true)
    let collageClipVolume = NSSlider(value: 1, minValue: 0, maxValue: 1.5, target: nil, action: nil)
    let collageVolumeValue = NSTextField(labelWithString: "100%")
    let collageTrimDone = StoryComposerButton(strings().navigationDone, symbol: "checkmark")
    let collageTrimCancel = StoryComposerButton(strings().alertCancel, symbol: "xmark")
    let collageButton = StoryComposerButton(strings().storyCreationViewCollage, symbol: "rectangle.split.2x2")
    private let playButton = StoryComposerAnimatedButton(strings().storyCreationViewPlay, symbol: "play.fill", icon: .playback)
    let caption = UITextView(frame: .zero)
    let videoNote = StoryComposerButton(strings().storyCreationViewRecordVideoNote, symbol: "video.circle")
    private let videoTimelines = View(frame: .zero)
    let timeline = VideoScrubberView(frame: .zero)
    let noteTimeline = VideoScrubberView(frame: .zero)
    private let muteButton = StoryComposerAnimatedButton(strings().storyCreationViewMute, symbol: "speaker.wave.2", icon: .mute)
    private let saveButton = StoryComposerAnimatedButton(strings().storyCreationViewSaveMedia, symbol: "square.and.arrow.down", icon: .save)
    var play: StoryComposerButton { playButton }
    var mute: StoryComposerButton { muteButton }
    var save: StoryComposerButton { saveButton }

    func updatePlaybackIcon(playing: Bool, animated: Bool) {
        playButton.configure(playing ? strings().storyCreationViewPause : strings().storyCreationViewPlay, symbol: playing ? "pause.fill" : "play.fill")
        playButton.setStoryIcon(playing ? "Pause" : "Play")
        playButton.setIconState(active: playing, animated: animated)
    }

    func updateMuteIcon(muted: Bool, animated: Bool) {
        muteButton.configure(muted ? strings().storyCreationViewUnmute : strings().storyCreationViewMute, symbol: muted ? "speaker.slash" : "speaker.wave.2")
        if !muted {
            muteButton.setStoryIcon("MuteIcon")
        }
        muteButton.setIconState(active: muted, animated: animated)
    }

    func animateSaveIcon() {
        saveButton.replayIcon()
    }
    let colorPanel = StoryCreationAdjustmentsView(frame: .zero)
    let blurGuide = StoryCreationBlurGuide(frame: .zero)
    let progress = NSProgressIndicator()
    let playerLayer = AVPlayerLayer()
    private let animatedPhotoLayer = CALayer()
    private var previewVeil: CALayer?
    private let stage = View(frame: .zero)
    private let backdrop = CAGradientLayer()
    private let ambient = CAGradientLayer()
    private let vignette = CAGradientLayer()
    let captionGlass = LiquidGlassView(frame: .zero, cornerRadius: 19, forceAppearance: .forceDark)
    var onCaptionLayout: (() -> Void)?
    private static let editorFooterHeight: CGFloat = 36
    private let toolsGlass = LiquidGlassView(frame: .zero, cornerRadius: StoryCreationView.editorFooterHeight / 2, forceAppearance: .forceDark)
    private let toolsScroll = HorizontalScrollView(frame: .zero)
    private let toolsDocument = View(frame: .zero)
    private var editorTools: [StoryComposerButton] { [edit, text, stickers, link, audio, adjustments] }
    private var displayedPeriod: Int?
    private let enhanceGlass = LiquidGlassView(frame: .zero, cornerRadius: 15, forceAppearance: .forceDark)
    private let enhanceValue = NSTextField(labelWithString: "")
    private var hideEnhance: DispatchWorkItem?
    private let cameraHint = NSTextField(labelWithString: strings().storyCreationViewDropMediaToImport)
    private let unavailable = NSTextField(labelWithString: "")
    private let collageOverlay = View(frame: .zero)
    private let dualPreview = View(frame: .zero)
    private var dualPreviewLayer: AVCaptureVideoPreviewLayer?
    private var dualSwap: (surface: CALayer, outgoing: AVCaptureVideoPreviewLayer)?
    private var dualCorner = StoryDualCameraCorner.topRight
    private var dualDrag: (origin: CGPoint, center: CGPoint)?
    private let notePreview = View(frame: .zero)
    private let noteHandle = View(frame: .zero)
    private let insetSelectionRing = CAShapeLayer()
    private let insetSelectionHandles = CAShapeLayer()
    private let notePlacement = StoryCreationVideoNote.Placement()
    private struct InsetSelection: Equatable {
        let placement: StoryCreationVideoNote.Placement
        let constrained: Bool
        let showsHandles: Bool

        func frame(in size: CGSize) -> CGRect {
            let frame = placement.frame(in: size, constrained: constrained)
            return showsHandles ? frame.insetBy(dx: -10, dy: -10) : frame
        }

        func handles(in frame: CGRect) -> [CGPoint] {
            let angle = placement.rotation ?? 0
            let radius = frame.width / 2
            let dx = cos(angle) * radius
            let dy = sin(angle) * radius
            return [CGPoint(x: frame.midX - dx, y: frame.midY - dy), CGPoint(x: frame.midX + dx, y: frame.midY + dy)]
        }
    }
    private var insetSelection: InsetSelection?
    private var draggingInsetHandle = false
    private var noteTimelineSelected = false
    private var animateTimelineSelection = false
    var videoNoteTimelineRange: Range<Double>? {
        didSet { needsLayout = true }
    }
    private var noteCameraLayer: AVCaptureVideoPreviewLayer?
    private var collage: StoryPhotoCollage?
    private var editorCollage: StoryPhotoCollage?
    private var collageLayers: [StoryCollageTileLayer] = []
    private var collagePlaybackLayers: [Int: AVPlayerLayer] = [:]
    private var collageLoopers: [AVPlayerLooper] = []
    private var collageTrimPlayer: AVPlayer?
    private var collageTrimIndex: Int?
    private var collageEditAudioTracks: [AVAssetTrack] = []
    private var collagePlaybackTimeObserver: Any?
    private var collagePlaybackEndObserver: NSObjectProtocol?
    var onCollagePlaybackPosition: ((Double) -> Void)?
    var onCollageFramingChange: ((CGPoint, CGFloat, CGPoint, CGSize) -> Void)?
    private var collageDragIndex: Int?
    private var collageDragTarget: Int?
    var canReorderCollage: (() -> Bool)?
    var onReorderCollage: ((Int, Int) -> Void)?
    private let collageDividers = CAShapeLayer()
    private let collageSelection = CAShapeLayer()
    private var collageCount = 0
    private var editing = false
    private var cameraRecording = false
    private weak var editorOverlay: NSView?
    private weak var previewHandoff: StoryPreviewHandoffView?
    private var fadingCameraLayers: [CALayer] = []
    private var cameraBlurLayers: [CALayer] = []
    var isPreviewTransitioning: Bool { previewHandoff != nil }
    private var swipeDelta: CGPoint = .zero
    private var swipeHandled = false
    private var cameraDismissal = false
    private var completingCameraDismissal = false
    private var cameraDismissProgress: CGFloat = 0
    private var enhancing = false
    private var editorDismissal: StoryEditorDismissal?
    private var settlingEditorDismissal = false
    private var editorDismissOffset: CGFloat = 0
    private var swipeSampleTime: TimeInterval?
    private var swipeVelocity: CGFloat = 0

    var cameraLayer: AVCaptureVideoPreviewLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let cameraLayer {
                cameraLayer.opacity = 0
                preview.layer?.addSublayer(cameraLayer)
            }
            needsLayout = true
        }
    }
    var onImport: (([URL]) -> Void)?
    var canDismissCamera: (() -> Bool)?
    var onDismissCamera: (() -> Void)?
    var editorDismissalMode: (() -> StoryEditorDismissal?)?
    var onDismissEditor: (() -> Void)?
    var onHorizontalScroll: ((CGFloat) -> Bool)?
    var onEndEnhance: (() -> Void)?
    var onCameraMagnify: ((CGFloat) -> Void)?
    var canMoveDualPreview: (() -> Bool)?
    var onSwapDualCamera: (() -> Void)?
    var onDualCornerChanged: ((StoryDualCameraCorner) -> Void)?
    var onPreviewClick: ((CGPoint) -> Void)?
    var onFramingBegan: ((CGPoint) -> Bool)?
    var onFramingChanged: ((CGPoint, CGFloat, CGPoint) -> Void)?
    var onFramingRotated: ((CGFloat) -> Void)?
    var onInsetHandleDragged: ((CGFloat, CGFloat) -> Void)?
    var onFramingEnded: ((Bool) -> Void)?
    private var framingGestures = Set<NSGestureRecognizer>()
    private var framingCancelled = false

    required init(frame: CGRect) {
        super.init(frame: frame)
        appearance = darkPalette.appearance
        cameraMode.useDarkAppearance()
        cameraMode.setAccessibilityElement(true)
        cameraMode.setAccessibilityRole(.radioGroup)
        cameraMode.setAccessibilityLabel(strings().storyCreationViewCaptureMode)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.055, alpha: 1).cgColor

        stage.wantsLayer = true
        stage.layer?.cornerRadius = Self.previewCornerRadius
        stage.layer?.masksToBounds = true
        backdrop.colors = [
            NSColor(srgbRed: 0.29, green: 0.46, blue: 0.55, alpha: 1).cgColor,
            NSColor(srgbRed: 0.18, green: 0.25, blue: 0.34, alpha: 1).cgColor,
            NSColor(srgbRed: 0.09, green: 0.14, blue: 0.22, alpha: 1).cgColor,
        ]
        backdrop.startPoint = CGPoint(x: 0.05, y: 0.12)
        backdrop.endPoint = CGPoint(x: 0.9, y: 0.93)
        ambient.type = .radial
        ambient.startPoint = CGPoint(x: 0.76, y: 0.2)
        ambient.endPoint = CGPoint(x: 1.35, y: 0.78)
        ambient.colors = [
            NSColor(srgbRed: 0.74, green: 0.56, blue: 0.48, alpha: 0.55).cgColor,
            NSColor.clear.cgColor,
        ]
        stage.layer?.addSublayer(backdrop)
        stage.layer?.addSublayer(ambient)
        preview.contentGravity = .resizeAspect
        preview.setAccessibilityLabel(strings().storyCreationViewStoryPreview)
        playerLayer.videoGravity = .resizeAspectFill
        preview.layer?.addSublayer(playerLayer)
        playerLayer.isHidden = true
        stage.addSubview(preview)
        dualPreview.isHidden = true
        dualPreview.layer?.masksToBounds = true
        let dualPan = NSPanGestureRecognizer(target: self, action: #selector(moveDualPreview(_:)))
        let dualClick = NSClickGestureRecognizer(target: self, action: #selector(swapDualPreview(_:)))
        dualPan.delegate = self
        dualClick.delegate = self
        dualPreview.addGestureRecognizer(dualPan)
        dualPreview.addGestureRecognizer(dualClick)
        stage.addSubview(dualPreview)
        collageOverlay.isEventLess = true
        collageOverlay.layer?.masksToBounds = true
        collageDividers.fillColor = nil
        collageDividers.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor
        collageSelection.fillColor = nil
        collageSelection.zPosition = 2
        collageSelection.strokeColor = NSColor.white.cgColor
        collageOverlay.layer?.addSublayer(collageDividers)
        collageOverlay.layer?.addSublayer(collageSelection)
        stage.addSubview(collageOverlay)
        let collageDrag = NSPanGestureRecognizer(target: self, action: #selector(dragCollageTile(_:)))
        collageDrag.delegate = self
        stage.addGestureRecognizer(collageDrag)
        let framingDrag = NSPanGestureRecognizer(target: self, action: #selector(dragMedia(_:)))
        framingDrag.delegate = self
        stage.addGestureRecognizer(framingDrag)
        let framingPinch = NSMagnificationGestureRecognizer(target: self, action: #selector(magnifyMedia(_:)))
        framingPinch.delegate = self
        stage.addGestureRecognizer(framingPinch)
        let framingRotation = NSRotationGestureRecognizer(target: self, action: #selector(rotateMedia(_:)))
        framingRotation.delegate = self
        stage.addGestureRecognizer(framingRotation)
        let previewClick = NSClickGestureRecognizer(target: self, action: #selector(clickPreview(_:)))
        previewClick.delegate = self
        stage.addGestureRecognizer(previewClick)
        notePreview.isHidden = true
        notePreview.layer?.masksToBounds = true
        notePreview.layer?.borderWidth = 2
        notePreview.layer?.borderColor = NSColor.white.cgColor
        stage.addSubview(notePreview)
        noteHandle.isHidden = true
        noteHandle.setAccessibilityElement(false)
        insetSelectionRing.fillColor = nil
        insetSelectionRing.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
        insetSelectionRing.lineWidth = 2
        insetSelectionRing.lineCap = .round
        insetSelectionHandles.fillColor = NSColor(srgbRed: 0.04, green: 0.40, blue: 1, alpha: 1).cgColor
        insetSelectionHandles.strokeColor = NSColor.white.cgColor
        insetSelectionHandles.lineWidth = 1.5
        noteHandle.layer?.addSublayer(insetSelectionRing)
        noteHandle.layer?.addSublayer(insetSelectionHandles)
        noteHandle.isEventLess = true
        stage.addSubview(noteHandle)
        updateCollageIcon(nil)
        dual.isEnabled = false
        dual.setStoryIcon("CameraDualIcon")
        flip.setStoryIcon("CameraFlipIcon")
        vignette.colors = [
            NSColor.black.withAlphaComponent(0.52).cgColor,
            NSColor.clear.cgColor,
            NSColor.clear.cgColor,
            NSColor.black.withAlphaComponent(0.66).cgColor,
        ]
        vignette.locations = [0, 0.19, 0.62, 1]
        animatedPhotoLayer.contentsGravity = .resizeAspect
        preview.layer?.addSublayer(animatedPhotoLayer)
        preview.layer?.addSublayer(vignette)

        for label in [batchPosition, cameraHint, unavailable] {
            label.alignment = .center
            label.textColor = .white
            label.font = .digits(11, weight: .medium)
        }
        enhanceValue.font = .digits(12, weight: .semibold)
        enhanceValue.textColor = .white
        enhanceValue.alignment = .center
        enhanceValue.setAccessibilityElement(false)
        enhanceGlass.isHidden = true
        enhanceGlass.addSubview(enhanceValue)
        cameraHint.textColor = NSColor.white.withAlphaComponent(0.57)
        unavailable.textColor = NSColor.white.withAlphaComponent(0.72)
        caption.interactions.min_height = 27
        caption.interactions.max_height = 105
        caption.inputTheme = theme.inputTheme.withUpdatedTextColor(.white).withUpdatedFontSize(14)
            .withUpdatedPlaceholderColor(NSColor.white.withAlphaComponent(0.72))
        caption.placeholder = strings().previewSenderCaptionPlaceholder
        caption.inputView.focusRingType = .none
        caption.inputView.setAccessibilityLabel(strings().storyCreationViewStoryCaption)
        captionGlass.addSubview(caption)
        captionGlass.addSubview(timer)

        for (control, name) in [(edit, "Pencil"), (text, "AddText"), (stickers, "AddSticker"),
                                (adjustments, "Adjustments"), (crop, "Crop"),
                                (play, "Play"), (mute, "MuteIcon"), (save, "SaveIcon")] {
            control.setStoryIcon(name)
        }
        colorPanel.onLayout = { [weak self] in
            self?.updateBlurGuideVisibility()
            self?.needsLayout = true
        }

        toolsScroll.drawsBackground = false
        toolsScroll.layer?.backgroundColor = NSColor.clear.cgColor
        toolsScroll.contentView.drawsBackground = false
        toolsScroll.hasHorizontalScroller = false
        toolsScroll.horizontalScrollElasticity = .none
        toolsScroll.documentView = toolsDocument
        toolsGlass.addSubview(toolsScroll)
        for control in editorTools {
            control.layer?.backgroundColor = NSColor.clear.cgColor
            control.layer?.borderWidth = 0
            toolsDocument.addSubview(control)
        }
        next.autoSizeToFit = false
        next.direction = .right
        next.set(font: .semibold(14), for: .Normal)
        next.set(color: .white, for: .Normal)
        next.set(text: strings().navigationNext, for: .Normal)
        if let arrow = NSImage(named: "Icon_StoryEditorNext") {
            next.set(image: arrow.precomposed(.white), for: .Normal)
        }
        next.setGlassEffect(tintColor: theme.colors.accent, forceAppearance: .forceDark)
        next.sizeToFit(.zero, CGSize(width: 76, height: Self.editorFooterHeight), thatFit: true)

        batchNavigation.setLabel(strings().voiceOverCommonPrevious, forSegment: 0)
        batchNavigation.setLabel(strings().voiceOverCommonNext, forSegment: 1)
        progress.style = .spinning
        progress.isDisplayedWhenStopped = false
        collageContinue.layer?.cornerRadius = 32
        collageContinue.glassTintColor = theme.colors.accent
        collageTrimDone.glassTintColor = theme.colors.accent
        audioDone.glassTintColor = theme.colors.accent
        audioVolume.isContinuous = true
        audioVolume.setAccessibilityLabel(strings().storyCreationViewSoundtrackVolume)
        audioTitle.font = .medium(11)
        audioTitle.textColor = .white
        audioTitle.alignment = .center
        audioTitle.lineBreakMode = .byTruncatingMiddle
        collageClipPlay.layer?.backgroundColor = NSColor.clear.cgColor
        collageClipPlay.layer?.borderWidth = 0
        collageClipVolume.controlSize = .small
        collageClipVolume.isContinuous = true
        collageClipVolume.setAccessibilityLabel(strings().storyCreationViewClipVolume)
        collageVolumeValue.font = .digits(11, weight: .medium)
        collageVolumeValue.alignment = .right
        collageVolumeValue.setAccessibilityElement(false)
        videoTimelines.isEventLess = true
        videoTimelines.addSubview(timeline)
        videoTimelines.addSubview(noteTimeline)
        for view in [stage, closeButton, camera, unavailable, shutter, recordingHUD, collageContinue, gallery, flip, cameraMode, dual, collageButton,
                     collageTimeline, collageTrimDone, collageTrimCancel, collageClipPlay, collageClipVolume, collageVolumeValue, drafts, cameraHint,
                     batchNavigation, batchPosition, captionGlass, videoTimelines, audioTimeline, play, mute, save, toolsGlass,
                     audioDone, audioCancel, audioVolume, audioTitle,
                     crop, videoNote, next, blurGuide, colorPanel.curveEditor, colorPanel, enhanceGlass, progress] as [NSView] {
            addSubview(view)
        }
        registerForDraggedTypes([.fileURL])
    }

    required convenience init?(coder: NSCoder) { return nil }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        caption.inputTheme = theme.inputTheme.withUpdatedTextColor(.white).withUpdatedFontSize(14)
            .withUpdatedPlaceholderColor(NSColor.white.withAlphaComponent(0.72))
    }

    func updatePresentation(editing: Bool, video: Bool, showAdjustment: Bool, cameraAvailable: Bool, period: Int, editingVideoTile: Bool) {
        self.editing = editing
        captionGlass.isHidden = !editing
        toolsGlass.isHidden = !editing
        timer.isHidden = !editing
        crop.isHidden = !editing || video
        updateDurationIcon(period)
        timeline.isHidden = !editing || !video
        mute.isHidden = !editing || !video
        save.isHidden = !editing
        gallery.isHidden = editing
        colorPanel.isHidden = !editing || !showAdjustment
        if colorPanel.isHidden {
            colorPanel.curveEditor.isHidden = true
        }
        if editing && showAdjustment {
            for control in [captionGlass, toolsGlass, crop, timeline, mute, save, closeButton, next] as [NSView] {
                control.isHidden = true
            }
        } else {
            closeButton.isHidden = false
        }
        cameraHint.isHidden = editing || editingVideoTile
        dual.isHidden = editing
        collageButton.isHidden = editing
        unavailable.isHidden = editing || cameraAvailable || unavailable.stringValue.isEmpty
        updateBlurGuideVisibility()
        closeButton.configure(editing ? strings().voiceOverCommonBack : strings().alertCancel, symbol: editing ? "chevron.left" : "xmark")
        needsLayout = true
    }

    func updateSoundtrackControls(visible: Bool, editing: Bool, title: String?) {
        audioTimeline.isHidden = !visible
        audioDone.isHidden = !editing
        audioCancel.isHidden = !editing
        audioVolume.isHidden = !editing
        audioTitle.isHidden = !editing
        audioTitle.stringValue = title ?? ""
        if editing {
            toolsGlass.isHidden = true
            closeButton.isHidden = true
            next.isHidden = true
        }
        needsLayout = true
    }

    private func updateDurationIcon(_ period: Int) {
        guard displayedPeriod != period else { return }
        displayedPeriod = period
        timer.setAccessibilityValue(strings().timerHoursOther(period))
        let icon = Self.durationIcon(period)
        icon?.isTemplate = true
        timer.image = icon
    }

    static func durationIcon(_ period: Int) -> NSImage? {
        guard let ring = NSImage(named: "Icon_StoryEditorTimeout") else { return nil }
        let value = String(period)
        let font = NSFont.semibold(value.count == 1 ? 12 : 10)
        let rounded: NSFont
        if #available(macOS 10.15, *), let descriptor = font.fontDescriptor.withDesign(.rounded) {
            rounded = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        } else {
            rounded = font
        }
        let number = NSAttributedString(string: value, attributes: [.font: rounded, .foregroundColor: NSColor.white])
        let size = CGSize(width: 20, height: 20)
        return NSImage(size: size, flipped: false) { rect in
            ring.draw(in: rect)
            let textSize = number.size()
            number.draw(at: CGPoint(x: rect.midX - textSize.width / 2 + 0.5,
                                    y: rect.midY - textSize.height / 2 + (value.count == 1 ? -0.5 : 0.5)))
            return true
        }
    }

    func updateVideoNoteIcon(recording: Bool, hasNote: Bool) {
        if recording {
            videoNote.configure(strings().storyCreationViewStopVideoNote, symbol: "stop.circle.fill", size: 23)
        } else {
            let label = hasNote ? strings().storyCreationViewRemoveVideoNote : strings().storyCreationViewRecordVideoNote
            videoNote.configure(label, symbol: "video.circle", size: 23)
            videoNote.setStoryIcon(hasNote ? "RemoveVideoNote" : "VideoNote")
        }
    }

    func updateBlurGuideVisibility() {
        blurGuide.isHidden = colorPanel.isHidden || colorPanel.section != .blur || blurGuide.blur.mode == .off
    }

    func setEditorOverlay(_ overlay: NSView?, animated: Bool = true) {
        if overlay != nil { finishDualCameraSwap(revealInset: false) }
        if let previous = editorOverlay {
            if overlay == nil, animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = previous.layer {
                layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? 1), to: 0, duration: 0.2, removeOnCompletion: false,
                                   completion: { [weak previous] _ in previous?.removeFromSuperview() })
            } else {
                previous.removeFromSuperview()
            }
        }
        editorOverlay = overlay
        if let overlay {
            overlay.frame = bounds
            overlay.wantsLayer = true
            overlay.layer?.backgroundColor = layer?.backgroundColor
            addSubview(overlay)
            if animated { animateEntrance(of: [overlay], offset: 0) }
        }
    }

    func showEnhanceValue(_ value: CGFloat) {
        hideEnhance?.cancel()
        enhanceValue.stringValue = strings().storyCreationViewEnhanceValueOther(Int(abs(value) * 100))
        if enhanceGlass.isHidden {
            enhanceGlass.isHidden = false
            animateEntrance(of: [enhanceGlass], offset: 4)
        }
        let hide = DispatchWorkItem { [weak self] in
            self?.enhanceGlass.isHidden = true
        }
        hideEnhance = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: hide)
    }

    func animateCameraChrome() {
        animateEntrance(of: [closeButton, dual, collageButton, drafts], offset: -6)
        animateEntrance(of: [shutter, gallery, cameraMode, flip, cameraHint], offset: 12)
    }

    func animateEditorChrome(fromCapture: Bool = false) {
        if fromCapture {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            for view in [play, mute, save, captionGlass, timeline, noteTimeline, videoNote, closeButton, toolsGlass, next] as [NSView]
                where !view.isHiddenOrHasHiddenAncestor {
                guard let layer = view.layer else { continue }
                StoryCameraHandoffMotion.fadeChrome(layer, entering: true)
                _ = animateChromeBlur(layer, entering: true)
            }
        } else {
            animateEntrance(of: [play, mute, save], offset: -6)
            animateEntrance(of: [captionGlass, timeline, noteTimeline, videoNote, closeButton, toolsGlass, next], offset: 12)
        }
    }

    func flashCameraShutter() {
        finishDualCameraSwap(revealInset: false)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = stage.layer else { return }
        StoryCameraHandoffMotion.shutter(on: layer)
    }

    func beginCameraHandoff() {
        finishDualCameraSwap(revealInset: false)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, fadingCameraLayers.isEmpty else { return }
        for view in [closeButton, dual, collageButton, drafts, shutter, gallery, cameraMode, flip, cameraHint, recordingHUD] as [NSView]
            where !view.isHiddenOrHasHiddenAncestor {
            guard let layer = view.layer else { continue }
            StoryCameraHandoffMotion.fadeChrome(layer, entering: false)
            fadingCameraLayers.append(layer)
            if animateChromeBlur(layer, entering: false) {
                cameraBlurLayers.append(layer)
            }
        }
    }

    func finishCameraHandoff(restoring: Bool) {
        guard !fadingCameraLayers.isEmpty else { return }
        for layer in fadingCameraLayers {
            layer.removeAnimation(forKey: "storyCameraChrome")
        }
        for layer in cameraBlurLayers {
            layer.removeAnimation(forKey: "storyCameraChromeBlur")
            layer.filters = nil
        }
        fadingCameraLayers.removeAll()
        cameraBlurLayers.removeAll()
        if restoring {
            animateCameraChrome()
        }
    }

    private func animateChromeBlur(_ layer: CALayer, entering: Bool) -> Bool {
        guard layer.filters?.isEmpty != false, let filter = ee2_makeBlurFilter() else { return false }
        filter.setValue(entering ? 0 : 8, forKey: "inputRadius")
        layer.filters = [filter]
        layer.animate(from: NSNumber(value: entering ? 8 : 0), to: NSNumber(value: entering ? 0 : 8),
                      keyPath: "filters.gaussianBlur.inputRadius", timingFunction: .easeInEaseOut,
                      duration: 0.2, removeOnCompletion: entering, completion: { [weak layer] _ in
                          if entering { layer?.filters = nil }
                      }, forKey: "storyCameraChromeBlur")
        return true
    }

    func animateAdjustmentChrome() {
        animateEntrance(of: [colorPanel, colorPanel.curveEditor], offset: 12)
    }

    private func animateEntrance(of views: [NSView], offset: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for view in views where !view.isHiddenOrHasHiddenAncestor {
            guard let layer = view.layer else { continue }
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0
            opacity.toValue = layer.opacity
            opacity.duration = 0.2
            opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(opacity, forKey: "storyChromeOpacity")
            if offset != 0 {
                let translation = CABasicAnimation(keyPath: "transform.translation.y")
                translation.isAdditive = true
                translation.fromValue = offset
                translation.toValue = 0
                translation.duration = 0.25
                translation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(translation, forKey: "storyChromeTranslation")
            }
        }
    }

    func setEditorCollage(_ collage: StoryPhotoCollage?) {
        guard editorCollage?.rows != collage?.rows else { return }
        editorCollage = collage
        let label = collage == nil ? strings().storyCreationViewCollage : strings().storyCreationViewEditCollage
        collageButton.setAccessibilityLabel(label)
        collageButton.toolTip = label
        updateCollageIcon(collage ?? self.collage)
        needsLayout = true
    }

    deinit {
        resetCollagePlayback()
    }

    func setCollage(_ collage: StoryPhotoCollage?, tiles: [StoryCollageTile]) {
        resetCollageDrag()
        resetCollagePlayback()
        for layer in collagePlaybackLayers.values {
            layer.player?.pause()
            layer.removeFromSuperlayer()
        }
        collagePlaybackLayers.removeAll()
        collageLoopers.removeAll()
        collageTrimIndex = nil
        if self.collage?.rows != collage?.rows {
            updateCollageIcon(collage ?? editorCollage)
        }
        self.collage = collage
        collageCount = tiles.count
        let count = collage?.count ?? 0
        while collageLayers.count > count {
            collageLayers.removeLast().removeFromSuperlayer()
        }
        while collageLayers.count < count {
            let layer = StoryCollageTileLayer()
            layer.masksToBounds = true
            layer.poster.contentsGravity = .resizeAspect
            layer.addSublayer(layer.poster)
            collageOverlay.layer?.insertSublayer(layer, below: collageDividers)
            collageLayers.append(layer)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, layer) in collageLayers.enumerated() {
            let tile = tiles.indices.contains(index) ? tiles[index] : nil
            layer.poster.contents = tile?.poster
            layer.mediaSize = tile?.displaySize ?? .zero
            layer.framing = tile?.framing ?? .init()
            layer.backgroundColor = NSColor.black.withAlphaComponent(index > tiles.count ? 0.5 : 0).cgColor
            if let tile, let range = tile.range {
                let item = AVPlayerItem(url: tile.file.url)
                let start = CMTime(seconds: tile.videoStart + range.lowerBound, preferredTimescale: 600)
                let end = CMTime(seconds: tile.videoStart + range.upperBound, preferredTimescale: 600)
                let player = AVQueuePlayer()
                player.isMuted = true
                let looper = AVPlayerLooper(player: player, templateItem: item, timeRange: CMTimeRange(start: start, end: end))
                let playback = AVPlayerLayer(player: player)
                playback.videoGravity = .resizeAspectFill
                layer.addSublayer(playback)
                collagePlaybackLayers[index] = playback
                collageLoopers.append(looper)
                player.play()
            }
        }
        CATransaction.commit()
        if let collage {
            cameraHint.stringValue = tiles.count == collage.count ? strings().storyCreationViewDragTilesToReorder : strings().storyCreationViewCollageProgressOther(tiles.count, collage.count)
        } else {
            cameraHint.stringValue = strings().storyCreationViewDropMediaToImport
        }
        needsLayout = true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        if gestureRecognizer.view === dualPreview {
            return !dualPreview.isHidden && canMoveDualPreview?() == true
        }
        if gestureRecognizer.action == #selector(dragMedia(_:)) || gestureRecognizer.action == #selector(clickPreview(_:))
            || isFramingTrackpadGesture(gestureRecognizer) {
            let point = gestureRecognizer.location(in: stage)
            return editing && editorOverlay == nil && !isPreviewTransitioning && editorDismissal == nil && !settlingEditorDismissal
                && stage.bounds.contains(point)
        }
        if let index = collageTrimIndex {
            return collage?.frames(in: stage.bounds)[index].contains(gestureRecognizer.location(in: stage)) == true
        }
        return canReorderCollage?() == true && collageCount == collageLayers.count
    }

    func setDualCameraLayers(background: AVCaptureVideoPreviewLayer?, inset: AVCaptureVideoPreviewLayer?, corner: StoryDualCameraCorner) {
        finishDualCameraSwap(revealInset: false)
        let revealsInset = inset != nil && dualPreviewLayer == nil
        let swapsFeeds = inset != nil && inset === cameraLayer && background === dualPreviewLayer
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start = preview.convert(dualPreview.layer?.presentation()?.frame ?? dualPreview.frame, from: stage)
        if dualPreviewLayer !== inset {
            dualPreviewLayer?.removeFromSuperlayer()
            dualPreviewLayer = nil
        }
        dualCorner = corner
        dualDrag = nil
        if swapsFeeds, !reduceMotion, let background, let inset, !start.isEmpty, !preview.bounds.isEmpty,
           let parent = preview.layer {
            expandDualCamera(background, over: inset, from: start, in: parent)
            return
        }
        if cameraLayer !== background {
            cameraLayer = background
            setCameraReady()
        }
        if let inset, dualPreviewLayer == nil {
            attachDualInset(inset)
        }
        dualPreview.isHidden = inset == nil
        needsLayout = true
        if revealsInset, !reduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layoutDualPreview()
            CATransaction.commit()
            let enter = CASpringAnimation(keyPath: "transform.translation.x")
            enter.fromValue = (corner == .topLeft || corner == .bottomLeft ? -1 : 1) * dualPreview.frame.width
            enter.toValue = 0
            enter.damping = 24
            enter.duration = 0.4
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            dualPreview.layer?.add(enter, forKey: "storyDualCameraEntrance")
            dualPreview.layer?.add(fade, forKey: "storyDualCameraOpacity")
        }
    }

    private func attachDualInset(_ inset: AVCaptureVideoPreviewLayer) {
        inset.opacity = 1
        inset.setAffineTransform(.identity)
        dualPreview.layer?.addSublayer(inset)
        dualPreviewLayer = inset
        dualPreview.isHidden = false
    }

    private func expandDualCamera(_ incoming: AVCaptureVideoPreviewLayer, over outgoing: AVCaptureVideoPreviewLayer,
                                  from start: CGRect, in parent: CALayer) {
        let surface = CALayer()
        let viewfinder = preview.bounds
        let radius = stage.layer?.cornerRadius ?? 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak surface] in
            guard let self, let surface, self.dualSwap?.surface === surface else { return }
            self.finishDualCameraSwap(revealInset: true)
        }
        dualPreview.isHidden = true
        dualPreview.layer?.removeAllAnimations()
        cameraLayer = incoming
        incoming.removeAllAnimations()
        incoming.opacity = 1
        outgoing.removeAllAnimations()
        outgoing.opacity = 1
        surface.frame = viewfinder
        surface.cornerRadius = radius
        surface.masksToBounds = true
        parent.insertSublayer(outgoing, below: incoming)
        parent.insertSublayer(surface, above: outgoing)
        surface.addSublayer(incoming)
        incoming.frame = surface.bounds
        dualSwap = (surface, outgoing)
        StoryLiveCameraSwapMotion.expand(surface: surface, feed: incoming, from: start, to: viewfinder, radius: radius)
        CATransaction.commit()
    }

    private func finishDualCameraSwap(revealInset: Bool) {
        guard let swap = dualSwap else { return }
        dualSwap = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        swap.surface.removeAnimation(forKey: StoryLiveCameraSwapMotion.surfaceKey)
        if let cameraLayer, cameraLayer.superlayer === swap.surface {
            cameraLayer.removeAnimation(forKey: StoryLiveCameraSwapMotion.feedKey)
            preview.layer?.insertSublayer(cameraLayer, above: swap.surface)
        }
        swap.surface.removeFromSuperlayer()
        attachDualInset(swap.outgoing)
        layoutDualPreview()
        if revealInset, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = dualPreview.layer {
            StoryLiveCameraSwapMotion.revealInset(on: layer)
        }
        CATransaction.commit()
    }

    private func layoutDualPreview() {
        guard let dualPreviewLayer else { return }
        let size = stage.bounds.size
        var placement = dualCorner.placement(in: size)
        if let drag = dualDrag, size.width > 0, size.height > 0 {
            placement.center = CGPoint(x: drag.center.x / size.width, y: drag.center.y / size.height)
        }
        dualPreview.frame = placement.frame(in: size)
        dualPreview.layer?.cornerRadius = dualPreview.frame.width / 2
        dualPreviewLayer.frame = dualPreview.bounds
    }

    @objc private func swapDualPreview(_ gesture: NSClickGestureRecognizer) {
        if gesture.state == .ended { onSwapDualCamera?() }
    }

    @objc private func moveDualPreview(_ gesture: NSPanGestureRecognizer) {
        let translation = gesture.translation(in: stage)
        switch gesture.state {
        case .began:
            let center = CGPoint(x: dualPreview.frame.midX, y: dualPreview.frame.midY)
            dualDrag = (center, center)
        case .changed:
            if let origin = dualDrag?.origin {
                dualDrag?.center = CGPoint(x: origin.x + translation.x, y: origin.y + translation.y)
            }
        case .ended, .cancelled, .failed:
            if gesture.state == .ended, let center = dualDrag?.center {
                let velocity = gesture.velocity(in: stage)
                let destination = CGPoint(x: center.x + velocity.x * 0.1, y: center.y + velocity.y * 0.1)
                dualCorner = StoryDualCameraCorner.nearest(to: destination, in: stage.bounds.size)
                onDualCornerChanged?(dualCorner)
            }
            dualDrag = nil
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let from = dualPreview.layer?.presentation()?.position ?? dualPreview.layer?.position
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layoutDualPreview()
                CATransaction.commit()
                let snap = CASpringAnimation(keyPath: "position")
                snap.fromValue = from
                snap.toValue = dualPreview.layer?.position
                snap.damping = 22
                snap.duration = 0.36
                dualPreview.layer?.add(snap, forKey: "storyDualCameraCorner")
            }
        default:
            break
        }
        needsLayout = true
    }

    @objc private func clickPreview(_ gesture: NSClickGestureRecognizer) {
        guard gesture.state == .ended, framingGestures.isEmpty else { return }
        let point = gesture.location(in: stage)
        guard stage.bounds.contains(point), stage.bounds.width > 0, stage.bounds.height > 0 else { return }
        onPreviewClick?(CGPoint(x: point.x / stage.bounds.width, y: point.y / stage.bounds.height))
    }

    private func isFramingTrackpadGesture(_ gesture: NSGestureRecognizer) -> Bool {
        gesture.action == #selector(magnifyMedia(_:)) || gesture.action == #selector(rotateMedia(_:))
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer) -> Bool {
        isFramingTrackpadGesture(gestureRecognizer) && isFramingTrackpadGesture(otherGestureRecognizer)
    }

    @objc private func dragCollageTile(_ gesture: NSPanGestureRecognizer) {
        guard let collage else { return }
        let frames = collage.frames(in: stage.bounds)
        let location = gesture.location(in: stage)
        let offset = gesture.translation(in: stage)
        if let index = collageTrimIndex, frames.indices.contains(index) {
            let size = frames[index].size
            if gesture.state == .changed, size.width > 0, size.height > 0 {
                onCollageFramingChange?(CGPoint(x: offset.x / size.width, y: offset.y / size.height), 1, .zero, size)
            }
            gesture.setTranslation(.zero, in: stage)
            return
        }
        switch gesture.state {
        case .began:
            let origin = CGPoint(x: location.x - offset.x, y: location.y - offset.y)
            collageDragIndex = frames.firstIndex { $0.contains(origin) }
        case .ended, .cancelled, .failed:
            let start = collageDragIndex
            let end = frames.firstIndex { $0.contains(location) }
            resetCollageDrag()
            if gesture.state == .ended, let start, let end, start != end {
                onReorderCollage?(start, end)
            }
            return
        default:
            break
        }
        guard let index = collageDragIndex, collageLayers.indices.contains(index) else { return }
        collageDragTarget = frames.firstIndex { $0.contains(location) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layer = collageLayers[index]
        layer.zPosition = 1
        layer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y))
        layer.opacity = 0.82
        CATransaction.commit()
        needsLayout = true
    }

    private func resetCollageDrag() {
        if let index = collageDragIndex, collageLayers.indices.contains(index) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            collageLayers[index].setAffineTransform(.identity)
            collageLayers[index].zPosition = 0
            collageLayers[index].opacity = 1
            CATransaction.commit()
        }
        collageDragIndex = nil
        collageDragTarget = nil
        needsLayout = true
    }

    func beginCollageTileEdit(at index: Int, tile: StoryCollageTile) {
        for playback in collagePlaybackLayers.values {
            playback.player?.pause()
        }
        collageTrimIndex = index
        cameraHint.stringValue = strings().storyCreationViewPositionAndZoom
        if let layer = collagePlaybackLayers[index] {
            let asset = AVURLAsset(url: tile.file.url)
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            collageTrimPlayer = player
            collageEditAudioTracks = asset.tracks(withMediaType: .audio)
            layer.player = player
            updateCollageVolume(tile.playbackVolume)
            collagePlaybackTimeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak player] time in
                guard let self, let player, self.collageTrimPlayer === player, player.rate != 0 else { return }
                self.onCollagePlaybackPosition?(time.seconds)
            }
            collagePlaybackEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.updateCollagePlaybackButton(playing: false)
            }
        }
        needsLayout = true
    }

    func updateCollageFraming(_ framing: StoryCollageFraming, at index: Int) {
        guard collageLayers.indices.contains(index) else { return }
        collageLayers[index].framing = framing
        needsLayout = true
    }

    private func resizeEditedCollageTile(scale: CGFloat, location: CGPoint) -> Bool {
        guard let index = collageTrimIndex, let frames = collage?.frames(in: stage.bounds), frames.indices.contains(index) else { return false }
        let tile = frames[index]
        let point = stage.convert(location, from: nil)
        if tile.contains(point), tile.width > 0, tile.height > 0 {
            let anchor = CGPoint(x: (point.x - tile.midX) / tile.width, y: (point.y - tile.midY) / tile.height)
            onCollageFramingChange?(.zero, scale, anchor, tile.size)
        }
        return true
    }

    func updateCollageVolume(_ value: Float) {
        collageClipVolume.floatValue = value
        collageVolumeValue.stringValue = "\(Int((value * 100).rounded()))%"
        guard let item = collageTrimPlayer?.currentItem else { return }
        if value == 1 || collageEditAudioTracks.isEmpty {
            item.audioMix = nil
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = collageEditAudioTracks.map { track in
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.setVolume(value, at: .zero)
                return parameters
            }
            item.audioMix = mix
        }
    }

    func toggleCollageClipPlayback(from time: Double, to end: Double) {
        guard let player = collageTrimPlayer else { return }
        if player.rate != 0 {
            player.pause()
            updateCollagePlaybackButton(playing: false)
        } else {
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            updateCollagePlaybackButton(playing: true)
        }
    }

    func seekCollageTrim(to time: Double) {
        collageTrimPlayer?.pause()
        updateCollagePlaybackButton(playing: false)
        collageTrimPlayer?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func updateCollagePlaybackButton(playing: Bool) {
        collageClipPlay.configure(playing ? strings().storyCreationViewPauseClip : strings().storyCreationViewPlayClip, symbol: playing ? "pause.fill" : "play.fill", size: 11)
    }

    private func resetCollagePlayback() {
        if let observer = collagePlaybackTimeObserver {
            collageTrimPlayer?.removeTimeObserver(observer)
            collagePlaybackTimeObserver = nil
        }
        if let observer = collagePlaybackEndObserver {
            NotificationCenter.default.removeObserver(observer)
            collagePlaybackEndObserver = nil
        }
        collageTrimPlayer?.pause()
        collageTrimPlayer = nil
        collageEditAudioTracks = []
        updateCollagePlaybackButton(playing: false)
    }

    private func updateCollageIcon(_ collage: StoryPhotoCollage?) {
        let grid = collage ?? StoryPhotoCollage(rows: StoryPhotoCollage.defaultRows)
        collageButton.image = grid.icon(scale: backingScaleFactor, selected: collage != nil)
    }

    func setNoteCameraLayer(_ layer: AVCaptureVideoPreviewLayer?) {
        noteCameraLayer?.removeFromSuperlayer()
        noteCameraLayer = layer
        notePreview.isHidden = layer == nil
        if let layer {
            notePreview.layer?.addSublayer(layer)
        }
        needsLayout = true
    }

    func showInsetSelection(_ placement: StoryCreationVideoNote.Placement?, constrained: Bool = true, showsHandles: Bool = false) {
        let selection = placement.map { InsetSelection(placement: $0, constrained: constrained, showsHandles: showsHandles) }
        guard insetSelection != selection else { return }
        insetSelection = selection
        noteHandle.isHidden = selection == nil
        needsLayout = true
    }

    func isInsetResizeHandle(at point: CGPoint) -> Bool {
        insetResizeHandle(at: CGPoint(x: point.x * stage.bounds.width, y: point.y * stage.bounds.height))
    }

    private func insetResizeHandle(at point: CGPoint) -> Bool {
        guard let selection = insetSelection, selection.showsHandles else { return false }
        return selection.handles(in: selection.frame(in: stage.bounds.size)).contains {
            hypot($0.x - point.x, $0.y - point.y) <= 11
        }
    }

    private func layoutInsetSelection() {
        guard let selection = insetSelection else { return }
        noteHandle.frame = stage.bounds
        insetSelectionRing.frame = noteHandle.bounds
        insetSelectionHandles.frame = noteHandle.bounds
        let frame = selection.frame(in: stage.bounds.size)
        insetSelectionRing.path = CGPath(ellipseIn: frame, transform: nil)
        let dash = NSNumber(value: Double(frame.width * .pi / 40))
        insetSelectionRing.lineDashPattern = selection.showsHandles ? [dash, dash] : nil
        let path = CGMutablePath()
        if selection.showsHandles {
            for point in selection.handles(in: frame) {
                path.addEllipse(in: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
            }
        }
        insetSelectionHandles.path = path
    }

    func selectNoteTimeline(_ selected: Bool, animated: Bool = false) {
        guard noteTimelineSelected != selected else { return }
        noteTimelineSelected = selected
        animateTimelineSelection = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        needsLayout = true
    }

    func updateRecordingPresentation(_ state: StoryCaptureShutterState) {
        let recording = state == .holding || state == .handsFree
        if cameraRecording != recording {
            cameraRecording = recording
            needsLayout = true
        }
        shutter.updateAppearance(state)
        recordingHUD.update(recording: recording, holding: state == .holding)
        if recording {
            cameraHint.isHidden = true
        }
    }

    func setCameraMessage(_ message: String) {
        unavailable.stringValue = message
    }

    func beginCameraSwitch() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        cameraLayer?.opacity = 0
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = 2 * CGFloat.pi
        rotation.duration = 0.3
        rotation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        flip.layer?.add(rotation, forKey: "storyCameraSwitch")
    }

    func setCameraReady() {
        guard let cameraLayer else { return }
        cameraLayer.opacity = 1
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.25
            cameraLayer.add(fade, forKey: "storyCameraReveal")
        }
    }

    func setAnimatedPhotoFrame(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animatedPhotoLayer.contents = image
        CATransaction.commit()
    }

    func setPreview(_ image: CGImage?, animated: Bool) {
        preview.image = image
        if animated {
            animatePreviewHandoff()
        }
    }

    func editorHandoffFrame() -> StoryPreviewHandoffFrame? {
        guard let image = preview.image else { return nil }
        let rect = Self.editorPreviewFrame(in: bounds.size)
        return StoryPreviewHandoffFrame(rect: rect, image: image, radius: Self.previewCornerRadius)
    }

    func cameraHandoffFrame(image: CGImage) -> StoryPreviewHandoffFrame {
        let rect = Self.cameraPreviewFrame(in: bounds.size)
        return StoryPreviewHandoffFrame(rect: rect, image: image, radius: Self.previewCornerRadius)
    }

    @discardableResult
    func animatePreviewHandoff(from start: StoryPreviewHandoffFrame, to end: StoryPreviewHandoffFrame, completion: @escaping () -> Void) -> Bool {
        guard previewHandoff == nil, window != nil, bounds.intersects(start.rect), bounds.intersects(end.rect),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        let transition = StoryPreviewHandoffView(frame: bounds)
        transition.autoresizingMask = [.width, .height]
        previewHandoff = transition
        addSubview(transition)
        transition.animate(from: start, to: end) { [weak self, weak transition] in
            transition?.removeFromSuperview()
            self?.previewHandoff = nil
            completion()
        }
        return true
    }

    func animatePreviewHandoff() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let image = preview.image,
              let blurred = StoryCreationRendering.blurredPreview(image), let previewLayer = preview.layer else { return }
        previewVeil?.removeFromSuperlayer()
        let veil = CALayer()
        previewVeil = veil
        veil.contents = blurred
        veil.contentsGravity = .resizeAspectFill
        veil.frame = preview.bounds
        veil.opacity = 0
        previewLayer.insertSublayer(veil, below: vignette)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.26
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak veil] in
            veil?.removeFromSuperlayer()
            if self?.previewVeil === veil {
                self?.previewVeil = nil
            }
        }
        veil.add(fade, forKey: "storyEditorReveal")
        CATransaction.commit()
    }

    static func cameraPreviewFrame(in size: CGSize) -> CGRect {
        previewFrame(in: size, footer: cameraFooterHeight)
    }

    static func editorPreviewFrame(in size: CGSize) -> CGRect {
        previewFrame(in: size, footer: 62)
    }

    private static func previewFrame(in size: CGSize, footer: CGFloat) -> CGRect {
        let inset = Self.previewInset
        let height = max(1, min(size.height - footer - inset, (size.width - 2 * inset) / StoryCreationRendering.aspectRatio))
        let width = height * StoryCreationRendering.aspectRatio
        return CGRect(x: (size.width - width) / 2, y: inset, width: width, height: height)
    }

    override func layout() {
        super.layout()
        editorOverlay?.frame = bounds
        let scene = editing ? Self.editorPreviewFrame(in: bounds.size) : Self.cameraPreviewFrame(in: bounds.size)
        let width = scene.width
        stage.frame = scene
        blurGuide.frame = scene
        preview.frame = stage.bounds
        if let swap = dualSwap, swap.surface.bounds.size != preview.bounds.size {
            finishDualCameraSwap(revealInset: false)
        }
        collageOverlay.frame = stage.bounds
        let noteFrame = notePlacement.frame(in: scene.size)
        notePreview.frame = noteFrame
        let tiles = collage?.frames(in: stage.bounds) ?? []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = stage.bounds
        ambient.frame = stage.bounds
        vignette.frame = preview.bounds
        playerLayer.frame = preview.bounds
        animatedPhotoLayer.frame = preview.bounds
        previewVeil?.frame = preview.bounds
        notePreview.layer?.cornerRadius = noteFrame.width / 2
        layoutInsetSelection()
        noteCameraLayer?.frame = notePreview.bounds
        layoutDualPreview()
        for (index, pair) in zip(collageLayers, tiles).enumerated() where index != collageDragIndex {
            pair.0.frame = pair.1
        }
        for (index, layer) in collageLayers.enumerated() {
            let display = layer.framing.imageFrame(size: layer.mediaSize, in: layer.bounds, topDown: true)
            layer.poster.frame = display
            collagePlaybackLayers[index]?.frame = display
        }
        collageDividers.frame = stage.bounds
        collageDividers.path = collage?.dividers(in: stage.bounds)
        collageSelection.frame = stage.bounds
        let selectedTile = collageTrimIndex ?? collageDragTarget ?? collageCount
        if let collage, tiles.indices.contains(selectedTile) {
            collageSelection.path = collage.selectionOutline(for: tiles[selectedTile], in: stage.bounds,
                                                            cornerRadius: stage.layer?.cornerRadius ?? 0, lineWidth: collageSelection.lineWidth)
        } else {
            collageSelection.path = nil
        }
        if let cameraLayer {
            let frame = tiles.indices.contains(collageCount) ? preview.convert(tiles[collageCount], from: stage) : preview.bounds
            cameraLayer.position = CGPoint(x: frame.midX, y: frame.midY)
            cameraLayer.bounds = CGRect(origin: .zero, size: frame.size)
        }
        CATransaction.commit()

        let top = scene.minY + 12
        let bottom = scene.maxY
        let editorFooterY = bottom + 11
        let editorFooterHeight = Self.editorFooterHeight
        let icon: CGFloat = 36
        let controlInset: CGFloat = 12
        let cameraIcon = min(icon, max(20, (scene.width - 2 * controlInset - 16) / 5))
        let closeSize = editing ? editorFooterHeight : cameraIcon
        closeButton.frame = CGRect(x: editing ? scene.minX : scene.maxX - controlInset - closeSize, y: editing ? editorFooterY : top, width: closeSize, height: closeSize)
        save.frame = CGRect(x: scene.maxX - controlInset - icon, y: top, width: icon, height: icon)
        mute.frame = save.frame.offsetBy(dx: -icon - 4, dy: 0)
        play.frame = (mute.isHidden ? save : mute).frame.offsetBy(dx: -icon - 4, dy: 0)
        var cameraButtonX = closeButton.frame.minX
        for button in [dual, collageButton] where !button.isHidden {
            cameraButtonX -= cameraIcon + 4
            button.frame = CGRect(x: cameraButtonX, y: top, width: cameraIcon, height: cameraIcon)
        }
        if editorCollage != nil {
            collageButton.frame = CGRect(x: scene.minX + controlInset, y: top, width: icon, height: icon)
        }
        drafts.frame = CGRect(x: scene.minX + controlInset, y: top, width: cameraIcon, height: cameraIcon)
        crop.frame = CGRect(x: scene.minX + controlInset, y: top, width: icon, height: icon)
        batchPosition.frame = CGRect(x: scene.midX - 34, y: top + 4, width: 68, height: 14)
        batchNavigation.frame = CGRect(x: scene.midX - 49, y: top + 20, width: 98, height: 22)

        let footerWidth = min(bounds.width - 20, max(scene.width, 320))
        let footerLeft = (bounds.width - footerWidth) / 2
        let footerRight = footerLeft + footerWidth
        gallery.frame = CGRect(x: footerLeft + 4, y: bottom + 10, width: icon, height: icon)
        flip.frame = CGRect(x: footerRight - 4 - icon, y: bottom + 10, width: icon, height: icon)
        let segmentWidth = min(166, max(1, footerWidth - 2 * (icon + 8)))
        cameraMode.frame = CGRect(x: scene.midX - segmentWidth / 2, y: bottom + 8, width: segmentWidth, height: FilledGlassSegmentView.height)
        cameraHint.frame = CGRect(x: scene.minX, y: bottom + 55, width: width, height: 15)
        shutter.frame = CGRect(x: scene.midX - 34, y: bottom - 82, width: 68, height: 68)
        recordingHUD.frame = bounds
        recordingHUD.layout(in: scene, shutter: shutter.frame)
        if cameraRecording {
            flip.frame = CGRect(x: scene.maxX - 8 - icon, y: shutter.frame.midY - icon / 2, width: icon, height: icon)
        }
        collageContinue.frame = CGRect(x: scene.midX - 32, y: bottom - 80, width: 64, height: 64)
        collageTrimCancel.frame = gallery.frame
        collageTrimDone.frame = flip.frame
        collageTimeline.frame = CGRect(x: collageTrimCancel.frame.maxX + 8, y: bottom + 4,
            width: max(1, collageTrimDone.frame.minX - collageTrimCancel.frame.maxX - 16), height: VideoScrubberView.height)
        collageClipPlay.frame = CGRect(x: collageTimeline.frame.minX, y: bottom + 53, width: 22, height: 18)
        collageVolumeValue.frame = CGRect(x: collageTimeline.frame.maxX - 34, y: bottom + 54, width: 34, height: 16)
        collageClipVolume.frame = CGRect(x: collageClipPlay.frame.maxX + 6, y: bottom + 53,
            width: max(1, collageVolumeValue.frame.minX - collageClipPlay.frame.maxX - 12), height: 18)
        camera.frame = CGRect(x: scene.midX - 22, y: scene.midY - 24, width: 44, height: 44)
        unavailable.frame = CGRect(x: scene.minX + 8, y: camera.frame.maxY + 9, width: width - 16, height: 20)
        progress.frame = CGRect(x: scene.midX - 14, y: scene.midY - 14, width: 28, height: 28)
        enhanceGlass.frame = CGRect(x: scene.midX - 54, y: scene.minY + 66, width: 108, height: 30)
        enhanceValue.frame = CGRect(x: 0, y: 7, width: 108, height: 16)

        let bottomInset: CGFloat = 12
        let noteSpace: CGFloat = videoNote.isHidden ? 0 : 41
        let rowWidth = width - 2 * bottomInset
        let captionWidth = max(1, rowWidth - noteSpace - 52)
        let (captionSize, captionTextHeight) = inputTextViewSize(caption, width: captionWidth)
        let captionHeight = captionSize.height + 10
        let captionRow = CGRect(x: scene.minX + bottomInset, y: bottom - 14 - captionHeight, width: rowWidth, height: captionHeight)
        captionGlass.frame = CGRect(x: captionRow.minX, y: captionRow.minY, width: rowWidth - noteSpace, height: captionHeight)
        timer.frame = CGRect(x: captionGlass.bounds.width - 35, y: captionHeight - 36, width: 34, height: 35)
        caption.frame = CGRect(origin: CGPoint(x: 13, y: 5), size: captionSize)
        caption.updateLayout(size: captionSize, textHeight: captionTextHeight, transition: .immediate)
        if window?.firstResponder === caption.inputView, captionTextHeight > captionSize.height {
            caption.scrollToCursor()
        }
        onCaptionLayout?()
        videoNote.frame = CGRect(x: captionRow.maxX - 36, y: captionRow.maxY - 36.5, width: 36, height: 36)
        let timelineHeight = VideoScrubberView.height
        let compactHeight: CGFloat = 28
        let hasNoteTrack = !timeline.isHidden && !noteTimeline.isHidden
        let noteSelected = hasNoteTrack && noteTimelineSelected
        let trackTransition: ContainedViewLayoutTransition = animateTimelineSelection && hasNoteTrack
            ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
        animateTimelineSelection = false
        timeline.isCollapsedTrack = noteSelected
        noteTimeline.isCollapsedTrack = !noteSelected
        timeline.layer?.zPosition = hasNoteTrack && !noteSelected ? 1 : 0
        noteTimeline.layer?.zPosition = noteSelected ? 1 : 0
        let baseHeight = noteSelected ? compactHeight : timelineHeight
        let mainTrackFrame = CGRect(x: captionRow.minX, y: captionRow.minY - baseHeight - 3,
                                    width: captionRow.width, height: baseHeight)
        let noteHeight = noteSelected ? timelineHeight : compactHeight
        var noteTrackFrame = CGRect(x: captionRow.minX, y: mainTrackFrame.minY - noteHeight + 2,
                                    width: captionRow.width, height: noteHeight)
        if !noteSelected, let range = videoNoteTimelineRange, timeline.duration > 0 {
            let start = min(1, max(0, range.lowerBound / timeline.duration))
            let end = min(1, max(start, range.upperBound / timeline.duration))
            let handles = 2 * VideoScrubberView.handleWidth
            let travel = max(0, noteTrackFrame.width - handles)
            noteTrackFrame.origin.x += travel * start
            noteTrackFrame.size.width = min(noteTrackFrame.width, travel * (end - start) + handles)
        }
        let tracksFrame = hasNoteTrack ? mainTrackFrame.union(noteTrackFrame) : mainTrackFrame
        trackTransition.updateFrame(view: videoTimelines, frame: tracksFrame)
        trackTransition.updateFrame(view: timeline, frame: mainTrackFrame.offsetBy(dx: -tracksFrame.minX, dy: -tracksFrame.minY))
        trackTransition.updateFrame(view: noteTimeline, frame: noteTrackFrame.offsetBy(dx: -tracksFrame.minX, dy: -tracksFrame.minY))
        timeline.adjoiningTrackFrame = hasNoteTrack && !noteSelected ? timeline.convert(noteTimeline.bounds, from: noteTimeline) : nil
        noteTimeline.adjoiningTrackFrame = noteSelected ? noteTimeline.convert(timeline.bounds, from: timeline) : nil
        if trackTransition.isAnimated {
            timeline.updateTrackLayout(transition: trackTransition)
            noteTimeline.updateTrackLayout(transition: trackTransition)
        }
        let audioAnchor = hasNoteTrack ? noteTrackFrame.minY : (!timeline.isHidden ? mainTrackFrame.minY : captionRow.minY)
        audioTimeline.frame = CGRect(x: captionRow.minX, y: audioAnchor - timelineHeight + 2, width: captionRow.width, height: timelineHeight)

        let panelHeight: CGFloat = colorPanel.curveEditor.isHidden ? 184 : 137
        colorPanel.frame = CGRect(x: scene.minX, y: bottom + 53 - panelHeight, width: scene.width, height: panelHeight)
        colorPanel.curveEditor.frame = CGRect(x: scene.minX, y: top, width: scene.width, height: max(1, colorPanel.frame.minY - top))
        let nextWidth: CGFloat = 76
        next.frame = CGRect(x: footerRight - nextWidth - 3, y: editorFooterY, width: nextWidth, height: editorFooterHeight)
        let toolsX = closeButton.frame.maxX + 6
        let toolsWidth = max(1, next.frame.minX - toolsX - 7)
        toolsGlass.frame = CGRect(x: toolsX, y: editorFooterY, width: toolsWidth, height: editorFooterHeight)
        audioCancel.frame = closeButton.frame
        audioDone.frame = CGRect(x: footerRight - editorFooterHeight - 3, y: editorFooterY, width: editorFooterHeight, height: editorFooterHeight)
        let audioX = audioCancel.frame.maxX + 12
        let audioWidth = max(1, audioDone.frame.minX - audioX - 12)
        audioTitle.frame = CGRect(x: audioX, y: bottom + 8, width: audioWidth, height: 16)
        audioVolume.frame = CGRect(x: audioX, y: bottom + 26, width: audioWidth, height: 19)
        toolsScroll.frame = NSMakeRect(4, 0, max(0, toolsGlass.bounds.width - 8), toolsGlass.bounds.height)
        let tools = editorTools
        let visibleWidth = toolsScroll.contentSize.width
        let toolWidth = max(editorFooterHeight, visibleWidth / CGFloat(tools.count))
        toolsDocument.frame = CGRect(x: 0, y: 0, width: toolWidth * CGFloat(tools.count), height: toolsScroll.contentSize.height)
        for (index, tool) in tools.enumerated() {
            tool.frame = CGRect(x: CGFloat(index) * toolWidth, y: 0, width: toolWidth, height: editorFooterHeight)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard editorOverlay == nil, !isPreviewTransitioning else { return [] }
        return draggedURLs(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard editorOverlay == nil, !isPreviewTransitioning else { return false }
        let urls = draggedURLs(sender)
        guard !urls.isEmpty else { return false }
        onImport?(urls)
        return true
    }

    private func draggedURLs(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return urls?.compactMap { $0 as? URL } ?? []
    }

    private func updateCameraDismissal(_ progress: CGFloat) {
        cameraDismissProgress = progress
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return }
        layer.removeAnimation(forKey: "storyCameraDismissal")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(translationX: -bounds.width * progress, y: 0))
        layer.opacity = Float(1 - 0.35 * progress)
        CATransaction.commit()
    }

    private func settleCameraDismissal(complete: Bool) {
        cameraDismissal = false
        completingCameraDismissal = complete
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else {
            cameraDismissProgress = 0
            completingCameraDismissal = false
            if complete { onDismissCamera?() }
            return
        }

        let fromOffset = layer.presentation()?.value(forKeyPath: "transform.translation.x") ?? -bounds.width * cameraDismissProgress
        let fromOpacity = layer.presentation()?.opacity ?? layer.opacity
        let target: CGFloat = complete ? 1 : 0
        let translate = CABasicAnimation(keyPath: "transform.translation.x")
        translate.fromValue = fromOffset
        translate.toValue = -bounds.width * target
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = complete ? 0 : 1
        let group = CAAnimationGroup()
        group.duration = complete ? 0.22 : 0.36
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        translate.duration = group.duration
        fade.duration = group.duration
        group.animations = [translate, fade]
        updateCameraDismissal(target)
        if complete {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, complete else { return }
            self.completingCameraDismissal = false
            if self.canDismissCamera?() == true {
                self.onDismissCamera?()
            } else {
                self.settleCameraDismissal(complete: false)
            }
        }
        layer.add(group, forKey: "storyCameraDismissal")
        CATransaction.commit()
    }

    private func setEditorDismissOffset(_ offset: CGFloat, opacity: Float = 1) {
        editorDismissOffset = offset
        guard let layer else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(translationX: 0, y: reduceMotion ? 0 : offset))
        layer.opacity = reduceMotion ? 1 : opacity
        CATransaction.commit()
    }

    private func updateEditorDismissal(_ mode: StoryEditorDismissal) {
        setEditorDismissOffset(mode.offset(swipeDelta.y, height: bounds.height))
        guard mode.requestsDraftConfirmation(translation: swipeDelta.y), editorDismissalMode?() == .confirmDraft else { return }
        settleEditorDismissal(complete: false, mode: mode)
        onDismissEditor?()
    }

    private func settleEditorDismissal(complete: Bool, mode: StoryEditorDismissal) {
        editorDismissal = nil
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.setEditorDismissOffset(0)
            self.settlingEditorDismissal = false
            if complete, self.editorDismissalMode?() != nil {
                self.onDismissEditor?()
            }
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer, editorDismissOffset != 0 else {
            finish()
            return
        }
        settlingEditorDismissal = true
        let leaves = complete && mode == .dismiss
        let target: CGFloat = leaves ? (editorDismissOffset < 0 ? -bounds.height : bounds.height) : 0
        let transition: CABasicAnimation
        if leaves {
            transition = CABasicAnimation(keyPath: "transform.translation.y")
            transition.duration = 0.23
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            let spring = CASpringAnimation(keyPath: "transform.translation.y")
            spring.stiffness = 280
            spring.damping = 24
            spring.duration = 0.4
            transition = spring
        }
        transition.fromValue = editorDismissOffset
        transition.toValue = target
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.opacity
        fade.toValue = leaves ? 0 : 1
        fade.duration = transition.duration
        setEditorDismissOffset(target, opacity: leaves ? 0 : 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock(finish)
        layer.add(transition, forKey: "storyEditorDismissal")
        layer.add(fade, forKey: "storyEditorDismissalFade")
        CATransaction.commit()
    }

    override func scrollWheel(with event: NSEvent) {
        guard editorOverlay == nil, !isPreviewTransitioning, event.momentumPhase.isEmpty, !completingCameraDismissal, !settlingEditorDismissal, framingGestures.isEmpty else { return }
        if resizeEditedCollageTile(scale: exp(event.scrollingDeltaY * 0.006), location: event.locationInWindow) {
            return
        }
        if event.phase == .ended || event.phase == .cancelled {
            if let mode = editorDismissal {
                let velocity = swipeSampleTime.map { event.timestamp - $0 < 0.08 ? swipeVelocity : 0 } ?? 0
                let complete = mode.completes(translation: swipeDelta.y, velocity: velocity, height: bounds.height,
                    cancelled: event.phase == .cancelled || editorDismissalMode?() == nil)
                settleEditorDismissal(complete: complete, mode: mode)
            }
            if cameraDismissal {
                let complete = StoryCameraDismissal.completes(progress: cameraDismissProgress, cancelled: event.phase == .cancelled)
                settleCameraDismissal(complete: complete && canDismissCamera?() == true)
            }
            if enhancing {
                onEndEnhance?()
            }
            enhancing = false
            return
        }
        if event.phase == .began {
            if cameraDismissal {
                settleCameraDismissal(complete: false)
            }
            if let mode = editorDismissal {
                settleEditorDismissal(complete: false, mode: mode)
                return
            }
            swipeDelta = .zero
            swipeSampleTime = nil
            swipeVelocity = 0
            swipeHandled = false
            enhancing = false
        }
        if event.phase.isEmpty {
            return
        }
        swipeDelta.x += event.scrollingDeltaX
        swipeDelta.y += event.scrollingDeltaY
        if let previous = swipeSampleTime, event.timestamp > previous {
            swipeVelocity = event.scrollingDeltaY / max(0.008, event.timestamp - previous)
        }
        swipeSampleTime = event.timestamp
        if let mode = editorDismissal {
            updateEditorDismissal(mode)
        } else if !swipeHandled, editing, stage.frame.contains(convert(event.locationInWindow, from: nil)),
                  StoryEditorDismissal.begins(with: swipeDelta), let mode = editorDismissalMode?() {
            swipeHandled = true
            editorDismissal = mode
            updateEditorDismissal(mode)
        } else if cameraDismissal {
            updateCameraDismissal(StoryCameraDismissal.progress(translation: swipeDelta.x, width: bounds.width))
        } else if !swipeHandled, !editing, StoryCameraDismissal.begins(with: swipeDelta), canDismissCamera?() == true {
            swipeHandled = true
            cameraDismissal = true
            updateCameraDismissal(StoryCameraDismissal.progress(translation: swipeDelta.x, width: bounds.width))
        } else if enhancing {
            _ = onHorizontalScroll?(event.scrollingDeltaX)
        } else if !swipeHandled, editing, max(abs(swipeDelta.x), abs(swipeDelta.y)) > 10 {
            swipeHandled = true
            if stage.frame.contains(convert(event.locationInWindow, from: nil)),
               abs(swipeDelta.x) > abs(swipeDelta.y), onHorizontalScroll?(swipeDelta.x) == true {
                enhancing = true
            }
        }
    }

    override func magnify(with event: NSEvent) {
        guard !editing, stage.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        if !resizeEditedCollageTile(scale: 1 + event.magnification, location: event.locationInWindow) {
            onCameraMagnify?(event.magnification)
        }
    }

    @objc private func dragMedia(_ gesture: NSPanGestureRecognizer) {
        let delta = gesture.translation(in: stage)
        let position = gesture.location(in: stage)
        let origin = CGPoint(x: position.x - delta.x, y: position.y - delta.y)
        if gesture.state == .began {
            draggingInsetHandle = insetResizeHandle(at: origin)
        }
        if draggingInsetHandle {
            updateFraming(gesture, origin: origin) {
                guard let selection = insetSelection else { return }
                let frame = selection.frame(in: stage.bounds.size)
                let from = CGPoint(x: origin.x - frame.midX, y: origin.y - frame.midY)
                let to = CGPoint(x: position.x - frame.midX, y: position.y - frame.midY)
                let before = max(10, hypot(from.x, from.y))
                let after = max(10, hypot(to.x, to.y))
                let angle = (atan2(to.y, to.x) - atan2(from.y, from.x)).remainder(dividingBy: 2 * .pi)
                onInsetHandleDragged?(after / before, angle)
            }
        } else {
            updateFraming(gesture, delta: CGPoint(x: delta.x / max(1, stage.bounds.width), y: -delta.y / max(1, stage.bounds.height)), scale: 1, origin: origin)
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            draggingInsetHandle = false
        }
        gesture.setTranslation(.zero, in: stage)
    }

    @objc private func magnifyMedia(_ gesture: NSMagnificationGestureRecognizer) {
        updateFraming(gesture, delta: .zero, scale: 1 + gesture.magnification)
        gesture.magnification = 0
    }

    @objc private func rotateMedia(_ gesture: NSRotationGestureRecognizer) {
        updateFraming(gesture) {
            onFramingRotated?(gesture.rotation)
        }
        gesture.rotation = 0
    }

    private func updateFraming(_ gesture: NSGestureRecognizer, delta: CGPoint, scale: CGFloat, origin: CGPoint? = nil) {
        updateFraming(gesture, origin: origin) {
            let point = gesture.location(in: stage)
            let anchor = CGPoint(x: point.x / max(1, stage.bounds.width), y: 1 - point.y / max(1, stage.bounds.height))
            onFramingChanged?(delta, scale, anchor)
        }
    }

    private func updateFraming(_ gesture: NSGestureRecognizer, origin: CGPoint? = nil, change: () -> Void) {
        switch gesture.state {
        case .began:
            if framingGestures.isEmpty {
                let point = origin ?? gesture.location(in: stage)
                let anchor = CGPoint(x: point.x / max(1, stage.bounds.width), y: point.y / max(1, stage.bounds.height))
                guard onFramingBegan?(anchor) == true else { return }
                framingCancelled = false
            }
            framingGestures.insert(gesture)
            change()
        case .changed:
            if framingGestures.contains(gesture) {
                change()
            }
        case .ended, .cancelled, .failed:
            guard framingGestures.remove(gesture) != nil else { return }
            if gesture.state == .ended {
                change()
            } else {
                framingCancelled = true
            }
            if framingGestures.isEmpty {
                onFramingEnded?(!framingCancelled)
            }
        default:
            break
        }
    }
}

extension StoryPhotoCollage {
    func icon(scale: CGFloat, color: NSColor = .white, compact: Bool = false, selected: Bool = false) -> NSImage? {
        let side: CGFloat = compact ? 18 : 36
        let size = CGSize(width: side, height: side)
        let bounds = CGRect(origin: .zero, size: size)
        let glyphScale: CGFloat = compact ? 8.0 / 9.0 : 1
        let iconBounds = bounds.insetBy(dx: (side - 14 * glyphScale) / 2, dy: (side - 18 * glyphScale) / 2)
        let radius = 3 * glyphScale
        guard let glyph = generateImage(size, scale: scale, rotatedContext: { _, context in
            context.clear(bounds)
            context.setLineWidth(2 - 1 / scale)
            context.setStrokeColor(color.cgColor)
            context.addPath(CGPath(roundedRect: iconBounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
            context.addPath(dividers(in: iconBounds))
            context.strokePath()
        }) else { return nil }
        let artwork: CGImage
        if selected, let cutout = generateImage(size, contextGenerator: { _, context in
            context.clear(bounds)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: bounds)
            context.setBlendMode(.clear)
            context.clip(to: bounds.offsetBy(dx: 0, dy: -1), mask: glyph)
            context.fill(bounds)
        }, scale: scale) {
            artwork = cutout
        } else {
            artwork = glyph
        }
        let image = NSImage(cgImage: artwork, size: size)
        image.isTemplate = !compact
        return image
    }
}
