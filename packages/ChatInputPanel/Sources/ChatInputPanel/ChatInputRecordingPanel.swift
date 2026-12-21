import ChatCore; import Cocoa; import AppAnalytics
import LoomAppKit; import ColorEquality; import FoundationUtils; import Colors
import SwiftSignalKit; import TelegramTheme; import TelegramUtils; import TelegramMedia; import InAppSettings
import AppTooltips; import InputDataUI; import MediaRecorder
import LoomCore; import LoomUI; import AVFoundation

public protocol ChatVoiceFlightOverlay: AnyObject {
    var view: LoomView { get }
    var blobView: ChatRecordingBlobView { get }
}

final class ChatInputRecordingFlightOverlay: ChatVoiceFlightOverlay {
    let blobView: ChatRecordingBlobView
    private let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }

    init?(frame frameRect: NSRect, blob: ChatRecordingBlobView, environment: LoomUIEnvironment, state: Value) {
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.input.recording.flight", bundle: ChatInputPanelBundle.bundle), environment: environment, account: nil, frame: frameRect, state: ["s": state], media: { element, _ in
            element.style.image == "recording:blob" ? ChatInputHostedView(blob) : nil
        }) else { return nil }
        self.blobView = blob
        self.screen = screen
        screen.view.layer?.masksToBounds = false
    }
}

enum ChatRecorderLockAnimations {
    static let idleData: Data? = Bundle.main.path(forResource: "LockWait", ofType: "json").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
    static let lockData: Data? = Bundle.main.path(forResource: "Lock", ofType: "json").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
    static func colors(_ theme: PresentationTheme) -> [LottieColor] { [LottieColor(keyPath: "", color: theme.colors.text)] }

    static func idle(size: NSSize, colors: [LottieColor]) -> LottieAnimation? {
        idleData.map { LottieAnimation(compressed: $0, key: .init(key: .bundle("LockWait"), size: size), cachePurpose: .none, playPolicy: .loop, maximumFps: 60, colors: colors) }
    }

    static func locking(_ targetFrame: Int32, size: NSSize, colors: [LottieColor]) -> LottieAnimation? {
        guard let data = lockData else { return nil }
        return LottieAnimation(compressed: data, key: .init(key: .bundle("Lock_\(targetFrame)"), size: size), cachePurpose: .none, playPolicy: .loopAt(firstStart: targetFrame, range: targetFrame...targetFrame), maximumFps: 60, colors: colors)
    }
}

final class ChatInputRecordingPanel: NSObject, ChatInputMorphPanel {
    private struct TrimDrag {
        var range: Range<Double>
        var isEnd: Bool
        var width: CGFloat
    }

    let screen: ChatInputPartScreen
    static let dismissFade: Double = 0.18
    private var glassMotion = ChatInputDocumentMotion.immediate
    var glassInset: NSEdgeInsets = NSEdgeInsetsZero
    var sendCenterInWindow: (() -> NSPoint?)?
    let chatInteraction: ChatInteraction
    let recorder: ChatRecordingState

    private let isVideoRecorder: Bool
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme { chatInputResolvedTheme(chatTheme) }
    private let images: ChatInputLoomImageMap
    private var peaksCache: (waveform: AudioWaveform, count: Int, values: Value)?
    private let clock = RecordingTimerClock()
    private let blob: ChatRecordingBlobView
    private let lockIdle = LottiePlayerView(), lockLocking = LottiePlayerView()
    private var overlayWindow: ChatRecorderOverlayWindow?
    private(set) var overlayScreen: ChatInputPartScreen?
    private weak var attachedWindow: Window?

    private var state: ChatRecordingOverlayState
    private var size: NSSize = .zero
    private var startMouseLocation: NSPoint = .zero, sendButtonCenter: NSPoint = .zero
    private var didLayoutOverlay = false, didUpdateSendButtonCenter = false
    private var lockFrame: Int32 = 0
    private var transcribeProgress: CGFloat = 0
    private(set) var isTranscribing = false
    private var didPlayStartFeedback = false, descHold = false
    private var columnAnchor: NSPoint?
    private(set) var isPaused = false
    private var isDismissing = false, overlayHandedOff = false, draggingPreview = false
    private var preview: ChatRecordingPreviewData?
    private(set) var previewPlayer: RecordingPreviewPlayer?
    private(set) var trimRange: Range<Double> = 0 ..< 0
    private var previewGeneration = UUID()
    private var isResuming = false
    private var blinks = 1
    private var morphGlassHidden = false
    private var controlsFade: Double = 0, controlsFadeGeneration = 0

    private(set) var trimDuration: Double = 0
    private var trimPosition: Double = 0, trimPlaying = false
    private var trimDrag: TrimDrag?
    private var videoPath: String?
    private var videoPlaceholder: CGImage?
    private var thumbnails: [CGImage] = []
    private var thumbnailsRequest: (path: String, count: Int, size: NSSize)?
    private var thumbnailsGeneration = UUID()

    private var onceSelected = false, blobFlat = false
    private var blobColor: NSColor?
    private var lastOverlay: Value = .null, lastPanel: Value = .null
    private var lastProgress: Double = .nan

    private let disposable = MetaDisposable(), micLevelDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable(), resumeDisposable = MetaDisposable()
    private let submissionDisposable = MetaDisposable(), thumbnailsDisposable = MetaDisposable()

    private static let recordingCentreDiameter: CGFloat = 60
    private static let controlSize = NSMakeSize(40, 40)

