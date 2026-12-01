import AlertsUI
import AppKit
import AVFoundation
import ChatUI
import FilePanels
import HiddenChats
import InputDataUI
import InputView
import LocalAnimations
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

public func showStoryCreator(context: any AccountContextProtocol, window: Window, source: NSView? = nil) {
    guard findModal(StoryCreationController.self) == nil else { return }
    showModal(with: StoryCreationController(context: context), for: window, animationType: .alpha, morphSource: source.map { view in
        return { [weak view] in view }
    })
}

private final class StoryCreationController: ModalViewController {
    private struct Source {
        let file: StoryDraftFile
        var frame: CGImage
        let videoDuration: Double?
        var location: StoryCreationSourceLocation?
        var collage: StoryVideoCollage?
        var rawCollage: StoryVideoComposition?
        var imported = false
        var cameraCapture = false
        var videoStart: Double = 0

        func videoFrame(at time: Double) -> CGImage? {
            if let rawCollage {
                return StoryCreationRendering.videoPreview(rawCollage.asset, at: time, composition: rawCollage.video)
            }
            return StoryCreationRendering.videoPreview(AVURLAsset(url: file.url), at: time)
        }
    }

    private struct PreviewPlayback {
        let position: Double
        let playingVideo: Bool
        let playingPhoto: Bool
    }

    private struct MediaFramingGesture {
        let zoom: CGFloat
        let offset: CGPoint
        let framing: StoryCreationFraming?
        var rawAngle: CGFloat
        var hasStartedRotating: Bool
        let frame: CGImage
        let playback: PreviewPlayback
        let showedVideo: Bool
    }

    private struct InsetPlacementGesture {
        let original: StoryCreationVideoNote.Placement
        var current: StoryCreationVideoNote.Placement
        var rawRotation: CGFloat
        let constrained: Bool
        let playback: PreviewPlayback
        let apply: (StoryCreationVideoNote.Placement) -> CGImage?
    }

    private struct Clip {
        var file: StoryDraftFile
        var adjustments: StoryCreationDrafts.Adjustments = .init()
        var note: StoryCreationVideoNote?
        var canvas: (any StoryCanvasEdits)?
        var collage: StoryVideoCollage?
        var soundtrack: StoryCreationAudioTrack?
        var needsInitialFraming = false

        func preparedAdjustments(photo: CGImage?) -> StoryCreationDrafts.Adjustments {
            guard needsInitialFraming else { return adjustments }
            var prepared = adjustments
            if let photo {
                prepared.framing = StoryCreationFraming.forImport(photo)
            } else {
                prepared.framing = StoryCreationFraming.forVideoImport(file.url)
            }
            return prepared
        }
    }

    private let context: any AccountContextProtocol
    private let operation = MetaDisposable()
    private let thumbnails = MetaDisposable()
    private let noteThumbnails = MetaDisposable()
    private let soundtrackWaveform = MetaDisposable()
    private var soundtrack: StoryCreationAudioTrack?
    private var soundtrackSnapshot: StoryCreationAudioTrack?
    private var editingSoundtrack = false
    private var photoAudioPlayer: AVPlayer?
    private var photoAudioObserver: Any?
    private var photoAudioEndObserver: NSObjectProtocol?
    private var cameraEntered = false
    private var videoMode = false
    private var showAdjustment = false
    private var adjustmentSnapshot: (adjustments: StoryCreationDrafts.Adjustments, playback: PreviewPlayback)?
    private var storyPeriod = 24
    private var richCaption: Updated_ChatTextInputState?
    private lazy var captionInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
    private lazy var captionSuggestions = InputContextHelper(chatInteraction: captionInteraction)
    private let captionMentionSearch = MetaDisposable()
    private var captionMention: StoryCaptionMention?
    private var captionMentionPeers = Set<PeerId>()
    private let renderQueue = Queue(name: "StoryCreationImport")
    private let contentView = StoryCreationView(frame: .zero)
    private var isEditingCaption: Bool { window?.firstResponder === contentView.caption.inputView }
    private var embeddedCanvas: ViewController?
    private var canvasEdits: (any StoryCanvasEdits)?
    private var animatedPhotoBase: CGImage?
    private var animatedPhoto: StoryPhotoPreviewAnimation?
    private var sharing = false
    private var noteCamera: StoryCreationCamera?
    private var note: StoryCreationVideoNote?
    private var playbackComposition: StoryVideoComposition?
    private var insetGesture: InsetPlacementGesture?
    private var videoInsetSelected = false
    private var noteRecording = false
    private var noteFinishing = false
    private var source: Source?
    private var mediaFramingGesture: MediaFramingGesture?
    private var adjustments = StoryCreationDrafts.Adjustments()
    private var clips: [Clip] = []
    private var clipIndex = 0
    private let draftStore: StoryCreationDrafts
    private var drafts: [StoryCreationDrafts.Draft] = []
    private var openedDraft: StoryCreationDrafts.Draft?
    private var confirmingClose = false
    private var savingDraft = false
    private var busy = false
    private var choosing = false
    private var closePhotoLibraryPicker: (() -> Void)?
    private var closing = false
    private var capture: StoryCreationCamera?
    private var secondaryCapture: StoryCreationCamera?
    private var dualReady = false
    private var dualSwapped = false
    private var dualCorner = StoryDualCameraCorner(rawValue: UserDefaults.standard.integer(forKey: "StoryDualCameraCorner")) ?? .topRight
    private var dualTake: StoryDualCameraTake?
    private var dualDeadline: DispatchWorkItem?

    private var canStartCameraCapture: Bool { cameraReady && (secondaryCapture == nil || dualReady) }
    private var cameraReady = false
    private var cameraCapabilities = StoryCreationCamera.Capabilities()
    private var collage: StoryPhotoCollage?
    private var collageTiles: [StoryCollageTile] = []
    private var collageTileEdit: (index: Int, tile: StoryCollageTile)?
    private var collageEditorWasPlaying: Bool?
    private let collageThumbnails = MetaDisposable()
    private var requestingCamera = false
    private var capturePending = false
    private var shutterDown = false
    private var recording = false
    private var recordingLocked = false
    private var stoppingLockedRecording = false
    private var microphoneRequest: UUID?
    private var shutterHoldRequested = false
    private var recordingClock: Foundation.Timer?
    private var captureZoom: CGFloat = 1
    private var recordingBaseZoom: CGFloat = 1
    private var switchingCamera = false
    private var lastCameraSwitch: TimeInterval?
    private var flippedDuringHold = false
    private var shutterTimer: DispatchWorkItem?
    private var videoObserver: Any?
    private var observedPlayer: AVPlayer?
    private var videoEndObserver: NSObjectProtocol?
    private var playbackNeedsComposition = true
    private var enhanceGestureStart: CGFloat?
    private var resumeAfterEnhance = false
    private var player: AVPlayer? { contentView.playerLayer.player }
    private var resumeAfterTimelineEdit = false

    init(context: any AccountContextProtocol) {
        self.context = context
        self.draftStore = StoryCreationDrafts(accountPath: context.account.basePath)
        super.init(frame: CGRect(x: 0, y: 0, width: 420, height: 700))
        bar = .init(height: 0)
    }

    deinit {
        closePhotoLibraryPicker?()
        operation.dispose()
        captionMentionSearch.dispose()
        thumbnails.dispose()
        noteThumbnails.dispose()
        soundtrackWaveform.dispose()
        clearPhotoAudioPlayer()
        collageThumbnails.dispose()
        removePlaybackObservers()
        shutterTimer?.cancel()
        recordingClock?.invalidate()
        noteCamera?.stop()
        dualDeadline?.cancel()
        secondaryCapture?.stop()
        capture?.stop()
    }

    override func initializer() -> NSView { contentView }
    override var dynamicSize: Bool { true }
    override var closable: Bool { false }
    override var hasBorder: Bool { false }
    override var containerBackground: NSColor { .clear }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        window?.set(handler: { [weak self] event in
            self?.handlePlaybackKey(event) ?? .rejected
        }, with: self, for: .Space, priority: .modal)
        window?.set(handler: { [weak self] event in
            guard let self, self.isEditingCaption else { return .rejected }
            return event.modifierFlags.contains(.shift) || self.contentView.caption.inputView.hasMarkedText() ? .invokeNext : .rejected
        }, with: self, for: .Return, priority: .supreme)
        window?.set(escape: { [weak self] _ in
            guard let self, self.isEditingCaption, self.captionMention != nil else { return .rejected }
            self.dismissCaptionMentions()
            return .invoked
        }, with: self, priority: .supreme)
        guard !cameraEntered else { return }
        cameraEntered = true
        if StoryCreationCamera.isAuthorized(for: .video) {
            startCamera()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        dismissCaptionMentions()
        window?.removeAllHandlers(for: self)
        super.viewWillDisappear(animated)
    }

