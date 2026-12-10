import Foundation
import CallVideoLayer
import TGUIKit
import AppKit
import InputDataUI

struct PeerCallVideoViewState {
    var incomingView: CallVideoView?
    var outgoingView: CallVideoView?

    var incomingInited: Bool {
        return self.incomingView?.videoMetrics != nil
    }
    var outgoingInited: Bool {
        return self.outgoingView?.videoMetrics != nil
    }
}

private enum VideoMagnify: String {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

final class PeerCallScreenView: Control {
    private var surface: PeerCallSurfaceHost?
    private var captions: [PeerCallCaption] = []
    private var audioLevel: Float = 0

    private var arguments: Arguments?
    private var state: PeerCallState?
    private var videoViewState: PeerCallVideoViewState?

    private weak var videoLink_large: CallVideoView?
    private weak var videoLink_small: CallVideoView?

    private var videoMagnify: VideoMagnify = .bottomRight
    private var videoSnapped = false
    private var firstUpdate = true

    private var isWindowVisible: Bool = true

    private var animationsActive: Bool {
        return self.window != nil && self.isWindowVisible
    }

    var loomSurface: PeerCallSurfaceHost? {
        surface
    }

    func setWindowVisible(_ visible: Bool) {
        if self.isWindowVisible != visible {
            self.isWindowVisible = visible
            self.updateAnimationsActivity()
        }
    }

    private func updateVideoPaused() {
        let paused = !self.animationsActive
        if let view = self.videoViewState?.incomingView, view.isPaused != paused {
            view.isPaused = paused
        }
        if let view = self.videoViewState?.outgoingView, view.isPaused != paused {
            view.isPaused = paused
        }
    }

    private func updateAnimationsActivity() {
        self.updateVideoPaused()
        self.surface?.setAnimationsActive(self.animationsActive)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateAnimationsActivity()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            self.surface?.stopAudioLevel()
        }
    }

    override var mouseDownCanMoveWindow: Bool {
        return true
    }

    override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let state = self.state, let arguments = self.arguments, let surface = self.surface else {
            return
        }

        let hideOutside = (videoLink_large != nil) ? (!state.mouseInside && state.isActive) : false

        if surface.frame != size.bounds {
            surface.frame = size.bounds
        }

        let incoming = videoViewState?.incomingView
        let large = videoLink_large.map { PeerCallVideoLoomLibrary.Video(view: $0, isIncoming: $0 === incoming) }
        let small = videoLink_small.map { PeerCallVideoLoomLibrary.Video(view: $0, isIncoming: $0 === incoming) }
        surface.update(PeerCallSurfaceUpdate(
            state: state,
            arguments: arguments,
            size: size,
            hideOutside: hideOutside,
            largeVideo: videoLink_large != nil,
            keyAnimationDuration: transition.duration,
            corner: videoMagnify.rawValue,
            large: large,
            small: small,
            forceVideo: videoSnapped
        ))
        videoSnapped = false
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        guard captions != lines else { return }
        captions = lines
        surface?.setCaptions(lines)
    }

    private func snapVideo(_ corner: String) {
        guard let magnify = VideoMagnify(rawValue: corner) else {
            return
        }
        videoMagnify = magnify
        videoSnapped = true
        updateLayout(size: frame.size, transition: .animated(duration: PeerCallVideoLoomLibrary.snapDuration, curve: .spring))
    }

    func updateAudioLevel(_ value: Float) {
        audioLevel = value
        surface?.updateAudioLevel(value)
    }

    func updateState(_ state: PeerCallState, videoViewState: PeerCallVideoViewState, arguments: Arguments, transition: ContainedViewLayoutTransition) {
        self.state = state
        self.arguments = arguments
        self.videoViewState = videoViewState

        if surface == nil, let environment = arguments.loomEnvironment() {
            let host = PeerCallSurfaceHost(environment: environment, participantAvatars: arguments.loomParticipantAvatars, callAvatar: arguments.loomCallAvatar, swap: { [weak self] isIncoming in
                self?.arguments?.swapVideo(isIncoming)
            }, snap: { [weak self] corner in
                self?.snapVideo(corner)
            })
            if let host {
                host.frame = bounds
                host.setCaptions(captions)
                addSubview(host)
                surface = host
                host.setAnimationsActive(animationsActive)
                host.updateAudioLevel(audioLevel)
            }
        }

        self.updateVideoPaused()

        if state.externalState.conferenceReference != nil, firstUpdate {
            self.videoMagnify = .topRight
        }

        firstUpdate = false

        let smallVideo: CallVideoView?
        let largeVideo: CallVideoView?
        let largeInited: Bool
        let smallInited: Bool

        switch state.smallVideo {
        case .incoming:
            smallVideo = videoViewState.incomingView
            largeVideo = videoViewState.outgoingView
            largeInited = videoViewState.outgoingInited
            smallInited = videoViewState.incomingInited
        case .outgoing:
            smallVideo = videoViewState.outgoingView
            largeVideo = videoViewState.incomingView
            largeInited = videoViewState.incomingInited
            smallInited = videoViewState.outgoingInited
        }

        videoLink_large = largeInited ? largeVideo : nil
        videoLink_small = smallInited ? smallVideo : nil
    }
}
