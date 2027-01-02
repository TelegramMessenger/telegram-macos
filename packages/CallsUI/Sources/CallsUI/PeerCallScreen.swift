import AppAnalytics
import CallVideoLayer
import Foundation
import InputDataUI
import LoomApp
import OnDeviceSpeech
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

public final class PeerCallScreen {
    private var session: PCallSession?
    private let sharedContext: any CallScreenHost
    public let window: PeerCallWindow

    private let actionsDisposable = DisposableSet()
    private let subscriptions = MetaDisposable()
    private let surface: PeerCallSurface?
    private var resizeObservation: PlatformObservation?

    private let isConference: Bool
    private var isExposed = false
    private var transitionSource: WindowSource?
    private var presentTransition: CallWindowTransition?
    private var isHostedInTransition = false
    private var state = PeerCallState() {
        didSet {
            if state != oldValue { applyState(animated: true) }
        }
    }
    private let displayAwake = PlatformDisplayAwake(reason: "Phone Call")

    init(session: PCallSession, sharedContext: any CallScreenHost) {
        self.sharedContext = sharedContext
        self.isConference = session.isIncomingConference
        self.window = peerCallWindow(isConference ? NSMakeSize(380, 600) : NSMakeSize(720, 560))
        let environment = (session.accountContext as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.loomEnvironment(theme)
        let avatars = LoomPeerAvatars.make(account: session.account)
        surface = PeerCallSurface(environment: environment, avatars: avatars, frame: NSRect(origin: .zero, size: window.frame.size))
        actionsDisposable.add(subscriptions)
        surface?.media.perform = { [weak self] in self?.perform($0) }
        applyState(animated: false)

        for (key, name) in [(KeyboardKey.Space, "space"), (.Return, "return"), (.Escape, "escape")] {
            window.set(key, nil, with: self, priority: .low) { [weak self] _ in
                self?.surface?.controller.platformView?.handleTaking("windowKey", [.string(name)]) == true ? .invoked : .rejected
            }
        }
        for kind in [PlatformEventKind.mouseMoved, .mouseExited, .mouseEntered] {
            window.set(kind, with: self, priority: .low) { [weak self] in self?.mouse($0) ?? .rejected }
        }
        resizeObservation = window.observeResize { [weak self] in
            if let self { surface?.resize(to: window.frame.size) }
        }
        actionsDisposable.add((window.unoccluded |> deliverOnMainQueue).start(next: { [weak self] in
            self?.isExposed = $0
            self?.updateWindowVisibility()
        }))
    }

    deinit {
        resizeObservation?.cancel()
        actionsDisposable.dispose()
    }

    public func detach() {
        session = nil
        sharedContext.peerCall = nil
    }

    fileprivate func bindSession(_ session: PCallSession) {
        guard self.session !== session else { return }
        window.setAccessibilityTitle(session.peer?.displayTitle)
        session.window = window
        let signals = DisposableSet()
        subscriptions.set(signals)
        if let previous = self.session {
            if previous.account !== session.account {
                surface?.media.avatars = LoomPeerAvatars.make(account: session.account)
            }
            surface?.incoming = nil
            surface?.outgoing = nil
            state = PeerCallState()
        }
        self.session = session
        signals.add((session.audioLevel |> deliverOnMainQueue).start(next: { [weak self] level in
            self?.surface?.media.updateAudioLevel(level)
        }))
        let peer = session.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: session.peerId))
        let accountPeer = session.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: session.account.peerId))
        signals.add(combineLatest(queue: .mainQueue(), peer, accountPeer).start(next: { [weak self] peer, accountPeer in
            guard let self else { return }
            var next = state
            next.peer = peer
            next.accountPeer = accountPeer
            state = next
        }))
        surface?.subscribeCaptions(session.captions.state |> map { [weak session] state in
            state.lines.map { PeerCallCaption(id: $0.id, speaker: $0.speaker, name: session?.peer?.displayTitle ?? "", text: $0.text) }
        } |> distinctUntilChanged)
        signals.add(combineLatest(queue: .mainQueue(), session.state, session.canBeRemoved).start(next: { [weak self, weak session] call, canBeRemoved in
            guard let self, let session else { return }
            state.apply(call, canBeRemoved: canBeRemoved, supportsConference: session.accountContext != nil)
        }))
    }

    private func perform(_ command: PeerCallCommand) {
        guard let session else { return }
        switch command {
        case .settings:
            guard let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return }
            LoomScreens.present("calls.settings", environment: environment, account: sharedContext, for: window, state: ["modal": true], native: ["presentation": darkAppearance, "captions": CallCaptionsControl(session: session)])
        case let .invite(title):
            guard !callActionBlockedByPasscodeLock(sharedContext.lockState, window), let context = session.accountContext else { return }
            _ = LoomPeerPicker.present(window: window, context: context, title: title, selectedPeerIds: [session.peerId]).start(next: { [weak session, weak window] peerIds in
                guard let session, let window, !session.sharedContext.lockState.isPasscodeLocked else { return }
                _ = session.upgradeToConference(invitePeerIds: peerIds) { _ in window.minSize = GroupCallTheme.minFullScreenSize }
            })
        case let .camera(on): on ? session.requestVideo() : session.disableVideo()
        case .screencast: session.toggleScreenCapture()
        case .mute: session.toggleMute()
        case .accept:
            Analytics.shared.send(AnalyticsEvents.callAccept(video: session.isVideo))
            session.acceptCallSession()
        case .redial:
            _ = (phoneCall(account: session.account, sharedContext: sharedContext, window: session.window, peerId: session.peerId, ignoreSame: true, isVideo: session.isVideo) |> deliverOnMainQueue).startStandalone(next: { if let session = $0 { showCallWindow(session) } })
        case .end:
            if case .ringing? = state.call?.state { Analytics.shared.send(AnalyticsEvents.callDecline()) }
            if case let .terminated(_, reason, _)? = state.call?.state {
                if reason?.recall == true { session.setToRemovableState() }
            } else {
                session.setToRemovableState()
                _ = session.hangUpCurrentCall().start()
            }
        }
    }

    private func mouse(_ event: PlatformInputEvent) -> KeyHandlerResult {
        let application = Platform.current.application
        let point = window.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin
        let inside = application.windowState(window).isOrderedIn ? application.windowHit(at: point)?.window === window : event.kind != .mouseExited
        if inside != state.mouseInside {
            state.mouseInside = inside
        }
        return .rejected
    }

    private func updateWindowVisibility() {
        surface?.setWindowVisible(isHostedInTransition || isExposed)
    }

    private func applyState(animated: Bool) {
        func stream(_ current: CallVideoPictures?, incoming: Bool, active: Bool) -> CallVideoPictures? {
            guard active && !state.finished else { return nil }
            if let current { return current }
            let video = session?.makeVideo(isIncoming: incoming).map(CallVideoPictures.init(frames:))
            video?.videoMetricsDidUpdate = { [weak self] _ in
                self?.applyState(animated: true)
            }
            return video
        }
        let call = state.call
        let sending = call?.videoState == .active(true) || (call?.isScreenCapture == true && call?.videoState == .active(false))
        if let surface {
            surface.incoming = stream(surface.incoming, incoming: true, active: call?.remoteVideoState == .active)
            surface.outgoing = stream(surface.outgoing, incoming: false, active: sending && call?.isOutgoingVideoPaused == false)
            surface.update(state, size: window.frame.size, animated: animated)
        }

        if state.canBeRemoved, sharedContext.peerCall === self {
            LoomModals.closeAll(in: window)
            presentTransition?.cancel()
            presentTransition = nil
            if window.isFullScreen {
                window.afterFullScreen { [window] in window.orderOut(nil) }
            } else if let content = surface?.view {
                isHostedInTransition = true
                window.fold(content, source: transitionSource, completion: { [weak self] in
                    self?.isHostedInTransition = false
                    self?.updateWindowVisibility()
                })
            } else {
                window.orderOut(nil)
            }
            displayAwake.hold(false)
            Analytics.shared.screens.hide(ObjectIdentifier(self))
            detach()
        }
    }

    fileprivate func show(source: WindowSource?) {
        displayAwake.hold(true)
        Analytics.shared.screens.show(ObjectIdentifier(self), screen: isConference ? AnalyticsScreen.callConferenceIncoming : AnalyticsScreen.callActive)
        if presentTransition != nil { return }

        guard let content = surface?.view else {
            window.comeForward()
            return
        }

        let attach = { [weak self] in
            guard let self else { return }
            window.mount(content)
            surface?.resize(to: window.frame.size)
            surface?.updateAnimationsActivity()
        }
        if content.window === window {
            window.comeForward()
            return attach()
        }

        transitionSource = source
        content.frame.origin = .zero
        surface?.resize(to: window.frame.size)
        isHostedInTransition = true
        updateWindowVisibility()

        presentTransition = window.open(content, source: source, attach: attach, completion: { [weak self] in
            guard let self else { return }
            presentTransition = nil
            isHostedInTransition = false
            updateWindowVisibility()
        })
        surface?.updateAnimationsActivity()
    }
}

