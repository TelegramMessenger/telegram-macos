import Foundation
import TelegramCore
import ObjcUtils
import SwiftSignalKit
import TelegramVoip
import PrivateCallScreen
import TelegramCallsCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import CallVideoLayer
import LoomAppKit
import AppAnalytics
import OnDeviceSpeech
import InputDataUI

private func mapTerminationReason(_ reason: CallSessionTerminationReason?) -> PeerCallSessionTerminationReason? {
    guard let reason else { return nil }
    switch reason {
    case .ended(.hungUp): return .ended(.hungUp)
    case .ended(.busy): return .ended(.busy)
    case .ended(.missed): return .ended(.missed)
    case .ended(.switchedToConference): return .ended(.switchedToConference)
    case .error(.generic): return .error(.generic)
    case .error(.privacyRestricted): return .error(.privacyRestricted)
    case let .error(.notSupportedByPeer(isVideo)): return .error(.notSupportedByPeer(isVideo: isVideo))
    case let .error(.serverProvided(text)): return .error(.serverProvided(text: text))
    case .error(.disconnected): return .error(.disconnected)
    }
}

func mapCallState(_ state: CallState, canBeRemoved: Bool, supportsConference: Bool) -> ExternalPeerCallState {
    let externalState: ExternalPeerCallState.State = switch state.state {
    case .waiting: .waiting
    case .ringing: .ringing
    case let .requesting(ringing): .requesting(ringing: ringing)
    case .connecting: .connecting
    case let .active(startTime, reception, data): .active(startTime: startTime, reception: reception, emoji: ObjcUtils.callEmojies(data))
    case let .reconnecting(startTime, reception, data): .reconnecting(startTime: startTime, reception: reception, emoji: ObjcUtils.callEmojies(data))
    case let .terminating(reason): .terminating(mapTerminationReason(reason))
    case let .terminated(_, reason, _): .terminated(mapTerminationReason(reason))
    }
    let videoState: ExternalPeerCallState.VideoState = switch state.videoState {
    case .notAvailable: .notAvailable
    case let .inactive(available): .inactive(available)
    case let .active(available): .active(available)
    case let .paused(available): .paused(available)
    }
    let remoteVideoState: ExternalPeerCallState.RemoteVideoState = switch state.remoteVideoState {
    case .active: .active
    case .inactive: .inactive
    case .paused: .paused
    }
    return .init(
        state: externalState, videoState: videoState, remoteVideoState: remoteVideoState,
        isMuted: state.isMuted, isOutgoingVideoPaused: state.isOutgoingVideoPaused,
        remoteAspectRatio: state.remoteAspectRatio,
        remoteAudioState: state.remoteAudioState == .active ? .active : .muted,
        remoteBatteryLevel: state.remoteBatteryLevel == .normal ? .normal : .low,
        isScreenCapture: state.isScreenCapture, canBeRemoved: canBeRemoved,
        participants: state.participants, conferenceReference: state.conferenceReference,
        supportsConferenceCalls: state.supportsConferenceCalls && supportsConference
    )
}

enum CallAsk {
    static let palette = "call"

    static func register() {
        LoomAsk.palettes[palette] = { TelegramThemeHooks.shared.darkAppearance() }
    }
}

func callScreen(_ result: PCallResult, source: LoomWindowSource? = nil) {
    switch result {
    case let .samePeer(session), let .success(session): presentCallScreen(session, source: source)
    case .fail: break
    }
}

