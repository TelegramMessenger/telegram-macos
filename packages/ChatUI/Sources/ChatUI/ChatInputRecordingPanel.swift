import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import InAppSettings
import Localization
import ColorPalette
import ChatHistoryModel
import AlertsUI
import InputDataUI
import MediaRecorderUI
import LoomCore
import LoomUI
import AVFoundation

protocol ChatVoiceFlightOverlay: NSView {
    var blobView: ChatRecordingBlobView { get }
}

extension ChatRecorderOverlayView: ChatVoiceFlightOverlay {}

final class ChatInputRecordingFlightOverlay: View, ChatVoiceFlightOverlay {
    let blobView: ChatRecordingBlobView
    private let glyph = CALayer()

    init(frame frameRect: NSRect, blob: ChatRecordingBlobView, glyph image: CGImage?) {
        self.blobView = blob
        super.init(frame: frameRect)
        isEventLess = true
        backgroundColor = .clear
        layer?.masksToBounds = false
        blob.removeFromSuperview()
        addSubview(blob)
        blob.setFrameOrigin(NSMakePoint(floorToScreenPixels(System.backingScale, (frameRect.width - blob.frame.width) / 2), floorToScreenPixels(System.backingScale, (frameRect.height - blob.frame.height) / 2)))
        if let image {
            let size = image.backingSize
            glyph.contents = image
            glyph.frame = NSMakeRect(floorToScreenPixels(System.backingScale, (frameRect.width - size.width) / 2), floorToScreenPixels(System.backingScale, (frameRect.height - size.height) / 2), size.width, size.height)
            layer?.addSublayer(glyph)
        }
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class ChatInputRecordingHostedView: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatInputRecordingBlobHost: NSView {
    let blob: ChatRecordingBlobView

    init(blob: ChatRecordingBlobView) {
        self.blob = blob
        super.init(frame: blob.bounds)
        wantsLayer = true
        layer?.zPosition = -1
        layer?.masksToBounds = false
        addSubview(blob)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        guard blob.superview === self else { return }
        if blob.frame.size != bounds.size {
            blob.setFrameSize(bounds.size)
        }
        blob.setFrameOrigin(.zero)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
}

enum ChatRecorderLockAnimations {
    static let idleData: Data? = Bundle.main.path(forResource: "LockWait", ofType: "json").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
    static let lockData: Data? = Bundle.main.path(forResource: "Lock", ofType: "json").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }

    static func colors(_ theme: PresentationTheme) -> [LottieColor] {
        [LottieColor(keyPath: "", color: theme.colors.text)]
    }

    static func idle(size: NSSize, colors: [LottieColor]) -> LottieAnimation? {
        guard let data = idleData else { return nil }
        return LottieAnimation(compressed: data, key: .init(key: .bundle("LockWait"), size: size), cachePurpose: .none, playPolicy: .loop, maximumFps: 60, colors: colors, runOnQueue: .mainQueue())
    }

    static func locking(_ lockness: CGFloat, size: NSSize, colors: [LottieColor]) -> LottieAnimation? {
        guard let data = lockData else { return nil }
        let totalFrames: Int32 = 30
        let targetFrame = max(1, min(Int32(lockness * CGFloat(totalFrames)), totalFrames - 1))
        return LottieAnimation(compressed: data, key: .init(key: .bundle("Lock_\(targetFrame)"), size: size), cachePurpose: .none, playPolicy: .loopAt(firstStart: targetFrame, range: targetFrame...targetFrame), maximumFps: 60, colors: colors, runOnQueue: .mainQueue())
    }

    static func animationY(height: CGFloat, glassWidth: CGFloat, size: NSSize, lockness: CGFloat) -> CGFloat {
        (min(height, glassWidth) - size.height) / 2 + 5 * (1.0 - lockness)
    }
}

enum ChatInputRecordingSpring {
    static func bounce(from: Double, to: Double, duration: Double, samples: Int = 40) -> (values: [Value], times: [Value]) {
        let steps = (0 ... samples).map { Double($0) / Double(samples) }
        let values: [Value] = steps.map { step in
            .double(to + (from - to) * ChatInputLoomSpring.displacement(mass: 5, stiffness: 900, damping: 88, at: step * duration))
        }
        return (values, steps.map { .double($0) })
    }
}

final class ChatInputRecordingPanel: NSObject {
    private struct Fade {
        var alpha: CGFloat = 0
        var duration: Double = 0
        var appear: Int = 0
        var appearFrom: CGFloat = 1

        mutating func set(_ value: CGFloat, animated: Bool) {
            duration = animated ? 0.2 : 0
            alpha = value
        }

        mutating func appearing() {
            alpha = 1
            duration = 0
            appear += 1
            appearFrom = 0
        }

        func record(_ fields: [String: Value]) -> [String: Value] {
            var result = fields
            result["o"] = .double(Double(alpha))
            result["od"] = .double(duration)
            result["k"] = .list([.double(Double(appearFrom)), .double(1)])
            result["kd"] = .double(0.2)
            result["kr"] = .int(appear)
            return result
        }
    }

    private struct TrimDrag {
        var range: Range<Double>
        var isEnd: Bool
        var width: CGFloat
    }

    enum PauseKind {
        case pause
        case recordMore
    }

    let screen: ChatInputPartScreen
    static let dismissFade: Double = 0.18
    private(set) var glassMotion: ChatInputDocumentMotion = .immediate
    var glassInset: NSEdgeInsets = NSEdgeInsetsZero
    var sendCenterInWindow: (() -> NSPoint?)?

    var view: NSView {
        screen.view
    }

    let chatInteraction: ChatInteraction
    let recorder: ChatRecordingState
    private let isVideoRecorder: Bool
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        chatInputResolvedTheme(chatTheme)
    }

    private let images: ChatLoomImageMap
    private let overlayImages = ChatLoomImageMap(prefix: "chatRecPanel")
    private var iconCache: [String: CGImage] = [:]
    private var peaksCache: (waveform: AudioWaveform, count: Int, values: Value)?
    private let clock = RecordingTimerClock()
    private let blob: ChatRecordingBlobView
    private let blobHost: ChatInputRecordingBlobHost
    private let lockIdle = LottiePlayerView()
    private let lockLocking = LottiePlayerView()
    private var overlayWindow: ChatRecorderOverlayWindow?
    private(set) var overlayScreen: ChatInputPartScreen?
    private let libraries: LoomLibraries
    private weak var attachedWindow: Window?

    private var state: ChatRecordingOverlayState
    private var size: NSSize = .zero
    private var startMouseLocation: NSPoint = .zero
    private var sendButtonCenter: NSPoint = .zero
    private var didLayoutOverlay = false
    private var didUpdateSendButtonCenter = false
    private var appliedFloatingVisibility: (ChatRecordingOverlayState, Bool, Bool, Bool)?
    private var lockness: CGFloat = 0
    private var overlayDragOffset: CGFloat = 0
    private var overlayDragOffsetX: CGFloat = 0
    private var transcribeProgress: CGFloat = 0
    private(set) var isTranscribing = false
    private var didPlayStartFeedback = false
    private var descMode: ChatInputRecordingDescription = .plain
    private var descHold = false
    private var descWidth: CGFloat = 0
    private var descLayout: TextViewLayout?
    private var descFade = 0
    private var columnAnchor: NSPoint?
    private(set) var isPaused = false
    private var isDismissing = false
    private var overlayHandedOff = false
    private var draggingPreview = false
    private var preview: ChatRecordingPreviewData?
    private(set) var previewPlayer: RecordingPreviewPlayer?
    private(set) var trimRange: Range<Double> = 0 ..< 0
    private var previewGeneration = UUID()
    private var isResuming = false
    private var blinks = 1
    private var morphGlassHidden = false

    private var deleteVisible = false
    private var deleteAppear = 0
    private var deleteAppearMotion = ChatInputDocumentMotion.immediate
    private var deleteLabel = L.voiceOver.commonDelete
    private var deleteTooltip = ""

    private(set) var trimDuration: Double = 0
    private var trimPosition: Double = 0
    private var trimPlaying = false
    private(set) var trimEnabled = true
    private var trimDrag: TrimDrag?
    private var videoPath: String?
    private var videoPlaceholder: CGImage?
    private var thumbnails: [CGImage] = []
    private var thumbnailsRequest: (path: String, count: Int, size: NSSize)?
    private var thumbnailsGeneration = UUID()

    private var pauseKind: PauseKind = .pause
    private var pauseEnabled = true
    private var onceSelected = false
    private var onceEnabled = true
    private var lockFade = Fade()
    private var pauseFade = Fade()
    private var onceFade = Fade()
    private var transcribeFade = Fade()
    private var transcribeHidden = true
    private var overlayHidden = false
    private var blobOpacity: CGFloat = 1
    private var blobOpacityDuration: Double = 0
    private var blobScale: (values: [Value], times: [Value], duration: Double) = ([.double(1), .double(1)], [.double(0), .double(1)], 0.4)
    private var blobAlpha: (values: [Value], duration: Double) = ([.double(1), .double(1)], 0.2)
    private var blobAnimation = 0
    private var blobFlat = false
    private var blobColor: NSColor?
    private var sendOpacity: CGFloat = 1
    private var linesOpacity: CGFloat = 0
    private var linesScale: CGFloat = 1
    private var glyphTransition: ContainedViewLayoutTransition = .immediate
    private var lastOverlay: Value = .null
    private var lastPanel: Value = .null
    private var lastProgress: Double = .nan
    private var lastTimer = ""

    private let disposable = MetaDisposable()
    private let micLevelDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable()
    private let resumeDisposable = MetaDisposable()
    private let submissionDisposable = MetaDisposable()
    private let thumbnailsDisposable = MetaDisposable()

    private static let recordingCentreDiameter: CGFloat = ChatInputRecordingFloatingLayout.overlaySize - 40
    private static let glyphSize = NSMakeSize(30, 30)

    private var parent: Window? {
        chatInteraction.interactionContext.window
    }

    var canTranscribe: Bool {
        !isVideoRecorder && chatInteraction.voiceTranscription != nil && ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: ChatVoiceTranscription.isLiveDictationSupported, isPaused: isPaused, isSecretChat: chatInteraction.presentation.peer?.isSecretChat ?? true)
    }