public func showCallWindow(_ session: PCallSession, source: WindowSource? = nil) {
    guard let sharedContext = session.sharedContext as? any CallScreenHost else { return }
    let screen = sharedContext.peerCall ?? PeerCallScreen(session: session, sharedContext: sharedContext)
    sharedContext.peerCall = screen
    screen.show(source: source)
    screen.bindSession(session)
    observeCallTermination(session)
}

private let callTerminationDisposable = MetaDisposable()
private var observedTerminationInternalId: CallSessionInternalId?

private func observeCallTermination(_ session: PCallSession) {
    assert(Thread.isMainThread)
    guard !session.isIncomingConference, observedTerminationInternalId != session.internalId else { return }
    observedTerminationInternalId = session.internalId
    let (host, accountId, peerId, isVideo) = (session.sharedContext.callHost, session.account.id, session.peerId, session.isVideo)
    let outcome = session.account.callSessionManager.callState(internalId: session.internalId)
        |> mapToSignal { callSession -> Signal<(CallTerminationOutcome, AnalyticsEvents.CallEndReason?), NoError> in
            callTerminationOutcome(callSession.state).map { .single(($0, analyticsCallEndReason(callSession.state))) } ?? .complete()
        } |> take(1)
    let activeStart: Signal<Double?, NoError> = .single(nil) |> then(session.state |> mapToSignal { state -> Signal<Double?, NoError> in
        switch state.state {
        case let .active(startTime, _, _), let .reconnecting(startTime, _, _): .single(startTime)
        default: .complete()
        }
    } |> take(1))
    callTerminationDisposable.set((combineLatest(outcome, activeStart) |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak session] values, activeStart in
        let (outcome, reason) = values
        let duration = activeStart.flatMap { AnalyticsValues.CallDuration(bucketing: Int(CFAbsoluteTimeGetCurrent() - $0)) }
        Analytics.shared.send(AnalyticsEvents.callEnd(duration: duration, video: session?.isVideo ?? isVideo, reason: reason))
        guard let accountContext = host.accountContext(for: accountId) else { return }
        if let error = outcome.error {
            _ = (accountContext.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { peer in
                let (kind, message) = callErrorFacts(error)
                if let peer { CallNotices.show("callFailed", [kind, .string(peer._asPeer().compactDisplayTitle), message], for: accountContext.window) }
            })
        }
        if let callId = outcome.ratingCallId {
            LoomScreens.present("calls.rating", context: accountContext, state: ["call": .string("\(callId.id):\(callId.accessHash)"), "userInitiated": .bool(false), "video": .bool(isVideo)])
        }
    }))
}