    private func handlePlaybackKey(_ event: NSEvent) -> KeyHandlerResult {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return .rejected }
        if window?.firstResponder is NSTextView { return .invokeNext }
        guard !closing, !busy, !choosing, !sharing, !confirmingClose, !savingDraft, embeddedCanvas == nil,
              !contentView.isPreviewTransitioning, mediaFramingGesture == nil, insetGesture == nil else { return .rejected }
        if !contentView.collageClipPlay.isHidden, contentView.collageClipPlay.isEnabled {
            if !event.isARepeat { toggleCollageClipPlayback() }
        } else if !contentView.play.isHidden, contentView.play.isEnabled {
            if !event.isARepeat { togglePlayback() }
        } else {
            return .rejected
        }
        return .invoked
    }

    override func returnKeyAction() -> KeyHandlerResult {
        if contentView.isPreviewTransitioning || choosing { return .invoked }
        if isEditingCaption { return .invokeNext }
        if editingSoundtrack {
            applySoundtrack()
            return .invoked
        }
        if collageTileEdit != nil {
            applyCollageTileEdit()
            return .invoked
        }
        if collageReady && !busy {
            finishCollage()
            return .invoked
        }
        if let embeddedCanvas {
            return embeddedCanvas.returnKeyAction()
        }
        if showAdjustment {
            finishAdjustments(apply: true)
            return .invoked
        }
        if contentView.next.isEnabled, !contentView.next.isHidden {
            continueToPrivacy()
            return .invoked
        }
        return .rejected
    }

    override func measure(size: NSSize) {
        modal?.resize(with: StoryCreationView.preferredSize(in: size), animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = contentView
        for (button, action) in [
            (view.gallery, #selector(chooseMedia)),
            (view.camera, #selector(toggleCamera)),
            (view.flip, #selector(switchCamera)),
            (view.dual, #selector(toggleDualCamera)),
            (view.collageButton, #selector(chooseCollageLayout)),
            (view.collageContinue, #selector(finishCollage)),
            (view.collageTrimDone, #selector(applyCollageTileEdit)),
            (view.collageTrimCancel, #selector(cancelCollageTileEdit)),
            (view.collageClipPlay, #selector(toggleCollageClipPlayback)),
            (view.edit, #selector(drawMedia)),
            (view.text, #selector(addText)),
            (view.stickers, #selector(addSticker)),
            (view.adjustments, #selector(toggleAdjustments)),
            (view.timer, #selector(showTimer)),
            (view.crop, #selector(cropMedia)),
            (view.drafts, #selector(openDrafts)),
            (view.link, #selector(editLink)),
            (view.audio, #selector(openSoundtrackOptions)),
            (view.audioDone, #selector(applySoundtrack)),
            (view.audioCancel, #selector(cancelSoundtrack)),
            (view.closeButton, #selector(requestClose)),
            (view.play, #selector(togglePlayback)),
            (view.mute, #selector(toggleMute)),
            (view.save, #selector(saveMedia)),
            (view.videoNote, #selector(toggleVideoNote)),
        ] {
            button.set(handler: { [weak self] control in
                guard let self else { return }
                NSApp.sendAction(action, to: self, from: control)
            }, for: .Click)
        }
        view.shutter.target = self
        view.shutter.action = #selector(captureAction)
        view.collageClipVolume.target = self
        view.collageClipVolume.action = #selector(changeCollageClipVolume)
        view.audioVolume.target = self
        view.audioVolume.action = #selector(changeSoundtrackVolume)
        view.next.set(handler: { [weak self] _ in self?.continueToPrivacy() }, for: .Click)
        view.shutter.pressed = { [weak self] in self?.pressShutter() }
        view.shutter.dragged = { [weak self] delta in self?.dragShutter(delta) }
        view.shutter.released = { [weak self] delta in self?.releaseShutter(delta) }
        view.batchNavigation.target = self
        view.batchNavigation.action = #selector(selectClip)
        view.caption.context = context
        captionInteraction.movePeerToInput = { [weak self] peer in
            self?.insertCaptionMention(peer)
        }
        captionSuggestions.getHeight = { [weak view] in
            min(168, max(0, (view?.captionGlass.frame.minY ?? 0) - 10))
        }
        view.onCaptionLayout = { [weak self] in
            guard let self, self.captionSuggestions.accessoryView != nil else { return }
            self.captionSuggestions.updateLayout(animated: false)
        }
        view.caption.interactions.responderDidUpdate = { [weak self] in
            guard let self else { return }
            self.updateCaptionMentions(self.contentView.caption.inputTextState)
        }
        view.caption.interactions.processEnter = { [weak self] event in
            if event.modifierFlags.contains(.shift) { return false }
            guard let self else { return true }
            self.window?.makeFirstResponder(self.contentView)
            return true
        }
        view.caption.interactions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.contentView.needsLayout = true
            self.updateCaptionMentions(state)
            guard self.isEditingCaption else { return }
            self.adjustments.caption = state.string
            if self.clipIndex == 0 {
                self.richCaption = state
            }
        }
        view.cameraMode.didSelect = { [weak self] index in
            self?.videoMode = index == 0
            self?.updateControls()
        }
        view.colorPanel.onCancel = { [weak self] in self?.finishAdjustments(apply: false) }
        view.colorPanel.onDone = { [weak self] in self?.finishAdjustments(apply: true) }
        view.colorPanel.onChange = { [weak self] tool, value in
            guard let self else { return }
            if tool == .enhance {
                self.adjustments.enhance = value
            } else {
                var colors = self.adjustments.colors ?? StoryCreationColorSettings()
                colors.values[tool.rawValue] = value
                self.adjustments.colors = colors
            }
            self.updatePreview()
        }
        view.colorPanel.onTint = { [weak self] band, tint in
            guard let self else { return }
            var colors = self.adjustments.colors ?? StoryCreationColorSettings()
            colors.setTint(tint, for: band)
            self.adjustments.colors = colors
            self.updatePreview()
        }
        view.colorPanel.onBlur = { [weak self] blur in
            guard let self else { return }
            var colors = self.adjustments.colors ?? StoryCreationColorSettings()
            colors.blur = blur
            self.adjustments.colors = colors
            self.updatePreview()
        }
        view.blurGuide.onChange = { [weak self] blur in self?.contentView.colorPanel.changeBlur(blur) }
        view.colorPanel.onCurve = { [weak self] channel, points in
            guard let self else { return }
            var colors = self.adjustments.colors ?? StoryCreationColorSettings()
            colors.curves[channel.rawValue] = points
            self.adjustments.colors = colors
            self.updatePreview()
        }
        let beginTimelineEdit: () -> Void = { [weak self] in
            guard let self else { return }
            self.resumeAfterTimelineEdit = (self.player?.rate ?? 0) != 0
            self.player?.pause()
            self.updatePlaybackButton(playing: false)
        }
        view.timeline.onBeginSeeking = beginTimelineEdit
        view.timeline.onSeek = { [weak self] time in
            self?.scrubVideo(to: time)
        }
        view.timeline.usesStoryTrimming = true
        view.timeline.onBeginTrimming = beginTimelineEdit
        view.timeline.minimumDuration = 0.5
        view.timeline.maximumDuration = StoryCreationRendering.maximumVideoDuration
        view.timeline.onTrim = { [weak self] start, end, isRightHandle in
            self?.updateTrim(start: start, end: end)
            self?.scrubVideo(to: isRightHandle ? end : start)
        }
        view.timeline.onEndTrimming = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.videoRange.lowerBound)
        }
        view.timeline.onEndSeeking = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.contentView.timeline.position)
        }
        view.timeline.onSelectTrack = { [weak view] in view?.selectNoteTimeline(false, animated: true) }
        view.noteTimeline.setAccessibilityLabel(strings().storyCreationControllerVideoNoteTimeline)
        view.noteTimeline.onSelectTrack = { [weak view] in view?.selectNoteTimeline(true, animated: true) }
        view.noteTimeline.onMoveCollapsedTrack = { [weak self] delta in
            guard let self, let note = self.note, note.timing.dualVideo == nil else { return }
            let timeline = self.contentView.timeline
            let width = timeline.frame.width - 2 * VideoScrubberView.handleWidth
            guard width > 0 else { return }
            let range = self.videoRange
            let length = note.timing.trimEnd - note.timing.trimStart
            let latest = max(range.lowerBound, range.upperBound - length)
            let start = note.timing.start + Double(delta / width) * timeline.duration
            self.note?.timing.start = min(latest, max(range.lowerBound, start))
            self.updateNoteTimelineRange()
        }
        view.noteTimeline.minimumDuration = 0.1
        view.noteTimeline.onBeginTrimming = beginTimelineEdit
        view.noteTimeline.onTrim = { [weak self] start, end, _ in
            guard let self else { return }
            self.note?.timing.trimStart = start
            self.note?.timing.trimEnd = end
            self.updateNoteTimelineRange()
        }
        view.noteTimeline.onEndTrimming = { [weak self] in
            guard let self, let note = self.note else { return }
            self.playbackNeedsComposition = true
            self.finishTimelineEdit(resumingAt: note.timing.start, refreshPausedPreview: true)
        }
        view.noteTimeline.onSeek = { [weak self] time in
            guard let self, let timing = self.note?.timing else { return }
            self.scrubVideo(to: timing.start + time - timing.trimStart)
        }
        view.noteTimeline.onBeginSeeking = beginTimelineEdit
        view.noteTimeline.onEndSeeking = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.contentView.timeline.position)
        }
        view.audioTimeline.setAccessibilityLabel(strings().storyCreationControllerSoundtrackTrim)
        view.audioTimeline.minimumDuration = 0.1
        view.audioTimeline.onSeek = { [weak self] time in self?.seekSoundtrack(to: time) }
        view.audioTimeline.onTrim = { [weak self] start, end, right in
            guard let self else { return }
            self.soundtrack?.timing.trim = start...end
            self.playbackNeedsComposition = true
            self.seekSoundtrack(to: right ? end : start, updateComposition: false)
        }
        view.collageTimeline.setAccessibilityLabel(strings().storyCreationControllerCollageClipTrim)
        view.collageTimeline.usesStoryTrimming = true
        view.collageTimeline.minimumDuration = 0.5
        view.collageTimeline.maximumDuration = StoryCreationRendering.maximumVideoDuration
        view.collageTimeline.onSeek = { [weak self] time in self?.seekCollageTrim(to: time) }
        view.collageTimeline.onTrim = { [weak self] start, end, right in
            self?.collageTileEdit?.tile.trim = start...end
            self?.seekCollageTrim(to: right ? end : start)
        }
        view.onCollagePlaybackPosition = { [weak self] time in
            guard let self, let edit = self.collageTileEdit, let range = edit.tile.range else { return }
            self.contentView.collageTimeline.setPosition(min(range.upperBound, max(range.lowerBound, time - edit.tile.videoStart)))
        }
        view.onCollageFramingChange = { [weak self] delta, scale, anchor, viewport in
            self?.changeCollageFraming(delta: delta, scale: scale, anchor: anchor, viewport: viewport)
        }
        view.canReorderCollage = { [weak self] in
            guard let self else { return false }
            return self.collageReady && self.collageTileEdit == nil && !self.busy && !self.closing
        }
        view.onReorderCollage = { [weak self] start, end in
            guard let self, self.collageReady, self.collageTileEdit == nil, !self.busy,
                  self.collageTiles.indices.contains(start), self.collageTiles.indices.contains(end) else { return }
            self.collageTiles.swapAt(start, end)
            self.contentView.setCollage(self.collage, tiles: self.collageTiles)
        }
        view.onImport = { [weak self] in self?.selectFiles($0) }
        view.canDismissCamera = { [weak self] in
            guard let self else { return false }
            return self.source == nil && !self.busy && !self.choosing && !self.recording && !self.capturePending
                && !self.closing && !self.requestingCamera && self.collageTiles.isEmpty
        }
        view.onDismissCamera = { [weak self] in
            self?.finish()
        }
        view.editorDismissalMode = { [weak self] in
            guard let self, self.source != nil, !self.busy, !self.closing, !self.confirmingClose, !self.savingDraft,
                  !self.sharing, !self.choosing, self.noteCamera == nil, self.insetGesture == nil,
                  self.embeddedCanvas == nil, !self.showAdjustment, !self.editingSoundtrack,
                  self.collageEditorWasPlaying == nil, !self.isEditingCaption else { return nil }
            return self.needsDraftConfirmation ? .confirmDraft : .dismiss
        }
        view.onDismissEditor = { [weak self] in self?.requestClose() }
        view.onHorizontalScroll = { [weak self] delta in
            guard let self, let source = self.source, !self.busy, !self.showAdjustment, self.noteCamera == nil, self.collageEditorWasPlaying == nil,
                  self.embeddedCanvas == nil, !self.isEditingCaption else { return false }
            if self.enhanceGestureStart == nil {
                self.enhanceGestureStart = self.adjustments.enhance
                self.resumeAfterEnhance = (self.player?.rate ?? 0) != 0
                if source.videoDuration != nil,
                   let frame = source.videoFrame(at: self.contentView.timeline.position) {
                    self.source?.frame = frame
                }
            }
            var value = min(1, max(-1, self.adjustments.enhance + delta * 1.8 / max(1, self.contentView.bounds.width)))
            if let start = self.enhanceGestureStart, start != 0 {
                value = start > 0 ? max(0, value) : min(0, value)
            }
            self.adjustments.enhance = value
            self.updatePreview()
            self.contentView.showEnhanceValue(value)
            return true
        }
        view.onEndEnhance = { [weak self] in
            guard let self else { return }
            self.enhanceGestureStart = nil
            if self.resumeAfterEnhance, !self.showAdjustment, self.embeddedCanvas == nil, self.noteCamera == nil {
                self.resumePlayback(at: self.contentView.timeline.position)
            }
            self.resumeAfterEnhance = false
            self.updateAnimatedPhotoPlayback()
        }
        view.onCameraMagnify = { [weak self] amount in
            guard let self, !self.busy, self.capture != nil, self.collage == nil else { return }
            self.setCaptureZoom(self.captureZoom * (1 + amount))
        }
        view.canMoveDualPreview = { [weak self] in self?.canMoveDualPreview == true }
        view.onSwapDualCamera = { [weak self] in self?.swapDualCamera() }
        view.onDualCornerChanged = { [weak self] corner in
            self?.dualCorner = corner
            self?.dualTake?.corner = corner
            UserDefaults.standard.set(corner.rawValue, forKey: "StoryDualCameraCorner")
        }
        view.onPreviewClick = { [weak self] point in self?.clickPreview(at: point) }
        view.onFramingBegan = { [weak self] point in self?.beginMediaFraming(at: point) == true }
        view.onFramingChanged = { [weak self] translation, scale, anchor in
            self?.changeMediaFraming(translation: translation, scale: scale, anchor: anchor)
        }
        view.onFramingRotated = { [weak self] angle in self?.rotateMedia(by: angle) }
        view.onInsetHandleDragged = { [weak self] scale, rotation in
            self?.changeInsetPlacement(offset: .zero, scale: scale, rotation: rotation)
        }
        view.onFramingEnded = { [weak self] apply in self?.endMediaFraming(apply: apply) }
        drafts = draftStore.list()
        contentView.setCameraMessage(strings().storyCreationControllerEnableCameraOrChooseMedia)
        updateControls()
        readyOnce()
    }

    private var canSuggestCaptionMentions: Bool {
        isEditingCaption && !contentView.captionGlass.isHidden && contentView.caption.inputView.isEditable
            && !contentView.caption.inputView.hasMarkedText() && !sharing && !closing && !confirmingClose && embeddedCanvas == nil
    }

    private func updateCaptionMentions(_ state: Updated_ChatTextInputState) {
        guard canSuggestCaptionMentions,
              let mention = StoryCaptionMention(text: state.string, selection: state.selectionRange) else {
            dismissCaptionMentions()
            return
        }
        guard captionMention != mention else { return }
        dismissCaptionMentions()
        captionMention = mention

        let peers: Signal<[Peer], NoError>
        if mention.query.isEmpty {
            peers = context.engine.peers.recentPeers() |> map { recent in
                guard case let .peers(peers) = recent else { return [] }
                return peers.filter { $0.addressName?.isEmpty == false }
            }
        } else {
            peers = context.engine.contacts.searchLocalPeers(query: mention.query.lowercased()) |> map { results in
                results.compactMap { result -> Peer? in
                    guard let peer = result.peer, case .user = peer, peer.addressName?.isEmpty == false else { return nil }
                    return peer._asPeer()
                }
            }
        }

        let visiblePeers = combineLatest(peers, HiddenChatsContext.context(for: context.account).visibility) |> map { peers, visibility in
            peers.filter { visibility.isVisible($0.id) }
        }

        captionMentionSearch.set((visiblePeers |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self, self.canSuggestCaptionMentions, self.captionMention == mention else { return }
            self.captionMentionPeers = Set(peers.map(\.id))
            self.captionSuggestions.context(with: peers.isEmpty ? nil : .mentions(peers), for: self.contentView,
                                            relativeView: self.contentView.captionGlass, animated: false)
        }))
    }

    private func dismissCaptionMentions() {
        guard captionMention != nil else { return }
        captionMention = nil
        captionMentionPeers.removeAll()
        captionMentionSearch.set(nil)
        captionSuggestions.viewWillRemove()
        captionSuggestions.context(with: nil, for: contentView, relativeView: contentView.captionGlass, animated: false)
    }

    private func insertCaptionMention(_ peer: Peer) {
        let caption = contentView.caption
        let state = caption.inputTextState
        guard canSuggestCaptionMentions, captionMentionPeers.contains(peer.id), let username = peer.addressName,
              let mention = captionMention, mention == StoryCaptionMention(text: state.string, selection: state.selectionRange) else { return }
        let replacement = mention.replacingUsername(with: username, in: state.inputText)
        dismissCaptionMentions()
        caption.interactions.update { _ in
            Updated_ChatTextInputState(inputText: replacement.text, selectionRange: replacement.selection)
        }
    }

    override func escapeKeyAction() -> KeyHandlerResult {
        if contentView.isPreviewTransitioning { return .invoked }
        if let closePhotoLibraryPicker {
            closePhotoLibraryPicker()
            return .invoked
        }
        if mediaFramingGesture != nil || insetGesture != nil {
            endMediaFraming(apply: false)
            return .invoked
        }
        if editingSoundtrack {
            cancelSoundtrack()
            return .invoked
        }
        if collageTileEdit != nil {
            cancelCollageTileEdit()
            return .invoked
        }
        if let embeddedCanvas {
            return embeddedCanvas.escapeKeyAction()
        }
        if showAdjustment {
            finishAdjustments(apply: false)
        } else if videoInsetSelected {
            videoInsetSelected = false
            updateVideoInsetSelection(at: contentView.timeline.position)
        } else {
            requestClose()
        }
        return .invoked
    }

    private var canChooseMedia: Bool {
        (source == nil || collageEditorWasPlaying != nil) && !busy && !choosing && !closing && !recording && !capturePending
            && !shutterDown && !collageReady && collageTileEdit == nil && noteCamera == nil && microphoneRequest == nil && !switchingCamera
    }

    private lazy var mediaPickerMenu: ContextMenu = {
        let menu = ContextMenu(bottomAnchor: true)
        menu.autoenablesItems = false
        menu.addItem(ContextMenuItem(strings().storyCreationControllerChooseFiles, handler: { [weak self] in
            self?.browseStoryFiles()
        }, itemImage: MenuAnimation.menu_file.value))
        let photos = ContextMenuItem(strings().storyCreationControllerChooseFromPhotos, handler: { [weak self] in
            if #available(macOS 13.0, *) {
                DispatchQueue.main.async { self?.browsePhotoLibrary() }
            }
        }, itemImage: MenuAnimation.menu_copy_media.value)
        if #unavailable(macOS 13.0) {
            photos.isEnabled = false
        }
        menu.addItem(photos)
        return menu
    }()

    @objc private func chooseMedia() {
        let button = contentView.gallery
        guard canChooseMedia, !button.isHidden else { return }
        presentCameraMenu(mediaPickerMenu, from: button)
    }

    private func presentCameraMenu(_ menu: ContextMenu, from button: StoryComposerButton) {
        guard let window = button.window else { return }
        let location = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        AppMenu.show(menu: menu, event: event, for: button)
    }

    private func setChoosingMedia(_ value: Bool) {
        choosing = value
        guard !closing else { return }
        capture?.setPreviewPaused(value)
        secondaryCapture?.setPreviewPaused(value)
        updateControls()
    }

    private func browseStoryFiles() {
        guard canChooseMedia, let window else { return }
        setChoosingMedia(true)
        let allowMultiple = collage.map { $0.count - collageTiles.count > 1 } ?? true
        filePanel(with: photoExts + videoExts + ["webp"], allowMultiple: allowMultiple, for: window) { [weak self] paths in
            guard let self else { return }
            self.setChoosingMedia(false)
            if let paths {
                self.selectFiles(paths.map { URL(fileURLWithPath: $0) })
            }
        }
    }

    @available(macOS 13.0, *)
    private func browsePhotoLibrary() {
        guard canChooseMedia, let window else { return }
        setChoosingMedia(true)
        let picker = StoryPhotoLibraryPicker()
        closePhotoLibraryPicker = { picker.cancel() }
        let limit = collage.map { $0.count - collageTiles.count } ?? 10
        picker.present(in: window, limit: limit) { [weak self] result in
            guard let self else { return }
            self.closePhotoLibraryPicker = nil
            self.setChoosingMedia(false)
            guard !self.closing else { return }
            let open: () -> Void = { [weak self] in self?.selectMedia(result.files) }
            if result.failed > 0, let window = self.window {
                let message = result.files.isEmpty ? strings().storyCreationControllerPhotosImportFailed : strings().storyCreationControllerPhotosImportPartiallyFailed
                alert(for: window, info: message, completion: open)
            } else {
                open()
            }
        }
    }

    private func selectFiles(_ urls: [URL]) {
        selectMedia(urls.map { StoryDraftFile($0) })
    }

    private func selectMedia(_ files: [StoryDraftFile]) {
        guard let first = files.first, !sharing, !busy, !choosing, !closing, !recording, !capturePending,
              collageTileEdit == nil, noteCamera == nil else { return }
        if collage != nil {
            addCollageTiles(files)
            return
        }
        load(first, imported: true) { [weak self] in
            guard let self else { return }
            self.richCaption = nil
            self.clips = files.map { Clip(file: $0, needsInitialFraming: true) }
            self.clipIndex = 0
        }
    }

    private func storeActiveClip() {
        guard let source, clips.indices.contains(clipIndex) else { return }
        clips[clipIndex] = Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)
    }

    @objc private func selectClip() {
        guard !busy else { return }
        let index = clipIndex + (contentView.batchNavigation.selectedSegment == 0 ? -1 : 1)
        guard clips.indices.contains(index) else { return }
        storeActiveClip()
        let clip = clips[index]
        load(clip.file, adjustments: clip.adjustments, note: clip.note, canvas: clip.canvas, collage: clip.collage, soundtrack: clip.soundtrack,
             keepOpenedDraft: true, initializeFraming: clip.needsInitialFraming, imported: source?.imported == true) { [weak self] in
            self?.clipIndex = index
        }
    }

    private func load(_ file: StoryDraftFile, adjustments: StoryCreationDrafts.Adjustments = .init(), note: StoryCreationVideoNote? = nil, canvas: (any StoryCanvasEdits)? = nil, collage: StoryVideoCollage? = nil, soundtrack: StoryCreationAudioTrack? = nil, draft: StoryCreationDrafts.Draft? = nil, keepOpenedDraft: Bool = false, initializeFraming: Bool = true, imported: Bool = false, cameraCapture: Bool = false, resumeAt: (position: Double, playing: Bool)? = nil, onLoaded: (() -> Void)? = nil) {
        guard !busy, !closing, !recording, !capturePending else { return }
        let wasPlaying = (player?.rate ?? 0) != 0
        let position = contentView.timeline.position
        player?.pause()
        photoAudioPlayer?.pause()
        setBusy(true)
        let signal = Signal<(Source?, (any StoryCanvasEdits)?, StoryCreationAudioTrack?), NoError> { [draftStore] subscriber in
            let restored: (any StoryCanvasEdits)?
            let retainedCollage: StoryVideoCollage?
            let restoredAudio: StoryCreationAudioTrack?
            do {
                retainedCollage = try draft.flatMap { try draftStore.collage($0) } ?? collage
                restoredAudio = try draft.flatMap { try draftStore.soundtrack($0) } ?? soundtrack
                if let draft, let data = try draftStore.canvas(draft) {
                    guard let restore = StoriesHooks.shared.restoreStoryCanvas else {
                        subscriber.putNext((nil, nil, nil))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    restored = try restore(data)
                } else {
                    restored = canvas
                }
            } catch {
                subscriber.putNext((nil, nil, nil))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            var source: Source?
            if let retainedCollage {
                source = retainedCollage.compose().flatMap { composition in
                    let image = StoryCreationRendering.videoPreview(composition.asset, at: adjustments.coverTime ?? 0, composition: composition.video)
                        ?? StoryCreationRendering.videoPreview(composition.asset, composition: composition.video)
                    return image.map {
                        Source(file: file, frame: $0, videoDuration: retainedCollage.duration, collage: retainedCollage, rawCollage: composition)
                    }
                }
            } else if let photo = StoryCreationRendering.readPhoto(file.url) {
                source = Source(file: file, frame: photo, videoDuration: nil,
                    location: adjustments.sourceLocation ?? StoryCreationSourceLocation.photo(at: file.url))
            } else {
                let asset = AVURLAsset(url: file.url)
                let duration = asset.duration.seconds
                if duration.isFinite, duration > 0, let frame = StoryCreationRendering.videoPreview(asset, at: adjustments.coverTime ?? 0) ?? StoryCreationRendering.videoPreview(asset) {
                    source = Source(file: file, frame: frame, videoDuration: duration,
                        location: adjustments.sourceLocation ?? StoryCreationSourceLocation.video(asset),
                        videoStart: asset.tracks(withMediaType: .video).first?.timeRange.start.seconds ?? 0)
                } else {
                    source = nil
                }
            }
            source?.imported = imported
            source?.cameraCapture = cameraCapture
            subscriber.putNext((source, restored, restoredAudio))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue

        operation.set(signal.start(next: { [weak self] source, restored, restoredAudio in
            guard let self else { return }
            guard let source else {
                if cameraCapture { self.contentView.finishCameraHandoff(restoring: true) }
                self.setBusy(false)
                if wasPlaying {
                    self.resumePlayback(at: position)
                }
                self.showMediaError()
                return
            }
            let fromCamera = self.source == nil || self.collageEditorWasPlaying != nil
            self.stopCamera()
            onLoaded?()
            self.source = source
            self.adjustments = adjustments
            if initializeFraming, draft == nil, adjustments.framing == nil {
                self.adjustments.framing = StoryCreationFraming.forImport(source.frame)
            }
            self.adjustments.sourceLocation = source.location
            if source.collage != nil, let duration = source.videoDuration {
                if let start = self.adjustments.trimStart, start > duration - min(0.5, duration) + 0.001 {
                    self.adjustments.trimStart = nil
                    self.adjustments.trimEnd = nil
                }
                if let cover = self.adjustments.coverTime, !self.videoRange.contains(cover) {
                    self.adjustments.coverTime = nil
                }
            }
            self.canvasEdits = restored
            self.soundtrack = restoredAudio
            self.editingSoundtrack = false
            self.soundtrackSnapshot = nil
            self.updateSoundtrackTimeline()
            self.note = source.videoDuration == nil ? nil : note
            self.updateNoteTimeline()
            self.showAdjustment = false
            if !keepOpenedDraft {
                self.richCaption = nil
                self.openedDraft = draft
            }
            let savedCaption = adjustments.caption ?? ""
            let richCaption = self.clipIndex == 0 && self.richCaption?.string == savedCaption ? self.richCaption : nil
            self.contentView.caption.set(richCaption?.textInputState() ?? ChatTextInputState(inputText: savedCaption))
            self.contentView.needsLayout = true
            self.setupPlayback(source: source)
            self.contentView.playerLayer.isHidden = true
            self.updatePreview(animated: !cameraCapture)
            self.setBusy(false)
            let playAfterHandoff = { [weak self, file = source.file] in
                guard let self, !self.closing, self.source?.file === file, source.videoDuration != nil, resumeAt == nil else { return }
                self.resumePlayback(at: self.videoRange.lowerBound)
            }
            let cameraMotion: Bool
            if cameraCapture, fromCamera, let editor = self.contentView.editorHandoffFrame() {
                let image = StoryCreationRendering.blurredPreview(editor.image) ?? editor.image
                let camera = self.contentView.cameraHandoffFrame(image: image)
                cameraMotion = self.contentView.animatePreviewHandoff(from: camera, to: editor, completion: playAfterHandoff)
            } else {
                cameraMotion = false
            }
            if cameraCapture {
                self.contentView.finishCameraHandoff(restoring: false)
            }
            if fromCamera {
                self.contentView.animateEditorChrome(fromCapture: cameraCapture)
            }
            self.updateFilmstrip(source)
            if source.videoDuration != nil {
                if let resumeAt {
                    let range = self.videoRange
                    let position = range.contains(resumeAt.position) && resumeAt.position < range.upperBound - 0.05
                        ? resumeAt.position : range.lowerBound
                    if resumeAt.playing {
                        self.resumePlayback(at: position)
                    } else {
                        self.scrubVideo(to: position)
                    }
                } else if !cameraMotion {
                    self.resumePlayback(at: self.videoRange.lowerBound)
                }
            }
        }))
    }

    private func updateFilmstrip(_ source: Source) {
        thumbnails.set(nil)
        contentView.timeline.setThumbnails([])
        guard source.videoDuration != nil else { return }
        let raw = AVURLAsset(url: source.file.url)
        let dual = note.flatMap { note in
            note.timing.dualVideo == nil ? nil : note.compose(base: raw, range: 0...(source.videoDuration ?? 0), zoom: 1,
                                                              offset: .zero, enhance: 0, link: nil, colors: nil)
        }
        let composition = source.rawCollage ?? dual
        let asset: AVAsset = composition?.asset ?? raw
        let signal = generateVideoScrubberThumbs(for: asset, composition: composition?.video, size: CGSize(width: 70, height: 44), count: 8, gradually: false, blur: false)
        thumbnails.set((signal |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.contentView.timeline.setThumbnails(images)
        }))
    }

    private func updatePreview(animated: Bool = false, frame: CGImage? = nil) {
        guard let source else { return }
        player?.pause()
        contentView.playerLayer.isHidden = true
        let time = contentView.timeline.position
        let base: CGImage?
        let image: CGImage?
        if let note, note.timing.dualVideo != nil {
            base = nil
            let raw = frame ?? source.videoFrame(at: min(time, videoRange.upperBound - 0.01)) ?? source.frame
            image = StoryCreationRendering.dualVideoPreview(main: raw, note: note, at: time, baseStart: source.videoStart,
                adjustments: adjustments, canvas: canvasEdits)?(note.timing.placement ?? .init())
        } else {
            base = StoryCreationRendering.photo(frame ?? source.frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, note: note?.frame(at: time))
            image = base.map { canvasEdits?.renderPhoto($0) ?? $0 }
        }
        animatedPhoto = nil
        animatedPhotoBase = source.videoDuration == nil && canvasEdits?.hasAnimation == true ? base : nil
        contentView.setAnimatedPhotoFrame(nil)
        contentView.setPreview(image, animated: animated)
        updateAnimatedPhotoPlayback()
        if showAdjustment, let image {
            let raw = frame ?? source.frame
            let size = framingSize(for: raw)
            let transform = StoryCreationRendering.sourceToStoryTransform(size: size, zoom: adjustments.zoom,
                offset: adjustments.offset, framing: adjustments.framing)
            contentView.blurGuide.update(adjustments.colors?.blur ?? .init(), sourceSize: size, transform: transform)
            contentView.updateBlurGuideVisibility()
            contentView.colorPanel.setHistogramImage(image)
        }
        playbackNeedsComposition = true
        updatePlaybackButton(playing: false)
    }

    private func updateAnimatedPhotoPlayback() {
        guard !busy, !closing, !sharing, embeddedCanvas == nil, !showAdjustment, enhanceGestureStart == nil, mediaFramingGesture == nil, insetGesture == nil,
              let image = animatedPhotoBase, let canvasEdits else {
            if animatedPhoto != nil {
                animatedPhoto = nil
                contentView.setAnimatedPhotoFrame(nil)
            }
            return
        }
        if animatedPhoto == nil {
            animatedPhoto = StoryPhotoPreviewAnimation(image: image, canvas: canvasEdits) { [weak self] image in
                self?.contentView.setAnimatedPhotoFrame(image)
            }
        }
    }

    private func updateControls() {
        updateAnimatedPhotoPlayback()
        let editingCollage = collageEditorWasPlaying != nil
        let hasMedia = capture == nil && source != nil && !editingCollage
        let video = hasMedia && source?.videoDuration != nil
        let editingVideoTile = collageTileEdit?.tile.videoDuration != nil
        contentView.updatePresentation(editing: hasMedia, video: video, showAdjustment: showAdjustment, cameraAvailable: cameraReady, period: storyPeriod, editingVideoTile: editingVideoTile)
        contentView.setEditorCollage(hasMedia ? source?.collage?.grid : nil)
        contentView.camera.isHidden = hasMedia || editingCollage || capture != nil || requestingCamera || busy
        contentView.camera.isEnabled = !busy && !requestingCamera
        contentView.cameraMode.update(titles: [strings().storyCreationControllerVideo, strings().storyCreationControllerPhoto], selectedIndex: videoMode ? 0 : 1, animated: false)
        let canChangeCamera = !busy && !recording && !capturePending
        let trimmingCollage = collageTileEdit != nil
        contentView.cameraMode.isHidden = hasMedia || trimmingCollage || collageReady || recording
        contentView.cameraMode.isEnabled = canChangeCamera && !collageReady
        contentView.shutter.isHidden = hasMedia || collageReady || trimmingCollage
        contentView.collageContinue.isHidden = hasMedia || !collageReady || trimmingCollage
        contentView.collageContinue.isEnabled = !busy
        let editingAudibleTile = collageTileEdit?.tile.hasAudio == true
        contentView.collageTimeline.isHidden = !editingVideoTile
        contentView.collageClipPlay.isHidden = !editingVideoTile
        contentView.collageClipVolume.isHidden = !editingAudibleTile
        contentView.collageVolumeValue.isHidden = !editingAudibleTile
        contentView.collageTrimDone.isHidden = !trimmingCollage
        contentView.collageTrimCancel.isHidden = !trimmingCollage
        contentView.shutter.isEnabled = canStartCameraCapture && !busy && !capturePending
        let holding = recording && !recordingLocked
        let shutterState: StoryCaptureShutterState = recording ? (holding ? .holding : .handsFree) : (videoMode ? .video : .photo)
        contentView.updateRecordingPresentation(shutterState)
        contentView.shutter.alphaValue = contentView.shutter.isEnabled ? 1 : 0.32
        let canSwitchCamera = cameraReady && cameraCapabilities.canSwitch
        let canUseDualCamera = cameraReady && cameraCapabilities.alternateDeviceID != nil && collage == nil
        contentView.flip.isHidden = hasMedia || trimmingCollage || collageReady || !canSwitchCamera
        contentView.dual.isHidden = hasMedia || editingCollage || recording || !canUseDualCamera
        contentView.dual.isEnabled = canUseDualCamera && canChangeCamera && !switchingCamera
        contentView.dual.glyphTintColor = dualReady ? .systemYellow : .white
        contentView.dual.setAccessibilityValue(dualReady ? strings().storyCreationControllerOn : strings().storyCreationControllerOff)
        contentView.dual.toolTip = cameraCapabilities.alternateDeviceID == nil ? strings().storyCreationControllerConnectDualCamera : strings().storyCreationControllerDualCamera
        contentView.collageButton.isHidden = recording || (hasMedia && (source?.collage == nil || showAdjustment))
        contentView.flip.isEnabled = canStartCameraCapture && canSwitchCamera && !busy && !capturePending && !switchingCamera
        contentView.collageButton.isEnabled = canChangeCamera && !trimmingCollage && noteCamera == nil
        contentView.collageButton.isSelected = collage != nil
        let canEdit = !busy && noteCamera == nil
        contentView.edit.isEnabled = canEdit
        contentView.text.isEnabled = canEdit
        contentView.stickers.isEnabled = canEdit
        contentView.adjustments.isEnabled = canEdit
        contentView.crop.isEnabled = canEdit
        contentView.caption.inputView.isEditable = canEdit
        contentView.caption.interactions.inputIsEnabled = canEdit
        if !canSuggestCaptionMentions { dismissCaptionMentions() }
        contentView.timer.isEnabled = canEdit
        contentView.videoNote.isHidden = !video || showAdjustment
        contentView.videoNote.isEnabled = !busy && !noteFinishing
        contentView.updateVideoNoteIcon(recording: noteRecording, hasNote: note != nil)
        if let dual = note?.timing.dualVideo {
            let title = dual.showsInset ? strings().storyCreationControllerEditCameraInset : strings().storyCreationControllerRestoreCameraInset
            contentView.videoNote.toolTip = title
            contentView.videoNote.setAccessibilityLabel(title)
            contentView.videoNote.setStoryIcon("CameraDualIcon")
        }
        contentView.noteTimeline.isHidden = !video || showAdjustment || note == nil || note?.timing.dualVideo != nil
        contentView.noteTimeline.isEnabled = canEdit
        if contentView.noteTimeline.isHidden {
            contentView.selectNoteTimeline(false)
        }
        updateNotePlayhead(at: contentView.timeline.position)
        contentView.gallery.isHidden = hasMedia || trimmingCollage || editingCollage || recording
        contentView.gallery.isEnabled = canChooseMedia
        contentView.drafts.isHidden = hasMedia || drafts.isEmpty || collage != nil || recording
        contentView.drafts.isEnabled = !busy
        contentView.audio.isEnabled = canEdit
        contentView.audioTimeline.isEnabled = canEdit
        contentView.audio.configure(soundtrack == nil ? strings().storyCreationControllerAddAudio : strings().storyCreationControllerEditAudio, symbol: soundtrack == nil ? "music.note" : "waveform", size: 16)
        contentView.link.isEnabled = canEdit
        let linkURL = canvasEdits?.mediaAreas.reversed().compactMap { area -> String? in
            if case let .link(_, url) = area { return url }
            return nil
        }.first ?? adjustments.link?.url
        contentView.link.isSelected = linkURL != nil
        contentView.link.toolTip = linkURL ?? strings().storyCreationControllerLink
        contentView.batchPosition.isHidden = !hasMedia || clips.count < 2
        contentView.batchNavigation.isHidden = contentView.batchPosition.isHidden
        contentView.batchPosition.stringValue = "\(clipIndex + 1) / \(clips.count)"
        contentView.batchNavigation.setEnabled(canEdit && clipIndex > 0, forSegment: 0)
        contentView.batchNavigation.setEnabled(canEdit && clipIndex + 1 < clips.count, forSegment: 1)
        contentView.next.isHidden = !hasMedia || showAdjustment
        contentView.next.isEnabled = canEdit
        contentView.play.isHidden = (!video && (!hasMedia || soundtrack == nil)) || showAdjustment
        contentView.play.isEnabled = canEdit
        contentView.timeline.isEnabled = canEdit
        contentView.mute.isEnabled = canEdit
        contentView.save.isEnabled = canEdit
        contentView.updateSoundtrackControls(visible: hasMedia && soundtrack != nil && !showAdjustment,
            editing: editingSoundtrack, title: soundtrack?.title)
        updateMuteButton()
        contentView.needsLayout = true
    }

    private func setBusy(_ value: Bool, showInlineProgress: Bool = true) {
        busy = value
        if value && showInlineProgress {
            contentView.progress.startAnimation(nil)
        } else {
            contentView.progress.stopAnimation(nil)
        }
        updateControls()
    }

    private var videoRange: ClosedRange<Double> {
        return StoryCreationRendering.videoRange(duration: source?.videoDuration ?? 0, start: adjustments.trimStart, end: adjustments.trimEnd)
    }

    private func removePlaybackObservers() {
        if let videoObserver {
            observedPlayer?.removeTimeObserver(videoObserver)
        }
        if let videoEndObserver {
            NotificationCenter.default.removeObserver(videoEndObserver)
        }
        videoObserver = nil
        observedPlayer = nil
        videoEndObserver = nil
    }

    private func setupPlayback(source: Source) {
        removePlaybackObservers()
        let range = videoRange
        contentView.timeline.update(duration: source.videoDuration ?? 0, trimStart: range.lowerBound,
                                    trimEnd: range.upperBound, position: range.lowerBound)
        guard source.videoDuration != nil else {
            contentView.playerLayer.player = nil
            return
        }
        let asset: AVAsset = source.rawCollage?.asset ?? AVURLAsset(url: source.file.url)
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = source.rawCollage?.video
        playbackComposition = source.rawCollage
        installVideoItem(item, on: AVPlayer())
    }

    private func installVideoItem(_ item: AVPlayerItem, on player: AVPlayer) {
        removePlaybackObservers()
        item.forwardPlaybackEndTime = CMTime(seconds: videoRange.upperBound, preferredTimescale: 600)
        player.replaceCurrentItem(with: item)
        contentView.playerLayer.player = player
        updatePlaybackMute()
        observedPlayer = player
        videoObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak player] time in
            guard let self, let player, self.player === player, player.rate != 0 else { return }
            self.contentView.timeline.setPosition(time.seconds)
            self.updateNotePlayhead(at: time.seconds)
            self.updateSoundtrackPlayhead(at: time.seconds)
        }
        videoEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak player] _ in
            guard let self, let player, self.player === player else { return }
            player.pause()
            self.updatePlaybackButton(playing: false)
        }
    }

    private func preparePlayback() {
        guard playbackNeedsComposition, let player, let source, let duration = source.videoDuration else { return }
        let asset = AVURLAsset(url: source.file.url)
        if let collage = source.collage {
            playbackComposition = collage.compose(zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance,
                link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits, note: note, soundtrack: soundtrack) ?? source.rawCollage
        } else if let note {
            playbackComposition = note.compose(base: asset, range: 0...duration, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits, soundtrack: soundtrack)
        } else if let soundtrack {
            playbackComposition = StoryCreationRendering.composeWithSoundtrack(base: asset, range: 0...duration, zoom: adjustments.zoom,
                offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits,
                soundtrack: soundtrack)
        } else {
            playbackComposition = nil
        }
        if let playbackComposition {
            let item = AVPlayerItem(asset: playbackComposition.asset)
            item.videoComposition = playbackComposition.video
            installVideoItem(item, on: player)
        } else {
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = StoryCreationRendering.videoComposition(asset: asset, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                                            enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits)
            installVideoItem(item, on: player)
        }
        playbackNeedsComposition = false
    }

    private func updateTrim(start: Double, end: Double) {
        adjustments.trimStart = start
        adjustments.trimEnd = end
        if let cover = adjustments.coverTime, !videoRange.contains(cover) {
            adjustments.coverTime = nil
        }
        player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
    }

    private func scrubVideo(to time: Double, updateComposition: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let player, !busy else {
            completion?(false)
            return
        }
        if updateComposition {
            preparePlayback()
        }
        player.pause()
        contentView.playerLayer.isHidden = false
        let range = videoRange
        let position = min(range.upperBound, max(range.lowerBound, time))
        contentView.timeline.setPosition(position)
        updateNotePlayhead(at: position)
        updateSoundtrackPlayhead(at: position)
        let frame = CMTime(seconds: previewFrameTime(at: time), preferredTimescale: 600)
        player.seek(to: frame, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            guard let completion else { return }
            Queue.mainQueue().async { completion(finished) }
        }
        updatePlaybackButton(playing: false)
    }

    private func updatePlaybackButton(playing: Bool, animated: Bool = false) {
        contentView.updatePlaybackIcon(playing: playing, animated: animated)
    }

    @objc private func togglePlayback() {
        if source?.videoDuration == nil, soundtrack != nil {
            togglePhotoSoundtrack(animateIcon: true)
            return
        }
        guard let player, !busy else { return }
        if player.rate != 0 {
            player.pause()
            updatePlaybackButton(playing: false, animated: true)
        } else {
            let range = videoRange
            let position = contentView.timeline.position
            resumePlayback(at: range.contains(position) && position < range.upperBound - 0.05 ? position : range.lowerBound, animateIcon: true)
        }
    }

    private func finishTimelineEdit(resumingAt time: Double, refreshPausedPreview: Bool = false) {
        let shouldResume = resumeAfterTimelineEdit
        resumeAfterTimelineEdit = false
        if shouldResume {
            resumePlayback(at: time)
        } else if refreshPausedPreview {
            scrubVideo(to: time)
        }
    }

    private func resumePlayback(at time: Double, animateIcon: Bool = false) {
        guard let player, !busy else { return }
        scrubVideo(to: time)
        player.play()
        updatePlaybackButton(playing: true, animated: animateIcon)
    }

    private func suspendPreview() -> PreviewPlayback {
        let playback = PreviewPlayback(position: contentView.timeline.position,
            playingVideo: (player?.rate ?? 0) != 0, playingPhoto: (photoAudioPlayer?.rate ?? 0) != 0)
        player?.pause()
        photoAudioPlayer?.pause()
        updatePlaybackButton(playing: false)
        return playback
    }

    private func resumePreview(_ playback: PreviewPlayback) {
        guard !closing else { return }
        if playback.playingVideo {
            resumePlayback(at: playback.position)
        } else if playback.playingPhoto, photoAudioPlayer?.rate == 0 {
            togglePhotoSoundtrack()
        }
    }

    private func beginMediaFraming(at point: CGPoint) -> Bool {
        guard let source, capture == nil, !busy, !closing, !sharing, !showAdjustment, embeddedCanvas == nil,
              noteCamera == nil, insetGesture == nil, collageEditorWasPlaying == nil, enhanceGestureStart == nil,
              !editingSoundtrack, mediaFramingGesture == nil else { return false }
        if let note = videoInset(at: point) {
            guard beginVideoInset(note, source: source) else { return false }
            videoInsetSelected = true
            return true
        }
        videoInsetSelected = false
        updateVideoInsetSelection(at: contentView.timeline.position)
        if let canvas = canvasEdits as? any StoryCameraInsetEdits, let transform = canvas.cameraInset(at: point) {
            return beginPhotoInset(transform, canvas: canvas, source: source)
        }
        let showedVideo = !contentView.playerLayer.isHidden
        let playback = suspendPreview()
        let frame: CGImage
        if source.videoDuration != nil, showedVideo {
            guard let videoFrame = source.videoFrame(at: min(playback.position, videoRange.upperBound - 0.01)) else {
                resumePreview(playback)
                return false
            }
            frame = videoFrame
        } else {
            frame = source.frame
        }
        let angle = adjustments.framing?.angle ?? 0
        mediaFramingGesture = MediaFramingGesture(zoom: adjustments.zoom, offset: adjustments.offset,
            framing: adjustments.framing, rawAngle: angle, hasStartedRotating: abs(angle) >= 0.03,
            frame: frame, playback: playback, showedVideo: showedVideo)
        return true
    }

    private func framingSize(for image: CGImage) -> CGSize {
        let size = CGSize(width: image.width, height: image.height)
        return note?.timing.dualVideo == nil ? size : StoryCreationRendering.dualPortraitSize(for: size)
    }

    private func changeMediaFraming(translation: CGPoint, scale: CGFloat, anchor: CGPoint) {
        if insetGesture != nil {
            changeInsetPlacement(offset: CGPoint(x: translation.x, y: -translation.y), scale: scale, rotation: 0)
            return
        }
        guard let gesture = mediaFramingGesture, scale.isFinite, scale > 0, scale != 1 || translation != .zero else { return }
        let size = framingSize(for: gesture.frame)
        let framing = StoryCreationRendering.reframedCrop(in: size, zoom: adjustments.zoom, offset: adjustments.offset,
            translation: translation, scale: scale, anchor: anchor, fitsLandscape: adjustments.framing?.fitsLandscape == true)
        adjustments.zoom = framing.zoom
        adjustments.offset = framing.offset
        updatePreview(frame: gesture.frame)
    }

    private func rotateMedia(by delta: CGFloat) {
        if insetGesture != nil {
            changeInsetPlacement(offset: .zero, scale: 1, rotation: -delta)
            return
        }
        guard var gesture = mediaFramingGesture, let source, delta.isFinite, delta != 0 else { return }
        gesture.rawAngle = (gesture.rawAngle + delta).remainder(dividingBy: 2 * .pi)
        if !gesture.hasStartedRotating {
            if abs(gesture.rawAngle) >= 0.08 * .pi {
                gesture.hasStartedRotating = true
                gesture.rawAngle = gesture.framing?.angle ?? 0
            }
            mediaFramingGesture = gesture
            return
        }
        mediaFramingGesture = gesture
        let snapped = StoryCreationFraming.snapped(gesture.rawAngle)
        let angle = snapped ?? gesture.rawAngle
        guard angle != (adjustments.framing?.angle ?? 0) else { return }
        if snapped != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        }
        var framing = adjustments.framing ?? StoryCreationFraming(angle: angle, source: source.frame)
        framing.angle = angle
        adjustments.framing = framing
        updatePreview(frame: gesture.frame)
    }

    private func endMediaFraming(apply: Bool) {
        if insetGesture != nil {
            endInsetPlacement(apply: apply)
            return
        }
        guard let gesture = mediaFramingGesture else { return }
        mediaFramingGesture = nil
        if !apply {
            adjustments.zoom = gesture.zoom
            adjustments.offset = gesture.offset
            adjustments.framing = gesture.framing
            if !gesture.showedVideo {
                updatePreview()
            }
        }
        if gesture.showedVideo && !gesture.playback.playingVideo {
            scrubVideo(to: gesture.playback.position)
        } else {
            resumePreview(gesture.playback)
        }
        updateAnimatedPhotoPlayback()
    }

    private func updateNotePlayhead(at time: Double) {
        updateVideoInsetSelection(at: time)
        guard let timing = note?.timing, timing.dualVideo == nil else { return }
        contentView.noteTimeline.setPosition(min(timing.trimEnd, max(timing.trimStart, time - timing.start + timing.trimStart)))
    }

    private func previewFrameTime(at time: Double) -> Double {
        let range = videoRange
        return max(range.lowerBound, min(time, range.upperBound - 0.01))
    }

    private func visibleVideoInset(at time: Double) -> StoryCreationVideoNote? {
        let time = previewFrameTime(at: time)
        guard let note, note.timing.dualVideo?.showsInset != false,
              time >= note.timing.start, time < note.timing.end else { return nil }
        return note
    }

    private func updateVideoInsetSelection(at time: Double) {
        guard insetGesture == nil else { return }
        let visible = videoInsetSelected && !busy && !closing && !sharing && !showAdjustment && !editingSoundtrack
            && embeddedCanvas == nil && collageEditorWasPlaying == nil && noteCamera == nil
        let placement = visible ? visibleVideoInset(at: time).map { $0.timing.placement ?? .init() } : nil
        contentView.showInsetSelection(placement, showsHandles: true)
    }

    private func videoInset(at point: CGPoint) -> StoryCreationVideoNote? {
        guard let note = visibleVideoInset(at: contentView.timeline.position) else { return nil }
        if videoInsetSelected && contentView.isInsetResizeHandle(at: point) { return note }
        let size = CGSize(width: 9, height: 16)
        let frame = (note.timing.placement ?? .init()).frame(in: size)
        let distance = hypot(point.x * size.width - frame.midX, point.y * size.height - frame.midY)
        return distance <= frame.width / 2 ? note : nil
    }

    private func beginVideoInset(_ note: StoryCreationVideoNote, source: Source) -> Bool {
        let position = previewFrameTime(at: contentView.timeline.position)
        guard let noteFrame = note.frame(at: position), let frame = source.videoFrame(at: position) else { return false }
        let render: ((StoryCreationVideoNote.Frame) -> CGImage?)?
        if note.timing.dualVideo != nil {
            let preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: position, baseStart: source.videoStart,
                                                                   adjustments: adjustments, canvas: canvasEdits)
            render = preview.map { renderer in { renderer($0.placement) } }
        } else {
            render = StoryCreationRendering.notePlacementPreview(frame, zoom: adjustments.zoom, offset: adjustments.offset,
                framing: adjustments.framing, enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors,
                canvas: canvasEdits, time: position)
        }
        guard let render, let preview = render(noteFrame) else { return false }
        beginInsetPlacement(noteFrame.placement, constrained: true, preview: preview) { [weak self] placement in
            self?.note?.timing.placement = placement
            return render(.init(image: noteFrame.image, placement: placement))
        }
        return true
    }

    private func beginPhotoInset(_ transform: StoryCameraInsetTransform, canvas: any StoryCameraInsetEdits, source: Source) -> Bool {
        guard source.videoDuration == nil,
              let base = StoryCreationRendering.photo(source.frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors) else { return false }
        let initial = StoryCreationVideoNote.Placement(center: transform.center, widthFraction: transform.widthFraction, rotation: transform.rotation)
        beginInsetPlacement(initial, constrained: false, preview: canvas.renderPhoto(base)) { [weak self] placement in
            var moved = transform
            moved.center = placement.center
            moved.widthFraction = placement.widthFraction
            moved.rotation = placement.rotation ?? 0
            let updated: any StoryCanvasEdits = placement == initial ? canvas : canvas.placingCameraInset(moved)
            self?.canvasEdits = updated
            return updated.renderPhoto(base)
        }
        return true
    }

    private func beginInsetPlacement(_ placement: StoryCreationVideoNote.Placement, constrained: Bool, preview: CGImage,
                                     apply: @escaping (StoryCreationVideoNote.Placement) -> CGImage?) {
        let playback = suspendPreview()
        insetGesture = InsetPlacementGesture(original: placement, current: placement, rawRotation: placement.rotation ?? 0,
                                             constrained: constrained, playback: playback, apply: apply)
        contentView.setPreview(preview, animated: false)
        contentView.playerLayer.isHidden = true
        updateAnimatedPhotoPlayback()
        contentView.showInsetSelection(placement, constrained: constrained, showsHandles: constrained)
    }

    private func changeInsetPlacement(offset: CGPoint, scale: CGFloat, rotation: CGFloat) {
        guard var gesture = insetGesture, offset.x.isFinite, offset.y.isFinite, scale.isFinite, scale > 0, rotation.isFinite,
              offset != .zero || scale != 1 || rotation != 0 else { return }
        if offset != .zero {
            gesture.current.center.x = min(1, max(0, gesture.current.center.x + offset.x))
            gesture.current.center.y = min(1, max(0, gesture.current.center.y + offset.y))
        }
        if scale != 1 {
            let range: ClosedRange<CGFloat> = gesture.constrained ? 0.15...0.65 : 0.025...2.0
            let fraction = gesture.current.widthFraction * scale
            gesture.current.widthFraction = min(range.upperBound, max(range.lowerBound, fraction))
        }
        if rotation != 0 {
            gesture.rawRotation = (gesture.rawRotation + rotation).remainder(dividingBy: 2 * .pi)
            let snapped = StoryCreationFraming.snapped(gesture.rawRotation)
            if let snapped, snapped != gesture.current.rotation {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
            }
            gesture.current.rotation = snapped ?? gesture.rawRotation
        }
        insetGesture = gesture
        if let preview = gesture.apply(gesture.current) {
            contentView.setPreview(preview, animated: false)
        }
        contentView.showInsetSelection(gesture.current, constrained: gesture.constrained, showsHandles: gesture.constrained)
    }

    private func endInsetPlacement(apply: Bool) {
        guard let gesture = insetGesture else { return }
        insetGesture = nil
        if !apply, let preview = gesture.apply(gesture.original) {
            contentView.setPreview(preview, animated: false)
        }
        updateVideoInsetSelection(at: gesture.playback.position)
        if source?.videoDuration == nil {
            updatePreview()
            resumePreview(gesture.playback)
            return
        }
        if apply, note?.timing.dualVideo != nil, let source {
            updateFilmstrip(source)
        }
        playbackNeedsComposition = true
        if gesture.playback.playingVideo {
            resumePreview(gesture.playback)
        } else {
            scrubVideo(to: gesture.playback.position)
        }
    }

    private func updateNoteTimelineRange() {
        if let timing = note?.timing, timing.isValid {
            contentView.videoNoteTimelineRange = timing.start..<timing.end
        } else {
            contentView.videoNoteTimelineRange = nil
        }
    }

    private func updateNoteTimeline() {
        videoInsetSelected = false
        updateVideoInsetSelection(at: contentView.timeline.position)
        contentView.selectNoteTimeline(false)
        updateNoteTimelineRange()
        noteThumbnails.set(nil)
        contentView.noteTimeline.setThumbnails([])
        guard let note, note.timing.dualVideo == nil else { return }
        let timing = note.timing
        contentView.noteTimeline.update(duration: timing.duration, trimStart: timing.trimStart, trimEnd: timing.trimEnd, position: timing.trimStart)
        let asset = AVURLAsset(url: note.file.url)
        let frames = generateVideoScrubberThumbs(for: asset, composition: nil, size: CGSize(width: 60, height: 40), count: 8, gradually: false, blur: false)
        noteThumbnails.set((frames |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.contentView.noteTimeline.setThumbnails(images)
        }))
    }

    private func removeVideoNote() {
        guard !busy, note != nil, let window else { return }
        verifyAlert(for: window, information: strings().storyCreationControllerRemoveVideoNote, ok: strings().alertDiscard, successHandler: { [weak self] _ in
            guard let self else { return }
            self.note = nil
            self.updateNoteTimeline()
            self.playbackNeedsComposition = true
            self.updateControls()
            self.resumePlayback(at: self.contentView.timeline.position)
        })
    }

    @objc private func toggleCameraInsetVisibility() {
        guard !busy, let source, let dual = note?.timing.dualVideo else { return }
        let playback = suspendPreview()
        note?.timing.dualVideo?.showsInset = !dual.showsInset
        playbackNeedsComposition = true
        updateControls()
        updateFilmstrip(source)
        if playback.playingVideo {
            resumePreview(playback)
        } else {
            scrubVideo(to: playback.position)
        }
    }

    @objc private func toggleVideoNote() {
        if let camera = noteCamera {
            if noteRecording {
                noteFinishing = true
                camera.stopRecording()
                updateControls()
            } else {
                stopNoteCamera()
            }
            return
        }
        guard !busy, !closing, source?.videoDuration != nil else { return }
        if let dual = note?.timing.dualVideo {
            let menu = ContextMenu(bottomAnchor: true)
            let title = dual.showsInset ? strings().storyCreationControllerRemoveCameraInset : strings().storyCreationControllerRestoreCameraInset
            menu.addItem(ContextMenuItem(title, handler: { [weak self] in
                self?.toggleCameraInsetVisibility()
            }, itemImage: (dual.showsInset ? MenuAnimation.menu_eye_slash : .menu_eye).value))
            presentCameraMenu(menu, from: contentView.videoNote)
            return
        }
        if note != nil {
            removeVideoNote()
            return
        }
        let camera = StoryCreationCamera(recordsVideoNote: true)
        noteCamera = camera
        _ = suspendPreview()
        updateControls()
        StoryCreationCamera.requestAccess(for: .video) { [weak self, weak camera] allowed in
            Queue.mainQueue().async {
                guard let self, let camera, self.noteCamera === camera else { return }
                guard allowed else {
                    self.stopNoteCamera()
                    if let window = self.window {
                        alert(for: window, info: strings().storyCreationControllerVideoNoteCameraAccessRequired)
                    }
                    return
                }
                if StoryCreationCamera.needsPermission(for: .audio) {
                    StoryCreationCamera.requestAccess(for: .audio) { [weak self, weak camera] _ in
                        Queue.mainQueue().async {
                            guard let self, let camera, self.noteCamera === camera else { return }
                            self.startNoteCamera(camera)
                        }
                    }
                } else {
                    self.startNoteCamera(camera)
                }
            }
        }
    }

    private func startNoteCamera(_ camera: StoryCreationCamera) {
        camera.onReady = { [weak self, weak camera] ready, _ in
            guard let self, let camera, self.noteCamera === camera else { return }
            guard ready else {
                self.stopNoteCamera()
                if let window = self.window {
                    alert(for: window, info: strings().storyCreationControllerVideoNoteCameraUnavailable)
                }
                return
            }
            let range = self.videoRange
            self.player?.isMuted = true
            self.contentView.setNoteCameraLayer(camera.previewLayer)
            self.scrubVideo(to: range.lowerBound) { [weak self, weak camera] finished in
                guard let self, let camera, self.noteCamera === camera else { return }
                if finished {
                    camera.record(maximumDuration: range.upperBound - range.lowerBound)
                } else {
                    self.stopNoteCamera()
                }
            }
        }
        camera.onRecordingStarted = { [weak self, weak camera] _, _ in
            guard let self, let camera, self.noteCamera === camera else { return }
            self.noteRecording = true
            self.player?.play()
            self.updateControls()
        }
        camera.onCapture = { [weak self, weak camera] result in
            guard let self, let camera, self.noteCamera === camera else { return }
            self.stopNoteCamera()
            guard case let .video(segments)? = result, let file = segments.first?.file,
                  let track = AVURLAsset(url: file.url).tracks(withMediaType: .video).first,
                  track.timeRange.duration.seconds.isFinite, track.timeRange.duration.seconds > 0 else {
                if let window = self.window {
                    alert(for: window, info: strings().storyCreationControllerVideoNoteRecordingFailed)
                }
                return
            }
            let duration = track.timeRange.duration.seconds
            let timing = StoryCreationVideoNote.Timing(start: self.videoRange.lowerBound, duration: duration, trimEnd: duration)
            self.note = StoryCreationVideoNote(file: file, timing: timing)
            self.updateNoteTimeline()
            self.playbackNeedsComposition = true
            self.updateControls()
            self.resumePlayback(at: timing.start)
        }
        camera.start()
    }

    private func stopNoteCamera() {
        let camera = noteCamera
        noteCamera = nil
        noteRecording = false
        noteFinishing = false
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.stop()
        contentView.setNoteCameraLayer(nil)
        player?.pause()
        updatePlaybackMute()
        updatePlaybackButton(playing: false)
        updateControls()
    }

    @objc private func toggleMute() {
        adjustments.muted = adjustments.muted != true
        updatePlaybackMute()
        updateMuteButton(animated: true)
    }

    private func updatePlaybackMute() {
        player?.currentItem?.audioMix = playbackComposition?.audioMix(muted: adjustments.muted == true)
        player?.isMuted = noteCamera != nil || (playbackComposition == nil && adjustments.muted == true)
    }

    private func updateMuteButton(animated: Bool = false) {
        contentView.updateMuteIcon(muted: adjustments.muted == true, animated: animated)
    }

    @objc private func saveMedia() {
        guard let source, let window, !busy, !closing else { return }
        contentView.animateSaveIcon()
        let playback = suspendPreview()
        setBusy(true, showInlineProgress: false)
        let clip = Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits,
                        collage: source.collage, soundtrack: soundtrack)
        var didPrepare = false
        let prepared = render(clip, forPosting: false)
        |> map { media -> StoryDraftFile? in
            guard let media else { return nil }
            switch media.content {
            case .photo:
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
                let file = StoryDraftFile(url, owned: true)
                let bitmap = NSBitmapImageRep(cgImage: media.preview)
                guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94]),
                      (try? data.write(to: url, options: .atomic)) != nil else { return nil }
                return file
            case let .video(file, _, _):
                return file
            }
        }
        |> afterDisposed { [weak self] in
            Queue.mainQueue().async {
                guard let self, !self.closing, !didPrepare else { return }
                self.setBusy(false)
                self.resumePreview(playback)
            }
        }
        operation.set(showModalProgress(signal: prepared, for: window, timeout: 0).start(next: { [weak self, weak window] file in
            didPrepare = true
            Queue.mainQueue().async {
                guard let self, let window, !self.closing else { return }
                guard let file else {
                    self.setBusy(false)
                    self.resumePreview(playback)
                    self.showMediaError()
                    return
                }
                self.savePreparedMedia(file, in: window, playback: playback)
            }
        }))
    }

    private func savePreparedMedia(_ file: StoryDraftFile, in window: Window, playback: PreviewPlayback) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Story." + file.url.pathExtension
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard let self, let window, !self.closing else { return }
            guard response == .OK, let url = panel.url else {
                self.setBusy(false)
                self.resumePreview(playback)
                return
            }
            let destination = Result { try SaveMediaDestination(url: url) }
            self.renderQueue.async { [weak self, weak window] in
                let result = destination.flatMap { destination in Result { try destination.copy(from: file.url.path) } }
                Queue.mainQueue().async {
                    guard let self, let window, !self.closing else { return }
                    self.setBusy(false)
                    self.resumePreview(playback)
                    switch result {
                    case .success:
                        FilePanelsHooks.shared?.showSavedPathSuccess(url.path)
                    case .failure:
                        showModalText(for: window, text: strings().unknownError)
                    }
                }
            }
        }
    }

    @objc private func toggleAdjustments() {
        guard let source, !showAdjustment, !busy else { return }
        let playback = suspendPreview()
        if source.videoDuration != nil, let frame = source.videoFrame(at: playback.position) {
            self.source?.frame = frame
        }
        adjustmentSnapshot = (adjustments, playback)
        showAdjustment = true
        contentView.colorPanel.update(settings: adjustments.colors ?? .init(), enhance: adjustments.enhance,
            isVideo: source.videoDuration != nil)
        contentView.colorPanel.select(.adjustments)
        updateControls()
        updatePreview()
        contentView.animateAdjustmentChrome()
    }

    private func finishAdjustments(apply: Bool) {
        guard let snapshot = adjustmentSnapshot else { return }
        if !apply {
            adjustments = snapshot.adjustments
        }
        adjustmentSnapshot = nil
        showAdjustment = false
        updateControls()
        updatePreview()
        contentView.animateEditorChrome()
        if source?.videoDuration != nil, !snapshot.playback.playingVideo {
            scrubVideo(to: snapshot.playback.position)
        }
        resumePreview(snapshot.playback)
    }

    @objc private func showTimer() {
        let menu = ContextMenu(bottomAnchor: true)
        for hours in [6, 12, 24, 48] {
            let icon = StoryCreationView.durationIcon(hours)
            let image: NSImage?
            if System.legacyMenu {
                icon?.isTemplate = true
                image = icon
            } else {
                image = icon.map { NSImage(cgImage: $0.precomposed(menu.presentation.textColor), size: CGSize(width: 18, height: 18)) }
            }
            menu.addItem(ContextMenuItem(strings().timerHoursOther(hours), handler: { [weak self] in
                self?.changeDuration(hours)
            }, image: image, state: storyPeriod == hours ? .on : .off))
        }
        presentCameraMenu(menu, from: contentView.timer)
    }

    private func changeDuration(_ hours: Int) {
        guard hours == 24 || context.isPremium else {
            if let window {
                FeatureNavigationHooks.shared.showPremiumBoarding(context, window, nil, false, theme)
            }
            return
        }
        storyPeriod = hours
        updateControls()
    }

    @objc private func drawMedia() {
        editMedia(tool: .draw)
    }

    @objc private func cropMedia() {
        guard let source, source.videoDuration == nil, let window, !busy,
              let crop = StoriesHooks.shared.cropStoryPhoto else { return }
        setBusy(true)
        crop(context, window, source.file.url) { [weak self] url in
            let edited = url.map { StoryDraftFile($0, owned: $0 != source.file.url) }
            guard let self, !self.closing else { return }
            self.setBusy(false)
            if let edited, edited.url != source.file.url {
                var updated = self.adjustments
                updated.zoom = 1
                updated.offset = .zero
                updated.framing = nil
                self.load(edited, adjustments: updated, canvas: self.canvasEdits, soundtrack: self.soundtrack, keepOpenedDraft: true)
            }
        }
    }

    @objc private func addText() {
        editMedia(tool: .text)
    }

    @objc private func addSticker() {
        editMedia(tool: .stickers)
    }

    private func closeCanvas() {
        guard let controller = embeddedCanvas else { return }
        controller.viewWillDisappear(false)
        embeddedCanvas = nil
        contentView.setEditorOverlay(nil, animated: !closing)
        controller.viewDidDisappear(false)
        contentView.animateEditorChrome()
        if window?.firstResponder is NSText {
            window?.makeFirstResponder(contentView)
        }
    }

    private func clickPreview(at point: CGPoint) {
        guard source != nil, !busy, !closing, !sharing, !showAdjustment, !editingSoundtrack, embeddedCanvas == nil,
              noteCamera == nil, insetGesture == nil, collageEditorWasPlaying == nil, mediaFramingGesture == nil,
              enhanceGestureStart == nil else { return }
        if videoInset(at: point) != nil {
            videoInsetSelected = true
            updateVideoInsetSelection(at: contentView.timeline.position)
            window?.makeFirstResponder(contentView)
            return
        }
        if videoInsetSelected {
            videoInsetSelected = false
            updateVideoInsetSelection(at: contentView.timeline.position)
            return
        }
        if isEditingCaption {
            window?.makeFirstResponder(contentView)
            return
        }
        editMedia(tool: .preview(point))
    }

    private func editMedia(tool: StoryCreationTool) {
        guard !busy, embeddedCanvas == nil, let source, let window else { return }
        guard let makeCanvas = StoriesHooks.shared.makeStoryCanvas else { return }
        let playback = suspendPreview()
        let frame = source.videoDuration.flatMap { _ in
            source.videoFrame(at: playback.position)
        } ?? source.frame
        let preview: CGImage?
        if let note, note.timing.dualVideo != nil {
            var values = adjustments
            values.link = nil
            preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: playback.position, baseStart: source.videoStart,
                adjustments: values, canvas: nil)?(note.timing.placement ?? .init())
        } else {
            preview = StoryCreationRendering.photo(frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                enhance: adjustments.enhance, colors: adjustments.colors, note: note?.frame(at: playback.position))
        }
        guard let image = preview else {
            resumePreview(playback)
            return
        }
        let restorePlayback: (StoryCreationController) -> Void = { controller in
            if !playback.playingVideo, source.videoDuration != nil {
                controller.scrubVideo(to: playback.position)
            }
            controller.resumePreview(playback)
        }
        let setup = StoryCanvasSetup(tool: tool, sourceLocation: source.location?.coordinate, legacyLink: adjustments.link,
            previewFrame: StoryCreationView.editorPreviewFrame(in:))
        let controller = makeCanvas(context, image, setup, canvasEdits, { [weak self] edits in
            guard let self, !self.closing else { return }
            self.canvasEdits = edits
            self.adjustments.link = nil
            self.source?.frame = frame
            self.closeCanvas()
            self.updatePreview()
            restorePlayback(self)
        }, { [weak self] in
            guard let self, !self.closing else { return }
            self.closeCanvas()
            self.updateAnimatedPhotoPlayback()
            restorePlayback(self)
        })
        embeddedCanvas = controller
        updateAnimatedPhotoPlayback()
        controller.loadViewIfNeeded(contentView.bounds)
        controller.viewWillAppear(false)
        contentView.setEditorOverlay(controller.view, animated: false)
        window.makeFirstResponder(controller.firstResponder())
        controller.viewDidAppear(true)
    }

    @objc private func continueToPrivacy() {
        guard let source, let window, !busy, !closing else { return }
        guard !sharing, findModal(InputDataModalController.self, isAboveTo: self) == nil else { return }
        dismissCaptionMentions()
        if isEditingCaption { window.makeFirstResponder(contentView) }
        sharing = true
        photoAudioPlayer?.pause()
        updateAnimatedPhotoPlayback()
        let wasPlaying = (player?.rate ?? 0) != 0
        let position = contentView.timeline.position
        player?.pause()
        updatePlaybackButton(playing: false)
        storeActiveClip()
        let clips = self.clips.isEmpty ? [Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)] : self.clips
        let submission = StoryCreationSubmission(captions: clips.map { $0.adjustments.caption }, render: { [weak self] in
            guard let self else { return .single(nil) }
            return clips.reduce(Signal<[StoryCreationMedia]?, NoError>.single([])) { accumulated, clip in
                return accumulated |> mapToSignal { [weak self] media -> Signal<[StoryCreationMedia]?, NoError> in
                    guard let self, let media else { return .single(nil) }
                    return self.render(clip, forPosting: true) |> map { rendered in rendered.map { media + [$0] } }
                }
            }
        })
        showModal(with: StoryPrivacyModalController(context: context, presentation: darkAppearance, reason: .create(submission), text: clips.first?.adjustments.caption,
            initialCaption: richCaption?.string == clips.first?.adjustments.caption ? richCaption : nil,
            initialPeriodHours: storyPeriod, onPosted: { [weak self] in
                self?.removeOpenedDraft()
                self?.finish()
            }, onClosed: { [weak self] in
                guard let self else { return }
                self.sharing = false
                self.updateAnimatedPhotoPlayback()
                if wasPlaying, !self.closing {
                    self.resumePlayback(at: position)
                }
            }), for: window, animationType: .bottomToCenter)
    }

    @objc private func openSoundtrackOptions() {
        guard source != nil, !busy, !choosing, !closing, noteCamera == nil else { return }
        guard soundtrack != nil else {
            chooseSoundtrack()
            return
        }
        let menu = ContextMenu(bottomAnchor: true)
        menu.addItem(ContextMenuItem(strings().storyCreationControllerEditAudio, handler: { [weak self] in
            self?.beginSoundtrackEdit()
        }, itemImage: MenuAnimation.menu_edit.value))
        menu.addItem(ContextMenuItem(strings().storyCreationControllerReplaceAudio, handler: { [weak self] in
            self?.chooseSoundtrack()
        }, itemImage: MenuAnimation.menu_replace.value))
        if source?.videoDuration != nil {
            menu.addItem(ContextMenuItem(strings().storyCreationControllerMoveAudioToPlayhead, handler: { [weak self] in
                self?.moveSoundtrack()
            }, itemImage: MenuAnimation.menu_forward.value))
        }
        menu.addItem(ContextMenuItem(strings().storyCreationControllerRemoveAudio, handler: { [weak self] in
            self?.removeSoundtrack()
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        presentCameraMenu(menu, from: contentView.audio)
    }

    @objc private func chooseSoundtrack() {
        guard let source, let window, !busy, !choosing, !closing else { return }
        let range = videoRange
        let start = source.videoDuration == nil ? 0 : range.lowerBound
        let maximum = source.videoDuration == nil ? 15 : range.upperBound - range.lowerBound
        let playback = suspendPreview()
        choosing = true
        filePanel(with: audioExts + ["aac", "aiff", "flac", "caf"], allowMultiple: false, for: window) { [weak self] paths in
            guard let self else { return }
            self.choosing = false
            guard !self.closing else { return }
            guard let path = paths?.first else {
                self.resumePreview(playback)
                return
            }
            self.setBusy(true)
            let signal = Signal<StoryCreationAudioTrack?, NoError> { subscriber in
                let original = StoryDraftFile(URL(fileURLWithPath: path))
                if let audio = StoryCreationAudioTrack(file: original, start: start, maximumDuration: maximum) {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(original.url.pathExtension)
                    let copy = StoryDraftFile(url, owned: true)
                    if (try? FileManager.default.copyItem(at: original.url, to: url)) != nil {
                        subscriber.putNext(StoryCreationAudioTrack(file: copy, start: start, maximumDuration: maximum, title: audio.title))
                    } else {
                        subscriber.putNext(nil)
                    }
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(self.renderQueue) |> deliverOnMainQueue
            self.operation.set(signal.start(next: { [weak self] audio in
                guard let self, !self.closing else { return }
                self.setBusy(false)
                guard let audio else {
                    if let window = self.window {
                        alert(for: window, info: strings().storyCreationControllerAudioOpenFailed, onDeinit: { [weak self] in
                            self?.resumePreview(playback)
                        })
                    } else {
                        self.resumePreview(playback)
                    }
                    return
                }
                self.soundtrackSnapshot = self.soundtrack
                self.editingSoundtrack = true
                self.soundtrack = audio
                self.refreshSoundtrack()
            }))
        }
    }

    @objc private func beginSoundtrackEdit() {
        guard let soundtrack, !editingSoundtrack else { return }
        soundtrackSnapshot = soundtrack
        editingSoundtrack = true
        contentView.audioVolume.floatValue = soundtrack.volume
        updateControls()
    }

    @objc private func applySoundtrack() {
        editingSoundtrack = false
        soundtrackSnapshot = nil
        updateControls()
    }

    @objc private func cancelSoundtrack() {
        soundtrack = soundtrackSnapshot
        editingSoundtrack = false
        soundtrackSnapshot = nil
        refreshSoundtrack()
    }

    @objc private func moveSoundtrack() {
        guard source?.videoDuration != nil, soundtrack != nil else { return }
        let range = videoRange
        soundtrack?.timing.start = min(max(range.lowerBound, range.upperBound - 0.01), contentView.timeline.position)
        refreshSoundtrack()
    }

    @objc private func removeSoundtrack() {
        soundtrack = nil
        refreshSoundtrack()
    }

    private func refreshSoundtrack() {
        player?.pause()
        updatePlaybackButton(playing: false)
        playbackNeedsComposition = true
        updateSoundtrackTimeline()
        updateControls()
        if source?.videoDuration != nil {
            scrubVideo(to: contentView.timeline.position)
        }
    }

    private func updateSoundtrackTimeline() {
        soundtrackWaveform.set(nil)
        contentView.audioTimeline.setThumbnails([])
        clearPhotoAudioPlayer()
        guard let soundtrack else { return }
        let trim = soundtrack.timing.trim
        let limit = source?.videoDuration == nil ? 15 : StoryCreationRendering.maximumVideoDuration
        contentView.audioTimeline.maximumDuration = limit
        contentView.audioTimeline.update(duration: soundtrack.duration, trimStart: trim.lowerBound, trimEnd: trim.upperBound, position: trim.lowerBound)
        contentView.audioVolume.floatValue = soundtrack.volume
        if source?.videoDuration == nil {
            installPhotoSoundtrack(soundtrack)
        }
        let signal = Signal<[CGImage], NoError> { subscriber in
            subscriber.putNext(soundtrack.waveform())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
        soundtrackWaveform.set(signal.start(next: { [weak self] frames in
            self?.contentView.audioTimeline.setThumbnails(frames)
        }))
    }

    private func updateSoundtrackPlayhead(at time: Double) {
        guard let audio = soundtrack else { return }
        let trim = audio.timing.trim
        contentView.audioTimeline.setPosition(min(trim.upperBound, max(trim.lowerBound, time - audio.timing.start + trim.lowerBound)))
    }

    private func seekSoundtrack(to time: Double, updateComposition: Bool = true) {
        guard let audio = soundtrack else { return }
        let trim = audio.timing.trim
        let position = max(trim.lowerBound, min(time, trim.upperBound - 0.01))
        if source?.videoDuration != nil {
            scrubVideo(to: audio.timing.start + position - trim.lowerBound, updateComposition: updateComposition)
        } else if let player = photoAudioPlayer {
            player.pause()
            contentView.audioTimeline.setPosition(position)
            player.seek(to: CMTime(seconds: audio.sourceStart + position, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
            updatePlaybackButton(playing: false)
        }
    }

    @objc private func changeSoundtrackVolume() {
        soundtrack?.timing.volume = contentView.audioVolume.floatValue
        guard let audio = soundtrack else { return }
        if let playbackComposition {
            var updated = playbackComposition
            updated.soundtrackLevels = playbackComposition.soundtrackLevels.mapValues { _ in audio.volume }
            self.playbackComposition = updated
            updatePlaybackMute()
        }
        updatePhotoSoundtrackVolume(audio.volume)
    }

    private func installPhotoSoundtrack(_ audio: StoryCreationAudioTrack) {
        let item = AVPlayerItem(url: audio.file.url)
        let player = AVPlayer(playerItem: item)
        photoAudioPlayer = player
        updatePhotoSoundtrackVolume(audio.volume)
        photoAudioObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak player] time in
            guard let self, let player, self.photoAudioPlayer === player, player.rate != 0 else { return }
            self.contentView.audioTimeline.setPosition(time.seconds - audio.sourceStart)
        }
        photoAudioEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.updatePlaybackButton(playing: false)
        }
    }

    private func clearPhotoAudioPlayer() {
        if let photoAudioObserver {
            photoAudioPlayer?.removeTimeObserver(photoAudioObserver)
        }
        if let photoAudioEndObserver {
            NotificationCenter.default.removeObserver(photoAudioEndObserver)
        }
        photoAudioObserver = nil
        photoAudioEndObserver = nil
        photoAudioPlayer?.pause()
        photoAudioPlayer = nil
    }

    private func updatePhotoSoundtrackVolume(_ volume: Float) {
        guard let item = photoAudioPlayer?.currentItem else { return }
        let mix = AVMutableAudioMix()
        mix.inputParameters = item.asset.tracks(withMediaType: .audio).map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
        item.audioMix = mix
    }

    private func togglePhotoSoundtrack(animateIcon: Bool = false) {
        guard !busy, let player = photoAudioPlayer, let audio = soundtrack else { return }
        if player.rate != 0 {
            player.pause()
            updatePlaybackButton(playing: false, animated: animateIcon)
        } else {
            let trim = audio.timing.trim
            let position = contentView.audioTimeline.position
            let start = trim.contains(position) && position < trim.upperBound - 0.05 ? position : trim.lowerBound
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: audio.sourceStart + trim.upperBound, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: audio.sourceStart + start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            updatePlaybackButton(playing: true, animated: animateIcon)
        }
    }

    @objc private func editLink() {
        editMedia(tool: .link)
    }

    private func render(_ clip: Clip, forPosting: Bool) -> Signal<StoryCreationMedia?, NoError> {
        let canvas = forPosting ? clip.canvas?.forPosting() : clip.canvas
        return Signal<CGImage?, NoError> { subscriber in
            subscriber.putNext(clip.collage == nil ? StoryCreationRendering.readPhoto(clip.file.url) : nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(renderQueue)
        |> mapToSignal { photo in
            let adjustments = clip.preparedAdjustments(photo: photo)
            if let photo {
                guard let base = StoryCreationRendering.photo(photo, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                    enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors) else { return .single(nil) }
                let areas = (adjustments.link.map { [$0.area] } ?? []) + (clip.canvas?.mediaAreas ?? [])
                let still = {
                    let image = canvas?.renderPhoto(base) ?? base
                    return StoryCreationMedia(preview: image, dimensions: PixelDimensions(width: Int32(image.width), height: Int32(image.height)),
                        content: .photo, mediaAreas: areas, caption: adjustments.caption)
                }
                if var soundtrack = clip.soundtrack {
                    soundtrack.timing.start = 0
                    let duration = min(15, soundtrack.selectedDuration)
                    let poster = canvas?.renderPhoto(base) ?? base
                    let frames = canvas?.hasAnimation == true ? canvas?.animatedPhotoFrames(base) : nil
                    return StoryCreationAudioTrack.makePhotoVideo(poster, duration: duration) |> mapToSignal { file in
                        guard let file else { return .single(nil) }
                        return StoryCreationRendering.video(file, zoom: 1, offset: .zero, enhance: 0, coverTime: nil,
                            trimEnd: duration, soundtrack: soundtrack, photoFrames: frames) |> map { media in
                                var media = media
                                media?.mediaAreas = areas
                                media?.caption = adjustments.caption
                                return media
                            }
                    }
                }
                guard let canvas, canvas.hasAnimation else { return .single(still()) }
                return canvas.renderAnimatedPhoto(base) |> mapToSignal { url in
                    guard let url else { return .single(still()) }
                    let video = StoryDraftFile(url, owned: true)
                    return StoryCreationRendering.video(video, zoom: 1, offset: .zero, enhance: 0, coverTime: nil) |> map { media in
                        var media = media
                        media?.mediaAreas = areas
                        media?.caption = adjustments.caption
                        return media
                    }
                }
            }
            return StoryCreationRendering.video(clip.file, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance, coverTime: adjustments.coverTime, link: adjustments.link, trimStart: adjustments.trimStart, trimEnd: adjustments.trimEnd, muted: adjustments.muted == true, colors: adjustments.colors, note: clip.note, canvas: canvas, collage: clip.collage, soundtrack: clip.soundtrack)
            |> map { media in
                var media = media
                media?.caption = adjustments.caption
                return media
            }
        }
    }

    @objc private func toggleCamera() {
        if capture != nil {
            stopCamera()
            return
        }
        guard !busy, !closing, !requestingCamera else { return }
        requestingCamera = true
        contentView.setCameraMessage(strings().storyCreationControllerOpeningCamera)
        updateControls()
        StoryCreationCamera.requestAccess(for: .video) { [weak self] allowed in
            Queue.mainQueue().async {
                guard let self, !self.closing else { return }
                self.requestingCamera = false
                guard allowed else {
                    self.contentView.setCameraMessage(strings().storyCreationControllerCameraAccessOff)
                    self.updateControls()
                    if let window = self.window {
                        alert(for: window, info: strings().storyCreationControllerCameraAccessRequired)
                    }
                    return
                }
                guard !self.busy, !self.choosing, self.source == nil else {
                    self.updateControls()
                    return
                }
                self.startCamera()
            }
        }
    }

    private func startCamera() {
        player?.pause()
        contentView.playerLayer.isHidden = true
        contentView.setCameraMessage(strings().storyCreationControllerOpeningCamera)
        let capture = StoryCreationCamera()
        self.capture = capture
        contentView.cameraLayer = capture.previewLayer
        capture.onReady = { [weak self, weak capture] ready, capabilities in
            guard let self, let capture, self.capture === capture else { return }
            let wasReady = self.cameraReady
            self.cameraReady = ready
            self.cameraCapabilities = capabilities
            if ready {
                if !wasReady {
                    self.contentView.setCameraReady()
                }
                self.updateControls()
            } else {
                self.contentView.setCameraMessage(strings().storyCreationControllerNoCameraAvailable)
                if self.dualTake != nil {
                    self.endRecording()
                    self.awaitDualCapture()
                    return
                }
                self.contentView.finishCameraHandoff(restoring: true)
                self.stopCamera()
            }
        }
        capture.onSwitchCompleted = { [weak self, weak capture] in
            guard let self, let capture, self.capture === capture else { return }
            self.completeCameraSwitch()
        }
        capture.onRecordingStarted = { [weak self, weak capture] startedAt, elapsed in
            guard let self, let capture, self.capture === capture, self.recording else { return }
            self.dualTake?.primary.startedAt = startedAt
            guard !self.capturePending else { return }
            self.completeCameraSwitch()
            self.startRecordingClock(at: startedAt, elapsed: elapsed)
        }
        capture.onCapture = { [weak self, weak capture] result in
            guard let self, let capture, self.capture === capture, !self.closing else { return }
            if self.dualTake != nil {
                self.acceptDualCapture(result, secondary: false)
            } else {
                self.finishCameraCapture(result, zoom: self.captureZoom)
            }
        }
        capture.start()
        if choosing {
            capture.setPreviewPaused(true)
        }
        updateControls()
    }

    private func finishCameraCaptureState() {
        resetShutterGesture()
        stopRecordingClock()
        recording = false
        recordingLocked = false
        capturePending = false
        completeCameraSwitch()
    }

    private func finishCameraCapture(_ result: StoryCameraCapture?, zoom: CGFloat, lostDualCamera: Bool = false) {
        let wasRecording = recording
        finishCameraCaptureState()
        switch result {
        case let .photo(file):
            useCapturedFile(file, zoom: zoom, lostDualCamera: lostDualCamera)
        case let .video(segments):
            if collage == nil { contentView.beginCameraHandoff() }
            useRecordedSegments(segments, lostDualCamera: lostDualCamera)
        case nil:
            contentView.finishCameraHandoff(restoring: true)
            if !cameraReady, capture != nil { stopCamera() }
            updateControls()
            if wasRecording, let window {
                alert(for: window, info: strings().storyCreationControllerVideoRecordingFailed)
            } else {
                showMediaError()
            }
        }
    }

    private var canMoveDualPreview: Bool {
        dualReady && !capturePending && !busy && microphoneRequest == nil && !choosing
    }

    @objc private func toggleDualCamera() {
        guard contentView.dual.isEnabled, !choosing, microphoneRequest == nil else { return }
        if secondaryCapture != nil {
            stopDualCamera()
            updateControls()
            return
        }
        guard let device = cameraCapabilities.alternateDeviceID else { return }
        let camera = StoryCreationCamera(preferredDeviceID: device, allowsAudio: false)
        secondaryCapture = camera
        camera.onReady = { [weak self, weak camera] ready, _ in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.dualReady = ready
            if ready {
                self.updateDualPreview()
                if self.choosing { camera.setPreviewPaused(true) }
            } else {
                if self.dualTake != nil {
                    self.endRecording()
                    self.awaitDualCapture()
                } else {
                    self.stopDualCamera()
                    if let window = self.window {
                        alert(for: window, info: strings().storyCreationControllerDualCameraOpenFailed)
                    }
                }
            }
            self.updateControls()
        }
        camera.onRecordingStarted = { [weak self, weak camera] startedAt, _ in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.dualTake?.secondary.startedAt = startedAt
        }
        camera.onCapture = { [weak self, weak camera] result in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.acceptDualCapture(result, secondary: true)
        }
        camera.start()
        updateControls()
    }

    private func swapDualCamera() {
        guard canMoveDualPreview else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastCameraSwitch, now - lastCameraSwitch < StoryDualCameraMotion.duration { return }
        lastCameraSwitch = now
        if recording {
            dualTake?.switches.append(now)
            (dualSwapped ? secondaryCapture : capture)?.updateRecordingZoom(1, at: now)
            (dualSwapped ? capture : secondaryCapture)?.updateRecordingZoom(captureZoom, at: now)
        }
        dualSwapped.toggle()
        updateDualPreview()
        updateControls()
    }

    private func updateDualPreview() {
        let secondary = dualReady ? secondaryCapture?.previewLayer : nil
        contentView.setDualCameraLayers(background: dualSwapped ? secondary : capture?.previewLayer,
                                        inset: dualSwapped ? capture?.previewLayer : secondary, corner: dualCorner)
        setCaptureZoom(captureZoom)
    }

    private func stopDualCamera() {
        let camera = secondaryCapture
        secondaryCapture = nil
        dualReady = false
        dualSwapped = false
        updateDualPreview()
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.stop()
    }

    private func awaitDualCapture() {
        guard dualTake != nil, dualDeadline == nil else { return }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, var take = self.dualTake else { return }
            self.dualTake = nil
            self.dualDeadline = nil
            self.stopCamera()
            take.finish(nil, secondary: false)
            take.finish(nil, secondary: true)
            self.finishDualCapture(take)
        }
        dualDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: deadline)
    }

    private func acceptDualCapture(_ result: StoryCameraCapture?, secondary: Bool) {
        guard !closing, var take = dualTake else { return }
        take.finish(result, secondary: secondary)
        dualTake = take
        if take.isComplete {
            dualTake = nil
            dualDeadline?.cancel()
            dualDeadline = nil
            if !dualReady { stopDualCamera() }
            finishDualCapture(take)
        } else if !secondary && recording {
            capturePending = true
            stopRecordingClock()
            secondaryCapture?.stopRecording()
            awaitDualCapture()
            updateControls()
        }
    }

    private func finishDualCapture(_ take: StoryDualCameraTake) {
        let fallback = take.main.result ?? take.inset.result
        let fallbackZoom = take.main.result == nil ? 1 : take.zoom
        switch (take.main.result, take.inset.result) {
        case let (.photo(main), .photo(inset)):
            editDualCameraPhoto(main: main, inset: inset, zoom: take.zoom, corner: take.corner)
        case (.video, .video):
            guard case let .video(primary)? = take.primary.result, case let .video(secondary)? = take.secondary.result,
                  let main = primary.first, let inset = secondary.first,
                  let mainStart = take.primary.startedAt, let insetStart = take.secondary.startedAt else {
                finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
                return
            }
            let swaps = (take.swapped ? [0.0] : []) + take.switches.map { max(0, $0 - mainStart) }
            let video = StoryDualCameraVideo(mainZoom: main.zoom, insetZoom: inset.zoom, swaps: swaps)
            guard let overlay = StoryCreationRendering.dualCameraNote(main: AVURLAsset(url: main.file.url), inset: inset.file,
                offset: insetStart - mainStart, corner: take.corner, video: video) else {
                finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
                return
            }
            finishCameraCaptureState()
            contentView.beginCameraHandoff()
            load(main.file, note: overlay, initializeFraming: false, cameraCapture: true) { [weak self] in
                self?.clips = []
                self?.clipIndex = 0
            }
            return
        default:
            finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
        }
    }

    private func editDualCameraPhoto(main: StoryDraftFile, inset: StoryDraftFile, zoom: CGFloat, corner: StoryDualCameraCorner) {
        finishCameraCaptureState()
        contentView.beginCameraHandoff()
        setBusy(true)
        let referenceSize = CGSize(width: 1080, height: 1920)
        let frame = corner.placement(in: referenceSize).frame(in: referenceSize)
        let makeInset = StoriesHooks.shared.makeStoryCameraInset
        let prepare = Signal<(any StoryCanvasEdits)?, NoError> { subscriber in
            let layer = StoryCreationRendering.readPhoto(inset.url).flatMap { makeInset?($0, frame, referenceSize) }
            subscriber.putNext(layer)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(prepare.start(next: { [weak self] canvas in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            self.useCapturedFile(main, zoom: zoom, lostDualCamera: canvas == nil, canvas: canvas)
        }))
    }

    private func useRecordedSegments(_ segments: [StoryRecordedSegment], lostDualCamera: Bool = false) {
        guard let first = segments.first else { return }
        let multiple = segments.count > 1
        guard multiple || first.zoom.needsRendering else {
            useCapturedFile(first.file, zoom: 1, lostDualCamera: lostDualCamera)
            return
        }
        setBusy(true)
        let signal = multiple ? StoryCreationRendering.joinCameraSegments(segments) : StoryCreationRendering.renderCaptureZoom(first.file, zoom: first.zoom)
        operation.set((signal |> deliverOnMainQueue).start(next: { [weak self] rendered in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            if let rendered {
                self.useCapturedFile(rendered, zoom: 1, lostDualCamera: lostDualCamera)
            } else if multiple {
                self.load(first.file, initializeFraming: false, cameraCapture: true) { [weak self] in
                    guard let self else { return }
                    self.clips = segments.map { Clip(file: $0.file) }
                    self.clipIndex = 0
                    if let window = self.window {
                        alert(for: window, info: strings().storyCreationControllerJoinRecordingsFailed)
                    }
                }
            } else {
                self.useCapturedFile(first.file, zoom: 1, zoomFailed: true, lostDualCamera: lostDualCamera)
            }
        }))
    }

    private func useCapturedFile(_ file: StoryDraftFile, zoom: CGFloat, zoomFailed: Bool = false, lostDualCamera: Bool = false,
                                 canvas: (any StoryCanvasEdits)? = nil) {
        let onLoaded = { [weak self] in
            guard let window = self?.window else { return }
            if lostDualCamera {
                alert(for: window, info: strings().storyCreationControllerCombineCamerasFailed)
            } else if zoomFailed {
                alert(for: window, info: strings().storyCreationControllerRecordingZoomFailed)
            }
        }
        if collage != nil {
            addCollageTiles([file], onAdded: onLoaded)
        } else {
            load(file, adjustments: .init(zoom: zoom), canvas: canvas, initializeFraming: false, cameraCapture: true) { [weak self] in
                self?.clips = []
                self?.clipIndex = 0
                onLoaded()
            }
        }
    }

    private func stopCamera() {
        resetShutterGesture()
        stopRecordingClock()
        microphoneRequest = nil
        switchingCamera = false
        lastCameraSwitch = nil
        cameraReady = false
        cameraCapabilities = .init()
        recordingLocked = false
        capturePending = false
        recording = false
        captureZoom = 1
        let camera = capture
        capture = nil
        dualDeadline?.cancel()
        dualDeadline = nil
        dualTake = nil
        stopDualCamera()
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.onSwitchCompleted = nil
        camera?.stop()
        updateControls()
    }

    @objc private func switchCamera() {
        guard let capture, cameraReady, cameraCapabilities.canSwitch, !busy, !capturePending, !switchingCamera,
              !choosing, !closing else { return }
        if secondaryCapture != nil {
            swapDualCamera()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastCameraSwitch, now - lastCameraSwitch < 1 { return }
        lastCameraSwitch = now
        switchingCamera = true
        if recording {
            stopRecordingClock()
        }
        contentView.beginCameraSwitch()
        updateControls()
        capture.switchDevice()
    }

    private func completeCameraSwitch() {
        guard switchingCamera else { return }
        switchingCamera = false
        contentView.setCameraReady()
        updateControls()
    }

    @objc private func chooseCollageLayout() {
        guard !busy, !choosing, !recording, !capturePending, !showAdjustment, collageTileEdit == nil, noteCamera == nil else { return }
        if collageEditorWasPlaying == nil, let source, let retained = source.collage {
            collageEditorWasPlaying = (player?.rate ?? 0) != 0
            player?.pause()
            updatePlaybackButton(playing: false)
            contentView.playerLayer.isHidden = true
            collage = retained.grid
            collageTiles = retained.tiles
            contentView.setCollage(collage, tiles: collageTiles)
            updateControls()
            contentView.animateCameraChrome()
            return
        }
        let menu = ContextMenu()
        if collage != nil {
            let isNewCollage = collageEditorWasPlaying == nil
            let title = isNewCollage ? strings().storyCreationControllerDiscardCollage : strings().alertCancel
            menu.addItem(ContextMenuItem(title, handler: { [weak self] in
                self?.cancelCollage()
            }, itemMode: isNewCollage ? .destruct : .normal,
                itemImage: (isNewCollage ? MenuAnimation.menu_delete : .menu_leave).value))
            if !collageTiles.isEmpty {
                if isNewCollage {
                    menu.addItem(ContextMenuItem(strings().storyCreationControllerRemoveLastTile, handler: { [weak self] in
                        self?.removeLastCollageTile()
                    }, itemImage: MenuAnimation.menu_reset.value))
                }
                for index in collageTiles.indices {
                    menu.addItem(ContextMenuItem(strings().storyCreationControllerEditTileOther(Int(index + 1)), handler: { [weak self] in
                        self?.beginCollageTileEdit(at: index)
                    }, itemImage: MenuAnimation.menu_edit.value))
                }
            } else {
                menu.addItem(ContextSeparatorItem())
            }
        }
        if collageTiles.isEmpty {
            let color = System.legacyMenu ? NSColor.white : menu.presentation.textColor
            for (title, rows) in Self.collageLayouts {
                let grid = StoryPhotoCollage(rows: rows)
                let image = grid.icon(scale: contentView.collageButton.backingScaleFactor, color: color, compact: true)
                image?.isTemplate = System.legacyMenu
                menu.addItem(ContextMenuItem(title, handler: { [weak self] in
                    self?.selectCollageLayout(grid)
                }, image: image, state: collage?.rows == rows ? .on : .off))
            }
        }
        presentCameraMenu(menu, from: contentView.collageButton)
    }

    private static let collageLayouts: [(String, [Int])] = [
        ("2 × 2", StoryPhotoCollage.defaultRows),
        (strings().storyCreationControllerRowsOther(2), [1, 1]), (strings().storyCreationControllerColumnsOther(2), [2]),
        ("2 + 1", [2, 1]), ("1 + 2", [1, 2]),
        (strings().storyCreationControllerRowsOther(3), [1, 1, 1]), (strings().storyCreationControllerColumnsOther(3), [3]),
        ("1 + 2 + 2", [1, 2, 2]), ("2 + 2 + 1", [2, 2, 1]), ("2 × 3", [2, 2, 2]),
    ]

    private func selectCollageLayout(_ grid: StoryPhotoCollage) {
        guard !busy, collageTiles.isEmpty else { return }
        stopDualCamera()
        collage = grid
        videoMode = false
        setCaptureZoom(1)
        contentView.setCollage(collage, tiles: collageTiles)
        updateControls()
    }

    private func cancelCollage() {
        let wasPlaying = collageEditorWasPlaying
        clearCollageSelection()
        if let wasPlaying {
            contentView.animateEditorChrome()
            if wasPlaying {
                resumePlayback(at: contentView.timeline.position)
            } else {
                scrubVideo(to: contentView.timeline.position)
            }
        }
    }

    private func clearCollageSelection() {
        collageEditorWasPlaying = nil
        collage = nil
        collageTiles.removeAll()
        contentView.setCollage(nil, tiles: [])
        updateControls()
    }

    private func addCollageTiles(_ files: [StoryDraftFile], onAdded: (() -> Void)? = nil) {
        guard let collage, !files.isEmpty else { return }
        guard files.count <= collage.count - collageTiles.count else {
            if let window {
                alert(for: window, info: strings().storyCreationControllerCollageFileLimit)
            }
            return
        }
        setBusy(true)
        let signal = Signal<[StoryCollageTile]?, NoError> { subscriber in
            let tiles = files.compactMap { StoryCollageTile(file: $0) }
            subscriber.putNext(tiles.count == files.count ? tiles : nil)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(signal.start(next: { [weak self] tiles in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let tiles else {
                self.showMediaError()
                return
            }
            self.collageTiles.append(contentsOf: tiles)
            self.contentView.setCollage(collage, tiles: self.collageTiles)
            self.updateControls()
            onAdded?()
        }))
    }

    private var collageReady: Bool {
        return collage?.count == collageTiles.count
    }

    private func removeLastCollageTile() {
        guard !busy, !collageTiles.isEmpty else { return }
        collageTiles.removeLast()
        contentView.setCollage(collage, tiles: collageTiles)
        updateControls()
    }

    private func beginCollageTileEdit(at index: Int) {
        guard !busy, collageTileEdit == nil, collageTiles.indices.contains(index) else { return }
        let tile = collageTiles[index]
        collageTileEdit = (index, tile)
        contentView.beginCollageTileEdit(at: index, tile: tile)
        updateControls()
        guard let duration = tile.videoDuration, let range = tile.range else { return }
        contentView.collageTimeline.update(duration: duration, trimStart: range.lowerBound, trimEnd: range.upperBound, position: range.lowerBound)
        contentView.collageTimeline.setThumbnails([])
        seekCollageTrim(to: range.lowerBound)
        let asset = AVURLAsset(url: tile.file.url)
        let frames = generateVideoScrubberThumbs(for: asset, composition: nil, size: CGSize(width: 60, height: 40), count: 8, gradually: false, blur: false)
        collageThumbnails.set((frames |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.contentView.collageTimeline.setThumbnails(images)
        }))
    }

    private func changeCollageFraming(delta: CGPoint, scale: CGFloat, anchor: CGPoint, viewport: CGSize) {
        guard var edit = collageTileEdit, scale.isFinite, scale > 0 else { return }
        let old = edit.tile.framing.constrained(imageSize: edit.tile.displaySize, in: viewport)
        let zoom = min(4, max(1, old.zoom * scale))
        let factor = zoom / old.zoom
        let framing = StoryCollageFraming(zoom: zoom, offset: CGPoint(
            x: anchor.x + (old.offset.x - anchor.x) * factor + delta.x,
            y: anchor.y + (old.offset.y - anchor.y) * factor + delta.y))
            .constrained(imageSize: edit.tile.displaySize, in: viewport)
        edit.tile.framing = framing
        collageTileEdit = edit
        contentView.updateCollageFraming(framing, at: edit.index)
    }

    private func seekCollageTrim(to time: Double) {
        guard let edit = collageTileEdit, let range = edit.tile.range else { return }
        let position = max(range.lowerBound, min(time, range.upperBound - 0.01))
        contentView.collageTimeline.setPosition(position)
        contentView.seekCollageTrim(to: edit.tile.videoStart + position)
    }

    @objc private func toggleCollageClipPlayback() {
        guard let edit = collageTileEdit, let range = edit.tile.range else { return }
        let position = contentView.collageTimeline.position
        let start = range.contains(position) && position < range.upperBound - 0.05 ? position : range.lowerBound
        contentView.toggleCollageClipPlayback(from: edit.tile.videoStart + start, to: edit.tile.videoStart + range.upperBound)
    }

    @objc private func changeCollageClipVolume() {
        collageTileEdit?.tile.volume = contentView.collageClipVolume.floatValue
        if let edit = collageTileEdit {
            contentView.updateCollageVolume(edit.tile.playbackVolume)
        }
    }

    @objc private func applyCollageTileEdit() {
        guard let edit = collageTileEdit else { return }
        collageTiles[edit.index] = edit.tile
        cancelCollageTileEdit()
    }

    @objc private func cancelCollageTileEdit() {
        collageTileEdit = nil
        collageThumbnails.set(nil)
        contentView.setCollage(collage, tiles: collageTiles)
        updateControls()
    }

    @objc private func finishCollage() {
        guard !busy, !closing, collageTileEdit == nil, let collage, collageReady else { return }
        let tiles = collageTiles
        if let first = tiles.first, tiles.contains(where: { $0.videoDuration != nil }) {
            let retained = StoryVideoCollage(grid: collage, tiles: tiles)
            let resumeAt = collageEditorWasPlaying.map { (position: contentView.timeline.position, playing: $0) }
            let editing = resumeAt != nil
            load(first.file, adjustments: editing ? adjustments : .init(), note: editing ? note : nil,
                 canvas: editing ? canvasEdits : nil, collage: retained, soundtrack: editing ? soundtrack : nil, keepOpenedDraft: editing, resumeAt: resumeAt) { [weak self] in
                self?.clearCollageSelection()
                if !editing {
                    self?.clips = []
                    self?.clipIndex = 0
                }
            }
            return
        }
        let signal = Signal<StoryDraftFile?, NoError> { subscriber in
            subscriber.putNext(collage.write(tiles.map(\.poster), framing: tiles.map(\.framing)))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue)
        setBusy(true)
        operation.set((signal |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let file else {
                self.showMediaError()
                return
            }
            self.load(file) { [weak self] in
                self?.cancelCollage()
                self?.clips = []
                self?.clipIndex = 0
            }
        }))
    }

    private func setCaptureZoom(_ value: CGFloat) {
        let zoom = min(4, max(1, value))
        if recording, zoom != captureZoom {
            (dualSwapped ? secondaryCapture : capture)?.updateRecordingZoom(zoom)
        }
        captureZoom = zoom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentView.cameraLayer?.setAffineTransform(CGAffineTransform(scaleX: captureZoom, y: captureZoom))
        CATransaction.commit()
    }

    @objc private func captureAction() {
        guard microphoneRequest == nil else { return }
        if recording || videoMode {
            toggleRecording()
        } else {
            takePhoto()
        }
    }

    private func takePhoto() {
        guard canStartCameraCapture, !busy, !choosing, !recording, !capturePending, !switchingCamera else { return }
        capturePending = true
        if collage == nil {
            contentView.flashCameraShutter()
            contentView.beginCameraHandoff()
        }
        if let secondaryCapture, dualReady {
            dualTake = StoryDualCameraTake(swapped: dualSwapped, corner: dualCorner, zoom: captureZoom)
            secondaryCapture.photo()
            awaitDualCapture()
        }
        capture?.photo()
        updateControls()
    }

    private func pressShutter() {
        guard canStartCameraCapture, !busy, !choosing, !capturePending, microphoneRequest == nil,
              (!switchingCamera || recording), !recording || recordingLocked else { return }
        shutterDown = true
        stoppingLockedRecording = recordingLocked
        guard !recording, !videoMode else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.shutterDown else { return }
            self.shutterHoldRequested = true
            self.beginRecording(locked: false)
        }
        shutterTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func dragShutter(_ delta: CGPoint) {
        guard shutterDown, recording, !recordingLocked, !stoppingLockedRecording else { return }
        let hint = StoryCaptureHoldHint(offset: delta, canFlip: cameraCapabilities.canSwitch)
        contentView.recordingHUD.update(hint: hint)
        if delta.x < 30 {
            flippedDuringHold = false
        }
        if hint == .flip, delta.x > 60, !flippedDuringHold, !switchingCamera {
            flippedDuringHold = true
            switchCamera()
        }
        if hint == .zoom {
            setCaptureZoom(recordingBaseZoom + max(0, delta.y - 10) / 60)
        }
        let limit = max(0, contentView.shutter.frame.midX - StoryCreationView.cameraPreviewFrame(in: contentView.bounds.size).minX - 25)
        let travel = min(limit, max(0, abs(delta.x) - 20) * 0.8)
        contentView.shutter.updateDrag(hint == .flip ? travel : (hint == .zoom ? 0 : -travel))
    }

    private func releaseShutter(_ delta: CGPoint) {
        guard shutterDown else { return }
        let stopHandsFree = stoppingLockedRecording
        let wasHold = shutterHoldRequested
        resetShutterGesture()
        if recording {
            if stopHandsFree {
                endRecording()
            } else if !recordingLocked {
                if StoryCaptureHoldHint(offset: delta) == .releaseToLock {
                    recordingLocked = true
                    updateControls()
                } else {
                    endRecording()
                }
            }
        } else if !wasHold {
            captureAction()
        }
    }

    private func resetShutterGesture() {
        shutterTimer?.cancel()
        shutterTimer = nil
        shutterDown = false
        shutterHoldRequested = false
        stoppingLockedRecording = false
        flippedDuringHold = false
    }

    private func toggleRecording() {
        if recording {
            endRecording()
        } else {
            beginRecording(locked: true)
        }
    }

    private func beginRecording(locked: Bool, requestMicrophone: Bool = true) {
        guard canStartCameraCapture, !choosing, !closing, !busy, !switchingCamera, !collageReady, collageTileEdit == nil, !recording,
              !capturePending, microphoneRequest == nil, let capture else { return }
        if requestMicrophone, StoryCreationCamera.needsPermission(for: .audio) {
            let request = UUID()
            microphoneRequest = request
            StoryCreationCamera.requestAccess(for: .audio) { [weak self, weak capture] _ in
                Queue.mainQueue().async {
                    guard let self, self.microphoneRequest == request else { return }
                    self.microphoneRequest = nil
                    guard let capture, self.capture === capture, locked || (self.shutterDown && self.shutterHoldRequested) else { return }
                    self.beginRecording(locked: locked, requestMicrophone: false)
                }
            }
            return
        }
        recording = true
        recordingLocked = locked
        contentView.recordingHUD.update(hint: .zoom)
        updateRecordingClock(elapsed: 0)
        recordingBaseZoom = captureZoom
        if let secondaryCapture, dualReady {
            dualTake = StoryDualCameraTake(swapped: dualSwapped, corner: dualCorner, zoom: captureZoom)
            secondaryCapture.record(zoom: dualSwapped ? captureZoom : 1)
        }
        capture.record(zoom: dualSwapped ? 1 : captureZoom)
        updateControls()
    }

    private func startRecordingClock(at startedAt: TimeInterval, elapsed: Double = 0) {
        stopRecordingClock()
        updateRecordingClock(elapsed: elapsed + ProcessInfo.processInfo.systemUptime - startedAt)
        let timer = Foundation.Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateRecordingClock(elapsed: elapsed + ProcessInfo.processInfo.systemUptime - startedAt)
        }
        recordingClock = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateRecordingClock(elapsed: TimeInterval) {
        let clock = StoryCaptureClock(elapsed: elapsed)
        contentView.recordingHUD.update(clock: clock)
        contentView.shutter.updateProgress(clock.progress)
    }

    private func stopRecordingClock() {
        recordingClock?.invalidate()
        recordingClock = nil
    }

    private func endRecording() {
        guard recording, !capturePending else { return }
        capturePending = true
        stopRecordingClock()
        if collage == nil { contentView.beginCameraHandoff() }
        capture?.stopRecording()
        secondaryCapture?.stopRecording()
        awaitDualCapture()
        updateControls()
    }

    @objc private func openDrafts() {
        guard !busy, !drafts.isEmpty else { return }
        let menu = ContextMenu()
        for draft in drafts {
            let title = DateFormatter.localizedString(from: draft.createdAt, dateStyle: .medium, timeStyle: .short)
            menu.addItem(ContextMenuItem(title, handler: { [weak self] in
                self?.selectDraft(draft)
            }, itemImage: MenuAnimation.menu_file.value))
        }
        presentCameraMenu(menu, from: contentView.drafts)
    }

    private func selectDraft(_ draft: StoryCreationDrafts.Draft) {
        guard !busy, !closing else { return }
        load(draftStore.file(draft), adjustments: draft.adjustments, note: draftStore.note(draft), draft: draft) { [weak self] in
            self?.clips = []
            self?.clipIndex = 0
        }
    }

    private func removeOpenedDraft() {
        if let openedDraft {
            draftStore.remove(openedDraft)
            self.openedDraft = nil
        }
    }

    private var needsDraftConfirmation: Bool {
        guard source?.imported == true, openedDraft == nil else { return true }
        if adjustments.hasUserEdits || note != nil || canvasEdits != nil || soundtrack != nil || storyPeriod != 24 {
            return true
        }
        return clips.enumerated().contains { index, clip in
            index != clipIndex && (clip.adjustments.hasUserEdits || clip.note != nil || clip.canvas != nil || clip.soundtrack != nil)
        }
    }

    override func modalBackgroundClick() {
        if let embeddedCanvas {
            _ = embeddedCanvas.escapeKeyAction()
        } else {
            requestStoryExit(dismissComposer: true)
        }
    }

    @objc private func requestClose() {
        requestStoryExit(dismissComposer: false)
    }

    private func requestStoryExit(dismissComposer: Bool) {
        guard !choosing else { return }
        dismissCaptionMentions()
        if collageTileEdit != nil {
            cancelCollageTileEdit()
            return
        }
        if collageEditorWasPlaying != nil, !busy {
            cancelCollage()
            return
        }
        guard !closing, !confirmingClose, !savingDraft, let window else { return }
        if noteCamera != nil {
            stopNoteCamera()
            return
        }
        if let source, !busy, !recording, !capturePending {
            guard needsDraftConfirmation else {
                finishClosingStory(dismissComposer: dismissComposer)
                return
            }
            confirmingClose = true
            let confirm = NSAlert()
            confirm.messageText = strings().storyCreationControllerSaveDraftConfirmation
            confirm.addButton(withTitle: strings().storyCreationControllerSaveDraft)
            confirm.addButton(withTitle: strings().alertDiscard)
            confirm.addButton(withTitle: strings().alertCancel).keyEquivalent = "\u{1b}"
            confirm.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                self.confirmingClose = false
                switch response {
                case .alertFirstButtonReturn:
                    self.saveDraft(source, dismissComposer: dismissComposer)
                case .alertSecondButtonReturn:
                    self.removeOpenedDraft()
                    self.finishClosingStory(dismissComposer: dismissComposer)
                default:
                    break
                }
            }
        } else if busy || recording || capturePending || !collageTiles.isEmpty {
            verifyAlert(for: window, information: strings().storyCreationControllerDiscardStoryConfirmation, ok: strings().alertDiscard, successHandler: { [weak self] _ in
                self?.finish()
            })
        } else {
            finish()
        }
    }

    private func finishClosingStory(dismissComposer: Bool) {
        if dismissComposer {
            finish()
        } else {
            returnToCamera()
        }
    }

    private func saveDraft(_ source: Source, dismissComposer: Bool) {
        let store = draftStore
        storeActiveClip()
        let clips = self.clips.isEmpty ? [Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)] : self.clips
        savingDraft = true
        setBusy(true)
        let signal = Signal<Bool, NoError> { subscriber in
            do {
                try store.save(clips.map { clip in
                    let photo = clip.needsInitialFraming ? StoryCreationRendering.readPhoto(clip.file.url) : nil
                    return (clip.file, clip.preparedAdjustments(photo: photo), clip.note, clip.canvas, clip.collage, clip.soundtrack)
                })
                subscriber.putNext(true)
            } catch {
                subscriber.putNext(false)
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(signal.start(next: { [weak self] success in
            guard let self else { return }
            self.savingDraft = false
            self.setBusy(false)
            if success {
                self.removeOpenedDraft()
                self.finishClosingStory(dismissComposer: dismissComposer)
            } else if let window = self.window {
                alert(for: window, info: strings().storyCreationControllerSaveDraftFailed)
            }
        }))
    }

    private func returnToCamera() {
        let cameraSource = source?.cameraCapture == true && openedDraft == nil ? contentView.editorHandoffFrame() : nil
        player?.pause()
        removePlaybackObservers()
        contentView.playerLayer.player = nil
        contentView.playerLayer.isHidden = true
        contentView.animatePreviewHandoff()
        contentView.setPreview(nil, animated: false)
        contentView.timeline.setThumbnails([])
        thumbnails.set(nil)
        source = nil
        note = nil
        insetGesture = nil
        canvasEdits = nil
        soundtrack = nil
        soundtrackSnapshot = nil
        editingSoundtrack = false
        updateSoundtrackTimeline()
        animatedPhotoBase = nil
        updateAnimatedPhotoPlayback()
        playbackComposition = nil
        updateNoteTimeline()
        clips = []
        clipIndex = 0
        adjustments = .init()
        richCaption = nil
        showAdjustment = false
        storyPeriod = 24
        drafts = draftStore.list()
        contentView.setCameraMessage(strings().storyCreationControllerEnableCameraOrChooseMedia)
        if StoryCreationCamera.isAuthorized(for: .video) {
            startCamera()
        } else {
            updateControls()
        }
        contentView.animateCameraChrome()
        if let cameraSource {
            let image = StoryCreationRendering.blurredPreview(cameraSource.image) ?? cameraSource.image
            let target = contentView.cameraHandoffFrame(image: image)
            contentView.animatePreviewHandoff(from: cameraSource, to: target, completion: {})
        }
    }

    private func finish() {
        closing = true
        closePhotoLibraryPicker?()
        closePhotoLibraryPicker = nil
        photoAudioPlayer?.pause()
        closeCanvas()
        if noteCamera != nil {
            stopNoteCamera()
        }
        player?.pause()
        operation.set(nil)
        stopCamera()
        close()
    }

    private func showMediaError() {
        if let window {
            alert(for: window, info: strings().storyCreationControllerMediaOpenFailed)
        }
    }
}
