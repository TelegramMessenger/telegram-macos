import ChatCore; import PlatformServices; import AppAnalytics
import FoundationUtils; import Colors
import SwiftSignalKit; import TelegramTheme; import TelegramUtils; import TelegramMedia; import InAppSettings; import OnDeviceSpeech
import AppTooltips; import InputDataUI; import MediaRecorder
import LoomCore; import LoomTelegram; import LoomUI; import Foundation

enum ChatRecordingOverlayState: String { case voice, video, fixed }

public struct ChatDictationButtonOrigin {
    public let screenFrame: CGRect
    public let icon: LoomPixelImage?
}

struct ChatRecordingConvertTooltip {
    private var isHovering = false

    mutating func update(at location: CGPoint, in source: PlatformWindow, presenter: LoomView?) {
        guard let presenter, let button = presenter.element(id: "transcribe"), let window = presenter.handlerWindow else {
            isHovering = false
            return
        }
        let frame = presenter.rect(of: button), isInside = frame.contains(presenter.convert(window.point(location, from: source), from: nil))
        guard isInside != isHovering else { return }
        isHovering = isInside
        if isInside { LoomTooltip.show(at: .init(view: presenter, rect: frame), text: L.chat.inputDictationStart, alignment: .leading) }
    }
}

final class ChatInputRecordingPanel {
    private struct BarFacts: LoomEncodableRecord {
        let paused, transcribing, hold, canTranscribe, attached, dismissing, resuming, submitting, video: Bool
        let scale, statusWidth, iw, ih, separator: CGFloat, icon, wave: Value, thumbs: [Value]
    }
    private struct OverlayFacts: LoomEncodableRecord {
        let w, h, scale, cx, cy: CGFloat, anchor: CGFloat?, fade: Double, mx, my, m: Value, state, more: String, videoShape: Int?
        let flat, ready, paused, transcribing, handedOff, dismiss, premium, canPause, canTranscribe, once, resuming, submitting: Bool
    }

    let screen: ChatInputPartScreen
    static let dismissFade: Double = 0.18
    private var barFrame, trimFrame: NSRect?
    let chatInteraction: ChatInteraction
    let recorder: ChatRecordingState

    private let isVideoRecorder: Bool
    var chatTheme: TelegramPresentationTheme? { didSet { pushBoth() } }
    private var theme: TelegramPresentationTheme { chatInputResolvedTheme(chatTheme) }
    private let images: ChatInputLoomImageMap
    private var waveform: Value = .null
    private var overlayWindow: OverlayWindow?, convertTooltip = ChatRecordingConvertTooltip()
    private(set) var overlayScreen: ChatInputPartScreen?
    private weak var attachedWindow: HandlerWindow?

    private var state: ChatRecordingOverlayState
    private var startMouseLocation: NSPoint = .zero, sendButtonCenter: NSPoint = .zero
    private var didLayoutOverlay = false, didUpdateSendButtonCenter = false
    private(set) var isTranscribing = false
    private var didPlayStartFeedback = false, observes = false
    private var columnAnchor: NSPoint?
    private(set) var isPaused = false
    private var isDismissing = false, overlayHandedOff = false, draggingPreview = false
    private var preview: ChatRecordingPreviewData?
    private(set) var previewPlayer: RecordingPreviewPlayer?
    private(set) var timeline = LoomRecord()
    var trimRange: Range<Double> { (timeline["start"]?.asDouble ?? 0) ..< (timeline["end"]?.asDouble ?? 0) }
    private var previewGeneration = UUID()
    private var isResuming = false
    private var controlsFade: Double = 0, controlsFadeGeneration = 0

    private var videoPath: String?
    private var videoPlaceholder: LoomPixelImage?
    private var thumbnails: [LoomPixelImage] = []
    private var thumbnailsRequest: (path: String, count: Int, size: NSSize)?
    private var thumbnailsGeneration = UUID()