func analyticsCallEndReason(_ state: CallSessionState) -> AnalyticsEvents.CallEndReason? {
    guard case let .terminated(_, reason, _) = state else { return nil }
    switch reason {
    case .ended(.hungUp): return .hangup
    case .ended(.busy): return .busy
    case .ended(.missed): return .missed
    case .ended(.switchedToConference): return nil
    case .error(.disconnected): return .disconnected
    case .error: return .failed
    }
}

func callErrorFacts(_ error: CallSessionError) -> (kind: Value, message: Value) {
    switch error {
    case .privacyRestricted: ("privacyRestricted", .null)
    case .notSupportedByPeer: ("notSupportedByPeer", .null)
    case let .serverProvided(text): ("serverProvided", .string(text))
    case .generic: ("generic", .null)
    case .disconnected: ("disconnected", .null)
    }
}

public func applyUIPCallResult(_ session: PCallSession?) {
    assert(Thread.isMainThread)
    if let session { showCallWindow(session, source: Hosts.current.sourceUnderCursor(fits: CallWindowTransition.fits)) }
}

public extension PCallSession {
    var captions: CallCaptionsSession {
        if let existing = captionsAttachment as? CallCaptionsSession { return existing }
        let session = CallCaptionsSession(account: account, peerId: peerId) { [weak self] in self?.setCaptionAudioHandler($0) }
        captionsAttachment = session
        onStopLiveCaptions = { [weak session] in session?.setEnabled(false) }
        return session
    }

    func setLiveCaptionsEnabled(_ enabled: Bool) {
        if enabled { if canEnableLiveCaptions { captions.setEnabled(true) } }
        else { (captionsAttachment as? CallCaptionsSession)?.setEnabled(false) }
    }
}
