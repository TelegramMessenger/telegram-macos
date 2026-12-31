import PlatformServices
import TelegramCore
import SwiftSignalKit
import CallVideoLayer
import Foundation
import Strings
import AppAnalytics
import InputDataUI

public final class PeerCallScreen {
    private var external: PeerCallArguments
    private let screen: PeerCallWindow

    private let actionsDisposable = DisposableSet()
    private let audioLevelDisposable = MetaDisposable()
    private let peerDisposable = MetaDisposable()
    private let stateDisposable = MetaDisposable()

    public var onCompletion: (()->Void)? = nil

    public var contextObject: Any?

    private var videoViewState: PeerCallVideoViewState = .init()
    private let presenter: PeerCallPresenter
    private var arguments: Arguments?
    private var resizeObservation: PlatformObservation?

    private let isConference: Bool
    private var isExposed = false

    private var transitionSource: WindowSource?
    private var presentTransition: CallWindowTransition?
    private var isHostedInTransition: Bool = false
    private var animatesWindow: Bool = false

    private let statePromise = ValuePromise<PeerCallState>(ignoreRepeated: true)
    private let stateValue = Atomic<PeerCallState>(value: .init())
    private func updateState(_ f: (PeerCallState) -> PeerCallState) {
        statePromise.set(stateValue.modify (f))
    }

    public func update(arguments: PeerCallArguments) {
        guard self.external !== arguments else { return }
        stateDisposable.set(nil)
        peerDisposable.set(nil)
        presenter.disconnectCaptions()
        videoViewState.incomingView?.videoMetricsDidUpdate = nil
        videoViewState.outgoingView?.videoMetricsDidUpdate = nil
        videoViewState = .init()
        self.external = arguments
        self.updateState { _ in PeerCallState() }
        self.updateAudioLevel()
        self.updatePeers()
    }

