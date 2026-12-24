import Foundation; import PlatformServices
import CallEngine
import SwiftSignalKit
import TelegramCore
import InAppSettings
import Postbox
import LoomCore
import LoomUI

import TgVoipWebrtc
import TelegramContext
import TelegramUtils

public enum PresentationCallConferenceState {
    case preparing
    case ready
}

public enum ScreenCaptureLaunchError {
}

func mutedAfterScreenCapturePicker(mutedAtOpen: Bool, isMuted: Bool, wantsToSpeak: Bool) -> Bool {
    let changedInPicker = wantsToSpeak == mutedAtOpen
    return changedInPicker ? !wantsToSpeak : isMuted
}

public func getPrivateCallSessionData(_ account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>, peerId: PeerId) -> Signal<PCallSession.InitialData, NoError> {
    return combineLatest(
        account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        },
        voiceCallSettings(accountManager),
        accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
    ) |> take(1) |> map { peer, voiceSettings, proxy in
        let callProxy: ProxyServerSettings?
        if proxy.useForCalls, let activeServer = proxy.effectiveActiveServer, case .socks5 = activeServer.connection {
            callProxy = activeServer
        } else {
            callProxy = nil
        }
        return PCallSession.InitialData(peer: peer, voiceSettings: voiceSettings, proxyServerSettings: callProxy)
    }
}

public class PCallSession {
    
    public struct InitialData {
        public let peer: Peer?
        public let voiceSettings: VoiceCallSettings
        public let proxyServerSettings: ProxyServerSettings?
    }
    
    public let peerId:PeerId
    public let account: Account
    public let internalId:CallSessionInternalId
    
    public private(set) var peer: Peer?
    private var sessionState: CallSession?
    
    private var captionAudioHandler: CallIncomingAudioHandler?
    public var captionsAttachment: AnyObject?
    public var onStopLiveCaptions: (() -> Void)?

    public func setCaptionAudioHandler(_ handler: CallIncomingAudioHandler?) {
        captionAudioHandler = handler
        ongoingContext?.setCaptionAudioHandler(handler)
    }

    public var canEnableLiveCaptions: Bool {
        guard !hangUpRequested else { return false }
        switch sessionState?.state {
        case .terminated, .dropping:
            return false
        default:
            return true
        }
    }

    private var ongoingContext: OngoingCallContext?
    private var callContextState: OngoingCallContextState?
    private var ongoingContextStateDisposable: Disposable?
    private var reception: Int32?
    private var receptionDisposable: Disposable?
    
    
    private let proxyServer: ProxyServerSettings?
    
    private let devicesDisposable = MetaDisposable()
    
    private let sessionStateDisposable = MetaDisposable()
    
    private let statePromise:ValuePromise<CallState> = ValuePromise()
    private var presentationState: CallState? = nil
    public var state:Signal<CallState, NoError> {
        return statePromise.get()
    }
    private let audioLevelPromise: Promise<Float> = Promise(0)
    public var audioLevel:Signal<Float, NoError> {
        return audioLevelPromise.get()
    }
    
    private let canBeRemovedPromise = Promise<Bool>(false)
    private var didSetCanBeRemoved = false {
        didSet {
            if didSetCanBeRemoved {
                CallsCoreHooks.shared.removeCall(self)
            }
        }
    }
    public var canBeRemoved: Signal<Bool, NoError> {
        return self.canBeRemovedPromise.get()
    }
    
    private var activeTimestamp: Double?
    
    
    private var player: (path: String, sound: PlatformSound?)? = nil
    
    private var hangUpRequested: Bool = false
    private let requestMicroAccessDisposable = MetaDisposable()
    
    
    private let callSessionManager: CallSessionManager
    
    private var videoCapturer: CallCamera?
    
    public let isOutgoing: Bool
    public private(set) var isVideo: Bool
    public private(set) var isVideoPossible: Bool
    private let isVideoAvailable: Bool
    private var videoIsForceDisabled: Bool
    public private(set) var isScreenCapture: Bool
    private var screenCaptureSource: VideoSourceMac?
    
    private let incomingConferenceSource: EngineMessage.Id?
    private let conferenceStableId: Int64?
    
    
    public weak var window: PlatformWindow?

    
    public var isIncomingConference: Bool {
        return incomingConferenceSource != nil
    }