    init?(chatInteraction: ChatInteraction, recorder: ChatRecordingState) {
        let context = chatInteraction.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.chatInteraction = chatInteraction
        self.recorder = recorder
        self.isVideoRecorder = recorder is ChatRecordingVideoState
        self.state = recorder is ChatRecordingAudioState ? .voice : .video
        let side = ChatRecordingBlobAppearance.side(centreDiameter: Self.recordingCentreDiameter)
        let blob = ChatRecordingBlobView(frame: NSMakeRect(0, 0, side, side))
        self.blob = blob
        self.blobHost = ChatInputRecordingBlobHost(blob: blob)
        let images = ChatLoomImageMap(prefix: "chatRecPanel")
        self.images = images
        weak var owner: ChatInputRecordingPanel?
        let libraries = ChatInputRecordingLoomLibrary.make { owner }
        self.libraries = libraries
        guard let screen = ChatInputPartScreen(.bundled(id: ChatInputDocumentKinds.recordingPanelID, bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], libraries: libraries, images: images), screen.part != nil else { return nil }
        self.screen = screen
        super.init()
        owner = self
        screen.role = "recording"
        lockIdle.isEventLess = true
        lockLocking.isEventLess = true
        blobFlat = context.isLite(.blur)
        blob.isFlat = blobFlat
        blob.isDarkAppearance = theme.colors.isDark
        blob.setColor(theme.colors.accent, animated: false)
        blob.startAnimating()
        clock.onText = { [weak self] text in
            self?.pushTimer(text)
        }
        clock.update(duration: 0, running: false)
        startIdleLock()

        disposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdpromise.get() |> deliverOnMainQueue).start(next: { [weak self] status, hold in
            guard let self, !self.isDismissing, !self.recorder.isCancelled else {
                return
            }
            switch status {
            case let .recording(duration):
                if duration > 0, !self.isVideoRecorder {
                    if !self.didPlayStartFeedback, (self.recorder as? ChatRecordingAudioState)?.startsDictation != true {
                        self.didPlayStartFeedback = true
                        ChatDictationFeedback.started()
                    }
                    self.recorder.analyticsRecordingJourney?.started()
                    self.recorder.analyticsRecordingJourney?.resumed()
                }
                self.updateDescription(hold)
                self.clock.update(duration: duration, running: true)
                self.updatePaused(false)
            case let .paused(duration):
                if duration > 0 {
                    self.recorder.analyticsRecordingJourney?.paused()
                    self.updateDescription(hold)
                    self.clock.update(duration: duration, running: false)
                    self.updatePaused(true)
                }
            }
        }))

        submissionDisposable.set((recorder.submissionState.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.updateSubmissionState(state)
        }))

        updateLocalizationAndTheme(theme: theme)
    }

    deinit {
        overlayWindow?.detach()
        clock.stop()
        disposable.dispose()
        micLevelDisposable.dispose()
        previewDisposable.dispose()
        resumeDisposable.dispose()
        submissionDisposable.dispose()
        thumbnailsDisposable.dispose()
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        iconCache = [:]
        linesImage = Self.linesGlyph(self.theme)
        blob.isDarkAppearance = self.theme.colors.isDark
        let colors = ChatRecorderLockAnimations.colors(self.theme)
        lockIdle.setColors(colors)
        lockLocking.setColors(colors)
        updateInside()
        pushPanel(transition: .immediate)
        pushOverlay(transition: .immediate)
    }

    func setWindow(_ window: Window?) {
        guard window !== attachedWindow else { return }
        windowWillChange(window)
        windowDidChange()
    }

    private func windowWillChange(_ window: NSWindow?) {
        if let window = window as? Window {
            guard attachedWindow !== window else { return }
            attachedWindow = window
            showOverlay(window: window)
            startBlinking()
        } else {
            guard let previous = attachedWindow else { return }
            attachedWindow = nil
            resetPreviewState()
            if isTranscribing {
                chatInteraction.voiceTranscription?.recordingStopped()
            }
            previous.removeAllHandlers(for: self)
            hideOverlay()
            blink(false)
        }
    }

    private func windowDidChange() {
        updateDescription(false)
        if attachedWindow != nil, isPaused, preview == nil {
            loadPreview()
        }
    }

    func animateIn() {
        screen.view.wantsLayer = true
        screen.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
    }

    func updateSendButtonCenter(_ center: NSPoint, transition: ContainedViewLayoutTransition) {
        sendButtonCenter = center
        didUpdateSendButtonCenter = true
        layoutFloatingControls(transition: didLayoutOverlay ? transition : .immediate)
    }

    func updateColumnAnchor(_ anchor: NSPoint?, transition: ContainedViewLayoutTransition) {
        columnAnchor = anchor
        layoutFloatingControls(transition: transition)
    }

    func startDictation() {
        guard (recorder as? ChatRecordingAudioState)?.startsDictation == true, canTranscribe, attachedWindow != nil, !isDismissing, !recorder.isCancelled else {
            return
        }
        startTranscribing()
    }

    private var layout: ChatInputRecordingLayout {
        ChatInputRecordingLayout(size: size, glassInset: glassInset, isPaused: isPaused, isTranscribing: isTranscribing, sendCenterX: sendButtonCenter.x)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let layout = self.layout
        glassMotion = transition.isAnimated ? ChatInputDocumentMotion(transition) : .immediate
        if !isPaused {
            updateDescription(descHold)
        } else if let trimFrame = layout.trimFrame {
            updateThumbnails(size: trimFrame.size)
        }
        pushPanel(transition: transition)
    }

    func glassSlots() -> [(id: String, frame: NSRect, radius: CGFloat, visible: Bool)] {
        let layout = self.layout
        var slots: [(id: String, frame: NSRect, radius: CGFloat, visible: Bool)] = [("glass.recording", layout.glassFrame, 20, !isTranscribing && !morphGlassHidden)]
        if let deleteFrame = layout.deleteFrame {
            slots.append(("glass.delete", deleteFrame, 20, deleteVisible && !isTranscribing && !morphGlassHidden))
        }
        return slots
    }

    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        let layout = self.layout
        let bar = layout.glassFrame
        let attach: NSRect
        if isPaused, let deleteFrame = layout.deleteFrame {
            attach = deleteFrame
        } else {
            attach = NSMakeRect(bar.minX, bar.minY, min(bar.width, bar.height), bar.height)
        }
        let voice: NSRect? = didUpdateSendButtonCenter ? NSMakeRect(sendButtonCenter.x - 2, sendButtonCenter.y - 2, 4, 4) : nil
        return ChatInputGlassSlots(attach: attach, text: bar, voice: voice)
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        morphGlassHidden = hidden
    }

    private static var timerHeight: CGFloat = {
        let layout = TextViewLayout(.initialize(string: "0:00,00", color: .black, font: NSFont.digits(.text, weight: .regular)), maximumNumberOfLines: 1, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize.height
    }()

    private static var timerWidth: CGFloat = {
        let layout = TextViewLayout(.initialize(string: "00:00,00", color: .black, font: NSFont.digits(.text, weight: .regular)), maximumNumberOfLines: 1, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        return ceil(layout.layoutSize.width)
    }()

    private func color(_ color: NSColor) -> Value {
        .string(ChatInputAccessoryLoomContent.color(color))
    }

    private func updateDescription(_ hold: Bool) {
        let width = ChatInputRecordingLayout.descriptionWidth(layoutWidth: ChatInputRecordingLayout.layoutWidth(size: size, glassInset: glassInset), isTranscribing: isTranscribing, timerWidth: Self.timerWidth)
        let mode = ChatInputRecordingDescription(hold: hold, isTranscribing: isTranscribing)
        guard hold != descHold || width != descWidth || mode != descMode || descLayout == nil else {
            return
        }
        let modeChanged = mode != descMode && descLayout != nil
        descHold = hold
        descWidth = width
        descMode = mode
        if modeChanged, attachedWindow != nil {
            descFade += 1
        }
        descLayout = ChatInputRecordingDescription.layout(mode.text(canTranscribe: canTranscribe), color: theme.colors.text, width: width)
        pushPanel(transition: .immediate)
    }

    private func pushPanel(transition: ContainedViewLayoutTransition) {
        guard size.width > 0 else { return }
        let layout = self.layout
        let scale = System.backingScale
        let barOn = !isPaused && !isTranscribing
        var bar: [String: Value] = ["on": .bool(barOn), "x": .double(Double(layout.glassFrame.minX)), "y": .double(Double(layout.glassFrame.minY)), "w": .double(Double(layout.glassFrame.width))]
        if barOn {
            let statusWidth = (chatInteraction.recordingMode == .voice ? theme.icons.chatVoiceRecording : theme.icons.chatVideoRecording).backingSize.width
            let descSize = descLayout?.layoutSize ?? .zero
            let descX = ChatInputRecordingLayout.descriptionX(barMinX: layout.barMinX, glassWidth: layout.glassFrame.width, statusWidth: statusWidth, descWidth: descSize.width, timerWidth: Self.timerWidth, scale: scale)
            bar["s"] = .record(LoomRecord([
                "w": .double(Double(layout.glassFrame.width)),
                "dot": color(theme.colors.accent),
                "fg": color(theme.colors.text),
                "timerX": .double(Double(ChatInputRecordingLayout.timerLeading)),
                "timerY": .double(Double(20 - Self.timerHeight / 2)),
                "desc": .string(descLayout?.attributedString.string ?? ""),
                "descX": .double(Double(descX - layout.barMinX)),
                "descY": .double(Double(20 - descSize.height / 2)),
                "descW": .double(Double(descWidth)),
                "fadeFrom": .double(descFade > 0 ? 0 : 1),
                "fade": .int(descFade),
            ]))
        }
        let fields: [String: Value] = [
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "m": ChatInputRecordingControlsLoom.motion(transition),
            "bar": .record(LoomRecord(bar)),
            "del": deleteRecord(layout),
            "trim": trimRecord(layout),
        ]
        let value: Value = .record(LoomRecord(fields))
        guard value != lastPanel else { return }
        lastPanel = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }

    private func deleteRecord(_ layout: ChatInputRecordingLayout) -> Value {
        let frame = layout.deleteFrame ?? NSMakeRect(glassInset.left, size.height - 40, 40, 40)
        let icon = theme.icons.chatDeleteMessagesActive
        let iconSize = icon.backingSize
        return .record(LoomRecord([
            "on": .bool(deleteVisible),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "icon": images.replaceSlot("delete", icon),
            "ix": .double(Double(floorToScreenPixels(System.backingScale, (frame.width - iconSize.width) / 2))),
            "iy": .double(Double(floorToScreenPixels(System.backingScale, (frame.height - iconSize.height) / 2))),
            "iw": .double(Double(iconSize.width)),
            "ih": .double(Double(iconSize.height)),
            "label": .string(deleteLabel),
            "tip": .string(deleteTooltip),
            "a0": .double(deleteAppearMotion.duration > 0 ? 0 : 1),
            "s0": .double(deleteAppearMotion.duration > 0 ? 0.85 : 1),
            "ad": .double(max(deleteAppearMotion.duration, 0.01)),
            "ac": .string(deleteAppearMotion.curve),
            "appear": .int(deleteAppear),
        ]))
    }

    private var waveform: AudioWaveform? {
        preview?.waveform
    }

    private func trimRecord(_ layout: ChatInputRecordingLayout) -> Value {
        guard isPaused, let frame = layout.trimFrame else {
            return .record(LoomRecord(["on": .bool(false)]))
        }
        let scale = System.backingScale
        let size = frame.size
        let geometry = RecordingTrimGeometry.frames(size: size, range: trimRange, position: trimPosition, duration: trimDuration, isVideo: isVideoRecorder, scale: scale)
        let canTrim = trimDuration >= RecordingTrimGeometry.trimmableDuration
        let handles = trimDuration > 0 ? canTrim : true
        let outside = theme.colors.grayIcon.withAlphaComponent(0.4)
        let unplayed = theme.colors.underSelectedColor.withAlphaComponent(0.5)
        let played = theme.colors.underSelectedColor
        let wave = waveform
        let peaks: Value
        if let wave, let count = Int(exactly: max(1, floor(geometry.wave.width / 3))), count <= 4096 {
            if let peaksCache, peaksCache.waveform === wave, peaksCache.count == count {
                peaks = peaksCache.values
            } else {
                peaks = .list(wave.peaks(count: count).map { .double(Double($0)) })
                peaksCache = (wave, count, peaks)
            }
        } else {
            peaks = .list([])
        }
        let t: [String: Value] = [
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "r": .double(Double(size.height / 2)),
            "video": .bool(isVideoRecorder),
            "handles": .bool(handles),
            "hw": .double(Double(geometry.handleWidth)),
            "leftX": .double(Double(geometry.left.minX)),
            "rightX": .double(Double(geometry.right.minX)),
            "selX": .double(Double(geometry.selection.minX)),
            "selW": .double(Double(geometry.selection.width)),
            "dimL": .double(Double(geometry.dimLeft)),
            "dimR": .double(Double(geometry.dimRight)),
            "dim": color(.black.withAlphaComponent(RecordingTrimGeometry.dimAlpha)),
            "accent": color(theme.colors.accent),
            "grip": color(isVideoRecorder ? .white : theme.colors.underSelectedColor),
            "gripOffset": .double(Double(isVideoRecorder ? RecordingTrimGeometry.gripVideoOffset : RecordingTrimGeometry.gripOffset)),
            "gripY": .double(Double(geometry.gripY)),
            "wave": .bool(wave != nil),
            "peaks": peaks,
            "waveX": .double(Double(geometry.wave.minX)),
            "waveW": .double(Double(geometry.wave.width)),
            "lo": .double(Double(geometry.waveTrim.lowerBound)),
            "hi": .double(Double(geometry.waveTrim.upperBound)),
            "outside": color(outside),
            "unplayed": color(unplayed),
            "played": color(played),
        ]
        let durationText = RecordingTrimGeometry.durationText(position: trimPosition, range: trimRange, isPlaying: trimPlaying)
        let textColor = theme.colors.text.withAlphaComponent(0.7)
        let textSize = RecordingTrimGeometry.durationLayout(durationText, color: textColor).layoutSize
        let icon = cachedIcon("play-\(trimPlaying)") { RecordingTrimGeometry.playIcon(color: textColor, playing: self.trimPlaying) }
        let iconSize = NSMakeSize(RecordingTrimGeometry.iconSize, RecordingTrimGeometry.iconSize)
        let pill = RecordingTrimGeometry.pill(gap: geometry.gap, leftX: geometry.left.maxX, height: size.height, icon: iconSize, text: textSize, isVideo: isVideoRecorder, scale: scale)
        let pillState: [String: Value] = [
            "icon": overlayImageName("play:\(trimPlaying)", icon, source: images),
            "iconX": .double(Double(pill.icon.minX)),
            "iconY": .double(Double(pill.icon.minY)),
            "iconW": .double(Double(pill.icon.width)),
            "iconH": .double(Double(pill.icon.height)),
            "text": .string(durationText),
            "textX": .double(Double(pill.text.minX)),
            "textY": .double(Double(pill.text.minY)),
            "showText": .bool(!pill.collapsed),
            "color": color(textColor),
            "w": .double(Double(pill.frame.width)),
            "h": .double(Double(pill.frame.height)),
        ]
        var thumbs: [Value] = []
        if isVideoRecorder, !thumbnails.isEmpty {
            let width = size.width / CGFloat(thumbnails.count)
            for (i, image) in thumbnails.enumerated() {
                thumbs.append(.record(LoomRecord([
                    "name": images.replaceSlot("thumb\(i)", image),
                    "x": .double(Double(CGFloat(i) * width)),
                    "w": .double(Double(width)),
                    "sep": .double(Double(CGFloat.borderSize)),
                ])))
            }
        }
        return .record(LoomRecord([
            "on": .bool(true),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "enabled": .bool(trimEnabled),
            "lx": .double(Double(geometry.left.minX)),
            "rx": .double(Double(geometry.right.minX)),
            "hw": .double(Double(geometry.handleWidth)),
            "slop": .double(Double(RecordingTrimGeometry.hitSlop)),
            "seekX": .double(Double(geometry.left.maxX)),
            "seekW": .double(Double(geometry.gap)),
            "seekLabel": .string(L.voiceOver.commonPlaybackPosition),
            "sepColor": color(.black.withAlphaComponent(0.3)),
            "thumbs": .list(thumbs),
            "t": .record(LoomRecord(t)),
            "pill": .record(LoomRecord([
                "on": .bool(!pill.hidden),
                "x": .double(Double(pill.frame.minX)),
                "y": .double(Double(pill.frame.minY)),
                "w": .double(Double(pill.frame.width)),
                "h": .double(Double(pill.frame.height)),
                "label": .string(trimPlaying ? L.voiceOver.commonPause : L.voiceOver.commonPlay),
                "value": .string(pill.collapsed ? "" : durationText),
                "s": .record(LoomRecord(pillState)),
            ])),
        ]))
    }

    private func overlayImageName(_ kind: String, _ image: CGImage?, source: ChatLoomImageMap) -> Value {
        source.replaceSlot(kind.replacingOccurrences(of: ":", with: "-"), image)
    }

    private func cachedIcon(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let image = iconCache[key] {
            return image
        }
        let image = make()
        iconCache[key] = image
        return image
    }

    private func pushProgress() {
        guard isPaused, let frame = layout.trimFrame else { return }
        let geometry = RecordingTrimGeometry.frames(size: frame.size, range: trimRange, position: trimPosition, duration: trimDuration, isVideo: isVideoRecorder, scale: System.backingScale)
        let progress = Double(geometry.played - RecordingTrimGeometry.waveInset)
        guard progress != lastProgress else { return }
        lastProgress = progress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("progress", [.double(progress)])
        CATransaction.commit()
    }

    private func pushTimer(_ text: String) {
        guard text != lastTimer else { return }
        lastTimer = text
        _ = screen.handle("timer", [.string(text)])
    }

    private func blink(_ on: Bool) {
        let value = on ? abs(blinks) + 1 : -abs(blinks)
        guard value != blinks else { return }
        blinks = value
        _ = screen.handle("blink", [.int(value)])
    }

    private func startBlinking() {
        blink(true)
    }

    func moveTrim(isEnd: Bool, dx: CGFloat, ended: Bool) {
        guard let trimFrame = layout.trimFrame, trimEnabled else {
            trimDrag = nil
            return
        }
        let width = trimFrame.width
        if trimDrag == nil {
            guard trimDuration >= RecordingTrimGeometry.trimmableDuration, RecordingTrimGeometry.trackWidth(width) > 0 else { return }
            trimDrag = TrimDrag(range: trimRange, isEnd: isEnd, width: width)
        }
        guard let drag = trimDrag, drag.isEnd == isEnd, drag.width == width else {
            trimDrag = nil
            return
        }
        if let range = RecordingTrimGeometry.dragged(drag.range, dx: dx, isEnd: isEnd, duration: trimDuration, width: width), range != trimRange {
            trimRange = range
            pushPanel(transition: .immediate)
            updateMoveTrimProgress()
            if !ended {
                updateTrim(range, updatedEnd: isEnd, applied: false)
            }
        }
        if ended {
            trimDrag = nil
            updateTrim(trimRange, updatedEnd: isEnd, applied: true)
        }
    }

    private func elementWindowRect(_ id: String, in screen: ChatInputPartScreen?) -> NSRect? {
        guard let presenter = screen?.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + id) else { return nil }
        return presenter.view.convert(presenter.view.rect(of: element), to: nil)
    }

    private func mouseInside(_ id: String) -> Bool {
        guard let parent, let rect = elementWindowRect(id, in: screen) else { return false }
        return rect.contains(parent.mouseLocationOutsideOfEventStream)
    }

    func performSeek() {
        guard trimDuration > 0, let trimFrame = layout.trimFrame, RecordingTrimGeometry.trackWidth(trimFrame.width) > 0, let parent, let rect = elementWindowRect("rec.trim", in: screen) else { return }
        let location = parent.mouseLocationOutsideOfEventStream
        let x = location.x - rect.minX
        guard x.isFinite else { return }
        previewPlayer?.seek(to: RecordingTrimGeometry.value(forX: x, range: trimRange, duration: trimDuration, width: trimFrame.width, scale: System.backingScale))
    }

    private func refreshScrubber() {
        guard let preview else { return }
        let state = RecordingTrimState(duration: preview.duration, range: trimRange)
        if trimDuration != state.duration || trimRange != state.range {
            trimDrag = nil
        }
        trimDuration = state.duration
        trimRange = state.range
        trimPosition = state.position(previewPlayer?.position ?? trimRange.lowerBound)
        trimPlaying = previewPlayer?.isPlaying ?? false
        pushPanel(transition: .immediate)
        pushProgress()
    }

    private func updateThumbnails(size: NSSize) {
        guard attachedWindow != nil, isVideoRecorder, let path = videoPath, let request = RecordingTrimGeometry.thumbnailRequest(size: size) else { return }
        if let current = thumbnailsRequest, current.path == path, current.count == request.count, current.size == request.pixel {
            return
        }
        thumbnailsGeneration = UUID()
        let generation = thumbnailsGeneration
        thumbnailsRequest = (path, request.count, request.pixel)
        let disposable = MetaDisposable()
        thumbnailsDisposable.set(disposable)
        let cell = NSMakeSize(size.width / CGFloat(request.count), size.height)
        if let placeholder = videoPlaceholder, thumbnails.isEmpty {
            let blurred = RecordingTrimGeometry.croppedThumbnail(placeholder.blurred, cell: cell)
            thumbnails = Array(repeating: blurred, count: request.count)
            pushPanel(transition: .immediate)
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        disposable.set((generateVideoScrubberThumbs(for: asset, composition: nil, size: request.size, count: request.count, gradually: true, blur: true) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.attachedWindow != nil, self.isVideoRecorder, self.thumbnailsGeneration == generation, !value.0.isEmpty else { return }
            let cell = NSMakeSize(size.width / CGFloat(value.0.count), size.height)
            self.thumbnails = value.0.map { RecordingTrimGeometry.croppedThumbnail($0, cell: cell) }
            self.pushPanel(transition: .immediate)
        }))
    }

    private func invalidateThumbnails(clear: Bool) {
        thumbnailsGeneration = UUID()
        thumbnailsDisposable.set(nil)
        thumbnailsRequest = nil
        if clear {
            thumbnails = []
        }
    }

    private func setVideo(path: String?, placeholder: CGImage?) {
        trimDrag = nil
        invalidateThumbnails(clear: true)
        videoPath = path
        videoPlaceholder = placeholder
        if let trimFrame = layout.trimFrame {
            updateThumbnails(size: trimFrame.size)
        }
        pushPanel(transition: .immediate)
    }

    private var sendButtonCenterInOverlaySpace: NSPoint {
        guard let overlayWindow else { return sendButtonCenter }
        if let presenter = screen.presenter, let window = presenter.view.window, let element = presenter.view.element(id: presenter.prefix + "rec.root") {
            let rect = presenter.view.rect(of: element)
            let point = presenter.view.convert(NSPoint(x: rect.minX + sendButtonCenter.x, y: rect.minY + sendButtonCenter.y), to: nil)
            return overlayWindow.convertPoint(fromScreen: window.convertPoint(toScreen: point))
        }
        if let point = sendCenterInWindow?(), let window = attachedWindow {
            return overlayWindow.convertPoint(fromScreen: window.convertPoint(toScreen: point))
        }
        return sendButtonCenter
    }

    private var overlayContentHeight: CGFloat {
        overlayWindow?.contentView?.bounds.height ?? 0
    }

    private func overlayFrames() -> (overlay: NSRect, controls: [(control: ChatInputRecordingFloatingLayout.Control, frame: NSRect)], resting: (ChatInputRecordingFloatingLayout.Control) -> NSRect) {
        let center = sendButtonCenterInOverlaySpace
        let anchorTop: CGFloat?
        if let columnAnchor, let overlayWindow, let window = attachedWindow {
            anchorTop = overlayWindow.convertPoint(fromScreen: window.convertPoint(toScreen: columnAnchor)).y
        } else {
            anchorTop = nil
        }
        let stack = ChatInputRecordingFloatingLayout.stack(state: state, isTranscribing: isTranscribing, canPause: recorder.canPause, canTranscribe: canTranscribe, lockness: lockness)
        let controls = ChatInputRecordingFloatingLayout.frames(center: center, anchorTop: anchorTop, stack: stack)
        let overlay = ChatInputRecordingFloatingLayout.overlayFrame(center: center, dragX: overlayDragOffsetX, dragY: overlayDragOffset)
        return (overlay, controls, { control in
            let height = control == .lock ? ChatInputRecordingFloatingLayout.lockHeight : ChatInputRecordingFloatingLayout.controlSize
            return ChatInputRecordingFloatingLayout.restingFrame(center: center, anchorTop: anchorTop, height: height)
        })
    }

    private func controlFrame(_ control: ChatInputRecordingFloatingLayout.Control) -> NSRect {
        let frames = overlayFrames()
        return frames.controls.first(where: { $0.control == control })?.frame ?? frames.resting(control)
    }

    private func overlayMouse() -> NSPoint? {
        overlayWindow?.mouseLocationOutsideOfEventStream
    }

    private func overlayMouseInside(_ control: ChatInputRecordingFloatingLayout.Control) -> Bool {
        guard let point = overlayMouse(), overlayWindow?.parent != nil else { return false }
        let fade: Fade
        switch control {
        case .lock: fade = lockFade
        case .pause: fade = pauseFade
        case .once: fade = onceFade
        case .transcribe:
            guard !transcribeHidden else { return false }
            fade = transcribeFade
        }
        guard fade.alpha > 0 else { return false }
        return controlFrame(control).contains(point)
    }

    private var overlayMouseInsideBlob: Bool {
        guard !overlayHidden, !overlayHandedOff, let point = overlayMouse(), overlayWindow?.parent != nil else { return false }
        return ChatInputRecordingFloatingLayout.containsSendPoint(point, overlay: overlayFrames().overlay, isPaused: isPaused)
    }

    private var isMouseOverButton: Bool {
        guard let point = overlayMouse() else { return false }
        let frame = overlayFrames().overlay
        return hypot(point.x - frame.midX, point.y - frame.midY) <= blob.centreDiameter / 2 + 4
    }

    private func layoutFloatingControls(transition: ContainedViewLayoutTransition) {
        guard didUpdateSendButtonCenter else {
            if !overlayHandedOff {
                blobOpacity = 0
                blobOpacityDuration = 0
            }
            lockFade.set(0, animated: false)
            pauseFade.set(0, animated: false)
            onceFade.set(0, animated: false)
            transcribeFade.set(0, animated: false)
            pushOverlay(transition: .immediate)
            return
        }
        updateFloatingVisibility()
        overlayWindow?.updateFrame()
        let animateBlobAppearance = !didLayoutOverlay && overlayScreen != nil
        if animateBlobAppearance {
            didLayoutOverlay = true
            let scale = ChatInputLoomSpring.bounce(from: 0.1, to: 1)
            blobScale = (scale.values, scale.times, 0.4)
            blobAlpha = ([.double(0), .double(1)], 0.2)
            blobAnimation += 1
        }
        pushOverlay(transition: transition, animateBlobAppearance: animateBlobAppearance)
    }

    private func updateFloatingVisibility() {
        let key = (state, recorder.canPause, isTranscribing, canTranscribe)
        if let applied = appliedFloatingVisibility, applied == key {
            return
        }
        appliedFloatingVisibility = key
        overlayHidden = isTranscribing
        if !overlayHandedOff {
            blobOpacity = 1
            blobOpacityDuration = 0
        }
        transcribeHidden = !canTranscribe || (state != .fixed && !isTranscribing)
        if isTranscribing {
            lockFade.set(0, animated: true)
            pauseFade.set(0, animated: true)
            onceFade.set(0, animated: true)
            transcribeFade.set(0, animated: true)
        } else if state == .fixed {
            lockFade.set(0, animated: true)
            if recorder.canPause {
                pauseKind = .pause
                pauseFade.appearing()
                showPauseTooltip()
            } else {
                pauseFade.set(0, animated: false)
            }
            onceFade.appearing()
            if canTranscribe {
                transcribeFade.appearing()
            } else {
                transcribeFade.set(0, animated: false)
            }
        } else {
            lockFade.set(1, animated: false)
            pauseFade.set(0, animated: false)
            onceFade.set(0, animated: false)
            transcribeFade.set(0, animated: false)
        }
    }

    private func roundRecord(_ image: CGImage?, kind: String, frame: NSRect, fade: Fade, enabled: Bool, label: String, role: String, value: String) -> Value {
        let height = overlayContentHeight
        let icon = image?.backingSize ?? .zero
        let size = frame.size
        let s: [String: Value] = [
            "icon": overlayImageName(kind, image, source: overlayImages),
            "x": .double(Double((size.width - icon.width) / 2)),
            "y": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "gx": .double(0),
            "gy": .double(0),
            "gw": .double(40),
            "gh": .double(40),
            "glass": .bool(true),
        ]
        return .record(LoomRecord(fade.record([
            "on": .bool(true),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(height - frame.maxY)),
            "enabled": .bool(enabled && fade.alpha > 0),
            "label": .string(label),
            "role": .string(role),
            "value": .string(value),
            "s": .record(LoomRecord(s)),
        ])))
    }

    private var stateGlyph: CGImage? {
        switch state {
        case .voice:
            return theme.icons.chatOverlayVoiceRecording
        case .video:
            return theme.icons.chatOverlayVideoRecording
        case .fixed:
            return theme.icons.send_message_large
        }
    }

    private static func linesGlyph(_ theme: TelegramPresentationTheme) -> CGImage? {
        generateImage(glyphSize, rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(theme.colors.underSelectedColor.cgColor)
            context.setLineWidth(2.5)
            context.setLineCap(.round)
            let widths: [CGFloat] = [20, 20, 12]
            let left = (size.width - 20) / 2
            for (index, width) in widths.enumerated() {
                let y = size.height / 2 + CGFloat(index - 1) * 6
                context.move(to: CGPoint(x: left, y: y))
                context.addLine(to: CGPoint(x: left + width, y: y))
            }
            context.strokePath()
        })
    }

    private lazy var linesImage: CGImage? = Self.linesGlyph(theme)

    private func updateMoveTrimProgress() {
        pushProgress()
    }

    private func pauseIcon() -> CGImage? {
        switch pauseKind {
        case .pause:
            let color = theme.colors.text
            return generateImage(NSMakeSize(30, 30), rotatedContext: { size, context in
                context.clear(size.bounds)
                context.setFillColor(color.cgColor)
                let barWidth: CGFloat = 4.5
                let barHeight: CGFloat = 14
                let barSpacing: CGFloat = 7.5
                let cornerRadius: CGFloat = 1.5
                let x = (size.width - barSpacing - barWidth) / 2
                let y = (size.height - barHeight) / 2
                context.addPath(CGPath(roundedRect: NSMakeRect(x, y, barWidth, barHeight), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                context.addPath(CGPath(roundedRect: NSMakeRect(x + barSpacing, y, barWidth, barHeight), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                context.fillPath()
            })
        case .recordMore:
            return FastSettings.recordingState == .voice ? theme.icons.chat_input_record_voice : theme.icons.chat_input_record_video
        }
    }


    func pushOverlay(transition: ContainedViewLayoutTransition, animateBlobAppearance: Bool = false) {
        guard let overlayScreen, let content = overlayWindow?.contentView else { return }
        let height = content.bounds.height
        let frames = overlayFrames()
        let overlay = frames.overlay
        let side = ChatRecordingBlobAppearance.side(centreDiameter: isPaused ? ChatInputRecordingFloatingLayout.pausedOverlayDiameter : Self.recordingCentreDiameter)
        let glyph = stateGlyph
        let glyphSize = glyph?.backingSize ?? .zero
        let linesSize = Self.glyphSize
        let blobRecord: [String: Value] = [
            "on": .bool(!overlayHidden && !overlayHandedOff),
            "x": .double(Double(overlay.minX)),
            "y": .double(Double(height - overlay.maxY)),
            "w": .double(Double(overlay.width)),
            "h": .double(Double(overlay.height)),
            "side": .double(Double(side)),
            "bx": .double(Double((overlay.width - side) / 2)),
            "by": .double(Double((overlay.height - side) / 2)),
            "bm": .double(0),
            "gm": ChatInputRecordingControlsLoom.motion(glyphTransition),
            "state": overlayImageName("state", glyph, source: overlayImages),
            "sx": .double(Double(floorToScreenPixels(System.backingScale, (overlay.width - glyphSize.width) / 2))),
            "sy": .double(Double(floorToScreenPixels(System.backingScale, (overlay.height - glyphSize.height) / 2))),
            "sw": .double(Double(glyphSize.width)),
            "sh": .double(Double(glyphSize.height)),
            "send": .double(Double(sendOpacity)),
            "lines": overlayImageName("lines", linesImage, source: overlayImages),
            "lx": .double(Double(floorToScreenPixels(System.backingScale, (overlay.width - linesSize.width) / 2))),
            "ly": .double(Double(floorToScreenPixels(System.backingScale, (overlay.height - linesSize.height) / 2))),
            "lw": .double(Double(linesSize.width)),
            "lh": .double(Double(linesSize.height)),
            "lo": .double(Double(linesOpacity)),
            "ls": .double(Double(linesScale)),
            "scale": .list(blobScale.values),
            "times": .list(blobScale.times),
            "sd": .double(blobScale.duration),
            "alpha": .list(blobAlpha.values),
            "ad": .double(blobAlpha.duration),
            "ac": .string("easeOut"),
            "sr": .int(blobAnimation),
            "tip": .string(isTranscribing ? L.voiceOver.commonDone : ""),
            "o": .double(Double(blobOpacity)),
            "od": ChatInputRecordingControlsLoom.motion(blobOpacityDuration > 0 ? .animated(duration: blobOpacityDuration, curve: .spring) : .immediate),
        ]
        let lockFrame = controlFrame(.lock)
        let lockAnimationSize = NSMakeSize(ChatInputRecordingFloatingLayout.controlSize, ChatInputRecordingFloatingLayout.controlSize)
        let lockState: [String: Value] = [
            "w": .double(Double(lockFrame.width)),
            "h": .double(Double(lockFrame.height)),
            "gx": .double(Double((lockFrame.width - 40) / 2)),
            "gw": .double(40),
            "ax": .double(Double((lockFrame.width - lockAnimationSize.width) / 2)),
            "ay": .double(Double(ChatRecorderLockAnimations.animationY(height: lockFrame.height, glassWidth: 40, size: lockAnimationSize, lockness: lockness))),
            "aw": .double(Double(lockAnimationSize.width)),
            "ah": .double(Double(lockAnimationSize.height)),
            "idle": .bool(lockness <= 0),
            "motion": ChatInputRecordingControlsLoom.motion(transition),
        ]
        let lockRecord: Value = .record(LoomRecord(lockFade.record([
            "on": .bool(true),
            "x": .double(Double(lockFrame.minX)),
            "y": .double(Double(height - lockFrame.maxY)),
            "s": .record(LoomRecord(lockState)),
        ])))
        let onceIcon = cachedIcon("once-\(onceSelected)") { NSImage(named: self.onceSelected ? "Icon_OnceView_Filled" : "Icon_OnceView")?.precomposed(self.theme.colors.text) }
        let transcribeIcon = cachedIcon("transcribe") { NSImage(named: "Icon_ChannelFeature_VoiceToText")?.precomposed(self.theme.colors.text) }
        let pauseImage = cachedIcon("pause-\(pauseKind == .pause)-\(FastSettings.recordingState == .voice)") { self.pauseIcon() }
        var fields: [String: Value] = [
            "w": .double(Double(content.bounds.width)),
            "h": .double(Double(height)),
            "m": ChatInputRecordingControlsLoom.motion(transition),
            "blob": .record(LoomRecord(blobRecord)),
            "lock": lockRecord,
            "pause": roundRecord(pauseImage, kind: "pause-\(pauseKind == .pause)", frame: controlFrame(.pause), fade: pauseFade, enabled: pauseEnabled, label: pauseKind == .pause ? L.voiceOver.commonPause : "", role: "button", value: ""),
            "once": roundRecord(onceIcon, kind: "once-\(onceSelected)", frame: controlFrame(.once), fade: onceFade, enabled: onceEnabled, label: "", role: "checkbox", value: onceSelected ? "1" : "0"),
            "tr": roundRecord(transcribeIcon, kind: "transcribe", frame: controlFrame(.transcribe), fade: transcribeFade, enabled: true, label: L.chatRecorder.overlayWindowConvertToText, role: "button", value: ""),
        ]
        if transcribeHidden {
            fields["tr"] = .record(LoomRecord(["on": .bool(false)]))
        }
        let value: Value = .record(LoomRecord(fields))
        guard value != lastOverlay else { return }
        lastOverlay = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = overlayScreen.handle("update", [value])
        let lockAnimated = lockFade.duration > 0
        lockIdle.change(opacity: lockFade.alpha, animated: lockAnimated, duration: lockFade.duration)
        lockLocking.change(opacity: lockFade.alpha, animated: lockAnimated, duration: lockFade.duration)
        if animateBlobAppearance, let layer = blobHost.layer {
            layer.opacity = 1
            layer.animateScaleSpring(from: 0.1, to: 1, duration: blobScale.duration)
            layer.animateAlpha(from: 0, to: 1, duration: blobAlpha.duration)
        }
        CATransaction.commit()
    }

    private func startIdleLock() {
        let size = NSMakeSize(ChatInputRecordingFloatingLayout.controlSize, ChatInputRecordingFloatingLayout.controlSize)
        if let animation = ChatRecorderLockAnimations.idle(size: size, colors: ChatRecorderLockAnimations.colors(theme)) {
            lockIdle.set(animation)
        }
    }

    private func updateLockness(_ lockness: CGFloat) {
        if lockness > 0 {
            let size = NSMakeSize(ChatInputRecordingFloatingLayout.controlSize, ChatInputRecordingFloatingLayout.controlSize)
            if let animation = ChatRecorderLockAnimations.locking(lockness, size: size, colors: ChatRecorderLockAnimations.colors(theme)) {
                lockLocking.set(animation)
            }
        }
    }

    private func showOverlay(window: Window) {
        startMouseLocation = window.mouseLocationOutsideOfEventStream
        overlayWindow?.detach()
        didLayoutOverlay = false
        blobHost.layer?.removeAllAnimations()
        blobHost.layer?.opacity = 0
        for view in [lockIdle, lockLocking] {
            view.layer?.removeAnimation(forKey: "opacity")
            view.layer?.opacity = 0
        }
        let overlayWindow = ChatRecorderOverlayWindow(parent: window)
        self.overlayWindow = overlayWindow
        if let content = overlayWindow.contentView, let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI {
            let blobHost = self.blobHost
            let lockIdle = self.lockIdle
            let lockLocking = self.lockLocking
            let views: [String: NSView] = ["recording:blob": blobHost, "recording:lock:idle": lockIdle, "recording:lock:locking": lockLocking]
            if let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.overlay", bundle: .module), environment: environment, account: nil, frame: content.bounds, state: [:], libraries: libraries, images: overlayImages, media: { element, _ in
                views[element.style.image].map { ChatInputRecordingHostedView($0) }
            }) {
                screen.view.layer?.masksToBounds = false
                overlayWindow.contentView = screen.view
                overlayScreen = screen
                lastOverlay = .null
            }
        }
        overlayWindow.attach()
        layoutFloatingControls(transition: .immediate)
        updateLayout(size: size, transition: .immediate)
        updateInside()

        let isVideoRecorder = self.isVideoRecorder
        micLevelDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.updateLevel(isVideoRecorder ? CGFloat(value) * ChatRecordingBlobAppearance.maxLevel : CGFloat(value))
        }))

        for source in [window, overlayWindow] {
            source.set(mouseHandler: { [weak self, weak source] event in
                guard let self, let source else { return .rejected }
                let convertPresenter = !self.transcribeHidden && self.transcribeFade.alpha > 0 ? self.overlayScreen?.presenter?.view : nil
                self.overlayWindow?.updateConvertTooltip(at: event.locationInWindow, from: source, presenter: convertPresenter)
                if self.isPaused {
                    return .rejected
                }
                self.updateInside()
                return .invoked
            }, with: self, for: .mouseMoved, priority: .modal)
        }

        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            if self.draggingPreview {
                return .rejected
            }
            if self.isMouseOverTranscription {
                return .invokeNext
            }
            if self.state != .fixed {
                self.handleDrag()
            }
            return .invoked
        }, with: self, for: .leftMouseDragged, priority: .modal)

        let processMouseUp: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            return self.processMouseUp()
        }

        window.set(mouseHandler: { _ in return .invoked }, with: self, for: .leftMouseDown, priority: .modal)
        window.set(mouseHandler: processMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        window.set(mouseHandler: { [weak self] _ in
            return self?.isMouseOverTranscription == true ? .invokeNext : .invoked
        }, with: self, for: .rightMouseDown, priority: .modal)
        window.set(mouseHandler: { [weak self] _ in
            return self?.isMouseOverTranscription == true ? .invokeNext : .invoked
        }, with: self, for: .rightMouseUp, priority: .modal)
        overlayWindow.set(mouseHandler: { _ in return .invoked }, with: self, for: .leftMouseDown, priority: .modal)
        overlayWindow.set(mouseHandler: processMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        let processRightMouse: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self, self.canTranscribe else { return .invoked }
            return self.isMouseOverButton || self.overlayMouseInside(.transcribe) ? .invokeNext : .invoked
        }
        overlayWindow.set(mouseHandler: processRightMouse, with: self, for: .rightMouseDown, priority: .modal)
        overlayWindow.set(mouseHandler: processRightMouse, with: self, for: .rightMouseUp, priority: .modal)

        if recorder.autohold {
            hold()
        }
    }

    private func hideOverlay() {
        clock.stop()
        micLevelDisposable.set(nil)
        overlayWindow?.removeAllHandlers(for: self)
        overlayWindow?.detach()
        if blobHost.superview != nil, !overlayHandedOff {
            blobHost.removeFromSuperview()
        }
        overlayScreen = nil
        overlayWindow = nil
        lastOverlay = .null
        didLayoutOverlay = false
        didUpdateSendButtonCenter = false
        appliedFloatingVisibility = nil
    }

    private func updateLevel(_ level: CGFloat) {
        if !isTranscribing {
            blob.updateLevel(level)
        }
    }

    private func updateInside() {
        guard overlayWindow != nil else { return }
        let color = (isPaused || isTranscribing || transcribeProgress > 0.25 || overlayMouseInsideBlob) ? theme.colors.accent : theme.colors.redUI
        guard color != blobColor else { return }
        blobColor = color
        blob.setColor(color, animated: true)
    }

    func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else {
            return
        }
        isDismissing = true
        if isTranscribing {
            chatInteraction.voiceTranscription?.recordingStopped()
        }
        parent?.removeAllHandlers(for: self)
        overlayWindow?.removeAllHandlers(for: self)
        clock.stop()
        micLevelDisposable.set(nil)
        resetPreviewState()
        blink(false)

        let duration: Double = 0.3
        let fade = Self.dismissFade

        if !isVideoRecorder, !recorder.isCancelled, !overlayHidden, let flight = chatInteraction.voiceSendFlight, let parentContent = parent?.contentView, let overlayWindow, let window = parentContent.window {
            let overlay = overlayFrames().overlay
            let screenRect = overlayWindow.convertToScreen(overlay)
            let frame = parentContent.convert(window.convertFromScreen(screenRect), from: nil)
            let flyer = ChatInputRecordingFlightOverlay(frame: frame, blob: blob, glyph: sendOpacity > 0.5 ? stateGlyph : linesImage)
            parentContent.addSubview(flyer, positioned: .above, relativeTo: nil)
            if flight.launch(overlay: flyer) {
                overlayHandedOff = true
            } else {
                flyer.removeFromSuperview()
                blobHost.addSubview(blob)
                blobHost.needsLayout = true
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let hasBlob = overlayScreen != nil && !overlayHandedOff && !overlayHidden
        if hasBlob {
            let layer = blobHost.layer
            let presentation = layer?.presentation()
            let startScale = presentation?.transform.m11 ?? 1
            let startOpacity = CGFloat(presentation?.opacity ?? layer?.opacity ?? 0)
            blobScale = (ChatInputLoomSpring.legacy(from: Double(startScale), to: 0.1).map(Value.double),
                         ChatInputLoomSpring.times(), duration)
            let glyphOpacity = Value.double(Double(startOpacity))
            blobAlpha = ([glyphOpacity, glyphOpacity], fade)
            blobAnimation += 1
            blobOpacity = 0
            blobOpacityDuration = fade
            layer?.animateScaleSpring(from: startScale, to: 0.1, duration: duration, removeOnCompletion: false, bounce: false)
            layer?.animateAlpha(from: startOpacity, to: 0, duration: fade, timingFunction: .spring, removeOnCompletion: false)
        }
        for keyPath in [\ChatInputRecordingPanel.lockFade, \ChatInputRecordingPanel.pauseFade, \ChatInputRecordingPanel.onceFade, \ChatInputRecordingPanel.transcribeFade] {
            if self[keyPath: keyPath].alpha > 0 {
                self[keyPath: keyPath].alpha = 0
                self[keyPath: keyPath].duration = fade
            }
        }
        pushOverlay(transition: .immediate)
        CATransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + (hasBlob ? duration : fade)) {
            withExtendedLifetime(self) {
                completion()
            }
        }
    }

    private func handleDrag() {
        guard let parent else { return }
        let location = parent.mouseLocationOutsideOfEventStream
        dragged(dx: startMouseLocation.x - location.x, dy: location.y - startMouseLocation.y)
    }

    func dragged(dx: CGFloat, dy: CGFloat) {
        guard state != .fixed, !isDismissing else { return }
        switch ChatInputRecordingDrag.evaluate(dx: dx, dy: dy, canTranscribe: canTranscribe, transcribeProgress: transcribeProgress) {
        case .transcribe:
            beginTranscription()
            return
        case let .lock(progress):
            if let progress {
                updateTranscribeProgress(progress)
            }
            updateInside()
            hold()
            return
        case let .update(lockness, dragOffset, progress):
            if let progress {
                updateTranscribeProgress(progress)
            }
            updateInside()
            self.lockness = lockness
            overlayDragOffset = dragOffset
        }
        updateLockness(lockness)
        layoutFloatingControls(transition: .immediate)
    }

    private func hold(transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)) {
        guard let parent else { return }
        recorder.holdpromise.set(true)
        recorder.analyticsRecordingJourney?.lock()
        updateInside()
        state = .fixed
        updateInside()

        parent.remove(object: self, for: .leftMouseDown)
        parent.remove(object: self, for: .leftMouseUp)
        overlayWindow?.remove(object: self, for: .leftMouseDown)
        overlayWindow?.remove(object: self, for: .leftMouseUp)

        let processMouseDown: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            if findModal(LoomModalController.self) != nil {
                return .rejected
            }
            if self.isMouseOverChatNavigation || self.isMouseOverTranscription {
                return .invokeNext
            }
            if !self.isTranscribing, self.overlayMouseInside(.once) || self.overlayMouseInside(.pause) || self.overlayMouseInside(.transcribe) {
                return .invokeNext
            }
            if self.isTranscribing, self.mouseInside("rec.delete") {
                return .invokeNext
            }
            if self.isPaused, self.mouseInside("rec.delete") || self.mouseInside("rec.trim") {
                self.draggingPreview = true
                return .invokeNext
            }
            return self.processMouseUp()
        }
        parent.set(mouseHandler: processMouseDown, with: self, for: .leftMouseDown, priority: .modal)
        overlayWindow?.set(mouseHandler: processMouseDown, with: self, for: .leftMouseDown, priority: .modal)

        let endPreviewDrag: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            self.draggingPreview = false
            return .rejected
        }
        parent.set(mouseHandler: endPreviewDrag, with: self, for: .leftMouseUp, priority: .modal)
        overlayWindow?.set(mouseHandler: endPreviewDrag, with: self, for: .leftMouseUp, priority: .modal)

        overlayDragOffset = 0
        layoutFloatingControls(transition: transition)
    }

    private func updateTranscribeProgress(_ progress: CGFloat) {
        transcribeProgress = progress
        overlayDragOffsetX = ChatInputRecordingDrag.transcribeOffset(progress)
        if !isTranscribing {
            let clamped = max(0, min(1, progress))
            let wasTinted = linesOpacity > 0.25
            linesScale = 0.6 + 0.4 * clamped
            linesOpacity = clamped
            sendOpacity = 1 - clamped
            glyphTransition = .immediate
            if wasTinted != (clamped > 0.25) {
                updateInside()
            }
        }
        lockFade.set(1 - progress, animated: false)
    }

    private func setGlyphTranscribing(_ transcribing: Bool, transition: ContainedViewLayoutTransition) {
        blob.isFlat = transcribing || blobFlat
        blob.updateLevel(0)
        if transcribing {
            blob.stopAnimating()
        } else if !isPaused {
            blob.startAnimating()
        }
        linesOpacity = transcribing ? 1 : 0
        sendOpacity = transcribing ? 0 : 1
        linesScale = 1
        glyphTransition = transcribing && transition.isAnimated ? transition : .immediate
        updateInside()
    }

    private func beginTranscription() {
        guard !isTranscribing else {
            return
        }
        transcribeProgress = 0
        overlayDragOffsetX = 0
        startTranscribing()
    }

    func transcribeToComposer() {
        guard let transcription = chatInteraction.voiceTranscription, let audio = recorder as? ChatRecordingAudioState, !isResuming else {
            return
        }
        transcription.transcribeToComposer(recorder: audio, analyticsContext: recorder.analyticsContext ?? Analytics.shared.unresolvedContext(), journey: recorder.analyticsRecordingJourney, closeRecorder: { [weak self] in
            guard let self, !self.isDismissing, !self.recorder.isCancelled else {
                return false
            }
            self.resetPreviewState()
            self.recorder.discard(from: self.chatInteraction, closingOtherModals: true)
            return true
        })
    }

    func startTranscribing() {
        guard ChatVoiceTranscription.isLiveDictationSupported, !isTranscribing, let transcription = chatInteraction.voiceTranscription, let audio = recorder as? ChatRecordingAudioState else {
            return
        }
        let buttonOrigin = audio.startsDictation ? nil : dictationButtonOrigin()
        isTranscribing = true
        let transition = ChatVoiceTranscriptionView.composerTransition
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let appearing = !deleteVisible
        setGlyphTranscribing(true, transition: transition)
        if state != .fixed {
            hold(transition: transition)
        } else {
            layoutFloatingControls(transition: transition)
        }
        updateDescription(true)
        if appearing {
            deleteVisible = true
            if transition.isAnimated {
                deleteAppearMotion = ChatInputDocumentMotion(transition)
                deleteAppear += 1
            }
        }
        deleteLabel = L.chat.transcriptionCancel
        deleteTooltip = L.chat.transcriptionCancel
        updateLayout(size: size, transition: .immediate)
        if buttonOrigin != nil {
            fadeDictationControls(transition: transition)
        } else {
            overlayWindow?.detach()
        }
        transcription.start(analyticsContext: recorder.analyticsContext ?? Analytics.shared.unresolvedContext(), journey: recorder.analyticsRecordingJourney, audio: .recording(audio), onEnd: { [weak self] in
            self?.endTranscribing()
        })
        if let buttonOrigin {
            transcription.animateButton(from: buttonOrigin)
        }
        CATransaction.commit()
        pushOverlay(transition: .immediate)
    }

    private func dictationButtonOrigin() -> ChatDictationButtonOrigin? {
        guard let overlayWindow, overlayWindow.parent != nil else { return nil }
        let frame = overlayFrames().overlay
        let diameter = blob.centreDiameter
        guard diameter > 0 else { return nil }
        let circle = NSRect(x: frame.midX - diameter / 2, y: frame.midY - diameter / 2, width: diameter, height: diameter)
        return ChatDictationButtonOrigin(screenFrame: overlayWindow.convertToScreen(circle), icon: transcribeProgress > 0.5 ? linesImage : stateGlyph)
    }

    private func fadeDictationControls(transition: ContainedViewLayoutTransition) {
        guard let overlayWindow else { return }
        guard transition.isAnimated, !chatInteraction.context.isLite(.animations), let layer = overlayWindow.contentView?.layer else {
            overlayWindow.detach()
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = 0
        fade.duration = transition.duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.completion = { [weak self, weak overlayWindow] completed in
            guard completed, let self, self.isTranscribing, self.overlayWindow === overlayWindow else { return }
            overlayWindow?.detach()
        }
        layer.opacity = 0
        layer.add(fade, forKey: "dictationControlsFade")
    }

    private func endTranscribing() {
        guard isTranscribing, !isDismissing, !recorder.isCancelled else {
            return
        }
        isTranscribing = false
        if (recorder as? ChatRecordingAudioState)?.startsDictation == true {
            recorder.discard(from: chatInteraction)
            return
        }
        deleteLabel = L.voiceOver.commonDelete
        deleteTooltip = L.voiceOver.commonDelete
        setGlyphTranscribing(false, transition: .immediate)
        overlayWindow?.attach()
        transcribeProgress = 0
        linesOpacity = 0
        sendOpacity = 1
        linesScale = 1
        deleteVisible = isPaused
        updateDescription(descHold)
        layoutFloatingControls(transition: .animated(duration: 0.3, curve: .spring))
        pauseKind = isPaused ? .recordMore : .pause
        updateLayout(size: size, transition: .animated(duration: 0.3, curve: .spring))
    }

    private var isMouseOverTranscription: Bool {
        guard isTranscribing, let parent, let contentView = parent.contentView else {
            return false
        }
        var view = contentView.hitTest(parent.mouseLocationOutsideOfEventStream)
        while let current = view {
            if let input = current as? ChatInputView, input.document != nil {
                return input.fieldContains(windowPoint: parent.mouseLocationOutsideOfEventStream)
            }
            if current is ChatInputView {
                return true
            }
            view = current.superview
        }
        return false
    }

    private var isMouseOverChatNavigation: Bool {
        guard let parent, let contentView = parent.contentView else {
            return false
        }
        var view = contentView.hitTest(parent.mouseLocationOutsideOfEventStream)
        while let current = view {
            if current is ChatNavigationScroller {
                return true
            }
            view = current.superview
        }
        return false
    }

    private func showPauseTooltip() {
        getAppTooltipLimited(for: .pauseRecording, callback: { value in
            delay(0.35, closure: { [weak self] in
                guard let self, let presenter = self.overlayScreen?.presenter, let element = presenter.view.element(id: "pause") else { return }
                tooltip(for: presenter.view, text: value, rect: presenter.view.rect(of: element))
            })
        })
    }

    private func processMouseUp() -> KeyHandlerResult {
        if isTranscribing {
            chatInteraction.voiceTranscription?.perform(.edit)
            return .invoked
        }
        if overlayMouseInsideBlob {
            stopAndSend()
            return .invoked
        }
        if isPaused, let modal = findModal(VideoRecorderModalController.self), modal.view._mouseInside() {
            draggingPreview = true
            return .invokeNext
        }
        stopAndCancel()
        return .invoked
    }

    func togglePause() {
        guard pauseEnabled, pauseFade.alpha > 0, !isDismissing, !recorder.isCancelled, !recorder.isPreparingSubmission else { return }
        if isPaused {
            resumeRecording()
        } else {
            recorder.pause()
        }
    }

    func toggleViewOnce() {
        guard onceEnabled, onceFade.alpha > 0, !isDismissing, !recorder.isCancelled, !recorder.isPreparingSubmission else { return }
        onceSelected.toggle()
        recorder.isOneTime = onceSelected
        recorder.analyticsRecordingJourney?.setOneTime(onceSelected)
        pushOverlay(transition: .immediate)
    }

    private func updatePaused(_ paused: Bool) {
        guard paused != isPaused else {
            return
        }
        isPaused = paused
        deleteVisible = paused
        deleteAppearMotion = .immediate
        if paused {
            blink(false)
            blob.updateLevel(0)
            loadPreview()
        } else {
            resetPreviewState()
            startBlinking()
        }
        pauseKind = paused ? .recordMore : .pause
        if paused {
            blob.stopAnimating()
        } else if !isTranscribing {
            blob.startAnimating()
        }
        updateInside()
        layoutFloatingControls(transition: .animated(duration: 0.3, curve: .spring))
        updateLayout(size: size, transition: .immediate)
    }

    private func loadPreview() {
        guard attachedWindow != nil, isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else { return }
        previewGeneration = UUID()
        let generation = previewGeneration
        let request = MetaDisposable()
        previewDisposable.set(request)
        request.set((recorder.previewData |> take(1) |> deliverOnMainQueue).start(next: { [weak self] preview in
            guard let self, self.previewGeneration == generation else { return }
            self.applyPreview(preview)
        }))
    }

    private func applyPreview(_ preview: ChatRecordingPreviewData?) {
        guard isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else { return }
        guard let preview, preview.duration.isFinite, preview.duration > 0 else {
            return
        }
        self.preview = preview
        recorder.analyticsRecordingJourney?.previewReady()
        trimRange = RecordingTrimState(duration: preview.duration, range: recorder.trimRange).range
        recorder.updateTrimRange(trimRange, duration: preview.duration)
        if isVideoRecorder {
            setVideo(path: preview.path, placeholder: preview.thumb)
        } else {
            let player = RecordingPreviewPlayer(postbox: chatInteraction.interactionContext.account.postbox, preview: preview, trimRange: trimRange)
            player.onUpdate = { [weak self] in
                self?.refreshScrubber()
            }
            previewPlayer = player
        }
        refreshScrubber()
    }

    func updateTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        guard !isResuming, !recorder.isPreparingSubmission else { return }
        guard let preview, preview.duration.isFinite, preview.duration > 0 else { return }
        let range = RecordingTrimState(duration: preview.duration, range: range).range
        recorder.analyticsRecordingJourney?.trimChanged(changed: trimRange != range, committed: applied)
        trimRange = range
        recorder.updateTrimRange(range)
        recorder.updatePreviewTrim(range, updatedEnd: updatedEnd, applied: applied)
        if let previewPlayer {
            previewPlayer.updateTrim(range, updatedEnd: updatedEnd, applied: applied)
        } else {
            refreshScrubber()
        }
    }

    private func tearDownPlayback() {
        previewPlayer = nil
        setVideo(path: nil, placeholder: nil)
    }

    private func resetPreviewState() {
        previewGeneration = UUID()
        resumeDisposable.set(nil)
        setResuming(false)
        previewDisposable.set(nil)
        tearDownPlayback()
        preview = nil
    }

    private func resumeRecording() {
        guard let parent, preview != nil, isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else {
            return
        }
        if recorder.isTrimmed {
            let generation = previewGeneration
            let range = recorder.trimRange
            recorder.analyticsRecordingJourney?.step(.openConfirmation)
            let presentation = (recorder.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
            verifyAlert_button(for: parent, information: L.chatInput.recordingViewResumeDiscardTrimmed, ok: L.chatInput.recordingViewResume, cancel: L.modal.cancel, successHandler: { [weak self] _ in
                guard let self, self.previewGeneration == generation, self.recorder.trimRange == range else { return }
                self.resumeAfterConfirm()
            }, cancelHandler: { [weak self] in
                self?.recorder.analyticsRecordingJourney?.step(.cancelConfirmation)
            }, onDeinit: {
                presentation.end()
            })
        } else {
            resumeAfterConfirm()
        }
    }

    private func resumeAfterConfirm() {
        guard let preview, isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else { return }
        previewGeneration = UUID()
        let generation = previewGeneration
        previewDisposable.set(nil)
        setResuming(true)
        tearDownPlayback()
        let request = MetaDisposable()
        resumeDisposable.set(request)
        request.set(recorder.applyTrimAndResume().start(next: { [weak self] success in
            guard let self, self.previewGeneration == generation, !self.isDismissing, !self.recorder.isCancelled else { return }
            if success {
                self.resetPreviewState()
            } else {
                self.setResuming(false)
                self.applyPreview(preview)
                if let parent = self.parent {
                    alert(for: parent, info: L.unscoped.unknownError)
                }
            }
        }))
    }

    private func setResuming(_ value: Bool) {
        isResuming = value
        pauseEnabled = !value && !recorder.isPreparingSubmission
        trimEnabled = !value && !recorder.isPreparingSubmission
        pushPanel(transition: .immediate)
        pushOverlay(transition: .immediate)
    }

    private func updateSubmissionState(_ state: ChatRecordingSubmissionState) {
        guard !isDismissing, !recorder.isCancelled else { return }
        switch state {
        case .idle:
            break
        case .preparing:
            previewGeneration = UUID()
            previewDisposable.set(nil)
            tearDownPlayback()
            pauseEnabled = false
            trimEnabled = false
            onceEnabled = false
            pushPanel(transition: .immediate)
            pushOverlay(transition: .immediate)
        case .failed:
            onceEnabled = true
            setResuming(false)
            loadPreview()
            if let parent {
                alert(for: parent, info: L.unscoped.unknownError)
            }
        }
    }

    func discardRecording() {
        recorder.analyticsRecordingJourney?.cancel()
        resetPreviewState()
        recorder.discard(from: chatInteraction, closingOtherModals: true)
    }

    private func stopAndSend() {
        guard !isResuming, !recorder.isPreparingSubmission else { return }
        recorder.isOneTime = onceSelected
        recorder.analyticsRecordingJourney?.setOneTime(onceSelected)
        recorder.send(from: chatInteraction, via: .release, closingOtherModals: true)
    }

    private func stopAndCancel() {
        guard let parent else { return }
        if state == .fixed {
            recorder.analyticsRecordingJourney?.step(.openConfirmation)
            let presentation = (recorder.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
            verifyAlert_button(for: parent, information: L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, successHandler: { [weak self] _ in
                self?.discardRecording()
            }, cancelHandler: { [weak self] in
                self?.recorder.analyticsRecordingJourney?.step(.cancelConfirmation)
            }, onDeinit: {
                presentation.end()
            })
        } else {
            discardRecording()
        }
    }
}