    private func updatePeers() {
        let peer = external.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: external.peerId)) |> deliverOnMainQueue
        let accountPeer = external.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: external.engine.account.peerId)) |> deliverOnMainQueue

        peerDisposable.set(combineLatest(peer, accountPeer).start(next: { [weak self] peer, accountPeer in
            self?.updateState { current in
                var current = current
                current.peer = peer
                current.accountPeer = accountPeer
                return current
            }
        }))
    }

    public init(external: PeerCallArguments, isConference: Bool) {
        self.external = external
        self.isConference = isConference
        let size = isConference ? NSMakeSize(380, 600) : NSMakeSize(720, 560)
        self.screen = peerCallWindow(size)
        self.presenter = PeerCallPresenter(frame: NSMakeRect(0, 0, size.width, size.height))
        actionsDisposable.add(audioLevelDisposable)
        actionsDisposable.add(peerDisposable)
        actionsDisposable.add(stateDisposable)
        self.updateAudioLevel()
    }

    private func updateAudioLevel() {
        audioLevelDisposable.set((external.audioLevel() |> deliverOnMainQueue).start(next: { [weak self] level in
            self?.presenter.updateAudioLevel(level)
        }))
    }

    public func setCaptions(_ signal: Signal<[PeerCallCaption], NoError>) {
        presenter.subscribeCaptions(signal)
    }

    public func setState(_ signal: Signal<ExternalPeerCallState, NoError>) {
        stateDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] external in
            self?.updateState { peerCallState($0, applying: external) }
        }))
    }

    public var window: PeerCallWindow? {
        return screen
    }

    private func layoutContent() {
        presenter.frame = NSMakeRect(0, 0, screen.frame.width, screen.frame.height)
    }

    private func loadIfNeeded() {
        guard self.arguments == nil else {
            return
        }

        let arguments = Arguments(openSettings: { [weak self] in
            guard let self else { return }
            self.external.openSettings(self.screen)
        }, addMembers: { [weak self] title in
            guard let self else { return }
            self.external.upgradeToConference(self.screen, title)
        })
        arguments.loomEnvironment = { [weak self] in
            return self?.external.loomEnvironment
        }
        arguments.loomCallAvatar = PeerCallLoomAvatar(account: { [weak self] in self?.external.engine.account })
        self.arguments = arguments
        arguments.setCamera = { [weak self] in self?.external.setCamera($0) }
        arguments.openCameraSettings = { [weak self] in self?.external.openCameraSettings() }
        arguments.performAction = { [weak self] type in
            guard let self else {
                return
            }
            switch type {
            case .screencast:
                self.external.toggleScreencast()
            case .mute:
                self.external.toggleMute()
            case .accept:
                self.external.acceptcall()
            case .redial:
                self.external.recall()
            case .end:
                self.external.endcall(self.stateValue.with { $0.externalState })
            }
        }
        var first: Bool = true

        actionsDisposable.add((statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.applyState(state, arguments: arguments, animated: !first)
            first = false
        }))

        self.updatePeers()

        for (key, name) in [(KeyboardKey.Space, "space"), (.Return, "return"), (.Escape, "escape")] {
            screen.set(key, nil, with: self, priority: .low) { [weak self] _ in
                self?.presenter.loomSurface?.controller.platformView?.handleTaking("windowKey", [.string(name)]) == true ? .invoked : .rejected
            }
        }
        for kind in [PlatformEventKind.mouseMoved, .mouseExited, .mouseEntered] {
            screen.set(kind, with: self, priority: .low) { [weak self] in self?.mouse($0) ?? .rejected }
        }
        resizeObservation = screen.observeResize { [weak self] in self?.layoutContent() }
        self.presenter.mountIfNeeded(arguments: arguments)
        actionsDisposable.add((screen.unoccluded |> deliverOnMainQueue).start(next: { [weak self] in
            self?.isExposed = $0
            self?.updateWindowVisibility()
        }))
    }

    private func mouse(_ event: PlatformInputEvent) -> KeyHandlerResult {
        let application = Platform.current.application
        let point = screen.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin
        let inside = application.windowState(screen).isOrderedIn ? application.windowHit(at: point)?.window === screen : event.kind != .mouseExited
        if inside != stateValue.with({ $0.mouseInside }) {
            updateState { current in
                var next = current
                next.mouseInside = inside
                return next
            }
        }
        return .rejected
    }

    private func updateWindowVisibility() {
        self.presenter.setWindowVisible(self.isHostedInTransition || isExposed)
    }

    private func applyState(_ state: PeerCallState, arguments: Arguments, animated: Bool) {
        let external = state.externalState
        func stream(_ current: CallVideoPictures?, incoming: Bool, active: Bool) -> CallVideoPictures? {
            guard active && !external.finished else {
                current?.videoMetricsDidUpdate = nil
                return nil
            }
            if let current { return current }
            let video = self.external.video(incoming)
            video?.videoMetricsDidUpdate = { [weak self] _ in
                guard let self else { return }
                self.applyState(self.stateValue.with { $0 }, arguments: arguments, animated: true)
            }
            return video
        }
        let sending = external.videoState == .active(true) || (external.isScreenCapture && external.videoState == .active(false))
        videoViewState.incomingView = stream(videoViewState.incomingView, incoming: true, active: external.remoteVideoState == .active)
        videoViewState.outgoingView = stream(videoViewState.outgoingView, incoming: false, active: sending && !external.isOutgoingVideoPaused)
        presenter.updateState(state, videoViewState: videoViewState, arguments: arguments)
        presenter.updateLayout(size: presenter.frame.size, animated: animated)

        if state.externalState.canBeRemoved, self.onCompletion != nil {
            LoomModals.closeAll(in: screen)
            let isFullScreen = screen.isFullScreen
            if isFullScreen {
                screen.afterFullScreen { [screen] in screen.orderOut(nil) }
            }
            self.presentTransition?.cancel()
            self.presentTransition = nil
            if !isFullScreen && !self.animatesWindow {
                self.screen.orderOut(nil)
            } else if !isFullScreen, let content = self.presenter.loomSurface?.view {
                self.isHostedInTransition = true
                self.screen.fold(content, source: self.transitionSource, completion: { [weak self] in
                    self?.isHostedInTransition = false
                    self?.updateWindowVisibility()
                })
            } else if !isFullScreen {
                self.screen.orderOut(nil)
            }
            self.displayAwake.hold(false)
            Analytics.shared.screens.hide(ObjectIdentifier(self))

            self.onCompletion?()
            self.onCompletion = nil
        }
    }

    public func show(source: WindowSource? = nil, animated: Bool = false) {

        displayAwake.hold(true)

        Analytics.shared.screens.show(ObjectIdentifier(self), screen: isConference ? AnalyticsScreen.callConferenceIncoming : AnalyticsScreen.callActive)

        if self.presentTransition != nil {
            return
        }

        self.loadIfNeeded()

        guard let content = self.presenter.loomSurface?.view else {
            self.screen.makeKeyAndOrderFront(nil)
            self.screen.orderFrontRegardless()
            return
        }

        if content.window !== screen {
            self.animatesWindow = animated
        }

        if !self.animatesWindow || content.window === screen {
            screen.comeForward()
            screen.mount(content)

            self.layoutContent()
            self.presenter.updateAnimationsActivity()
            return
        }

        self.transitionSource = source
        content.frame = NSMakeRect(0, 0, screen.frame.width, screen.frame.height)
        self.layoutContent()
        self.isHostedInTransition = true
        self.updateWindowVisibility()

        self.presentTransition = screen.open(content, source: source, attach: { [weak self] in
            guard let self else {
                return
            }
            self.screen.mount(content)
            self.layoutContent()
            self.presenter.updateAnimationsActivity()
        }, completion: { [weak self] in
            guard let self else {
                return
            }
            self.presentTransition = nil
            self.isHostedInTransition = false
            self.updateWindowVisibility()
        })
        self.presenter.updateAnimationsActivity()
    }

    private let displayAwake = PlatformDisplayAwake(reason: "Phone Call")
    deinit {
        resizeObservation?.cancel()
        actionsDisposable.dispose()
    }
}