    private var incomingParticipants: [EnginePeer]
    
    private var previousVideoState: CallState.VideoState?
    
    
    
    private var incomingRingingTimer: SwiftSignalKit.Timer?
    
    private var remoteAspectRatio: Float = 0
    private var remoteBatteryLevel: CallState.RemoteBatteryLevel = .normal
    private var remoteAudioState: CallState.RemoteAudioState = .active
    
    private var devicesContext: DevicesContext
    public let engine: TelegramEngine
    public let sharedContext: (any SharedAccountContextProtocol)
    
    public var accountContext: (any AccountContextProtocol)? {
        return CallsCoreHooks.shared.accountContext(account.id)
    }
    
    private var alertWindow: PlatformWindow? {
        return self.window ?? CallsCoreHooks.shared.activeWindow()
    }
    
    
    private weak var conferenceCallImpl: PresentationGroupCall?
    public var conferenceCall: PresentationGroupCall? {
        return self.conferenceCallImpl
    }
    private var conferenceCallDisposable: Disposable?
    private var upgradedToConferenceCompletions = Bag<(PresentationGroupCall) -> Void>()

    
    private var isAcceptingIncomingConference: Bool = false
    private var waitForConferenceCallReadyDisposable: Disposable?
    public private(set) var conferenceStateValue: PresentationCallConferenceState?
    
    public private(set) var pendingInviteToConferencePeerIds: [EnginePeer.Id] = []
    
    private var devices: IODevices = .init(camera: [], audioInput: [], audioOutput: [], loading: true)
    private let devicesListDisposable = MetaDisposable()
    
