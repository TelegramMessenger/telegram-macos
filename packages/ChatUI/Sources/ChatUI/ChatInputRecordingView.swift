import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import AlertsUI
import InputDataUI
import MediaRecorderUI


public class ChatInputRecordingView: View {
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }

    private let descView: TextView = TextView()
    private let timerView = RecordingTimerView()
    private let statusImage: ImageView = ImageView()
    private let recView: View = View(frame: NSMakeRect(0, 0, 14, 14))

    private let chatInteraction: ChatInteraction
    private let recorder: ChatRecordingState

    private let disposable: MetaDisposable = MetaDisposable()
    private let micLevelDisposable: MetaDisposable = MetaDisposable()

    private let glassEffect: LiquidGlassView = LiquidGlassView(frame: NSZeroRect, cornerRadius: 20, hasShadow: true, hasBorder: true)

    public var glassInset: NSEdgeInsets = NSEdgeInsetsZero

    private var glassLayoutFrame: NSRect = .zero
    private var glassFrameInLayout: NSRect {
        let bottomY = frame.height - 40
        let minX = glassInset.left
        let width = max(0, frame.width - glassInset.left - glassInset.right)
        return NSMakeRect(minX, bottomY, width, 40)
    }

    private let overlayView: ChatRecorderOverlayView
    private let lockControl: ChatRecorderLockControl
    private let singleTimeControl: ChatRecorderSingleTimeControl
    private let pauseControl: ChatRecorderPauseControl
    private let transcribeControl: ChatRecorderTranscribeControl

    private let overlaySize: CGFloat = 100
    private let overlayVisibleDiameter: CGFloat = 60
    private let controlSize: CGFloat
    private let lockHeight: CGFloat

    private let stackGap: CGFloat = 10

    private var state: ChatRecordingOverlayState
    private var startMouseLocation: NSPoint = .zero
    private var sendButtonCenter: NSPoint = .zero
    private var didLayoutOverlay: Bool = false
    private var didUpdateSendButtonCenter: Bool = false
    private var appliedFloatingVisibility: (ChatRecordingOverlayState, Bool, Bool, Bool)?
    private var lockness: CGFloat = 0
    private var overlayDragOffset: CGFloat = 0
    private var overlayDragOffsetX: CGFloat = 0
    private var transcribeProgress: CGFloat = 0
    private var isTranscribing: Bool = false
    private var didPlayStartFeedback = false
    private var descMode: DescriptionMode = .plain

    private enum DescriptionMode: Equatable {
        case plain
        case fixed
        case transcribing
    }

    private var canTranscribe: Bool {
        guard !isVideoRecorder, chatInteraction.voiceTranscription != nil else { return false }
        if isPaused {
            return ChatVoiceTranscription.canTranscribeClip(isSecretChat: chatInteraction.presentation.peer?.isSecretChat ?? true)
        }
        return ChatVoiceTranscription.isLiveDictationSupported
    }
    private var columnAnchor: NSPoint?

    private let deleteButton: ImageButton = ImageButton()
    private let scrubber: RecordingTrimScrubberView = RecordingTrimScrubberView(frame: NSZeroRect)

    private let composerButtonSize: CGFloat = 40
    private let composerGap: CGFloat = 10
    private let trimBarInset: CGFloat = 3

    private let isVideoRecorder: Bool
    private var isPaused: Bool = false
    private var isDismissing: Bool = false
    private var overlayHandedOff: Bool = false
    private var draggingPreview: Bool = false
    private var preview: ChatRecordingPreviewData?
    private var previewPlayer: RecordingPreviewPlayer?
    private var trimRange: Range<Double> = 0 ..< 0
    private var previewGeneration = UUID()
    private var isResuming = false

    private var descHold: Bool = false
    private var descWidth: CGFloat = 0

    private let previewDisposable = MetaDisposable()
    private let resumeDisposable = MetaDisposable()
    private let submissionDisposable = MetaDisposable()

    private var overlayWindow: ChatRecorderOverlayWindow?

    private var parent: Window? {
        return chatInteraction.interactionContext.window
    }

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, recorder: ChatRecordingState) {
        self.chatInteraction = chatInteraction
        self.recorder = recorder
        self.isVideoRecorder = recorder is ChatRecordingVideoState
        self.state = recorder is ChatRecordingAudioState ? .voice : .video
        
        

        controlSize = 40
        lockHeight = 50

        overlayView = ChatRecorderOverlayView(frame: NSMakeRect(0, 0, overlaySize, overlaySize))
        overlayView.isFlat = chatInteraction.context.isLite(.blur)
        lockControl = ChatRecorderLockControl(frame: NSMakeRect(0, 0, controlSize, lockHeight))
        singleTimeControl = ChatRecorderSingleTimeControl(frame: NSMakeRect(0, 0, controlSize, controlSize))
        pauseControl = ChatRecorderPauseControl(frame: NSMakeRect(0, 0, controlSize, controlSize))
        transcribeControl = ChatRecorderTranscribeControl(frame: NSMakeRect(0, 0, controlSize, controlSize))

        super.init(frame: frameRect)

        layer?.masksToBounds = false

        addSubview(glassEffect, positioned: .below, relativeTo: nil)
        backgroundColor = .clear


        statusImage.image = chatInteraction.recordingMode == .voice ? theme.icons.chatVoiceRecording : theme.icons.chatVideoRecording
        statusImage.animates = true
        statusImage.setAccessibilityLabel(chatInteraction.recordingMode == .voice ? strings().voiceOverChatRecordModeVoiceMessage : strings().voiceOverChatRecordModeVideoMessage)
        statusImage.sizeToFit()

        addSubview(descView)
        addSubview(timerView)
        addSubview(recView)
        addSubview(deleteButton)
        addSubview(scrubber)

        deleteButton.isHidden = true
        scrubber.isHidden = true
        deleteButton.autohighlight = false
        deleteButton.scaleOnClick = true
        deleteButton.setAccessibilityLabel(strings().voiceOverCommonDelete)

        deleteButton.set(handler: { [weak self] _ in
            guard let self else {
                return
            }
            if self.isTranscribing {
                self.chatInteraction.voiceTranscription?.perform(.cancel)
            } else {
                self.discardRecording()
            }
        }, for: .Click)

        pauseControl.layer?.opacity = 0
        pauseControl.set(handler: { [weak self] _ in
            self?.togglePause()
        }, for: .Click)

        transcribeControl.layer?.opacity = 0
        transcribeControl.isHidden = true
        transcribeControl.appTooltip = strings().chatInputDictationStart
        transcribeControl.contextMenu = { [weak self] in
            guard let self, self.canTranscribe else { return nil }
            return self.chatInteraction.voiceTranscription?.languageMenu(recordedAudio: self.isPaused)
        }
        overlayView.contextMenu = { [weak self] in
            guard let self, self.canTranscribe else { return nil }
            return self.chatInteraction.voiceTranscription?.languageMenu(recordedAudio: self.isPaused)
        }
        transcribeControl.set(handler: { [weak self] _ in
            guard let self, !self.isTranscribing else {
                return
            }
            if self.isPaused {
                self.transcribeToComposer()
            } else {
                self.startTranscribing()
            }
        }, for: .Click)

        scrubber.togglePlay = { [weak self] in
            self?.previewPlayer?.toggle()
        }
        scrubber.seek = { [weak self] value in
            self?.previewPlayer?.seek(to: value)
        }
        scrubber.trimUpdated = { [weak self] range, updatedEnd, applied in
            self?.updateTrim(range, updatedEnd: updatedEnd, applied: applied)
        }

        overlayView.updateState(state)
        singleTimeControl.layer?.opacity = 0
        singleTimeControl.selectionChanged = { [weak self] value in
            self?.recorder.isOneTime = value
            self?.recorder.analyticsRecordingJourney?.setOneTime(value)
        }

        recView.layer?.cornerRadius = recView.frame.width / 2

        disposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdpromise.get() |> deliverOnMainQueue).start(next: { [weak self] state, hold in
            guard let self, !self.isDismissing, !self.recorder.isCancelled else {
                return
            }
            switch state {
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
                self.timerView.update(duration: duration, running: true)
                self.updatePaused(false)
            case let .paused(duration):
                if duration > 0 {
                    self.recorder.analyticsRecordingJourney?.paused()
                    self.updateDescription(hold)
                    self.timerView.update(duration: duration, running: false)
                    self.updatePaused(true)
                }
            }
        }))

        submissionDisposable.set((recorder.submissionState.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.updateSubmissionState(state)
        }))

        updateLocalizationAndTheme(theme: theme)
    }

    public func updateSendButtonCenter(_ center: NSPoint, transition: ContainedViewLayoutTransition) {
        self.sendButtonCenter = center
        didUpdateSendButtonCenter = true
        layoutFloatingControls(transition: didLayoutOverlay ? transition : .immediate)
        if !didLayoutOverlay, overlayView.superview != nil {
            didLayoutOverlay = true
            overlayView.layer?.animateScaleSpring(from: 0.1, to: 1.0, duration: 0.4)
            overlayView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
        }
    }

    private func updateFloatingFrame(_ view: NSView, _ localFrame: NSRect, transition: ContainedViewLayoutTransition) {
        if let host = view.superview, host !== self {
            transition.updateFrame(view: view, frame: self.convert(localFrame, to: host))
        } else {
            transition.updateFrame(view: view, frame: localFrame)
        }
    }

    private var sendButtonCenterInOverlaySpace: NSPoint {
        if let overlayWindow, self.window != nil {
            return overlayWindow.convert(sendButtonCenter, from: self)
        }
        guard let host = overlayView.superview else { return sendButtonCenter }
        return self.convert(sendButtonCenter, to: host)
    }

    private var floatingControls: [NSView] {
        [overlayView, lockControl, pauseControl, singleTimeControl, transcribeControl]
    }

    private var ownedFloatingControls: [NSView] {
        floatingControls.filter { !(overlayHandedOff && $0 === overlayView) }
    }

    private var floatingStack: [(view: NSView, height: CGFloat)] {
        if isTranscribing {
            return []
        }
        if state != .fixed {
            return [(lockControl, lockHeight - (lockHeight - controlSize) * lockness)]
        }
        var stack: [(view: NSView, height: CGFloat)] = recorder.canPause ? [(pauseControl, controlSize), (singleTimeControl, controlSize)] : [(singleTimeControl, controlSize)]
        if canTranscribe {
            stack.append((transcribeControl, controlSize))
        }
        return stack
    }

    private func layoutFloatingControls(transition: ContainedViewLayoutTransition) {
        guard didUpdateSendButtonCenter else {
            for view in ownedFloatingControls {
                view.layer?.opacity = 0
            }
            return
        }
        overlayWindow?.updateFrame()
        let center = sendButtonCenterInOverlaySpace
        if !overlayHandedOff {
            transition.updateFrame(view: overlayView, frame: NSMakeRect(
                center.x - overlaySize / 2 - overlayDragOffsetX,
                center.y - overlaySize / 2 + overlayDragOffset,
                overlaySize, overlaySize
            ))
        }

        let controlX = center.x - controlSize / 2
        let anchorTop: CGFloat
        if let columnAnchor, let overlayWindow, let window = self.window {
            anchorTop = overlayWindow.convert(columnAnchor, fromWindow: window).y
        } else if let columnAnchor, let host = overlayView.superview {
            anchorTop = host.convert(columnAnchor, from: nil).y
        } else {
            anchorTop = center.y + overlayVisibleDiameter / 2
        }
        let baseY = anchorTop + stackGap
        var y = baseY

        let stack = floatingStack
        for entry in stack {
            transition.updateFrame(view: entry.view, frame: NSMakeRect(controlX, y, controlSize, entry.height))
            (entry.view as? ChatRecorderLockControl)?.updateLayout(size: NSMakeSize(controlSize, entry.height), transition: transition)
            y += entry.height + stackGap
        }

        for view in floatingControls where view !== overlayView && !stack.contains(where: { $0.view === view }) {
            transition.updateFrame(view: view, frame: NSMakeRect(controlX, baseY, controlSize, view.frame.height))
        }
        updateFloatingVisibility()
    }

    private func updateFloatingVisibility() {
        let key = (state, recorder.canPause, isTranscribing, canTranscribe)
        if let applied = appliedFloatingVisibility, applied == key {
            return
        }
        appliedFloatingVisibility = key
        overlayView.isHidden = isTranscribing
        transcribeControl.isHidden = !canTranscribe || (state != .fixed && !isTranscribing)
        if !overlayHandedOff {
            overlayView.layer?.opacity = 1
        }
        if isTranscribing {
            lockControl.change(opacity: 0, animated: true)
            pauseControl.change(opacity: 0, animated: true)
            singleTimeControl.change(opacity: 0, animated: true)
            transcribeControl.change(opacity: 0, animated: true)
        } else if state == .fixed {
            lockControl.change(opacity: 0, animated: true)
            if recorder.canPause {
                pauseControl.kind = .pause
                pauseControl.layer?.opacity = 1
                pauseControl.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                showPauseTooltip()
            } else {
                pauseControl.layer?.opacity = 0
            }
            singleTimeControl.layer?.opacity = 1
            singleTimeControl.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            if canTranscribe {
                transcribeControl.layer?.opacity = 1
                transcribeControl.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            } else {
                transcribeControl.layer?.opacity = 0
            }
        } else {
            lockControl.layer?.opacity = 1
            pauseControl.layer?.opacity = 0
            singleTimeControl.layer?.opacity = 0
            transcribeControl.layer?.opacity = 0
        }
    }

    public func updateColumnAnchor(_ anchor: NSPoint?, transition: ContainedViewLayoutTransition) {
        columnAnchor = anchor
        layoutFloatingControls(transition: transition)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        self.chatTheme = theme as? TelegramPresentationTheme
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        statusImage.image = chatInteraction.recordingMode == .voice ? theme.icons.chatVoiceRecording : theme.icons.chatVideoRecording
        recView.backgroundColor = theme.colors.accent
        deleteButton.set(image: theme.icons.chatDeleteMessagesActive, for: .Normal)
        _ = deleteButton.sizeToFit(.zero, NSMakeSize(composerButtonSize, composerButtonSize), thatFit: true)
        deleteButton.setGlassEffect(size: NSMakeSize(composerButtonSize, composerButtonSize))
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window = newWindow as? Window {
            showOverlay(window: window)
            startBlinking()
        } else {
            resetPreviewState()
            if isTranscribing {
                chatInteraction.voiceTranscription?.recordingStopped()
            }
            (window as? Window)?.removeAllHandlers(for: self)
            hideOverlay()
            recView.layer?.removeAllAnimations()
        }
    }

    public override func viewDidMoveToWindow() {
        updateDescription(false)
        timerView.update(duration: 0, running: false)
        if window != nil, isPaused, preview == nil {
            loadPreview()
        }
    }

    private func updateDescription(_ hold: Bool) {
        recView.isHidden = isPaused || isTranscribing
        timerView.isHidden = isPaused || isTranscribing
        descView.isHidden = isPaused || isTranscribing
        let width = glassFrameInLayout.width - 50 - 60 - (isTranscribing ? composerButtonSize + composerGap : 0)
        let mode: DescriptionMode
        if isTranscribing {
            mode = .transcribing
        } else {
            mode = hold ? .fixed : .plain
        }
        guard hold != descHold || width != descWidth || mode != descMode || descView.textLayout == nil else {
            return
        }
        let modeChanged = mode != descMode && descView.textLayout != nil
        descHold = hold
        descWidth = width
        descMode = mode

        let text: String
        switch mode {
        case .plain:
            text = canTranscribe ? strings().chatRecordingTranscribeSwipe : strings().audioRecordHelpPlain
        case .fixed:
            text = strings().audioRecordHelpFixed
        case .transcribing:
            text = strings().chatInputRecordingViewClickToEdit
        }
        if modeChanged, window != nil {
            descView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
        }

        let descLayout = TextViewLayout(.initialize(string: text, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 2, truncationType: .middle, alignment: .center)
        descLayout.measure(width: width)
        descView.update(descLayout)

        self.needsLayout = true
    }

    deinit {
        overlayWindow?.detach()
        timerView.stop()
        disposable.dispose()
        micLevelDisposable.dispose()
        previewDisposable.dispose()
        resumeDisposable.dispose()
        submissionDisposable.dispose()
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return isTranscribing ? nil : super.hitTest(point)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let bottomY = size.height - 40
        let glassMinX = glassInset.left
        let glassMaxX = size.width - glassInset.right
        let midY = bottomY + 20

        var barMinX = glassMinX
        var barMaxX = glassMaxX
        if isPaused || isTranscribing {
            let deleteFrame = NSMakeRect(glassMinX, bottomY, composerButtonSize, 40)
            updateFloatingFrame(deleteButton, deleteFrame, transition: transition)
            barMinX = deleteFrame.maxX + composerGap
        }
        if isPaused {
            barMaxX = max(barMinX, sendButtonCenter.x - composerButtonSize / 2 - composerGap)
        }

        let glassHeight = isTranscribing ? max(40, size.height) : 40
        let glassFrame = NSMakeRect(barMinX, size.height - glassHeight, max(0, barMaxX - barMinX), glassHeight)
        glassLayoutFrame = glassFrame
        glassEffect.isHidden = isTranscribing
        deleteButton.setGlassEffectHidden(isTranscribing)
        transition.updateFrame(view: glassEffect, frame: glassFrame)
        glassEffect.updateLayout(size: glassFrame.size, transition: transition)

        if isPaused {
            let trimFrame = glassFrame.insetBy(dx: trimBarInset, dy: trimBarInset)
            updateFloatingFrame(scrubber, trimFrame, transition: transition)
            scrubber.updateLayout(size: trimFrame.size, transition: transition)
            return
        }

        updateDescription(descHold)

        transition.updateFrame(view: recView, frame: NSMakeRect(barMinX + 20, midY - recView.frame.height / 2, recView.frame.width, recView.frame.height))
        transition.updateFrame(view: timerView, frame: NSMakeRect(recView.frame.maxX + 10, midY - timerView.frame.height / 2, timerView.frame.width, timerView.frame.height))
        transition.updateFrame(view: statusImage, frame: NSMakeRect(glassMaxX - statusImage.frame.width - 20, midY - statusImage.frame.height / 2, statusImage.frame.width, statusImage.frame.height))

        let maxDescWidth = glassFrame.width - (statusImage.frame.width + 20 + 50)
        let descX = barMinX + 60 + floorToScreenPixels(backingScaleFactor, (maxDescWidth - descView.frame.width) / 2)
        transition.updateFrame(view: descView, frame: NSMakeRect(descX, midY - descView.frame.height / 2, descView.frame.width, descView.frame.height))
    }

    private func showOverlay(window: Window) {
        startMouseLocation = window.mouseLocationOutsideOfEventStream

        overlayWindow?.detach()
        let overlayWindow = ChatRecorderOverlayWindow(parent: window)
        self.overlayWindow = overlayWindow
        overlayWindow.attach()

        if let contentView = window.contentView, let floatingHost = overlayWindow.contentView {
            for view in floatingControls {
                floatingHost.addSubview(view, positioned: .above, relativeTo: nil)
            }
            contentView.addSubview(deleteButton, positioned: .above, relativeTo: nil)
            contentView.addSubview(scrubber, positioned: .above, relativeTo: nil)
            layoutFloatingControls(transition: .immediate)
            updateLayout(size: frame.size, transition: .immediate)
        }
        overlayView.updateInside()

        let isVideoRecorder = self.isVideoRecorder
        micLevelDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.overlayView.updateLevel(isVideoRecorder ? CGFloat(value) * ChatRecordingBlobAppearance.maxLevel : CGFloat(value))
        }))

        let mouseMoved: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            if self.isPaused {
                return .rejected
            }
            self.overlayView.updateInside()
            return .invoked
        }
        window.set(mouseHandler: mouseMoved, with: self, for: .mouseMoved, priority: .modal)
        overlayWindow.set(mouseHandler: mouseMoved, with: self, for: .mouseMoved, priority: .modal)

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

        let proccessMouseUp: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            return self.proccessMouseUp()
        }

        window.set(mouseHandler: { _ in return .invoked }, with: self, for: .leftMouseDown, priority: .modal)
        window.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        window.set(mouseHandler: { [weak self] _ in
            return self?.isMouseOverTranscription == true ? .invokeNext : .invoked
        }, with: self, for: .rightMouseDown, priority: .modal)
        window.set(mouseHandler: { [weak self] _ in
            return self?.isMouseOverTranscription == true ? .invokeNext : .invoked
        }, with: self, for: .rightMouseUp, priority: .modal)
        overlayWindow.set(mouseHandler: { _ in return .invoked }, with: self, for: .leftMouseDown, priority: .modal)
        overlayWindow.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        let processRightMouse: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self, self.canTranscribe else { return .invoked }
            return self.overlayView.isMouseOverButton || self.transcribeControl.mouseInside() ? .invokeNext : .invoked
        }
        overlayWindow.set(mouseHandler: processRightMouse, with: self, for: .rightMouseDown, priority: .modal)
        overlayWindow.set(mouseHandler: processRightMouse, with: self, for: .rightMouseUp, priority: .modal)

        if recorder.autohold {
            hold()
        }
    }

    private func hideOverlay() {
        timerView.stop()
        micLevelDisposable.set(nil)
        for view in ownedFloatingControls {
            view.removeFromSuperview()
        }
        overlayWindow?.removeAllHandlers(for: self)
        overlayWindow?.detach()
        overlayWindow = nil
        addSubview(deleteButton)
        addSubview(scrubber)
        didLayoutOverlay = false
        didUpdateSendButtonCenter = false
        appliedFloatingVisibility = nil
    }

    public func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else {
            return
        }
        isDismissing = true
        if isTranscribing {
            chatInteraction.voiceTranscription?.recordingStopped()
        }

        parent?.removeAllHandlers(for: self)
        overlayWindow?.removeAllHandlers(for: self)
        timerView.stop()
        micLevelDisposable.set(nil)
        resetPreviewState()
        recView.layer?.removeAllAnimations()

        let duration: Double = 0.3
        let fade: Double = 0.18

        CATransaction.begin()

        if !isVideoRecorder, !recorder.isCancelled, let host = overlayView.superview, let flight = chatInteraction.voiceSendFlight, let parentContent = parent?.contentView {
            moveFloating(overlayView, to: parentContent)
            if flight.launch(overlay: overlayView) {
                overlayHandedOff = true
            } else {
                moveFloating(overlayView, to: host)
            }
        }

        let overlayLayer = overlayView.superview != nil && !overlayHandedOff ? overlayView.layer : nil

        if let overlayLayer {
            overlayLayer.animateScaleSpring(from: 1.0, to: 0.1, duration: duration, removeOnCompletion: false, bounce: false, completion: { _ in
                completion()
            })
            overlayLayer.animateAlpha(from: 1, to: 0, duration: fade, timingFunction: .spring, removeOnCompletion: false)
        }

        let fading: [NSView] = [lockControl, pauseControl, singleTimeControl, transcribeControl, deleteButton, scrubber]
        for view in fading where view.superview != nil {
            let from = view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 1
            guard from > 0 else {
                continue
            }
            view.layer?.animateAlpha(from: CGFloat(from), to: 0, duration: fade, timingFunction: .spring, removeOnCompletion: false)
        }

        layer?.animateAlpha(from: 1, to: 0, duration: fade, timingFunction: .spring, removeOnCompletion: false, completion: { _ in
            if overlayLayer == nil {
                completion()
            }
        })

        CATransaction.commit()
    }

    private func handleDrag() {
        guard let parent else { return }
        let location = parent.mouseLocationOutsideOfEventStream
        let dif = max(0, location.y - startMouseLocation.y)
        let lockThreshold: CGFloat = 110

        if canTranscribe {
            let dx = max(0, startMouseLocation.x - location.x)
            let progress = dx > dif ? min(1, dx / lockThreshold) : 0
            if progress >= 1 {
                beginTranscription()
                return
            }
            updateTranscribeProgress(progress)
        }

        overlayView.updateInside()

        if dif > lockThreshold {
            hold()
            return
        }

        lockness = min(1.0, dif / lockThreshold) * (1 - transcribeProgress)
        overlayDragOffset = dif * 0.3

        layoutFloatingControls(transition: .immediate)
        lockControl.updateLockness(lockness)
    }

    private func hold(transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)) {
        guard let parent else { return }
        recorder.holdpromise.set(true)
        recorder.analyticsRecordingJourney?.lock()

        overlayView.updateInside()

        self.state = .fixed
        overlayView.updateState(.fixed)

        parent.remove(object: self, for: .leftMouseDown)
        parent.remove(object: self, for: .leftMouseUp)
        overlayWindow?.remove(object: self, for: .leftMouseDown)
        overlayWindow?.remove(object: self, for: .leftMouseUp)

        let proccessMouseUp: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            if findModal(InputDataModalController.self) != nil {
                return .rejected
            }
            if self.isMouseOverChatNavigation || self.isMouseOverTranscription {
                return .invokeNext
            }
            if !self.isTranscribing, self.singleTimeControl.mouseInside() || self.pauseControl.mouseInside() || self.transcribeControl.mouseInside() {
                return .invokeNext
            }
            if self.isTranscribing, self.deleteButton.mouseInside() {
                return .invokeNext
            }
            if self.isPaused, self.deleteButton.mouseInside() || self.scrubber.mouseInside() {
                self.draggingPreview = true
                return .invokeNext
            }
            return self.proccessMouseUp()
        }
        parent.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseDown, priority: .modal)
        overlayWindow?.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseDown, priority: .modal)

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
        overlayDragOffsetX = progress * 60
        overlayView.updateTranscribeProgress(progress)
        lockControl.layer?.opacity = Float(1 - progress)
    }

    private func beginTranscription() {
        guard !isTranscribing else {
            return
        }
        transcribeProgress = 0
        overlayDragOffsetX = 0
        startTranscribing()
    }

    private func transcribeToComposer() {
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

    func startDictation() {
        guard (recorder as? ChatRecordingAudioState)?.startsDictation == true, window != nil, !isDismissing, !recorder.isCancelled else {
            return
        }
        guard canTranscribe else {
            recorder.discard(from: chatInteraction)
            return
        }
        startTranscribing()
    }

    private func startTranscribing() {
        guard ChatVoiceTranscription.isLiveDictationSupported, !isTranscribing, let transcription = chatInteraction.voiceTranscription, let audio = recorder as? ChatRecordingAudioState else {
            return
        }
        let buttonOrigin = audio.startsDictation ? nil : dictationButtonOrigin()
        isTranscribing = true
        let transition = ChatVoiceTranscriptionView.composerTransition
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlayView.setTranscribing(true, transition: transition)
        if state != .fixed {
            hold(transition: transition)
        } else {
            layoutFloatingControls(transition: transition)
        }
        updateDescription(true)
        if deleteButton.isHidden {
            deleteButton.isHidden = false
            if transition.isAnimated {
                deleteButton.layer?.animateAlpha(from: 0, to: 1, duration: transition.duration, timingFunction: transition.timingFunction)
                deleteButton.layer?.animateScaleCenter(from: 0.85, to: 1, duration: transition.duration, timingFunction: transition.timingFunction)
            }
        }
        updateLayout(size: frame.size, transition: .immediate)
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
        deleteButton.setAccessibilityLabel(strings().chatTranscriptionCancel)
        deleteButton.appTooltip = strings().chatTranscriptionCancel
        overlayView.appTooltip = strings().voiceOverCommonDone
    }

    private func dictationButtonOrigin() -> ChatDictationButtonOrigin? {
        guard let host = overlayView.superview, let window = host.window,
              overlayView.bounds.width > 0 else { return nil }
        let frame = overlayView.layer?.presentation()?.frame ?? overlayView.frame
        let diameter = overlayView.blobView.centreDiameter * frame.width / overlayView.bounds.width
        let circle = NSRect(x: frame.midX - diameter / 2, y: frame.midY - diameter / 2, width: diameter, height: diameter)
        return ChatDictationButtonOrigin(screenFrame: window.convertToScreen(host.convert(circle, to: nil)), icon: overlayView.dictationTransitionIcon)
    }

    private func fadeDictationControls(transition: ContainedViewLayoutTransition) {
        guard let overlayWindow else { return }
        guard transition.isAnimated, !chatInteraction.context.isLite(.animations),
              let layer = overlayWindow.contentView?.layer else {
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
            if !recorder.isCancelled {
                recorder.discard(from: chatInteraction)
            }
            return
        }
        deleteButton.setAccessibilityLabel(strings().voiceOverCommonDelete)
        deleteButton.appTooltip = strings().voiceOverCommonDelete
        overlayView.appTooltip = nil
        overlayView.setTranscribing(false)
        overlayWindow?.attach()
        overlayView.updateTranscribeProgress(0)
        deleteButton.isHidden = !isPaused
        updateDescription(descHold)
        layoutFloatingControls(transition: .animated(duration: 0.3, curve: .spring))
        pauseControl.kind = isPaused ? .recordMore : .pause
        updateLayout(size: frame.size, transition: .animated(duration: 0.3, curve: .spring))
    }

    private var isMouseOverTranscription: Bool {
        guard isTranscribing, let parent, let contentView = parent.contentView else {
            return false
        }
        var view = contentView.hitTest(parent.mouseLocationOutsideOfEventStream)
        while let current = view {
            if current is ChatInputContainerView {
                return true
            }
            view = current.superview
        }
        return false
    }

    private func moveFloating(_ view: NSView, to newHost: NSView) {
        guard let oldHost = view.superview, oldHost !== newHost, let oldWindow = oldHost.window, let newWindow = newHost.window else {
            return
        }
        let screenRect = oldWindow.convertToScreen(oldHost.convert(view.frame, to: nil))
        let frame = newHost.convert(newWindow.convertFromScreen(screenRect), from: nil)
        view.removeFromSuperview()
        view.frame = frame
        newHost.addSubview(view, positioned: .above, relativeTo: nil)
    }

    private func showPauseTooltip() {
        let control = self.pauseControl
        getAppTooltipLimited(for: .pauseRecording, callback: { value in
            delay(0.35, closure: { [weak control] in
                if let control, control.superview != nil {
                    tooltip(for: control, text: value)
                }
            })
        })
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

    private func proccessMouseUp() -> KeyHandlerResult {
        if isTranscribing {
            chatInteraction.voiceTranscription?.perform(.edit)
            return .invoked
        }
        if self.overlayView.mouseInside() || (self.isPaused && self.overlayView.isMouseInsideCentre) {
            self.stopAndSend()
            return .invoked
        }
        if self.isPaused, let modal = findModal(VideoRecorderModalController.self), modal.view._mouseInside() {
            self.draggingPreview = true
            return .invokeNext
        }
        self.stopAndCancel()
        return .invoked
    }

    private func togglePause() {
        if isPaused {
            resumeRecording()
        } else {
            recorder.pause()
        }
    }

    private func updatePaused(_ paused: Bool) {
        guard paused != isPaused else {
            return
        }
        isPaused = paused

        recView.isHidden = paused || isTranscribing
        timerView.isHidden = paused || isTranscribing
        descView.isHidden = paused || isTranscribing
        statusImage.isHidden = paused
        deleteButton.isHidden = !paused
        scrubber.isHidden = !paused

        if paused {
            recView.layer?.removeAllAnimations()
            overlayView.updateLevel(0)
            loadPreview()
        } else {
            resetPreviewState()
            startBlinking()
        }
        pauseControl.kind = paused ? .recordMore : .pause
        overlayView.updatePaused(paused)
        layoutFloatingControls(transition: .animated(duration: 0.3, curve: .spring))
        needsLayout = true
    }

    private func loadPreview() {
        guard window != nil, isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else { return }
        previewGeneration = UUID()
        let generation = previewGeneration
        let request = MetaDisposable()
        previewDisposable.set(request)
        request.set((recorder.previewData |> take(1) |> deliverOnMainQueue).start(next: { [weak self] preview in
            guard let self, self.previewGeneration == generation else { return }
            self.applyPreview(preview)
        }))
    }

    private func startBlinking() {
        recView.layer?.removeAllAnimations()
        let animate = CABasicAnimation(keyPath: "opacity")
        animate.fromValue = 1.0
        animate.toValue = 0.3
        animate.repeatCount = 10000
        animate.duration = 1.5
        animate.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.linear)
        recView.layer?.add(animate, forKey: "opacity")
    }

    private func refreshScrubber() {
        guard let preview else {
            return
        }
        scrubber.update(duration: preview.duration, waveform: preview.waveform, trimRange: trimRange, position: previewPlayer?.position ?? trimRange.lowerBound, isPlaying: previewPlayer?.isPlaying ?? false, isVideo: isVideoRecorder)
    }

    private func applyPreview(_ preview: ChatRecordingPreviewData?) {
        guard isPaused, !isResuming, !recorder.isPreparingSubmission, !isDismissing, !recorder.isCancelled else { return }
        guard let preview, preview.duration.isFinite, preview.duration > 0 else {
            return
        }
        self.preview = preview
        recorder.analyticsRecordingJourney?.previewReady()
        self.trimRange = RecordingTrimState(duration: preview.duration, range: recorder.trimRange).range
        recorder.updateTrimRange(self.trimRange, duration: preview.duration)

        if isVideoRecorder {
            scrubber.setVideo(path: preview.path, placeholder: preview.thumb)
        } else {
            let player = RecordingPreviewPlayer(postbox: chatInteraction.interactionContext.account.postbox, preview: preview, trimRange: trimRange)
            player.onUpdate = { [weak self] in
                self?.refreshScrubber()
            }
            previewPlayer = player
        }

        refreshScrubber()
        needsLayout = true
    }

    private func updateTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        guard !isResuming, !recorder.isPreparingSubmission else { return }
        guard let preview, preview.duration.isFinite, preview.duration > 0 else { return }
        let range = RecordingTrimState(duration: preview.duration, range: range).range
        recorder.analyticsRecordingJourney?.trimChanged(changed: self.trimRange != range, committed: applied)
        self.trimRange = range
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
        scrubber.setVideo(path: nil, placeholder: nil)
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
            verifyAlert_button(for: parent, information: strings().chatInputRecordingViewResumeDiscardTrimmed, ok: strings().chatInputRecordingViewResume, cancel: strings().modalCancel, successHandler: { [weak self] _ in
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
                    alert(for: parent, info: strings().unknownError)
                }
            }
        }))
    }

    private func setResuming(_ value: Bool) {
        isResuming = value
        pauseControl.isEnabled = !value && !recorder.isPreparingSubmission
        scrubber.userInteractionEnabled = !value && !recorder.isPreparingSubmission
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
            pauseControl.isEnabled = false
            scrubber.userInteractionEnabled = false
            singleTimeControl.isEnabled = false
        case .failed:
            singleTimeControl.isEnabled = true
            setResuming(false)
            loadPreview()
            if let parent {
                alert(for: parent, info: strings().unknownError)
            }
        }
    }

    private func discardRecording() {
        recorder.analyticsRecordingJourney?.cancel()
        resetPreviewState()
        recorder.discard(from: chatInteraction, closingOtherModals: true)
    }

    private func stopAndSend() {
        guard !isResuming, !recorder.isPreparingSubmission else { return }
        recorder.isOneTime = singleTimeControl.isSelected
        recorder.analyticsRecordingJourney?.setOneTime(singleTimeControl.isSelected)
        recorder.send(from: chatInteraction, via: .release, closingOtherModals: true)
    }

    private func stopAndCancel() {
        guard let parent else { return }
        if state == .fixed {
            recorder.analyticsRecordingJourney?.step(.openConfirmation)
            let presentation = (recorder.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
            verifyAlert_button(for: parent, information: strings().chatRecordingCancel, ok: strings().alertDiscard, cancel: strings().alertNO, successHandler: { [weak self] _ in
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

extension ChatInputRecordingView: ChatInputGlassMorphing {
    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        let bar = convert(visible ? visibleFrame(glassEffect) : glassEffect.frame, from: glassEffect.superview)
        let attach: NSRect
        if isPaused, let host = deleteButton.superview {
            attach = convert(visible ? visibleFrame(deleteButton) : deleteButton.frame, from: host)
        } else {
            attach = NSMakeRect(bar.minX, bar.minY, min(bar.width, bar.height), bar.height)
        }
        let voice: NSRect? = didUpdateSendButtonCenter ? NSMakeRect(sendButtonCenter.x - 2, sendButtonCenter.y - 2, 4, 4) : nil
        return ChatInputGlassSlots(attach: attach, text: bar, voice: voice)
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        glassEffect.isHidden = hidden
        deleteButton.setGlassEffectHidden(hidden)
    }
}

final class RecordingTimerView: View {
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        self.chatTheme = theme as? TelegramPresentationTheme
        super.updateLocalizationAndTheme(theme: theme)
    }
    private let textView = TextView()
    private let font = NSFont.digits(.text, weight: .regular)
    private var base: Double = 0
    private var baseTimestamp: Double = 0
    private var displayed: Double = 0
    private var text: String = ""
    private var animator: ConstantDisplayLinkAnimator?

    required init(frame frameRect: NSRect = NSZeroRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(duration: TimeInterval, running: Bool) {
        if duration < base {
            displayed = duration
        }
        base = duration
        baseTimestamp = CACurrentMediaTime()

        if running {
            if animator == nil {
                animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                    self?.render()
                })
                animator?.isPaused = false
            }
        } else {
            stop()
        }
        render()
    }

    func stop() {
        animator?.isPaused = true
        animator = nil
    }

    private func render() {
        let elapsed = animator != nil ? max(0, CACurrentMediaTime() - baseTimestamp) : 0
        displayed = max(displayed, base + elapsed)

        let seconds = Int(displayed)
        let centiseconds = Int((displayed - TimeInterval(seconds)) * 100)
        let text = String.durationTransformed(elapsed: seconds) + String(format: ",%02d", centiseconds)
        guard text != self.text else {
            return
        }
        self.text = text

        let layout = TextViewLayout(.initialize(string: text, color: theme.colors.text, font: font), maximumNumberOfLines: 1, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        textView.update(layout)
        setFrameSize(textView.frame.size)
        superview?.needsLayout = true
    }

    deinit {
        stop()
    }
}