    private var parent: Window? { chatInteraction.context.window }
    private var isRecordingAlive: Bool { !isDismissing && !recorder.isCancelled }
    private var canInteract: Bool { !isResuming && !recorder.isPreparingSubmission }
    private var canEditPreview: Bool { isPaused && canInteract && isRecordingAlive }

    var canTranscribe: Bool {
        !isVideoRecorder && chatInteraction.voiceTranscription != nil && ChatVoiceTranscription.showsRecorderButton(isPaused: isPaused, isSecretChat: chatInteraction.isSecretChat)
    }

    init?(chatInteraction: ChatInteraction, recorder: ChatRecordingState) {
        let context = chatInteraction.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.chatInteraction = chatInteraction
        self.recorder = recorder
        self.isVideoRecorder = recorder.isRoundVideo
        self.state = recorder.isRoundVideo ? .video : .voice
        let side = ChatRecordingBlobAppearance.side(centreDiameter: Self.recordingCentreDiameter)
        let blob = ChatRecordingBlobView(frame: NSMakeRect(0, 0, side, side))
        blob.layer?.zPosition = -1
        self.blob = blob
        let images = ChatInputLoomImageMap(prefix: "chatRecPanel")
        self.images = images
        guard let screen = ChatInputPartScreen(.bundled(id: ChatInputDocumentKinds.recordingPanelID, bundle: ChatInputPanelBundle.bundle), environment: environment, frame: .zero, state: [:], images: images), screen.canAttach else { return nil }
        self.screen = screen
        super.init()
        screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
        screen.role = "recording"
        [lockIdle, lockLocking].forEach { $0.isEventLess = true }
        blobFlat = context.isLite(.blur)
        blob.isFlat = blobFlat
        blob.isDarkAppearance = theme.colors.isDark
        blob.setColor(theme.colors.accent, animated: false)
        blob.startAnimating()
        clock.onValue = { [weak self] in _ = self?.screen.handle("timer", [.int($0)]) }
        clock.update(duration: 0, running: false)
        startIdleLock()

        disposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdpromise.get() |> deliverOnMainQueue).start(next: { [weak self] status, hold in
            guard let self, self.isRecordingAlive else { return }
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
        submissionDisposable.set((recorder.submissionState.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.updateSubmissionState($0) }))
        updateLocalizationAndTheme(theme: theme)
    }

    deinit {
        overlayWindow?.detach()
        clock.stop()
        [disposable, micLevelDisposable, previewDisposable, resumeDisposable, submissionDisposable, thumbnailsDisposable].forEach { $0.dispose() }
    }

    private func pushBoth(transition: ContainedViewLayoutTransition = .immediate) {
        pushPanel(transition: transition)
        pushOverlay(transition: transition)
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        lockFrame = 0
        blob.isDarkAppearance = self.theme.colors.isDark
        let colors = ChatRecorderLockAnimations.colors(self.theme)
        [lockIdle, lockLocking].forEach { $0.setColors(colors) }
        updateInside()
        pushBoth()
    }

    func setWindow(_ window: Window?) {
        guard window !== attachedWindow else { return }
        if let window {
            attachedWindow = window
            showOverlay(window: window)
            blink(true)
        } else if let previous = attachedWindow {
            attachedWindow = nil
            resetPreviewState()
            if isTranscribing { chatInteraction.voiceTranscription?.recordingStopped() }
            previous.removeAllHandlers(for: self)
            hideOverlay()
            blink(false)
        }
        updateDescription(false)
        if attachedWindow != nil, isPaused, preview == nil { loadPreview() }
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
        guard (recorder as? ChatRecordingAudioState)?.startsDictation == true, canTranscribe, attachedWindow != nil, isRecordingAlive else { return }
        startTranscribing()
    }

    private var layout: LoomRecord {
        ChatInputRootPlanner.shared.resolve("recordingBarLayout", [
            loomD(size.width), loomD(size.height), loomD(glassInset.left), loomD(glassInset.right),
            .bool(isPaused), .bool(isTranscribing), loomD(sendButtonCenter.x), didUpdateSendButtonCenter ? loomD(sendButtonCenter.y) : .null
        ], document: screen.documentHost)
    }