struct PeerCallVideoViewState {
    var incomingView: CallVideoPictures?
    var outgoingView: CallVideoPictures?
}

final class PeerCallPresenter {
    private(set) var loomSurface: PeerCallSurface?
    private let captions = MetaDisposable()
    private var pendingCaptions: [PeerCallCaption] = []
    private var pendingAudioLevel: Float = 0

    private var arguments: Arguments?
    private var state: PeerCallState?
    private var videoViewState = PeerCallVideoViewState()

    private var isWindowVisible: Bool = true

    var frame: NSRect {
        didSet {
            if frame.size != oldValue.size {
                layout()
            }
        }
    }

    init(frame: NSRect) {
        self.frame = frame
    }

    deinit { captions.dispose() }

    func subscribeCaptions(_ signal: Signal<[PeerCallCaption], NoError>) {
        disconnectCaptions()
        captions.set((signal |> deliverOnMainQueue).start(next: { [weak self] in self?.setCaptions($0) }))
    }

    func disconnectCaptions() {
        captions.set(nil)
        setCaptions([])
    }

    private var animationsActive: Bool {
        return loomSurface?.view.window != nil && isWindowVisible
    }

    func setWindowVisible(_ visible: Bool) {
        isWindowVisible = visible
        self.updateAnimationsActivity()
    }

    private func updateVideoPaused() {
        let paused = !self.animationsActive
        for case let view? in [videoViewState.incomingView, videoViewState.outgoingView] where view.isPaused != paused {
            view.isPaused = paused
        }
    }

    func updateAnimationsActivity() {
        self.updateVideoPaused()
        self.loomSurface?.setAnimationsActive(self.animationsActive)
    }

    func layout() {
        self.updateLayout(size: self.frame.size, animated: false)
    }

    func updateLayout(size: NSSize, animated: Bool) {
        guard let state = self.state, let arguments = self.arguments, let surface = self.loomSurface else {
            return
        }

        surface.resize(to: size)

        func video(_ view: CallVideoPictures?) -> PeerCallVideoFrames.Video? {
            guard let view else { return nil }
            return .init(view: view, isIncoming: view === videoViewState.incomingView)
        }
        surface.update(PeerCallSurfaceUpdate(
            state: state,
            arguments: arguments,
            size: size,
            animated: animated,
            videos: [video(videoViewState.incomingView), video(videoViewState.outgoingView)].compactMap { $0 }
        ))
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        if let loomSurface {
            loomSurface.media.chrome.setCaptions(lines)
        } else {
            pendingCaptions = lines
        }
    }

    func updateAudioLevel(_ value: Float) {
        if let loomSurface {
            loomSurface.media.updateAudioLevel(value)
        } else {
            pendingAudioLevel = value
        }
    }

    func mountSurface(_ surface: PeerCallSurface) {
        surface.resize(to: frame.size)
        surface.media.chrome.setCaptions(pendingCaptions)
        pendingCaptions = []
        loomSurface = surface
        surface.setAnimationsActive(animationsActive)
        surface.media.updateAudioLevel(pendingAudioLevel)
    }

    @discardableResult
    func mountIfNeeded(arguments: Arguments) -> PeerCallSurface? {
        if loomSurface == nil, let environment = arguments.loomEnvironment() {
            self.arguments = arguments
            let host = PeerCallSurface(environment: environment, avatars: arguments.loomCallAvatar)
            if let host { mountSurface(host) }
        }
        return loomSurface
    }

    func updateState(_ state: PeerCallState, videoViewState: PeerCallVideoViewState, arguments: Arguments) {
        if state.externalState.finished { disconnectCaptions() }
        self.state = state
        self.arguments = arguments
        self.videoViewState = videoViewState

        mountIfNeeded(arguments: arguments)

        self.updateVideoPaused()
    }
}
