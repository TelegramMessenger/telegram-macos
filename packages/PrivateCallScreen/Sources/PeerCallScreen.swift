import TelegramCore
import Postbox
import SwiftSignalKit
import CallVideoLayer
import LoomAppKit
import MetalEngine
import AppKit
import Strings
import AppAnalytics
import InputDataUI
import LoomUI

public final class PeerCallScreen: NSObject {
    private var external: PeerCallArguments
    private let screen: Window
    
    private let actionsDisposable = DisposableSet()
    private let audioLevelDisposable = MetaDisposable()
    private let captionDisposable = MetaDisposable()
    private let peerDisposable = MetaDisposable()
    private let stateDisposable = MetaDisposable()
    
    public var onCompletion: (()->Void)? = nil
    
    public var contextObject: Any?
    
    private var videoViewState: PeerCallVideoViewState = .init()
    private let presenter: PeerCallPresenter
    private var arguments: Arguments?
    private var resizeObserver: NSObjectProtocol?
    
    private let isConference: Bool
    private var occlusionObserver: NSObjectProtocol?

    private var transitionSource: CallWindowSource?
    private var presentTransition: CallWindowTransition?
    private var isHostedInTransition: Bool = false
    private var animatesWindow: Bool = false

    
    private let statePromise = ValuePromise<PeerCallState>(ignoreRepeated: true)
    private let stateValue = Atomic<PeerCallState>(value: .init())
    private func updateState(_ f: (PeerCallState) -> PeerCallState) {
        statePromise.set(stateValue.modify (f))
    }
    
    
    public func update(arguments: PeerCallArguments) {
        self.external = arguments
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
        let hostScreen = Platform.current.screens.main ?? Platform.current.screens.primary
        let screenFrame = hostScreen?.visibleFrame ?? NSMakeRect(0, 0, size.width, size.height)
        self.screen = Window(contentRect: NSMakeRect(floorToScreenPixels(screenFrame.minX + (screenFrame.width - size.width) / 2), floorToScreenPixels(screenFrame.minY + (screenFrame.height - size.height) / 2), size.width, size.height), styleMask: [.fullSizeContentView, .borderless, .resizable, .miniaturizable, .titled, .closable], backing: .buffered, defer: true, screen: hostScreen?.nativeScreen)
        self.screen.minSize = size
        self.screen.isOpaque = true
        self.screen.backgroundColor = .black
        self.screen.titlebarAppearsTransparent = true
        self.screen.isMovableByWindowBackground = true
        self.screen.isReleasedWhenClosed = false
        self.presenter = PeerCallPresenter(frame: NSMakeRect(0, 0, size.width, size.height))
        super.init()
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
        captionDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] lines in
            self?.presenter.setCaptions(lines)
        }))
    }

    public func setState(_ signal: Signal<ExternalPeerCallState, NoError>) {
        stateDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] external in
            self?.updateState { current in
                return peerCallState(current, applying: external)
            }
        }))
    }
    
    public var window: Window? {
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
            case .video:
                break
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
        
        let invokeEsc:(NSEvent)->KeyHandlerResult = { [weak self] event in
            guard let self else {
                return .rejected
            }
            let name = event.keyCode == KeyboardKey.Space.rawValue ? "space" : event.keyCode == KeyboardKey.Return.rawValue ? "return" : "escape"
            return self.presenter.loomSurface?.loomView?.handleTaking("windowKey", [.string(name)]) == true ? .invoked : .rejected
        }
        
        screen.set(handler: invokeEsc, with: self, for: .Escape)
        screen.set(handler: invokeEsc, with: self, for: .Space)
        screen.set(handler: invokeEsc, with: self, for: .Return)
        
        
        let updateMouse:(NSEvent)->KeyHandlerResult = { [weak self] event in
            guard let self else {
                return .rejected
            }
            let mouseInside = self.stateValue.with { $0.mouseInside }
            let screenLocation = self.screen.convertToScreen(CGRect(origin: event.locationInWindow, size: self.screen.frame.size))
            let updatedMouseInside = NSWindow.windowNumber(at: screenLocation.origin, belowWindowWithWindowNumber: 0) == self.screen.windowNumber
            
            if mouseInside != updatedMouseInside {
                self.updateState({ current in
                    var current = current
                    current.mouseInside = updatedMouseInside
                    return current
                })
            }
            
            return .rejected
        }
        
        screen.set(mouseHandler: updateMouse, with: self, for: .mouseMoved)
        screen.set(mouseHandler: updateMouse, with: self, for: .mouseExited)
        screen.set(mouseHandler: updateMouse, with: self, for: .mouseEntered)
        
        self.occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: screen, queue: .main, using: { [weak self] _ in
            self?.updateWindowVisibility()
        })
        self.resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: screen, queue: .main, using: { [weak self] _ in
            self?.layoutContent()
        })
        self.presenter.mountIfNeeded(arguments: arguments)
        self.updateWindowVisibility()
    }
    
    private var nativeVideoRequests = PeerCallVideoRequests()
    
    private func configureVideoView(_ view: CallVideo, arguments: Arguments, animated: Bool) {
        view.videoMetricsDidUpdate = { [weak self] _ in
            guard let self else {
                return
            }
            self.applyState(self.stateValue.with { $0 }, arguments: arguments, animated: animated)
        }
    }
    
    private func makeVideoView(isIncoming: Bool, arguments: Arguments, animated: Bool) -> CallVideo? {
        if isMetalVideoRenderingAvailable {
            guard let video = external.video(isIncoming) else {
                return nil
            }
            let view = MetalVideoMakeVideo(videoSource: video)
            self.configureVideoView(view, arguments: arguments, animated: animated)
            return view
        }
        if let request = self.nativeVideoRequests.begin(isIncoming: isIncoming) {
            external.nativeVideo(isIncoming, { [weak self] view in
                guard let self, self.nativeVideoRequests.complete(isIncoming: isIncoming, token: request) else {
                    return
                }
                guard let view else {
                    return
                }
                self.configureVideoView(view, arguments: arguments, animated: true)
                if isIncoming {
                    self.videoViewState.incomingView = view
                } else {
                    self.videoViewState.outgoingView = view
                }
                self.applyState(self.stateValue.with { $0 }, arguments: arguments, animated: true)
            })
        }
        return nil
    }
    
    private func updateWindowVisibility() {
        self.presenter.setWindowVisible(self.isHostedInTransition || self.screen.occlusionState.contains(.visible))
    }
    
    private func applyState(_ state: PeerCallState, arguments: Arguments, animated: Bool) {
        
        
        var videoViewState: PeerCallVideoViewState = self.videoViewState
        switch state.externalState.remoteVideoState {
        case .active:
            if videoViewState.incomingView == nil {
                videoViewState.incomingView = self.makeVideoView(isIncoming: true, arguments: arguments, animated: animated)
            }
        default:
            videoViewState.incomingView = nil
            self.nativeVideoRequests.cancel(isIncoming: true)
        }
        
        switch state.externalState.videoState {
        case .active:
            if videoViewState.outgoingView == nil {
                videoViewState.outgoingView = self.makeVideoView(isIncoming: false, arguments: arguments, animated: animated)
            }
        default:
            videoViewState.outgoingView = nil
            self.nativeVideoRequests.cancel(isIncoming: false)
        }
        
        presenter.updateState(state, videoViewState: videoViewState, arguments: arguments)
        presenter.updateLayout(size: presenter.frame.size, animated: animated)
        
        if state.externalState.canBeRemoved, self.onCompletion != nil {
            captionDisposable.set(nil)
            presenter.setCaptions([])
            LoomModals.closeAll(in: screen)
            let isFullScreen = screen.isFullScreen
            if isFullScreen {
                let window = self.screen
                window._windowDidExitFullScreen = {
                    window.orderOut(nil)
                }
                screen.toggleFullScreen(nil)
            }
            LoomModals.closeAll(in: self.screen)
            self.presentTransition?.cancel()
            self.presentTransition = nil
            if !isFullScreen && !self.animatesWindow {
                self.screen.orderOut(nil)
            } else if !isFullScreen, let content = self.presenter.loomSurface?.view {
                self.isHostedInTransition = true
                CallWindowTransition.dismiss(window: self.screen, content: content, source: self.transitionSource, cornerRadius: CallWindowTransition.windowCornerRadius, completion: { [weak self] in
                    self?.presenter.updateAnimationsActivity()
                })
            } else if !isFullScreen {
                self.screen.orderOut(nil)
            }
            if let activity = self.displayActivity { ProcessInfo.processInfo.endActivity(activity) }
            self.displayActivity = nil
            Analytics.shared.screens.hide(ObjectIdentifier(self))

            self.onCompletion?()
            self.onCompletion = nil
        }
        
        self.videoViewState = videoViewState
    }
    
    public func show(source: CallWindowSource? = nil, animated: Bool = false) {
        
        displayActivity = displayActivity ?? ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Phone Call")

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
            if !screen.isOnActiveSpace {
                self.screen.alphaValue = 0
                self.screen.makeKeyAndOrderFront(self)
                self.screen.orderFrontRegardless()
                
                NSAnimationContext.runAnimationGroup({ ctx in
                    self.screen.animator().alphaValue = 1
                }, completionHandler: { })
            } else {
                self.screen.makeKeyAndOrderFront(self)
                self.screen.orderFrontRegardless()
            }
            
            screen.contentView = content
            
            self.layoutContent()
            self.presenter.updateAnimationsActivity()
            return
        }
        
        self.screen.animationBehavior = .none
        self.transitionSource = source
        content.frame = NSMakeRect(0, 0, screen.frame.width, screen.frame.height)
        self.layoutContent()
        self.isHostedInTransition = true
        self.updateWindowVisibility()
        
        self.presentTransition = CallWindowTransition.present(window: screen, content: content, source: source, cornerRadius: CallWindowTransition.windowCornerRadius, attach: { [weak self] in
            guard let self else {
                return
            }
            self.screen.contentView = content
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
    
    
    private var displayActivity: NSObjectProtocol?
    deinit {
        captionDisposable.dispose()
        if let occlusionObserver = self.occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        if let resizeObserver = self.resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        actionsDisposable.dispose()
        if let displayActivity { ProcessInfo.processInfo.endActivity(displayActivity) }
    }
}

struct PeerCallVideoViewState {
    var incomingView: CallVideo?
    var outgoingView: CallVideo?
}

final class PeerCallPresenter {
    private(set) var loomSurface: PeerCallSurface?
    private weak var hostWindow: NSWindow?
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

    init(frame: NSRect, window: NSWindow? = nil) {
        self.frame = frame
        self.hostWindow = window
    }

    var window: NSWindow? {
        loomSurface?.view.window
    }

    private var animationsActive: Bool {
        return self.window != nil && self.isWindowVisible
    }

    func setWindowVisible(_ visible: Bool) {
        if self.isWindowVisible != visible {
            self.isWindowVisible = visible
        }
        self.updateAnimationsActivity()
    }

    private func updateVideoPaused() {
        let paused = !self.animationsActive
        if let view = self.videoViewState.incomingView, view.isPaused != paused {
            view.isPaused = paused
        }
        if let view = self.videoViewState.outgoingView, view.isPaused != paused {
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

        func video(_ view: CallVideo?) -> PeerCallVideoFrames.Video? {
            guard let view, view.videoMetrics != nil else { return nil }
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
        if let hostWindow {
            hostWindow.contentView = surface.view
        }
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
        self.state = state
        self.arguments = arguments
        self.videoViewState = videoViewState

        mountIfNeeded(arguments: arguments)

        self.updateVideoPaused()
    }
}