private func presentCallScreen(_ session: PCallSession, source: LoomWindowSource?) {
    CallAsk.register()
    let account = session.account
    guard let sharedContext = session.sharedContext as? any PhoneCallScreenHost else { return }
    let ownContext: () -> (any AccountContextProtocol)? = { [weak session] in session?.accountContext }
    let arguments = PeerCallArguments(
        engine: session.engine,
        peerId: session.peerId,
        toggleMute: { [weak session] in session?.toggleMute() },
        setCamera: { [weak session] on in
            if on { session?.requestVideo() } else { session?.disableVideo() }
        },
        openCameraSettings: { openSystemSettings(.camera) },
        toggleScreencast: { [weak session] in _ = session?.toggleScreenCapture() },
        endcall: { [weak session] state in
            if case .ringing = state.state { Analytics.shared.send(AnalyticsEvents.callDecline()) }
            if case let .terminated(reason) = state.state {
                if reason?.recall == true { session?.setToRemovableState() }
            } else {
                session?.setToRemovableState()
                _ = session?.hangUpCurrentCall().start()
            }
        },
        recall: { [weak session] in
            guard let session else { return }
            _ = (phoneCall(account: session.account, sharedContext: sharedContext, window: session.window, peerId: session.peerId, ignoreSame: true) |> deliverOnMainQueue).startStandalone(next: { callScreen($0) })
        },
        acceptcall: { [weak session] in
            if let session { Analytics.shared.send(AnalyticsEvents.callAccept(video: session.isVideo)) }
            session?.acceptCallSession()
        },
        video: { [weak session] isIncoming in
            session?.makeVideo(isIncoming: isIncoming).map { MetalVideoMakeSource(videoStreamSignal: $0) }
        },
        nativeVideo: { [weak session] isIncoming, completion in
            guard let session, isNativeCallVideoRenderingAvailable else { completion(nil); return }
            let deliver: (OngoingCallContextPresentationCallVideoView?) -> Void = { video in
                Queue.mainQueue().async { completion(video.flatMap { NativeCallVideo(video: $0) }) }
            }
            if isIncoming { session.makeIncomingVideoView(completion: deliver) } else { session.makeOutgoingVideoView(completion: deliver) }
        },
        audioLevel: { [weak session] in session?.audioLevel ?? .single(0) },
        openSettings: { [weak session] window in
            let presentation = TelegramThemeHooks.shared.darkAppearance()
            if let environment = InputDataUIHooks.shared.loomEnvironment(presentation) {
                LoomScreens.present("calls.settings", environment: environment, account: sharedContext, for: window, state: ["modal": true], native: ["presentation": presentation, "captions": CallCaptionsControl(session: session)])
            }
        },
        upgradeToConference: { [weak session] window, title in
            guard !callActionBlockedByPasscodeLock(window), let session, let context = ownContext() else { return }
            _ = (AppActions.perform(.phoneCallSelectModalPeers, context, (window, title, [session.peerId])) ?? .single([])).start(next: { [weak session, weak window] peerIds in
                guard let session, let window, !PhoneCallUIHooks.shared.isPasscodeLocked() else { return }
                _ = session.upgradeToConference(invitePeerIds: peerIds) { _ in window.minSize = PhoneCallUIHooks.shared.groupCallMinFullScreenSize() }
            })
        }
    )

    arguments.loomEnvironment = (ownContext() as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.shared.loomEnvironment(theme)

    let screen = sharedContext.peerCall.flatMap { $0.onCompletion != nil ? $0 : nil } ?? PeerCallScreen(external: arguments, isConference: session.isIncomingConference)
    screen.update(arguments: arguments)
    screen.show(source: source, animated: true)
    session.window = screen.window
    screen.contextObject = session
    screen.setCaptions(session.captions.state |> map { [weak session] state in
        state.lines.map { PeerCallCaption(id: $0.id, speaker: $0.speaker, name: session?.peer?.displayTitle ?? "", text: $0.text) }
    } |> distinctUntilChanged)
    screen.setState(combineLatest(session.state, session.canBeRemoved) |> deliverOnMainQueue |> map {
        mapCallState($0, canBeRemoved: $1, supportsConference: ownContext() != nil)
    })
    screen.onCompletion = { sharedContext.peerCall = nil }
    sharedContext.peerCall = screen
    observeCallTermination(session)
}

private let callTerminationDisposable = MetaDisposable()
private var observedTerminationInternalId: CallSessionInternalId?

private func observeCallTermination(_ session: PCallSession) {
    assert(Thread.isMainThread)
    guard !session.isIncomingConference, observedTerminationInternalId != session.internalId else { return }
    observedTerminationInternalId = session.internalId
    let (accountId, peerId, isVideo) = (session.account.id, session.peerId, session.isVideo)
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
        guard let accountContext = CallsCoreHooks.shared.accountContext(accountId) else { return }
        if let error = outcome.error {
            _ = (accountContext.account.postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue).startStandalone(next: { peer in
                let (kind, message) = CallNotices.facts(error)
                CallNotices.show("callFailed", [kind, .string(peer.compactDisplayTitle), message], for: accountContext.window)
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

public func showCallWindow(_ session: PCallSession) { callScreen(.success(session)) }

public func applyUIPCallResult(_ _: any AccountContextProtocol, _ result: PCallResult) {
    assert(Thread.isMainThread)
    callScreen(result, source: LoomWindowSource.underCursor())
}

public extension PCallSession {
    var captions: CallCaptionsSession {
        if let existing = captionsAttachment as? CallCaptionsSession { return existing }
        let session = CallCaptionsSession(account: account, peerId: peerId, presentation: .latestBySpeaker) { [weak self] in self?.setCaptionAudioHandler($0) }
        captionsAttachment = session
        onStopLiveCaptions = { [weak session] in session?.setEnabled(false) }
        return session
    }

    func setLiveCaptionsEnabled(_ enabled: Bool) {
        if enabled { if canEnableLiveCaptions { captions.setEnabled(true) } }
        else { (captionsAttachment as? CallCaptionsSession)?.setEnabled(false) }
    }
}