    private var onceSelected = false
    private var lastOverlay: Value = .null

    private let disposable = MetaDisposable(), micLevelDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable(), resumeDisposable = MetaDisposable()
    private let submissionDisposable = MetaDisposable(), thumbnailsDisposable = MetaDisposable(), lockDisposable = MetaDisposable()
    private weak var lockedWindow: HandlerWindow?

    private var parent: HandlerWindow? { chatInteraction.context.window }
    private var isRecordingAlive: Bool { !isDismissing && !recorder.isCancelled }
    private var canInteract: Bool { !isResuming && !recorder.isPreparingSubmission }
    private var canEditPreview: Bool { isPaused && canInteract && isRecordingAlive }

    var canTranscribe: Bool {
        !isVideoRecorder && chatInteraction.voiceTranscription != nil && ChatVoiceTranscription.showsRecorderButton(isPaused: isPaused, isSecretChat: chatInteraction.isSecretChat)
    }

    init(chatInteraction: ChatInteraction, recorder: ChatRecordingState) {
        self.chatInteraction = chatInteraction
        self.recorder = recorder
        self.isVideoRecorder = recorder.isRoundVideo
        self.state = recorder.isRoundVideo ? .video : .voice
        let images = ChatInputLoomImageMap(prefix: "chatRecPanel")
        self.images = images
        screen = ChatInputPartScreen(kind: "recording.panel", state: [:], images: images)
        screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
        submissionDisposable.set((recorder.submissionState.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.updateSubmissionState($0) }))
        lockDisposable.set((chatInteraction.context.sharedContext.isPasscodeLocked |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] in self?.setLocked($0) }))
    }

    private func setLocked(_ locked: Bool) {
        guard locked else {
            guard let window = lockedWindow else { return }
            lockedWindow = nil
            setWindow(window)
            if isRecordingAlive, !recorder.autohold { hold() }
            return
        }
        guard let window = attachedWindow, isRecordingAlive else { return }
        if !isPaused, !isTranscribing {
            guard recorder.canPause else { return discardRecording() }
            recorder.pause()
        }
        recorder.holdpromise.set(true)
        state = .fixed
        setWindow(nil)
        lockedWindow = window
    }

    private func observe() {
        guard !observes else { return }
        observes = true
        disposable.set((recorder.status |> deliverOnMainQueue).start(next: { [weak self] status in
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
                self.updateClock(duration, running: true)
                self.updatePaused(false)
            case let .paused(duration):
                if duration > 0 {
                    self.recorder.analyticsRecordingJourney?.paused()
                    self.updateClock(duration, running: false)
                    self.updatePaused(true)
                }
            case let .interrupted(problem, duration):
                self.interrupted(problem, duration: duration)
            }
        }))
    }

    deinit {
        overlayWindow?.detach()
        [disposable, micLevelDisposable, previewDisposable, resumeDisposable, submissionDisposable, thumbnailsDisposable, lockDisposable].forEach { $0.dispose() }
    }

    private func updateClock(_ duration: Double?, running: Bool) {
        screen.documentHost?.drive("recordingClock", [duration.map { .double($0) } ?? .null, .bool(running), composerNow])
    }

    private func pushBoth() {
        push()
        pushOverlay()
    }

    func setWindow(_ window: HandlerWindow?) {
        if window == nil { lockedWindow = nil }
        guard window !== attachedWindow, lockedWindow == nil else { return }
        if let window {
            attachedWindow = window
            showOverlay(window: window)
            observe()
        } else if let previous = attachedWindow {
            attachedWindow = nil
            resetPreviewState()
            if isTranscribing { chatInteraction.voiceTranscription?.recordingStopped() }
            previous.removeAllHandlers(for: self)
            hideOverlay()
        }
        push()
        if attachedWindow != nil, isPaused, preview == nil { loadPreview() }
    }

    func place(_ bar: LoomRecord, motion: Value) {
        barFrame = bar.inputFrame("frame")
        trimFrame = ChatInputRootPlanner.rect(bar["trim"])
        updateThumbnails()
        updateSendButtonCenter(NSPoint(x: bar.length("centerX"), y: bar.length("centerY")), motion: motion)
    }

    func updateSendButtonCenter(_ center: NSPoint, motion: Value) {
        sendButtonCenter = center
        didUpdateSendButtonCenter = true
        layoutFloatingControls(didLayoutOverlay ? motion : .null)
    }

    func updateColumnAnchor(_ anchor: NSPoint?, motion: Value) {
        columnAnchor = anchor
        layoutFloatingControls(motion)
    }

    func startDictation() {
        guard (recorder as? ChatRecordingAudioState)?.startsDictation == true, canTranscribe, attachedWindow != nil, isRecordingAlive else { return }
        startTranscribing()
    }

    @discardableResult
    private func push(_ motion: Value = .null) -> LoomRecord {
        guard let document = screen.documentHost else { return [:] }
        let icon = theme.icons[.chatDeleteMessagesActive]
        let status = chatInteraction.recordingMode == .voice ? theme.icons[.chatVoiceRecording] : theme.icons[.chatVideoRecording]
        let facts = BarFacts(
            paused: isPaused, transcribing: isTranscribing, hold: state == .fixed, canTranscribe: canTranscribe, attached: attachedWindow != nil,
            dismissing: isDismissing, resuming: isResuming, submitting: recorder.isPreparingSubmission, video: isVideoRecorder,
            scale: System.backingScale, statusWidth: status.backingSize.width, iw: icon.backingSize.width, ih: icon.backingSize.height, separator: .borderSize,
            icon: images.replaceSlot("delete", icon), wave: waveform,
            thumbs: thumbnails.enumerated().map { images.replaceSlot("thumb\($0.offset)", $0.element) })
        let plan = document.drive("recorder", [facts.loomValue, motion])
        document.glassChanged(immediate: false)
        let trim = ChatInputRootPlanner.rect(plan["trim"])
        guard trim != trimFrame else { return plan }
        trimFrame = trim
        updateThumbnails()
        return plan
    }

    func updateTimeline(_ name: String, _ event: Value = .null) {
        guard let document = screen.documentHost else { return }
        timeline = document.drive("recordingTimeline", [.string(name), event])
        let range = trimRange, updatedEnd = timeline["isEnd"]?.isTruthy == true
        if let effect = timeline["effect"]?.asString, preview != nil {
            recorder.analyticsRecordingJourney?.trimChanged(changed: timeline["moved"]?.isTruthy == true, committed: effect == "commit")
            recorder.updateTrimRange(range)
            recorder.updatePreviewTrim(range, updatedEnd: updatedEnd, applied: effect == "commit")
            previewPlayer?.updateTrim(range, updatedEnd: updatedEnd, applied: effect == "commit")
        }
    }

    private func elementWindowRect(_ id: String, in screen: ChatInputPartScreen?) -> NSRect? {
        guard let presenter = screen?.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + id) else { return nil }
        return presenter.view.convert(presenter.view.rect(of: element), to: nil)
    }

    private func mouseInside(_ id: String) -> Bool {
        guard let parent, let rect = elementWindowRect(id, in: screen) else { return false }
        return rect.contains(parent.pointerLocation)
    }

    private func updateThumbnails() {
        guard let size = trimFrame?.size, attachedWindow != nil, isVideoRecorder, let path = videoPath, let request = RecordingTrimGeometry.thumbnailRequest(size: size) else { return }
        if let current = thumbnailsRequest, current.path == path, current.count == request.count, current.size == request.pixel { return }
        thumbnailsGeneration = UUID()
        let generation = thumbnailsGeneration
        thumbnailsRequest = (path, request.count, request.pixel)
        let disposable = MetaDisposable()
        thumbnailsDisposable.set(disposable)
        let cell = NSMakeSize(size.width / CGFloat(request.count), size.height)
        if let placeholder = videoPlaceholder, thumbnails.isEmpty {
            thumbnails = Array(repeating: RecordingTrimGeometry.croppedThumbnail(placeholder.blurred, cell: cell), count: request.count)
            push()
        }
        disposable.set((videoFileScrubberThumbs(path: path, size: request.size, count: request.count) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.attachedWindow != nil, self.isVideoRecorder, self.thumbnailsGeneration == generation, !value.0.isEmpty else { return }
            let cell = NSMakeSize(size.width / CGFloat(value.0.count), size.height)
            self.thumbnails = value.0.map { RecordingTrimGeometry.croppedThumbnail($0, cell: cell) }
            self.push()
        }))
    }

    private func setVideo(path: String?, placeholder: LoomPixelImage?) {
        thumbnailsGeneration = UUID()
        thumbnailsDisposable.set(nil)
        thumbnailsRequest = nil
        thumbnails = []
        videoPath = path
        videoPlaceholder = placeholder
        updateThumbnails()
        push()
    }

    private var sendButtonCenterInOverlaySpace: NSPoint {
        guard let overlayWindow else { return sendButtonCenter }
        if let presenter = screen.presenter, let window = presenter.view.hostWindow, let element = presenter.view.element(id: presenter.prefix + "rec.root") {
            let rect = presenter.view.rect(of: element)
            let point = presenter.view.convert(NSPoint(x: rect.minX + sendButtonCenter.x, y: rect.minY + sendButtonCenter.y), to: nil)
            return overlayWindow.point(point, from: window)
        }
        if let document = screen.documentHost, let barFrame, let window = attachedWindow {
            let bar = document.canvasRect(forComposer: barFrame)
            return overlayWindow.point(document.view.convert(NSPoint(x: bar.minX + sendButtonCenter.x, y: bar.minY + sendButtonCenter.y), to: nil), from: window)
        }
        return sendButtonCenter
    }

    private func overlayControlVisible(_ name: String) -> Bool {
        guard let presenter = overlayScreen?.presenter, presenter.view.element(id: presenter.prefix + name) != nil,
              case let .record(fades)? = overlayScreen?.value(of: "f"), case let .record(fade)? = fades[name == "transcribe" ? "tr" : name] else { return false }
        return (fade["o"]?.asDouble ?? 0) > 0
    }

    private func overlayMouseInside(_ name: String) -> Bool {
        guard let point = overlayWindow?.pointerLocation, overlayWindow?.isAttached == true, overlayControlVisible(name), let rect = elementWindowRect(name, in: overlayScreen) else { return false }
        return rect.contains(point)
    }

    private func distanceFromTop(_ point: NSPoint, of content: PlatformHost) -> CGFloat {
        let y = content.point(point, fromHost: nil).y
        return content.isFlipped ? y : content.bounds.height - y
    }

    private var overlayPointer: [Value] {
        guard let overlayWindow, overlayWindow.isAttached, let content = overlayWindow.contentHost else { return [.null, .null] }
        return [loomD(overlayWindow.pointerLocation.x), loomD(distanceFromTop(overlayWindow.pointerLocation, of: content))]
    }

    @discardableResult
    private func pointerHits(_ part: String) -> Bool {
        _ = overlayScreen?.handle("pointer", overlayPointer)
        guard case let .record(drag)? = overlayScreen?.value(of: "d") else { return false }
        return drag[part]?.isTruthy == true
    }

    private func layoutFloatingControls(_ motion: Value = .null) {
        if didUpdateSendButtonCenter {
            overlayWindow?.followHost()
            if overlayScreen != nil { didLayoutOverlay = true }
        }
        pushOverlay(didUpdateSendButtonCenter ? motion : .null)
    }

    private var stateGlyph: LoomPixelImage? {
        switch state {
        case .voice: return theme.icons[.chatOverlayVoiceRecording]
        case .video: return theme.icons[.chatOverlayVideoRecording]
        case .fixed: return theme.icons[.send_message_large]
        }
    }

    func pushOverlay(_ motion: Value = .null) {
        guard let overlayScreen, let content = overlayWindow?.contentHost else { return }
        let center = sendButtonCenterInOverlaySpace
        var anchor: CGFloat?
        if let columnAnchor, let overlayWindow, let window = attachedWindow {
            anchor = distanceFromTop(overlayWindow.point(columnAnchor, from: window), of: content)
        }
        let pointer = overlayPointer
        let value = OverlayFacts(
            w: content.bounds.width, h: content.bounds.height, scale: System.backingScale, cx: center.x, cy: distanceFromTop(center, of: content), anchor: anchor, fade: controlsFade,
            mx: pointer[0], my: pointer[1], m: motion,
            state: state.rawValue, more: FastSettings.recordingState == .voice ? "voice" : "video", videoShape: (recorder as? ChatRecordingVideoState).map { Int($0.shape.rawValue) },
            flat: chatInteraction.context.isLite(.blur), ready: didUpdateSendButtonCenter, paused: isPaused, transcribing: isTranscribing, handedOff: overlayHandedOff,
            dismiss: isDismissing, premium: chatInteraction.context.isPremium, canPause: recorder.canPause, canTranscribe: canTranscribe, once: onceSelected,
            resuming: isResuming, submitting: recorder.isPreparingSubmission).loomValue
        guard value != lastOverlay else { return }
        lastOverlay = value
        inCATransaction(animated: motion != .null) { _ = overlayScreen.handle("update", [value]) }
    }

    private func perform(_ name: String, _ args: [Value]) {
        switch name {
        case "partDelete":
            if isTranscribing { chatInteraction.voiceTranscription?.perform(.cancel) } else { discardRecording() }
        case "partPlay": previewPlayer?.toggle()
        case "partSeek":
            if let time = args.first?.asDouble { previewPlayer?.seek(to: time) }
        case "partTrimCommit": updateTimeline("commit", ["isEnd": args.first ?? .null])
        case "partTrimDrag":
            guard args.count > 4 else { return }
            updateTimeline("drag", ["isEnd": args[0], "from": args[1], "to": args[2], "ended": args[3], "w": args[4]])
        case "partRound":
            switch args.first?.asString {
            case "shape":
                if isVideoRecorder, args.count == 2 { _ = VideoRecorderModal.current?.screen.handle("selectVideoShape", [args[1]], directInput: true) }
            case "pause": togglePause()
            case "once": toggleViewOnce()
            case "transcribe":
                guard !isTranscribing else { return }
                if isPaused { transcribeToComposer() } else { startTranscribing() }
            default: break
            }
        case "partLock":
            guard state != .fixed, !isDismissing else { return }
            hold()
        case "partTranscribe":
            guard state != .fixed, !isDismissing else { return }
            beginTranscription()
        case "partMenu":
            let id = args.first?.asString ?? ""
            guard id == "transcribe" || (id == "blob" && canTranscribe), let anchor = overlayScreen?.menuView,
                  let event = overlayScreen?.menuEvent ?? Platform.current.input.currentEvent else { return }
            ChatInputSendModel.showSendMenu(chatInteraction, dictating: true, recordedAudio: isPaused, event: event, anchor: anchor)
        default: break
        }
    }

    private func showOverlay(window: HandlerWindow) {
        startMouseLocation = window.pointerLocation
        overlayWindow?.detach()
        didLayoutOverlay = false
        showControls()
        guard let overlayWindow = Hosts.current.overlayWindow(over: window, margin: 120) else { return }
        self.overlayWindow = overlayWindow
        if let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI {
            if let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.overlay", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: CGRect(origin: .zero, size: overlayWindow.frame.size), state: [:]) {
                screen.view.layer?.masksToBounds = false
                screen.presenter?.view.tracksPointerInActiveApp = self.isVideoRecorder
                overlayWindow.show(screen.view)
                screen.onEvent = { [weak self] name, args in self?.perform(name, Array(args.dropFirst())) }
                overlayScreen = screen
                lastOverlay = .null
            }
        }
        overlayWindow.attach()
        layoutFloatingControls()

        let isVideoRecorder = self.isVideoRecorder
        micLevelDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            _ = self.overlayScreen?.handle("level", [.double(Double(value))])
        }))

        let processMouseUp: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in self?.processMouseUp(event) ?? .rejected }
        for source: HandlerWindow in [window, overlayWindow] {
            source.set(.mouseMoved, with: self, priority: .modal) { [weak self, weak source] event in
                guard let self, let source else { return .rejected }
                self.convertTooltip.update(at: event.locationInWindow, in: source, presenter: self.overlayControlVisible("transcribe") ? self.overlayScreen?.presenter?.view : nil)
                if self.isPaused { return .rejected }
                self.pointerHits("inside")
                return isVideoRecorder && self.overlayScreen?.view.hostWindow === source ? .invokeNext : .invoked
            }
            source.set(.mouseDown, with: self, priority: .modal) { _ in .invoked }
            source.set(.mouseUp, with: self, priority: .modal, processMouseUp)
        }
        window.set(.mouseDragged, with: self, priority: .modal) { [weak self] _ in
            guard let self else { return .rejected }
            if self.draggingPreview { return .rejected }
            if self.shouldPassMouseEvent(includeNavigation: false) { return .invokeNext }
            if self.state != .fixed { self.handleDrag() }
            return .invoked
        }
        let rightMouse: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .invoked }
            let opensMenu = self.canTranscribe && (self.pointerHits("over") || self.overlayMouseInside("transcribe"))
            return opensMenu || self.shouldPassMouseEvent(includeNavigation: false) ? .invokeNext : .invoked
        }
        for source: HandlerWindow in [window, overlayWindow] {
            for event: PlatformEventKind in [.rightMouseDown, .rightMouseUp] { source.set(event, with: self, priority: .modal, rightMouse) }
        }
        if recorder.autohold { hold() }
    }

    private func hideOverlay() {
        updateClock(nil, running: false)
        micLevelDisposable.set(nil)
        overlayWindow?.removeAllHandlers(for: self)
        overlayWindow?.detach()
        convertTooltip = ChatRecordingConvertTooltip()
        overlayScreen = nil
        overlayWindow = nil
        lastOverlay = .null
        didLayoutOverlay = false
        didUpdateSendButtonCenter = false
    }

    private func isOverPreview(_ event: PlatformInputEvent) -> Bool {
        guard let view = VideoRecorderModal.current?.screen.loomView, let point = view.handlerWindow?.point(of: event) else { return false }
        return view.bounds.contains(view.convert(point, from: nil))
    }

    func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        isDismissing = true
        if isTranscribing { chatInteraction.voiceTranscription?.recordingStopped() }
        parent?.removeAllHandlers(for: self)
        overlayWindow?.removeAllHandlers(for: self)
        updateClock(nil, running: false)
        micLevelDisposable.set(nil)
        resetPreviewState()
        push()

        let duration: Double = 0.3
        if !isVideoRecorder, !recorder.isCancelled, !isTranscribing, let overlay = overlayScreen?.presenter?.view {
            overlayHandedOff = chatInteraction.voiceSendFlight?.launch(from: overlay) ?? false
        }

        let hasBlob = overlayScreen != nil && !overlayHandedOff && !isTranscribing
        pushOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + (hasBlob ? duration : Self.dismissFade)) {
            withExtendedLifetime(self) { completion() }
        }
    }

    private func handleDrag() {
        guard let parent, let content = parent.contentHost else { return }
        let location = parent.pointerLocation
        dragged(dx: startMouseLocation.x - location.x, dy: distanceFromTop(startMouseLocation, of: content) - distanceFromTop(location, of: content))
    }

    func dragged(dx: CGFloat, dy: CGFloat) {
        guard state != .fixed, !isDismissing, let overlayScreen else { return }
        inRunLoopTransaction { _ = overlayScreen.handle("drag", [loomD(dx), loomD(dy)] + overlayPointer) }
    }

    private func hold(_ motion: Value = "spring") {
        guard let parent else { return }
        recorder.holdpromise.set(true)
        recorder.analyticsRecordingJourney?.lock()
        state = .fixed

        let targets: [HandlerWindow] = [parent] + (overlayWindow.map { [$0] } ?? [])
        var pickingShape = false
        let pickerPosition: (PlatformInputEvent) -> Value? = { [weak self] event in
            guard let self, self.isVideoRecorder, let point = self.overlayWindow?.point(of: event), let rect = self.elementWindowRect("shapePicker", in: self.overlayScreen), rect.width > 0 else { return nil }
            return rect.contains(point) ? loomD((point.x - rect.minX) / rect.width) : nil
        }
        let processMouseDown: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            pickingShape = pickerPosition(event) != nil
            if pickingShape { return .invoked }
            if self.isVideoRecorder, self.isOverPreview(event) { return .invokeNext }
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
        let endPreviewDrag: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in
            self?.draggingPreview = false
            guard pickingShape else { return .rejected }
            pickingShape = false
            if let position = pickerPosition(event) { _ = self?.overlayScreen?.handle("pickerRelease", [position]) }
            return .invoked
        }
        for target in targets {
            for (kind, handler) in [(PlatformEventKind.mouseDown, processMouseDown), (.mouseUp, endPreviewDrag)] {
                target.remove(kind, of: self)
                target.set(kind, with: self, priority: .modal, handler)
            }
        }
        layoutFloatingControls(motion)
        push()
        if recorder.canPause, !isTranscribing { showPauseTooltip() }
    }

    private func beginTranscription() {
        guard !isTranscribing else { return }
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
        inCATransaction(animated: false) {
            if state != .fixed { hold("dictation") } else { layoutFloatingControls("dictation") }
            let fade = push("still")["dictation"]?.asDouble ?? 0
            if buttonOrigin != nil { fadeDictationControls(fade) } else { overlayWindow?.detach() }
            transcription.start(analyticsContext: recorder.analyticsContext ?? Analytics.shared.unresolvedContext(), journey: recorder.analyticsRecordingJourney, audio: .recording(audio), onEnd: { [weak self] in
                self?.endTranscribing()
            })
            if let buttonOrigin { transcription.animateButton(from: buttonOrigin) }
        }
        pushOverlay()
    }

    private func dictationButtonOrigin() -> ChatDictationButtonOrigin? {
        guard let overlayWindow, overlayWindow.isAttached else { return nil }
        guard let circle = elementWindowRect("overlay.disc", in: overlayScreen) else { return nil }
        return ChatDictationButtonOrigin(screenFrame: overlayWindow.convertToScreen(circle), icon: stateGlyph)
    }

    private func fadeDictationControls(_ duration: Double) {
        guard let overlayWindow else { return }
        guard duration > 0, !chatInteraction.context.isLite(.animations), overlayScreen != nil else {
            overlayWindow.detach()
            return
        }
        controlsFade = duration
        let fading = controlsFadeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak overlayWindow] in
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
        showControls()
        overlayWindow?.attach()
        layoutFloatingControls("spring")
        push("spring")
    }

    static func isNavigationHit(in window: PlatformWindow, at point: CGPoint) -> Bool {
        guard let view = window.host(at: point) as? LoomView, view.slotName == "chat.screen" else { return false }
        return containsNavigationHit(in: view, at: view.convert(point, from: nil))
    }

    static func containsNavigationHit(in view: LoomView, at point: CGPoint) -> Bool {
        view.interactiveElement(at: point)?.style.id.hasPrefix("nav.") == true
    }

    private func shouldPassMouseEvent(includeNavigation: Bool) -> Bool {
        guard includeNavigation || isTranscribing, let parent else { return false }
        let point = parent.pointerLocation
        if includeNavigation, Self.isNavigationHit(in: parent, at: point) { return true }
        guard isTranscribing, let document = screen.documentHost, document.fieldContains(document.view.convert(point, from: nil)) else { return false }
        var view = parent.host(at: point)
        if view === document.view { return true }
        while let current = view, current !== document.fieldView { view = current.parentHost }
        return view != nil
    }

    private func showPauseTooltip() {
        getAppTooltipLimited(for: .pauseRecording, callback: { value in
            delay(0.35, closure: { [weak self] in
                guard let self, let presenter = self.overlayScreen?.presenter, let element = presenter.view.element(id: "pause") else { return }
                LoomTooltip.show(at: .init(view: presenter.view, rect: presenter.view.rect(of: element)), text: value)
            })
        })
    }

    private func processMouseUp(_ event: PlatformInputEvent) -> KeyHandlerResult {
        let insideSend = !isTranscribing && pointerHits("inside")
        let insidePreview = isVideoRecorder && isOverPreview(event)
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
        pushOverlay()
    }

    private func updatePaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused { loadPreview() } else { resetPreviewState() }
        layoutFloatingControls("spring")
        push("still")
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
        waveform = preview.waveform.map { .list($0.peaks(count: min($0.samples.count / 2, 1000)).map { .double(Double($0)) }) } ?? .null
        recorder.analyticsRecordingJourney?.previewReady()
        updateTimeline("load", ["duration": .double(preview.duration), "start": recorder.trimRange.map { .double($0.lowerBound) } ?? .null, "end": recorder.trimRange.map { .double($0.upperBound) } ?? .null])
        recorder.updateTrimRange(trimRange, duration: preview.duration)
        if isVideoRecorder {
            setVideo(path: preview.path, placeholder: preview.thumb)
        } else {
            let player = RecordingPreviewPlayer(postbox: chatInteraction.context.account.postbox, preview: preview, trimRange: trimRange)
            player.onUpdate = { [weak self, weak player] in
                guard let self, let player else { return }
                self.updateTimeline("play", ["position": .double(player.position), "playing": .bool(player.isPlaying)])
            }
            previewPlayer = player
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
        preview = nil
        waveform = .null
        tearDownPlayback()
    }

    private func recordingFeedback(_ kind: String, requested: Bool) -> Value? {
        ChatInputRootPlanner.shared.resolve("recordingFeedback", [.string(kind), .bool(requested)], document: screen.documentHost, cache: false)["prompt"]
    }

    private func confirmWithAnalytics(parent: PlatformWindow, prompt: Value, onConfirm: @escaping () -> Void) {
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

    private func interrupted(_ problem: ChatRecordingProblem, duration: Double) {
        let parent = self.parent, prompt = recordingFeedback(problem.rawValue, requested: true)
        if isTranscribing {
            chatInteraction.voiceTranscription?.recordingStopped()
        } else if duration > 0 {
            recorder.analyticsRecordingJourney?.paused()
            updateClock(duration, running: false)
            if isPaused { loadPreview() } else { updatePaused(true) }
            if state != .fixed { hold() }
        } else {
            recorder.analyticsRecordingJourney?.fail(problem == .microphoneDenied ? .permission : .preparation)
            discardRecording()
        }
        showRecordingFailure(prompt, for: parent)
    }

    private func showRecordingFailure() {
        showRecordingFailure(recordingFeedback("failure", requested: true), for: parent)
    }

    private func showRecordingFailure(_ prompt: Value?, for parent: HandlerWindow?) {
        guard let parent, let prompt, case .record = prompt else { return }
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