    private var trimFrame: NSRect? { ChatInputRootPlanner.rect(layout["trim"]) }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        glassMotion = ChatInputDocumentMotion(transition)
        if let trimFrame { updateThumbnails(size: trimFrame.size) }
        pushPanel(transition: transition)
    }

    func glass(at origin: NSPoint) -> Value {
        ["x": loomD(origin.x), "y": loomD(origin.y), "geometry": .record(layout), "motion": glassMotion.record,
         "transcribing": .bool(isTranscribing), "hidden": .bool(morphGlassHidden)]
    }

    var morphSlots: ChatInputGlassSlots? {
        let plan = layout
        guard let attach = ChatInputRootPlanner.rect(plan["morphAttach"]), let text = ChatInputRootPlanner.rect(plan["glass"]) else { return nil }
        return ChatInputGlassSlots(attach: attach, text: text, voice: ChatInputRootPlanner.rect(plan["voice"]))
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        morphGlassHidden = hidden
        screen.documentHost?.scheduleSync()
    }

    private func updateDescription(_ hold: Bool) {
        guard hold != descHold else { return }
        descHold = hold
        pushPanel(transition: .immediate)
    }

    private func pushPanel(transition: ContainedViewLayoutTransition) {
        guard size.width > 0 else { return }
        let geometry = layout
        let icon = theme.icons[.chatDeleteMessagesActive]
        let status = chatInteraction.recordingMode == .voice ? theme.icons[.chatVoiceRecording] : theme.icons[.chatVideoRecording]
        let facts: Value = [
            "w": loomD(size.width), "h": loomD(size.height), "m": ChatInputButtonsLoomMotion.value(transition),
            "width": loomD(size.width - glassInset.left - glassInset.right), "scale": loomD(System.backingScale),
            "hold": .bool(descHold), "transcribing": .bool(isTranscribing), "canTranscribe": .bool(canTranscribe),
            "attached": .bool(attachedWindow != nil), "statusWidth": loomD(status.backingSize.width),
            "icon": images.replaceSlot("delete", icon), "iw": loomD(icon.backingSize.width), "ih": loomD(icon.backingSize.height),
            "tm": ChatInputDocumentMotion(ChatVoiceTranscription.composerTransition).record
        ]
        let trim = trimRecord(samples: geometry["samples"]?.asInt ?? 0)
        let value = Value.record(ChatInputRootPlanner.shared.resolve("recordingPanel", [
            .record(geometry), facts, trim, lastPanel
        ], document: screen.documentHost, theme: screen.theme, cache: false))
        guard value != lastPanel else { return }
        lastPanel = value
        inCATransaction(animated: transition.isAnimated) { _ = screen.handle("update", [value]) }
    }

    private func trimRecord(samples count: Int) -> Value {
        guard isPaused else { return .null }
        let wave = preview?.waveform
        let peaks: Value
        if let wave, (1 ... 4096).contains(count) {
            if let peaksCache, peaksCache.waveform === wave, peaksCache.count == count {
                peaks = peaksCache.values
            } else {
                peaks = .list(wave.peaks(count: count).map { .double(Double($0)) })
                peaksCache = (wave, count, peaks)
            }
        } else {
            peaks = .list([])
        }
        let thumbs = isVideoRecorder ? thumbnails.enumerated().map { images.replaceSlot("thumb\($0.offset)", $0.element) } : []
        let base = trimDrag?.range ?? trimRange
        return [
            "resuming": .bool(isResuming), "submitting": .bool(recorder.isPreparingSubmission),
            "duration": .double(trimDuration), "position": .double(trimPosition), "playing": .bool(trimPlaying),
            "start": .double(trimRange.lowerBound), "end": .double(trimRange.upperBound),
            "baseStart": .double(base.lowerBound), "baseEnd": .double(base.upperBound), "separator": loomD(.borderSize),
            "thumbs": .list(thumbs), "t": ["video": .bool(isVideoRecorder), "wave": .bool(wave != nil), "peaks": peaks]
        ]
    }

    private var scrubber: Value? {
        guard isPaused, case let .record(panel) = lastPanel else { return nil }
        return panel["trim"]
    }

    private func pushProgress() {
        guard let scrubber, let progress = ChatInputRootPlanner.shared.resolve("recordingProgress", [
            scrubber, .double(trimPosition)
        ], document: screen.documentHost)["x"]?.asDouble, progress != lastProgress else { return }
        lastProgress = progress
        inCATransaction(animated: false) { _ = screen.handle("progress", [.double(progress)]) }
    }

    private func blink(_ on: Bool) {
        let value = on ? abs(blinks) + 1 : -abs(blinks)
        guard value != blinks else { return }
        blinks = value
        _ = screen.handle("blink", [.int(value)])
    }

    func moveTrim(isEnd: Bool, from: Double, to: Double, ended: Bool) {
        guard let trimFrame, canInteract else { trimDrag = nil; return }
        let width = trimFrame.width
        if trimDrag == nil { trimDrag = TrimDrag(range: trimRange, isEnd: isEnd, width: width) }
        guard let drag = trimDrag, drag.isEnd == isEnd, drag.width == width else { trimDrag = nil; pushPanel(transition: .immediate); return }
        if from.isFinite, to.isFinite, from >= 0, from < to, to <= trimDuration, from ..< to != trimRange {
            let range = from ..< to
            trimRange = range
            pushPanel(transition: .immediate)
            pushProgress()
            if !ended { updateTrim(range, updatedEnd: isEnd, applied: false) }
        }
        if ended {
            trimDrag = nil
            pushPanel(transition: .immediate)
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
        guard let scrubber, let parent, let rect = elementWindowRect("rec.trim", in: screen) else { return }
        let x = parent.mouseLocationOutsideOfEventStream.x - rect.minX
        guard x.isFinite, let time = ChatInputRootPlanner.shared.resolve("recordingSeek", [scrubber, loomD(x)], document: screen.documentHost)["time"]?.asDouble else { return }
        previewPlayer?.seek(to: time)
    }

    private func refreshScrubber() {
        guard let preview else { return }
        let state = RecordingTrimState(duration: preview.duration, range: trimRange)
        if trimDuration != state.duration || trimRange != state.range { trimDrag = nil }
        trimDuration = state.duration
        trimRange = state.range
        trimPosition = state.position(previewPlayer?.position ?? trimRange.lowerBound)
        trimPlaying = previewPlayer?.isPlaying ?? false
        pushPanel(transition: .immediate)
        pushProgress()
    }

    private func updateThumbnails(size: NSSize) {
        guard attachedWindow != nil, isVideoRecorder, let path = videoPath, let request = RecordingTrimGeometry.thumbnailRequest(size: size) else { return }
        if let current = thumbnailsRequest, current.path == path, current.count == request.count, current.size == request.pixel { return }
        thumbnailsGeneration = UUID()
        let generation = thumbnailsGeneration
        thumbnailsRequest = (path, request.count, request.pixel)
        let disposable = MetaDisposable()
        thumbnailsDisposable.set(disposable)
        let cell = NSMakeSize(size.width / CGFloat(request.count), size.height)
        if let placeholder = videoPlaceholder, thumbnails.isEmpty {
            thumbnails = Array(repeating: RecordingTrimGeometry.croppedThumbnail(placeholder.blurred, cell: cell), count: request.count)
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

    private func setVideo(path: String?, placeholder: CGImage?) {
        trimDrag = nil
        thumbnailsGeneration = UUID()
        thumbnailsDisposable.set(nil)
        thumbnailsRequest = nil
        thumbnails = []
        videoPath = path
        videoPlaceholder = placeholder
        if let trimFrame { updateThumbnails(size: trimFrame.size) }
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

    private var overlayBlobFrame: NSRect? { elementWindowRect("overlay.box", in: overlayScreen) }

    private func overlayControlVisible(_ name: String) -> Bool {
        guard let presenter = overlayScreen?.presenter, presenter.view.element(id: presenter.prefix + name) != nil,
              case let .record(fades)? = overlayScreen?.value(of: "f"), case let .record(fade)? = fades[name == "transcribe" ? "tr" : name] else { return false }
        return (fade["o"]?.asDouble ?? 0) > 0
    }

    private func overlayMouseInside(_ name: String) -> Bool {
        guard let point = overlayWindow?.mouseLocationOutsideOfEventStream, overlayWindow?.parent != nil, overlayControlVisible(name), let rect = elementWindowRect(name, in: overlayScreen) else { return false }
        return rect.contains(point)
    }

    private var overlayMouseInsideBlob: Bool {
        guard !isTranscribing, !overlayHandedOff, let point = overlayWindow?.mouseLocationOutsideOfEventStream, overlayWindow?.parent != nil, let frame = overlayBlobFrame else { return false }
        return isPaused ? hypot(point.x - frame.midX, point.y - frame.midY) <= blob.centreDiameter / 2 : frame.contains(point)
    }

    private var isMouseOverButton: Bool {
        guard let point = overlayWindow?.mouseLocationOutsideOfEventStream, let frame = overlayBlobFrame else { return false }
        return hypot(point.x - frame.midX, point.y - frame.midY) <= blob.centreDiameter / 2 + 4
    }

    private func layoutFloatingControls(transition: ContainedViewLayoutTransition) {
        if didUpdateSendButtonCenter {
            overlayWindow?.updateFrame()
            if overlayScreen != nil { didLayoutOverlay = true }
        }
        pushOverlay(transition: didUpdateSendButtonCenter ? transition : .immediate)
    }

    private var stateGlyph: CGImage? {
        switch state {
        case .voice: return theme.icons[.chatOverlayVoiceRecording]
        case .video: return theme.icons[.chatOverlayVideoRecording]
        case .fixed: return theme.icons[.send_message_large]
        }
    }

    func pushOverlay(transition: ContainedViewLayoutTransition) {
        guard let overlayScreen, let content = overlayWindow?.contentView else { return }
        let height = content.bounds.height
        let center = sendButtonCenterInOverlaySpace
        var anchor: Value = .null
        if let columnAnchor, let overlayWindow, let window = attachedWindow {
            anchor = loomD(height - overlayWindow.convertPoint(fromScreen: window.convertPoint(toScreen: columnAnchor)).y)
        }
        let value: Value = .record(LoomRecord([
            "w": loomD(content.bounds.width), "h": loomD(height), "m": ChatInputButtonsLoomMotion.value(transition),
            "tm": ChatInputButtonsLoomMotion.value(ChatVoiceTranscription.composerTransition), "scale": loomD(System.backingScale),
            "ready": .bool(didUpdateSendButtonCenter), "cx": loomD(center.x), "cy": loomD(height - center.y), "anchor": anchor,
            "state": .string(state.rawValue), "paused": .bool(isPaused), "transcribing": .bool(isTranscribing),
            "handedOff": .bool(overlayHandedOff), "dismiss": .bool(isDismissing), "fade": .double(controlsFade),
            "videoShape": (recorder as? ChatRecordingVideoState).map { .int(Int($0.shape.rawValue)) } ?? .null, "premium": .bool(chatInteraction.context.isPremium),
            "canPause": .bool(recorder.canPause), "canTranscribe": .bool(canTranscribe),
            "once": .bool(onceSelected), "resuming": .bool(isResuming), "submitting": .bool(recorder.isPreparingSubmission),
            "more": .string(FastSettings.recordingState == .voice ? "voice" : "video"),
        ]))
        guard value != lastOverlay else { return }
        lastOverlay = value
        inCATransaction(animated: transition.isAnimated) { _ = overlayScreen.handle("update", [value]) }
    }

    private func startIdleLock() {
        if let animation = ChatRecorderLockAnimations.idle(size: Self.controlSize, colors: ChatRecorderLockAnimations.colors(theme)) { lockIdle.set(animation) }
    }

    private func perform(_ name: String, _ args: [Value]) {
        switch name {
        case "partDelete":
            if isTranscribing { chatInteraction.voiceTranscription?.perform(.cancel) } else { discardRecording() }
        case "partPlay": previewPlayer?.toggle()
        case "partSeek": performSeek()
        case "partTrimCommit":
            guard trimDuration >= RecordingTrimGeometry.trimmableDuration, canInteract else { return }
            updateTrim(trimRange, updatedEnd: args.first == .bool(true), applied: true)
        case "partTrimDrag":
            guard args.count > 3, let from = args[1].asDouble, let to = args[2].asDouble else { return }
            moveTrim(isEnd: args[0] == .bool(true), from: from, to: to, ended: args[3] == .bool(true))
        case "partRound":
            switch args.first?.asString {
            case "shape":
                if isVideoRecorder, args.count == 2 { _ = VideoRecorderPresentationHooks.shared.currentModal()?.screen.handle("selectVideoShape", [args[1]], directInput: true) }
            case "pause": togglePause()
            case "once": toggleViewOnce()
            case "transcribe":
                guard !isTranscribing else { return }
                if isPaused { transcribeToComposer() } else { startTranscribing() }
            default: break
            }
        case "partDragged":
            guard state != .fixed, !isDismissing, args.count >= 3 else { return }
            transcribeProgress = CGFloat(args[1].asDouble ?? 0)
            updateInside(blobHovered: args[2] == .bool(true))
            guard let index = args[0].asInt, (1...29).contains(index), lockFrame != Int32(index) else { return }
            lockFrame = Int32(index)
            if let animation = ChatRecorderLockAnimations.locking(lockFrame, size: Self.controlSize, colors: ChatRecorderLockAnimations.colors(theme)) { lockLocking.set(animation) }
        case "partLock":
            guard state != .fixed, !isDismissing else { return }
            if let progress = args.first?.asDouble { transcribeProgress = CGFloat(progress) }
            updateInside()
            hold()
        case "partTranscribe":
            guard state != .fixed, !isDismissing else { return }
            beginTranscription()
        case "partMenu":
            let id = args.first?.asString ?? ""
            guard id == "transcribe" || (id == "blob" && canTranscribe), let anchor = overlayScreen?.menuView,
                  let event = overlayScreen?.menuEvent ?? Platform.current.input.nativeEvent else { return }
            ChatInputSendModel.showSendMenu(chatInteraction, dictating: true, recordedAudio: isPaused, event: event, anchor: anchor)
        default: break
        }
    }

    private func showOverlay(window: Window) {
        startMouseLocation = window.mouseLocationOutsideOfEventStream
        overlayWindow?.detach()
        didLayoutOverlay = false
        showControls()
        let overlayWindow = ChatRecorderOverlayWindow(parent: window)
        self.overlayWindow = overlayWindow
        if let content = overlayWindow.contentView, let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI {
            let views: [String: NSView] = ["recording:blob": blob, "recording:lock:idle": lockIdle, "recording:lock:locking": lockLocking]
            if let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.overlay", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: content.bounds, state: [:], media: { element, _ in
                views[element.style.image].map { ChatInputHostedView($0, followsAncestors: true) }
            }) {
                screen.view.layer?.masksToBounds = false
                screen.presenter?.view.tracksPointerInActiveApp = self.isVideoRecorder
                overlayWindow.contentView = screen.view
                screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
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
            guard let self, !self.isTranscribing else { return }
            self.blob.updateLevel(isVideoRecorder ? CGFloat(value) * ChatRecordingBlobAppearance.maxLevel : CGFloat(value))
        }))

        let processMouseUp: (NSEvent) -> KeyHandlerResult = { [weak self] event in self?.processMouseUp(event) ?? .rejected }
        for source in [window, overlayWindow] {
            source.set(mouseHandler: { [weak self, weak source] event in
                guard let self, let source else { return .rejected }
                let convertPresenter = self.overlayControlVisible("transcribe") ? self.overlayScreen?.presenter?.view : nil
                self.overlayWindow?.updateConvertTooltip(at: event.locationInWindow, from: source, presenter: convertPresenter)
                if self.isPaused { return .rejected }
                self.updateInside()
                return isVideoRecorder && source === self.overlayWindow ? .invokeNext : .invoked
            }, with: self, for: .mouseMoved, priority: .modal)
            source.set(mouseHandler: { _ in .invoked }, with: self, for: .leftMouseDown, priority: .modal)
            source.set(mouseHandler: processMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        }
        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            if self.draggingPreview { return .rejected }
            if self.shouldPassMouseEvent(includeNavigation: false) { return .invokeNext }
            if self.state != .fixed { self.handleDrag() }
            return .invoked
        }, with: self, for: .leftMouseDragged, priority: .modal)
        let windowRightMouse: (NSEvent) -> KeyHandlerResult = { [weak self] _ in self?.shouldPassMouseEvent(includeNavigation: false) == true ? .invokeNext : .invoked }
        let overlayRightMouse: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self, self.canTranscribe else { return .invoked }
            return self.isMouseOverButton || self.overlayMouseInside("transcribe") ? .invokeNext : .invoked
        }
        for event: NSEvent.EventType in [.rightMouseDown, .rightMouseUp] {
            window.set(mouseHandler: windowRightMouse, with: self, for: event, priority: .modal)
            overlayWindow.set(mouseHandler: overlayRightMouse, with: self, for: event, priority: .modal)
        }
        if recorder.autohold { hold() }
    }

    private func hideOverlay() {
        clock.stop()
        micLevelDisposable.set(nil)
        overlayWindow?.removeAllHandlers(for: self)
        overlayWindow?.detach()
        if blob.superview != nil, !overlayHandedOff { blob.removeFromSuperview() }
        overlayScreen = nil
        overlayWindow = nil
        lastOverlay = .null
        didLayoutOverlay = false
        didUpdateSendButtonCenter = false
    }

    private func updateInside(blobHovered: Bool? = nil) {
        guard overlayWindow != nil else { return }
        let color = (isPaused || isTranscribing || transcribeProgress > 0.25 || (blobHovered ?? overlayMouseInsideBlob)) ? theme.colors.accent : theme.colors.redUI
        guard color != blobColor else { return }
        blobColor = color
        blob.setColor(color, animated: true)
    }

    func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        isDismissing = true
        if isTranscribing { chatInteraction.voiceTranscription?.recordingStopped() }
        parent?.removeAllHandlers(for: self)
        overlayWindow?.removeAllHandlers(for: self)
        clock.stop()
        micLevelDisposable.set(nil)
        resetPreviewState()
        blink(false)

        let duration: Double = 0.3
        if !isVideoRecorder, !recorder.isCancelled, !isTranscribing, chatInteraction.voiceSendFlightStorage != nil, let blobFrame = overlayBlobFrame, let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
           let parentContent = parent?.contentView, let overlayWindow, let window = parentContent.window {
            let frame = parentContent.convert(window.convertFromScreen(overlayWindow.convertToScreen(blobFrame)), from: nil)
            let flightState: Value = .record(LoomRecord([
                "side": loomD(blob.frame.width), "tp": loomD(transcribeProgress), "state": .string(state.rawValue), "scale": loomD(System.backingScale),
            ]))
            let home = blob.superview
            let homeFrame = blob.frame
            if let flyer = ChatInputRecordingFlightOverlay(frame: frame, blob: blob, environment: environment, state: flightState) {
                parentContent.addSubview(flyer.view, positioned: .above, relativeTo: nil)
                if ChatInputPanelHooks.shared.launchVoiceSendFlight(chatInteraction, flyer) {
                    overlayHandedOff = true
                } else {
                    flyer.view.removeFromSuperview()
                    home?.addSubview(blob)
                    blob.frame = homeFrame
                }
            }
        }

        let hasBlob = overlayScreen != nil && !overlayHandedOff && !isTranscribing
        pushOverlay(transition: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + (hasBlob ? duration : Self.dismissFade)) {
            withExtendedLifetime(self) { completion() }
        }
    }

    private func handleDrag() {
        guard let parent else { return }
        let location = parent.mouseLocationOutsideOfEventStream
        dragged(dx: startMouseLocation.x - location.x, dy: location.y - startMouseLocation.y)
    }

    func dragged(dx: CGFloat, dy: CGFloat) {
        guard state != .fixed, !isDismissing, let overlayScreen else { return }
        var mouse: [Value] = [.null, .null]
        if let point = overlayWindow?.mouseLocationOutsideOfEventStream, let height = overlayWindow?.contentView?.bounds.height {
            mouse = [loomD(point.x), loomD(height - point.y)]
        }
        inRunLoopTransaction { _ = overlayScreen.handle("drag", [loomD(dx), loomD(dy)] + mouse) }
    }

    private func hold(transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)) {
        guard let parent else { return }
        recorder.holdpromise.set(true)
        recorder.analyticsRecordingJourney?.lock()
        state = .fixed
        updateInside()

        let targets: [Window] = [parent] + (overlayWindow.map { [$0] } ?? [])
        var pickingShape = false
        let pickerPosition: (NSEvent) -> Value? = { [weak self] event in
            guard let self, self.isVideoRecorder, let source = event.window, let window = self.overlayWindow, let rect = self.elementWindowRect("shapePicker", in: self.overlayScreen), rect.width > 0 else { return nil }
            let point = window.convertPoint(fromScreen: source.convertPoint(toScreen: event.locationInWindow))
            return rect.contains(point) ? loomD((point.x - rect.minX) / rect.width) : nil
        }
        let processMouseDown: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            pickingShape = pickerPosition(event) != nil
            if pickingShape { return .invoked }
            if self.isVideoRecorder, ChatRecorderOverlayWindow.preview(at: event) != nil { return .invokeNext }
            if LoomModals.find(LoomScreenModal.self) != nil { return .rejected }
            if self.shouldPassMouseEvent(includeNavigation: true) { return .invokeNext }
            if !self.isTranscribing, self.overlayMouseInside("once") || self.overlayMouseInside("pause") || self.overlayMouseInside("transcribe") { return .invokeNext }
            if self.isTranscribing, self.mouseInside("rec.delete") { return .invokeNext }
            if self.isPaused, self.mouseInside("rec.delete") || self.mouseInside("rec.trim") {
                self.draggingPreview = true
                return .invokeNext
            }
            return self.processMouseUp(event)
        }
        let endPreviewDrag: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            self?.draggingPreview = false
            guard pickingShape else { return .rejected }
            pickingShape = false
            if let position = pickerPosition(event) { _ = self?.overlayScreen?.handle("pickerRelease", [position]) }
            return .invoked
        }
        for target in targets {
            target.remove(object: self, for: .leftMouseDown)
            target.remove(object: self, for: .leftMouseUp)
            target.set(mouseHandler: processMouseDown, with: self, for: .leftMouseDown, priority: .modal)
            target.set(mouseHandler: endPreviewDrag, with: self, for: .leftMouseUp, priority: .modal)
        }
        layoutFloatingControls(transition: transition)
        if recorder.canPause, !isTranscribing { showPauseTooltip() }
    }

    private func setGlyphTranscribing(_ transcribing: Bool) {
        blob.isFlat = transcribing || blobFlat
        blob.updateLevel(0)
        if transcribing { blob.stopAnimating() } else if !isPaused { blob.startAnimating() }
        updateInside()
    }

    private func beginTranscription() {
        guard !isTranscribing else { return }
        transcribeProgress = 0
        startTranscribing()
    }

    func transcribeToComposer() {
        guard let transcription = chatInteraction.voiceTranscription, let audio = recorder as? ChatRecordingAudioState, !isResuming else { return }
        transcription.transcribeToComposer(recorder: audio, analyticsContext: recorder.analyticsContext ?? Analytics.shared.unresolvedContext(), journey: recorder.analyticsRecordingJourney, closeRecorder: { [weak self] in
            guard let self, self.isRecordingAlive else { return false }
            self.resetPreviewState()
            self.recorder.discard(from: self.chatInteraction, closingOtherModals: true)
            return true
        })
    }

    func startTranscribing() {
        guard ChatVoiceTranscription.isLiveDictationEnabled, !isTranscribing, let transcription = chatInteraction.voiceTranscription, let audio = recorder as? ChatRecordingAudioState else { return }
        let buttonOrigin = audio.startsDictation ? nil : dictationButtonOrigin()
        isTranscribing = true
        let transition = ChatVoiceTranscription.composerTransition
        inCATransaction(animated: false) {
            setGlyphTranscribing(true)
            if state != .fixed { hold(transition: transition) } else { layoutFloatingControls(transition: transition) }
            updateDescription(true)
            updateLayout(size: size, transition: .immediate)
            if buttonOrigin != nil { fadeDictationControls(transition: transition) } else { overlayWindow?.detach() }
            transcription.start(analyticsContext: recorder.analyticsContext ?? Analytics.shared.unresolvedContext(), journey: recorder.analyticsRecordingJourney, audio: .recording(audio), onEnd: { [weak self] in
                self?.endTranscribing()
            })
            if let buttonOrigin { transcription.animateButton(from: buttonOrigin) }
        }
        pushOverlay(transition: .immediate)
    }

    private func dictationButtonOrigin() -> ChatDictationButtonOrigin? {
        guard let overlayWindow, overlayWindow.parent != nil else { return nil }
        let diameter = blob.centreDiameter
        guard diameter > 0, let frame = overlayBlobFrame else { return nil }
        let circle = NSRect(x: frame.midX - diameter / 2, y: frame.midY - diameter / 2, width: diameter, height: diameter)
        return ChatDictationButtonOrigin(screenFrame: overlayWindow.convertToScreen(circle), icon: stateGlyph)
    }

    private func fadeDictationControls(transition: ContainedViewLayoutTransition) {
        guard let overlayWindow else { return }
        guard transition.isAnimated, !chatInteraction.context.isLite(.animations), overlayScreen != nil else {
            overlayWindow.detach()
            return
        }
        controlsFade = transition.duration
        let fading = controlsFadeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + transition.duration) { [weak self, weak overlayWindow] in
            guard let self, self.isTranscribing, self.controlsFadeGeneration == fading, self.overlayWindow === overlayWindow else { return }
            overlayWindow?.detach()
        }
    }

    private func showControls() {
        controlsFade = 0
        controlsFadeGeneration &+= 1
    }

    private func endTranscribing() {
        guard isTranscribing, isRecordingAlive else { return }
        isTranscribing = false
        if (recorder as? ChatRecordingAudioState)?.startsDictation == true { return recorder.discard(from: chatInteraction) }
        setGlyphTranscribing(false)
        showControls()
        overlayWindow?.attach()
        transcribeProgress = 0
        let spring: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)
        layoutFloatingControls(transition: spring)
        updateLayout(size: size, transition: spring)
    }

    private func shouldPassMouseEvent(includeNavigation: Bool) -> Bool {
        guard includeNavigation || isTranscribing, let parent, let contentView = parent.contentView else { return false }
        let point = parent.mouseLocationOutsideOfEventStream
        if includeNavigation, ChatInputPanelHooks.shared.isRecordingNavigationHit(parent, point) { return true }
        guard isTranscribing else { return false }
        var view = contentView.hitTest(point)
        while let current = view {
            if let input = ChatInputView.owner(of: current) { return input.document == nil || input.fieldContains(windowPoint: point) }
            view = current.superview
        }
        return false
    }

    private func showPauseTooltip() {
        getAppTooltipLimited(for: .pauseRecording, callback: { value in
            delay(0.35, closure: { [weak self] in
                guard let self, let presenter = self.overlayScreen?.presenter, let element = presenter.view.element(id: "pause") else { return }
                LoomTooltip.show(at: .init(view: presenter.view, rect: presenter.view.rect(of: element)), text: value)
            })
        })
    }

    private func processMouseUp(_ event: NSEvent) -> KeyHandlerResult {
        let insideSend = !isTranscribing && overlayMouseInsideBlob
        let insidePreview = isVideoRecorder && ChatRecorderOverlayWindow.preview(at: event) != nil
        let plan = ChatInputRootPlanner.shared.resolve("recordingRelease", [
            .bool(isTranscribing), .bool(insideSend), .bool(isPaused), .bool(insidePreview),
        ], document: screen.documentHost)
        switch plan["action"]?.asString {
        case "edit": chatInteraction.voiceTranscription?.perform(.edit)
        case "send": stopAndSend()
        case "cancel": stopAndCancel()
        case "preview":
            draggingPreview = true
            return .invokeNext
        default: return .rejected
        }
        return .invoked
    }

    func togglePause() {
        guard canInteract, overlayControlVisible("pause"), isRecordingAlive else { return }
        if isPaused { resumeRecording() } else { recorder.pause() }
    }

    func toggleViewOnce() {
        guard overlayControlVisible("once"), isRecordingAlive, !recorder.isPreparingSubmission else { return }
        onceSelected.toggle()
        recorder.isOneTime = onceSelected
        recorder.analyticsRecordingJourney?.setOneTime(onceSelected)
        pushOverlay(transition: .immediate)
    }

    private func updatePaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused {
            blink(false)
            blob.updateLevel(0)
            blob.stopAnimating()
            loadPreview()
        } else {
            resetPreviewState()
            blink(true)
            if !isTranscribing { blob.startAnimating() }
        }
        updateInside()
        layoutFloatingControls(transition: .animated(duration: 0.3, curve: .spring))
        updateLayout(size: size, transition: .immediate)
    }

    private func loadPreview() {
        guard attachedWindow != nil, canEditPreview else { return }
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
        guard canEditPreview, let preview, preview.duration.isFinite, preview.duration > 0 else { return }
        self.preview = preview
        recorder.analyticsRecordingJourney?.previewReady()
        trimRange = RecordingTrimState(duration: preview.duration, range: recorder.trimRange).range
        recorder.updateTrimRange(trimRange, duration: preview.duration)
        if isVideoRecorder {
            setVideo(path: preview.path, placeholder: preview.thumb)
        } else {
            let player = RecordingPreviewPlayer(postbox: chatInteraction.context.account.postbox, preview: preview, trimRange: trimRange)
            player.onUpdate = { [weak self] in self?.refreshScrubber() }
            previewPlayer = player
        }
        refreshScrubber()
    }

    func updateTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        guard canInteract, let preview, preview.duration.isFinite, preview.duration > 0 else { return }
        let range = RecordingTrimState(duration: preview.duration, range: range).range
        recorder.analyticsRecordingJourney?.trimChanged(changed: trimRange != range, committed: applied)
        trimRange = range
        recorder.updateTrimRange(range)
        recorder.updatePreviewTrim(range, updatedEnd: updatedEnd, applied: applied)
        if let previewPlayer { previewPlayer.updateTrim(range, updatedEnd: updatedEnd, applied: applied) } else { refreshScrubber() }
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

    private func recordingFeedback(_ kind: String, requested: Bool) -> Value? {
        ChatInputRootPlanner.shared.resolve("recordingFeedback", [.string(kind), .bool(requested)], document: screen.documentHost, cache: false)["prompt"]
    }

    private func confirmWithAnalytics(parent: Window, prompt: Value, onConfirm: @escaping () -> Void) {
        recorder.analyticsRecordingJourney?.step(.openConfirmation)
        let presentation = (recorder.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        LoomAsk.present(for: parent, spec: prompt, appName: appName, images: nil, closed: { presentation.end() }) { [weak self] answer in
            if case let .record(result) = answer, result["ok"]?.isTruthy == true {
                onConfirm()
            } else {
                self?.recorder.analyticsRecordingJourney?.step(.cancelConfirmation)
            }
        }
    }

    private func showRecordingFailure() {
        guard let parent, let prompt = recordingFeedback("failure", requested: true), case .record = prompt else { return }
        LoomAsk.present(for: parent, spec: prompt, appName: appName, images: nil) { _ in }
    }

    private func resumeRecording() {
        guard let parent, preview != nil, canEditPreview, let prompt = recordingFeedback("resume", requested: recorder.isTrimmed) else { return }
        if case .record = prompt {
            let generation = previewGeneration, range = recorder.trimRange
            confirmWithAnalytics(parent: parent, prompt: prompt) { [weak self] in
                guard let self, self.previewGeneration == generation, self.recorder.trimRange == range else { return }
                self.resumeAfterConfirm()
            }
        } else if prompt == .null, !recorder.isTrimmed {
            resumeAfterConfirm()
        }
    }

    private func resumeAfterConfirm() {
        guard let preview, canEditPreview else { return }
        previewGeneration = UUID()
        let generation = previewGeneration
        previewDisposable.set(nil)
        setResuming(true)
        tearDownPlayback()
        let request = MetaDisposable()
        resumeDisposable.set(request)
        request.set(recorder.applyTrimAndResume().start(next: { [weak self] success in
            guard let self, self.previewGeneration == generation, self.isRecordingAlive else { return }
            if success {
                self.resetPreviewState()
            } else {
                self.setResuming(false)
                self.applyPreview(preview)
                self.showRecordingFailure()
            }
        }))
    }

    private func setResuming(_ value: Bool) {
        isResuming = value
        pushBoth()
    }

    private func updateSubmissionState(_ state: ChatRecordingSubmissionState) {
        guard isRecordingAlive else { return }
        switch state {
        case .idle: break
        case .preparing:
            previewGeneration = UUID()
            previewDisposable.set(nil)
            tearDownPlayback()
            pushBoth()
        case .failed:
            setResuming(false)
            loadPreview()
            showRecordingFailure()
        }
    }

    func discardRecording() {
        recorder.analyticsRecordingJourney?.cancel()
        resetPreviewState()
        recorder.discard(from: chatInteraction, closingOtherModals: true)
    }

    private func stopAndSend() {
        guard canInteract else { return }
        recorder.isOneTime = onceSelected
        recorder.analyticsRecordingJourney?.setOneTime(onceSelected)
        recorder.send(from: chatInteraction, via: .release, closingOtherModals: true)
    }

    private func stopAndCancel() {
        guard let parent, let prompt = recordingFeedback("discard", requested: state == .fixed) else { return }
        if case .record = prompt {
            confirmWithAnalytics(parent: parent, prompt: prompt) { [weak self] in self?.discardRecording() }
        } else if prompt == .null, state != .fixed {
            discardRecording()
        }
    }
}