    public init(sharedContext: (any SharedAccountContextProtocol), account: Account, isOutgoing: Bool, incomingConferenceSource: EngineMessage.Id?, incomingParticipants: [EnginePeer], peerId:PeerId, id: CallSessionInternalId, initialState:CallSession?, startWithVideo: Bool, isVideoPossible: Bool, data: PCallSession.InitialData) {
        
        self.account = account
        self.engine = TelegramEngine(account: account)
        self.sharedContext = sharedContext
        self.peerId = peerId
        self.internalId = id
        self.incomingParticipants = incomingParticipants
        if OngoingCallContext.supportsOpusDred {
            OpusDredWeightsLoader.shared.prewarm()
        }
        self.callSessionManager = account.callSessionManager
        self.isOutgoing = isOutgoing
        self.incomingConferenceSource = incomingConferenceSource
        
        self.conferenceStableId = incomingConferenceSource == nil ? nil : Int64.random(in: Int64.min ..< Int64.max)
        self.isScreenCapture = false
        self.isVideo = initialState?.type == .video || startWithVideo
        
        let devices = Platform.current.captureDevices.cameras(includingMuxed: false)
        
        self.isVideoPossible = isVideoPossible && !devices.isEmpty
        
        self.videoIsForceDisabled = !isVideoPossible
        
        self.isVideoAvailable = Platform.current.capturePermissions.status(of: .video) != .denied
        
        
        self.proxyServer = data.proxyServerSettings
        self.peer = data.peer
        self.devicesContext = CallsCoreHooks.shared.devicesContext(sharedContext)
        
        if self.isVideo {
            let cameraId = devicesContext.currentCameraId ?? devices.first(where: { $0.uniqueID == data.voiceSettings.cameraInputDeviceId })?.uniqueID ?? ""
            self.videoCapturer = CallCamera(cameraId)
        }
        self.publishInitialState()

        devicesDisposable.set(self.devicesContext.updater().start(next: { [weak self] values in
            guard let self else { return }
            if isVideoAvailable, self.isVideo, !self.isOutgoingVideoPaused, let id = values.camera {
                self.videoCapturer?.switchDevice(id)
            }
            if let id = values.input {
                self.ongoingContext?.switchAudioInput(id)
            }
            if let id = values.output {
                self.ongoingContext?.switchAudioOutput(id)
            }
        }))
        
        if let timeout = incomingRingingTimeout(isIncomingConference: !isOutgoing && incomingConferenceSource != nil) {
            let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
                self?.incomingRingingTimedOut()
            }, queue: Queue.mainQueue())
            self.incomingRingingTimer = timer
            timer.start()
        }

        if let incomingConferenceSource = incomingConferenceSource {
            self.sessionStateDisposable.set((self.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Messages.Message(id: incomingConferenceSource)
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] message in
                guard let self else {
                    return
                }

                let status = ConferenceInvitationStatus(media: message?.media ?? [])
                let state: CallSessionState = status == .ended ? .terminated(id: nil, reason: .ended(.hungUp), options: []) : .ringing
                self.updateConferenceInvitation(state)
            }))
        } else {
            let initialSessionState: Signal<CallSession, NoError> = initialState.map { .single($0) } ?? .complete()
            self.sessionStateDisposable.set((initialSessionState |> then(callSessionManager.callState(internalId: id)) |> deliverOnMainQueue).start(next: { [weak self] sessionState in
                guard let self else { return }
                self.updateSessionState(sessionState: sessionState, callContextState: self.callContextState, reception: self.reception)
            }))
        }
        
        devicesListDisposable.set((devicesContext.signal |> deliverOnMainQueue).start(next: { [weak self] devices in
            self?.devices = devices
        }))

        assert(Thread.isMainThread)
        CallsCoreHooks.shared.showCall(self)
    }
    
    public func drop(_ reason:DropCallReason) {
        account.callSessionManager.drop(internalId: internalId, reason: reason, debugLog: .single(nil))
    }

    private var isStillRinging: Bool {
        guard let state = presentationState?.state else { return true }
        if case .ringing = state {
            return true
        }
        return false
    }

    private func incomingRingingTimedOut() {
        incomingRingingTimer = nil
        guard !isAcceptingIncomingConference, isStillRinging else { return }
        sessionStateDisposable.dispose()
        drop(.missed)
        updateConferenceInvitation(.terminated(id: nil, reason: .ended(.missed), options: []))
    }

    private func acceptAfterAccess() {
        incomingRingingTimer?.invalidate()
        incomingRingingTimer = nil
        if self.incomingConferenceSource != nil {
            self.conferenceStateValue = .preparing
            self.isAcceptingIncomingConference = true
            self.sessionStateDisposable.dispose()
            
            self.updateConferenceInvitation(.ringing)
        } else {
            account.callSessionManager.accept(internalId: internalId)
        }
    }
    
    private func updateConferenceInvitation(_ state: CallSessionState, type: CallSession.CallType? = nil) {
        self.updateSessionState(
            sessionState: CallSession(id: self.internalId, stableId: self.conferenceStableId, isOutgoing: false,
                                      type: type ?? (self.isVideo ? .video : .audio), state: state, isVideoPossible: true),
            callContextState: nil,
            reception: nil
        )
    }

    public func acceptCallSession() {
        let window = self.alertWindow
        requestMicroAccessDisposable.set((requestMicrophonePermission() |> deliverOnMainQueue).start(next: { [weak self] access in
            if access {
                self?.acceptAfterAccess()
            } else if let window {
                CallsCoreHooks.shared.notice(window, "microphoneDenied", [], { [weak self] answer in
                    guard let answer else { return }
                    if answer == "settings" {
                        openSystemSettings(.microphone)
                    }
                    self?.drop(.hangUp)
                })
            } else {
                self?.drop(.hangUp)
            }
        }))
        
    }
    
    
    
    private var isOutgoingVideoPaused: Bool = false
    private var isMuted: Bool = false
    
    public func mute() {
        self.setIsMuted(true)
    }
    
    public func unmute() {
        self.setIsMuted(false)
    }
    
    public func toggleMute() {
        self.setIsMuted(!self.isMuted)
    }
    
    private func setIsMuted(_ isMuted: Bool) {
        assert(Thread.isMainThread)
        self.isMuted = isMuted
        self.ongoingContext?.setIsMuted(isMuted)
        if let conferenceCall = self.conferenceCallImpl, self.conferenceStateValue == .preparing {
            conferenceCall.setIsMuted(action: isMuted ? .muted(isPushToTalkActive: false) : .unmuted)
        }
        self.refreshSessionState(publishInitial: true)
    }

    private func refreshSessionState(publishInitial: Bool = false) {
        if let state = self.sessionState {
            self.updateSessionState(sessionState: state, callContextState: self.callContextState, reception: self.reception)
        } else if publishInitial {
            self.publishInitialState()
        }
    }

    private func publishInitialState() {
        let videoState: CallState.VideoState = self.isVideo && self.isVideoPossible ? .active(self.isVideoAvailable) : .notAvailable
        self.statePromise.set(self.makePresentationState(self.isOutgoing ? .waiting : .ringing, videoState: videoState, remoteVideoState: .inactive))
    }

    private func makePresentationState(_ state: CallState.State, videoState: CallState.VideoState, remoteVideoState: CallState.RemoteVideoState, supportsConferenceCalls: Bool = true) -> CallState {
        CallState(state: state, videoState: videoState, remoteVideoState: remoteVideoState,
                  isMuted: self.isMuted, isOutgoingVideoPaused: self.isOutgoingVideoPaused, remoteAspectRatio: self.remoteAspectRatio,
                  remoteAudioState: self.remoteAudioState, remoteBatteryLevel: self.remoteBatteryLevel, isScreenCapture: self.isScreenCapture,
                  participants: self.incomingParticipants, conferenceReference: self.incomingConferenceSource, supportsConferenceCalls: supportsConferenceCalls)
    }

    private func updateSessionState(sessionState: CallSession, callContextState: OngoingCallContextState?, reception: Int32?) {
        if case .video = sessionState.type {
            self.isVideo = true
        }
        let previous = self.sessionState
        self.sessionState = sessionState
        self.callContextState = callContextState
        self.reception = reception
        
        
        let step = CallStep(from: previous?.state, to: sessionState.state, engine: callContextState?.state, reception: reception,
                            startedAt: self.activeTimestamp ?? CFAbsoluteTimeGetCurrent(), hangUpRequested: self.hangUpRequested)
        switch step.state {
        case let .active(startedAt, _, _), let .reconnecting(startedAt, _, _): self.activeTimestamp = startedAt
        default: break
        }

        self.remoteAspectRatio = callContextState?.remoteAspectRatio ?? 0
        
        let mappedVideoState: CallState.VideoState
        let mappedRemoteVideoState: CallState.RemoteVideoState
        if let callContextState {
            mappedVideoState = switch callContextState.videoState {
            case .notAvailable: .notAvailable
            case .active: self.videoIsForceDisabled ? .inactive(self.isVideoAvailable) : .active(self.isVideoAvailable)
            case .inactive: .inactive(self.isVideoAvailable)
            case .paused: .paused(self.isVideoAvailable)
            }
            mappedRemoteVideoState = callContextState.remoteVideoState
            self.previousVideoState = mappedVideoState
            self.remoteAudioState = callContextState.remoteAudioState
            self.remoteBatteryLevel = callContextState.remoteBatteryLevel
        } else {
            if let previousVideoState = self.previousVideoState {
                mappedVideoState = previousVideoState
            } else if self.videoIsForceDisabled {
                mappedVideoState = .inactive(self.isVideoAvailable)
            } else if self.isVideo {
                mappedVideoState = .active(self.isVideoAvailable)
            } else {
                mappedVideoState = self.isVideoPossible ? .inactive(self.isVideoAvailable) : .notAvailable
            }
            mappedRemoteVideoState = .inactive
        }

        var supportsConferenceCalls = true
        if case let .active(_, _, _, _, _, _, _, _, value) = sessionState.state { supportsConferenceCalls = value }
        if step.losesConnection { self.drop(.disconnect) }
        let presentationState = step.state.map {
            self.makePresentationState($0, videoState: mappedVideoState, remoteVideoState: mappedRemoteVideoState, supportsConferenceCalls: supportsConferenceCalls)
        }

        var conferenceCallData: InternalGroupCallReference?
        if let incomingConferenceSource = self.incomingConferenceSource {
            if self.isAcceptingIncomingConference {
                conferenceCallData = .message(id: incomingConferenceSource)
            }
        } else {
            switch sessionState.state {
            case let .switchedToConference(slug):
                conferenceCallData = .link(slug: slug)
            default:
                break
            }
        }

        
        if let conferenceCallData {
            if self.conferenceCallDisposable == nil {
                let conferenceCallSignal = self.engine.calls.getCurrentGroupCall(reference: conferenceCallData)
                self.conferenceCallDisposable = (conferenceCallSignal
                |> deliverOnMainQueue).startStrict(next: { [weak self] groupCall in
                    guard let self else {
                        return
                    }
                    let keyPair: TelegramKeyPair? = makeCallKeyPair()
                    guard let keyPair, let groupCall, let accountContext = self.accountContext else {
                        self.updateConferenceInvitation(.terminated(id: nil, reason: .ended(.switchedToConference(slug: "")), options: []), type: .audio)
                        return
                    }
                    
                    var initialOutput: GroupCallInitialOutput = .init(isMuted: self.isMuted)
                    
                    if self.videoCapturer != nil {
                        if let screenCaptureSource {
                            initialOutput.screencast = screenCaptureSource.deviceIdKey()
                        } else {
                            initialOutput.video = self.devices.camera.first(where: { self.devicesContext.currentCameraId == $0.uniqueID })?.uniqueID
                        }
                    }
                    
                    let conferenceCall = PresentationGroupCall(
                        accountContext: accountContext,
                        initialCall: (EngineGroupCallDescription(
                            id: groupCall.info.id,
                            accessHash: groupCall.info.accessHash,
                            title: nil,
                            scheduleTimestamp: nil,
                            subscribedToScheduled: false,
                            isStream: false
                        ), conferenceCallData),
                        internalId: CallSessionInternalId(),
                        peerId: nil,
                        isChannel: false,
                        invite: nil,
                        joinAsPeerId: nil,
                        initialInfo: nil,
                        isStream: false,
                        streamPeerId: nil,
                        keyPair: keyPair,
                        conferenceSourceId: self.internalId,
                        isConference: true,
                        initialOutput: initialOutput,
                        isLiveStream: false
                    )
                    self.conferenceCallImpl = conferenceCall
                    conferenceCall.upgradedConferenceCall = self
                    
                    for peerId in self.pendingInviteToConferencePeerIds {
                        let _ = conferenceCall.invitePeer(peerId)
                    }
                    
                    
                    
                    
                    self.conferenceStateValue = .preparing
                    
                    self.waitForConferenceCallReadyDisposable?.dispose()
                    self.waitForConferenceCallReadyDisposable = (combineLatest(queue: .mainQueue(),
                        conferenceCall.state,
                        conferenceCall.members
                    )
                    |> map { _, _ in () }
                    |> take(1)
                    |> timeout(10.0, queue: .mainQueue(), alternate: .single(Void()))).start(next: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        
                        self.ongoingContextStateDisposable?.dispose()
                        
                        self.conferenceStateValue = .ready
                        
                        let upgradedToConferenceCompletions = self.upgradedToConferenceCompletions.copyItems()
                        self.upgradedToConferenceCompletions.removeAll()
                        for f in upgradedToConferenceCompletions {
                            f(conferenceCall)
                        }
                        
                        guard let window else {
                            return
                        }
                        
                        AppActions.perform(.callsCorePresentUpgradedConferenceCall, accountContext, (self.sharedContext, conferenceCall, window))
                        
                    })
                }, error: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.updateConferenceInvitation(.terminated(id: nil, reason: .error(.generic), options: []), type: .audio)
                })
            }
        }

        
        
        switch step.engine {
        case .keep:
            break
        case .start:
            if case let .active(id, key, _, connections, _, version, customParameters, allowsP2P, _) = sessionState.state {
                let logName = "\(id.id)_\(id.accessHash)"
                
                let dredStart = CallDredSettings.callStart(customParameters: customParameters, bridgeSupportsDred: OngoingCallContext.supportsOpusDred, inMemoryWeights: OpusDredWeightsLoader.shared.inMemoryWeights())
                if dredStart.prefetches {
                    OpusDredWeightsLoader.shared.prefetch(fetch: OpusDredWeightsLoader.voipModelsFetch(engine: self.engine))
                }
                let opusDnnWeights = dredStart.weights
                Logger.shared.log("PCallSession", CallDredSettings.logLine(customParameters: customParameters, bridgeSupportsDred: OngoingCallContext.supportsOpusDred, weightsSize: opusDnnWeights?.count))
                
                let ongoingContext = OngoingCallContext(account: account, callSessionManager: self.callSessionManager, internalId: self.internalId, proxyServer: proxyServer, key: key, isOutgoing: sessionState.isOutgoing, camera: self.videoCapturer, connections: connections, version: version, customParameters: customParameters, opusDnnWeights: opusDnnWeights, allowP2P: allowsP2P, logName: logName, audio: .system(input: self.devicesContext.currentMicroId ?? "", output: self.devicesContext.currentOutputId ?? ""))
                self.ongoingContext = ongoingContext
                
                ongoingContext.setIsMuted(self.isMuted)
                ongoingContext.setCaptionAudioHandler(self.captionAudioHandler)
                if OngoingCallContext.ignoresInitialAudioDevices(version: version) {
                    if let inputId = self.devicesContext.currentMicroId {
                        ongoingContext.switchAudioInput(inputId)
                    }
                    if let outputId = self.devicesContext.currentOutputId {
                        ongoingContext.switchAudioOutput(outputId)
                    }
                }
                
                self.audioLevelPromise.set(ongoingContext.audioLevel)
                
                self.ongoingContextStateDisposable = (ongoingContext.state |> deliverOnMainQueue).start(next: { [weak self] contextState in
                    guard let self else { return }
                    if let sessionState = self.sessionState {
                        self.updateSessionState(sessionState: sessionState, callContextState: contextState, reception: self.reception)
                    } else {
                        self.callContextState = contextState
                    }
                })
                self.receptionDisposable = (ongoingContext.reception |> deliverOnMainQueue).start(next: { [weak self] reception in
                    guard let self else { return }
                    if let sessionState = self.sessionState {
                        self.updateSessionState(sessionState: sessionState, callContextState: self.callContextState, reception: reception)
                    } else {
                        self.reception = reception
                    }
                })
                
            }
        case .stop:
            var id: CallId?
            if case let .terminated(ended, _, _) = sessionState.state { id = ended }
            self.ongoingContext?.stop(callId: id, debugLogValue: Promise<String?>())
        }
        if step.isOver {
            self.onStopLiveCaptions?()
            if step.engine == .stop {
                self.audioLevelPromise.set(.single(0))
            }
        }
        if step.becomesRemovable, !self.didSetCanBeRemoved {
            self.didSetCanBeRemoved = true
            self.canBeRemovedPromise.set(.single(true) |> delay(1.6, queue: Queue.mainQueue()))
        }
        
        if let presentationState = presentationState {
            self.statePromise.set(presentationState)
            self.presentationState = presentationState
            self.updateTone(presentationState, callContextState: callContextState, previous: previous)
        }
        
    }
    
    private func updateTone(_ state: CallState, callContextState: OngoingCallContextState?, previous: CallSession?) {
        let isReconnecting = callContextState?.state == .reconnecting
        if let tone = callTone(for: state.state, isReconnecting: isReconnecting, previous: previous?.state, hasCallContext: callContextState != nil, isOutgoing: self.isOutgoing, isAcceptingIncomingConference: self.isAcceptingIncomingConference) {
            playTone(tone)
        } else {
            stopTone()
        }
    }

    deinit {
        incomingRingingTimer?.invalidate()
        drop(.disconnect)
        sessionStateDisposable.dispose()
        ongoingContextStateDisposable?.dispose()
        receptionDisposable?.dispose()
        devicesDisposable.dispose()
        devicesListDisposable.dispose()
        conferenceCallDisposable?.dispose()
    }
    
    
    public func requestVideo() {
        if isVideoAvailable {
            let requestVideo: Bool = self.videoCapturer == nil
            if self.videoCapturer == nil {
                let videoCapturer = CallCamera(devicesContext.currentCameraId ?? "")
                self.videoCapturer = videoCapturer
                self.videoIsForceDisabled = false
            }
            if self.isScreenCapture {
                self.videoCapturer?.switchDevice(devicesContext.currentCameraId ?? "")
            }
            self.isScreenCapture = false
            self.screenCaptureSource = nil
            self.isOutgoingVideoPaused = false
            
            if let videoCapturer = self.videoCapturer, requestVideo {
                self.ongoingContext?.requestVideo(videoCapturer)
            }
            self.refreshSessionState()
        }
    }
    
    public func enableScreenCapture(_ source: VideoSourceMac) {
        
        let id = source.deviceIdKey()
        
        let requestVideo: Bool = self.videoCapturer == nil
        if self.videoCapturer == nil {
            let videoCapturer = CallCamera(id)
            self.videoCapturer = videoCapturer
            self.videoIsForceDisabled = false
        }
        
        self.isOutgoingVideoPaused = true
        self.isScreenCapture = true
        self.screenCaptureSource = source
        
        if let videoCapturer = self.videoCapturer, requestVideo {
            self.ongoingContext?.requestVideo(videoCapturer)
        }
        if !requestVideo {
            self.videoCapturer?.switchDevice(id)
        }
        
        self.refreshSessionState()
    }
    public func disableScreenCapture() {
        self.videoCapturer?.switchDevice(devicesContext.currentCameraId ?? "")
        self.disableVideo(clearScreenCaptureSource: true)
    }

    private weak var captureSelectWindow: PlatformWindow?
    
    public func toggleScreenCapture() -> ScreenCaptureLaunchError? {
        if !self.isScreenCapture {
            if let captureSelectWindow = captureSelectWindow {
                captureSelectWindow.orderFrontRegardless()
            } else {
                let mutedAtOpen = self.isMuted
                self.captureSelectWindow = CallsCoreHooks.shared.presentScreenCapturePicker(CallsCoreHooks.shared.devicesContext(sharedContext), mutedAtOpen, self.accountContext, { [weak self] source, wantsToSpeak in
                    guard let self else { return }
                    let isMuted = mutedAfterScreenCapturePicker(mutedAtOpen: mutedAtOpen, isMuted: self.isMuted, wantsToSpeak: wantsToSpeak)
                    if isMuted != self.isMuted {
                        self.setIsMuted(isMuted)
                    }
                    self.enableScreenCapture(source)
                })
            }
        } else {
            self.disableScreenCapture()
        }
        return nil
    }
    
    public func disableVideo() {
        self.disableVideo(clearScreenCaptureSource: false)
    }

    private func disableVideo(clearScreenCaptureSource: Bool) {
        if self.videoCapturer != nil {
            self.videoCapturer = nil
            self.ongoingContext?.disableVideo()
            self.videoIsForceDisabled = true
        }
        self.isScreenCapture = false
        self.isOutgoingVideoPaused = true
        if clearScreenCaptureSource {
            self.screenCaptureSource = nil
        }
        self.refreshSessionState()
    }

    @discardableResult public func hangUpCurrentCall(_: Bool = false) -> Signal<Bool, NoError> {
        hangUpRequested = true
        onStopLiveCaptions?()
        let removable = hangUpMakesCallRemovable(sessionState?.state, isOutgoing: sessionState?.isOutgoing ?? false, hasCallContext: callContextState != nil)
        drop(.hangUp)

        if removable {
            self.didSetCanBeRemoved = true
            self.canBeRemovedPromise.set(.single(true))
        }
        return canBeRemovedPromise.get()
    }
    
    public func setToRemovableState() {
        if !self.didSetCanBeRemoved {
            self.didSetCanBeRemoved = true
        }
        self.canBeRemovedPromise.set(.single(true))
    }
    
    private func playTone(_ tone: CallTone) {
        guard let sound = tone.sound, let path = Bundle.main.path(forResource: sound.name, ofType: sound.type), self.player?.path != path else { return }
        self.player = (path, Platform.current.sounds.repeatingSound(contentsOf: URL(fileURLWithPath: path), repeats: sound.repeats))
        self.player?.sound?.play()
    }

    private func stopTone() {
        player?.sound?.stop()
        player = nil
    }
    
    public func makeVideo(isIncoming: Bool) -> Signal<CallPicture, NoError>? {
        isIncoming ? self.ongoingContext?.incomingVideo : self.videoCapturer?.pictures
    }
    
    public func upgradeToConference(invitePeerIds: [EnginePeer.Id], completion: @escaping (PresentationGroupCall) -> Void) -> Disposable {
        if let conferenceCall = self.conferenceCall {
            completion(conferenceCall)
            return EmptyDisposable
        }
        
        self.pendingInviteToConferencePeerIds = invitePeerIds
        let index = self.upgradedToConferenceCompletions.add({ call in
            completion(call)
        })
        
        self.conferenceStateValue = .preparing
        self.callSessionManager.createConferenceIfNecessary(internalId: self.internalId)
        
        return ActionDisposable { [weak self] in
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                self.upgradedToConferenceCompletions.remove(index)
            }
        }
    }
    
}
