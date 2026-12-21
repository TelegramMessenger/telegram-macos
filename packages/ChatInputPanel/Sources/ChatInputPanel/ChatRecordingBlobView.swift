import Cocoa
import LoomAppKit; import FoundationUtils
import SceneEffects
import LoomCore

public final class ChatRecordingBlobView: View {
    var isFlat: Bool {
        get { shapesLayer?.isFlat ?? false }
        set { shapesLayer?.isFlat = newValue }
    }

    var isDarkAppearance = false {
        didSet { shapesLayer?.isDarkAppearance = isDarkAppearance }
    }

    public var centreDiameter: CGFloat { self.bounds.width * CGFloat(ChatRecordingBlobAppearance.centreScale) }

    private let shapesLayer: LiquidGlassShapesLayer?
    private var outerBlob = ChatRecordingBlobMotion(), middleBlob = ChatRecordingBlobMotion()
    private var presence = ChatRecordingBlobAppearance.restingPresence
    private var startPresence = ChatRecordingBlobAppearance.restingPresence
    private var elapsed: CGFloat = 0
    private var audioLevel: CGFloat = 0.0
    private var presentationAudioLevel: CGFloat = 0.0
    private var isRecording = false

    public required init(frame frameRect: NSRect) {
        self.shapesLayer = LiquidGlassShapesLayer.isAvailable ? LiquidGlassShapesLayer(colors: (.white, .white)) : nil
        super.init(frame: frameRect)

        self.isEventLess = true
        self.layer?.masksToBounds = false
        self.shapesLayer?.source = self
        self.shapesLayer?.releasesSurfacesWhenHidden = true
        if let shapesLayer = self.shapesLayer { self.layer?.addSublayer(shapesLayer) }
        self.updateShapesFrame()
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLevel(_ level: CGFloat) {
        let normalizedLevel = min(1.0, max(level / ChatRecordingBlobAppearance.maxLevel, 0.0))
        self.outerBlob.updateSpeedLevel(normalizedLevel)
        self.middleBlob.updateSpeedLevel(normalizedLevel)
        self.audioLevel = normalizedLevel
    }

    public func setColor(_ color: NSColor, animated: Bool) { self.shapesLayer?.updateColors((color, color), animated: animated) }

    func startAnimating() { setRecording(true) }
    public func stopAnimating() { setRecording(false) }

    private func setRecording(_ recording: Bool) {
        guard isRecording != recording else { return }
        isRecording = recording
        startPresence = presence
        elapsed = 0
        if recording || window != nil { shapesLayer?.isAnimating = true } else { settle() }
    }

    private func settle() {
        presence = ChatRecordingBlobAppearance.restingPresence
        startPresence = presence
        shapesLayer?.isAnimating = false
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && !isRecording { settle() }
        shapesLayer?.isInWindow = window != nil
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.updateShapesFrame()
    }

    public override func layout() {
        super.layout()
        self.updateShapesFrame()
    }

    private func updateShapesFrame() {
        let overflow = ChatRecordingBlobAppearance.overflow(side: self.bounds.width)
        let shapesFrame = self.bounds.insetBy(dx: -overflow, dy: -overflow)
        if self.shapesLayer?.frame != shapesFrame {
            self.shapesLayer?.frame = shapesFrame
            self.shapesLayer?.updateLayout()
        }
    }
}

extension ChatRecordingBlobView: LiquidGlassShapesSource {
    public func liquidGlassShapesAdvance(by deltaTime: CGFloat) {
        let smoothing = pow(ChatRecordingBlobAppearance.levelSmoothing, deltaTime * 60.0)
        self.presentationAudioLevel = self.presentationAudioLevel * smoothing + self.audioLevel * (1.0 - smoothing)
        self.outerBlob.advance(by: deltaTime)
        self.middleBlob.advance(by: deltaTime)
        let duration = isRecording ? ChatRecordingBlobAppearance.presenceInDuration : ChatRecordingBlobAppearance.presenceOutDuration
        let target = isRecording ? 1 : ChatRecordingBlobAppearance.restingPresence
        elapsed = min(duration, elapsed + deltaTime)
        presence = startPresence + (target - startPresence) * LoomGlassWaveModel.ease(elapsed / duration)
        if !isRecording && elapsed >= duration { shapesLayer?.isAnimating = false }
    }

    public func liquidGlassShapes(size: CGSize, isFlat: Bool) -> LiquidGlassShapeSet? {
        if self.bounds.width <= 0.0 { return nil }
        let parameters = ChatRecordingBlobAppearance.radialParameters(
            outer: isFlat ? nil : self.outerBlob,
            middle: isFlat ? nil : self.middleBlob,
            size: Float(self.bounds.width),
            level: self.presentationAudioLevel,
            presence: presence
        )
        return LiquidGlassShapeSet(parameters: parameters, center: SIMD2<Float>(Float(size.width * 0.5), Float(size.height * 0.5)))
    }

    public func liquidGlassAppearance(mode: LiquidGlassRenderMode, isDarkAppearance: Bool) -> LiquidGlassShapesAppearance {
        return ChatRecordingBlobAppearance.appearance(mode: mode, isDarkAppearance: isDarkAppearance)
    }
}
