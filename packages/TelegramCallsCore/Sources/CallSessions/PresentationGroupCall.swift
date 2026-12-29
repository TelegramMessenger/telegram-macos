import BroadcastPlayback
import CallEngine
import CallRules
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

private final class PendingConferenceInvitationContext {
    private var requestDisposable: Disposable?
    private var stateDisposable: Disposable?
    private(set) var messageId: EngineMessage.Id?
    
    private var hadMessage: Bool = false
    private var didNotifyEnded: Bool = false
    
    init(engine: TelegramEngine, reference: InternalGroupCallReference, peerId: EnginePeer.Id, isVideo: Bool, onRinging: @escaping () -> Void, onEnded: @escaping (Bool) -> Void, onError: @escaping (InviteConferenceCallParticipantError) -> Void) {
        self.requestDisposable = (engine.calls.inviteConferenceCallParticipant(reference: reference, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).startStrict(next: { [weak self] messageId in
            guard let self else { return }

            self.messageId = messageId
            
            onRinging()
            
            let timeout: Double = 30.0
            let timerSignal = Signal<Void, NoError>.single(Void()) |> then(
                Signal<Void, NoError>.single(Void())
                |> delay(1.0, queue: .mainQueue())
            ) |> restart
            
            let startTime = Date.timeIntervalSinceReferenceDate
            self.stateDisposable = (combineLatest(queue: .mainQueue(),
                engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Messages.Message(id: messageId)
                ),
                timerSignal
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] message, _ in
                guard let self else { return }
                let status: ConferenceInvitationStatus
                if let message {
                    self.hadMessage = true
                    let expired = conferenceInvitationHasExpired(sentAt: message.timestamp, timeout: Int32(timeout), now: engine.account.network.getApproximateRemoteTimestamp())
                    status = expired ? .ended : ConferenceInvitationStatus(media: message.media)
                } else {
                    guard self.hadMessage || Date.timeIntervalSinceReferenceDate > startTime + 1.0 else { return }
                    status = .ended
                }
                if status != .ringing, !self.didNotifyEnded {
                    self.didNotifyEnded = true
                    onEnded(status == .accepted)
                }
            })
        }, error: { [weak self] error in
            guard let self, !self.didNotifyEnded else { return }
            self.didNotifyEnded = true
            onError(error)
            onEnded(false)
        })
    }
    
    deinit {
        self.requestDisposable?.dispose()
        self.stateDisposable?.dispose()
    }
}

public final class AccountGroupCallContextImpl {
    public final class Proxy {
        public let context: AccountGroupCallContextImpl
        public let removed: () -> Void
        
        public init(context: AccountGroupCallContextImpl, removed: @escaping () -> Void) {
            self.context = context
            self.removed = removed
        }
        
        deinit {
            self.removed()
        }

        public func keep() {}
    }
    
    public var disposable: Disposable?
    public var participantsContext: GroupCallParticipantsContext?
    
    private let panelDataPromise = Promise<GroupCallPanelData?>()
    public var panelData: Signal<GroupCallPanelData?, NoError> { self.panelDataPromise.get() }
    
    public init(account: Account, engine: TelegramEngine, peerId: EnginePeer.Id?, call: EngineGroupCallDescription, isMuted: Bool, e2eContext: ConferenceCallE2EContext?) {
        self.panelDataPromise.set(.single(nil))
        let state = engine.calls.getGroupCallParticipants(reference: .id(id: call.id, accessHash: call.accessHash), offset: "", ssrcs: [], limit: 100, sortAscending: nil)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<GroupCallParticipantsContext.State?, NoError> in
            return .single(nil)
        }
        
        let peer: Signal<EnginePeer?, NoError> = peerId.map { engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
        self.disposable = (combineLatest(queue: .mainQueue(),
            state,
            peer
        )
        |> deliverOnMainQueue).start(next: { [weak self] state, peer in
            guard let self, let state = state else { return }
            let context = engine.calls.groupCall(
                peerId: peerId,
                myPeerId: account.peerId,
                id: call.id,
                reference: .id(id: call.id, accessHash: call.accessHash),
                state: state,
                previousServiceState: nil,
                e2eContext: e2eContext
            )
            
            self.participantsContext = context
            
            if !isMuted {
                self.participantsContext?.updateMuteState(peerId: account.peerId, muteState: nil, volume: nil, raiseHand: nil)
            }

            if let peerId {
                self.panelDataPromise.set(combineLatest(queue: .mainQueue(),
                    context.state,
                    context.activeSpeakers
                )
                |> map { state, activeSpeakers -> GroupCallPanelData in
                    var isChannel = false
                    if let peer = peer, case let .channel(channel) = peer, case .broadcast = channel.info {
                        isChannel = true
                    }
                    
                    return GroupCallPanelData(
                        peerId: peerId,
                        isChannel: isChannel,
                        info: GroupCallInfo(
                            id: call.id,
                            accessHash: call.accessHash,
                            participantCount: state.totalCount,
                            streamDcId: nil,
                            title: state.title,
                            scheduleTimestamp: state.scheduleTimestamp,
                            subscribedToScheduled: state.subscribedToScheduled,
                            recordingStartTimestamp: nil,
                            sortAscending: state.sortAscending,
                            defaultParticipantsAreMuted: state.defaultParticipantsAreMuted,
                            messagesAreEnabled: state.messagesAreEnabled,
                            isVideoEnabled: state.isVideoEnabled,
                            unmutedVideoLimit: state.unmutedVideoLimit,
                            isStream: state.isStream,
                            isCreator: state.isCreator,
                            defaultSendAs: state.defaultSendAs
                        ),
                        topParticipants: Array(state.participants.prefix(3)),
                        participantCount: state.totalCount,
                        activeSpeakers: activeSpeakers,
                        joinedCall: nil,
                        joinedPeerId: nil
                    )
                })
            }
        })
    }
    
    deinit {
        self.disposable?.dispose()
    }
}

public final class AccountGroupCallContextCacheImpl {
    public static let shared = AccountGroupCallContextCacheImpl()

    public class Impl {
        private class Record {
            public let context: AccountGroupCallContextImpl
            public let subscribers = Bag<Void>()
            public var removeTimer: SwiftSignalKit.Timer?
            
            public init(context: AccountGroupCallContextImpl) {
                self.context = context
            }
        }
        
        private struct Key: Hashable {
            let account: ObjectIdentifier
            let call: Int64
        }

        private var contexts: [Key: Record] = [:]

        private let leaveDisposables = DisposableSet()
        
        public func get(account: Account, engine: TelegramEngine, peerId: EnginePeer.Id, call: EngineGroupCallDescription, isMuted: Bool, e2eContext: ConferenceCallE2EContext?) -> AccountGroupCallContextImpl.Proxy {
            let key = Key(account: ObjectIdentifier(account), call: call.id)
            let result: Record
            if let current = self.contexts[key] {
                result = current
            } else {
                let context = AccountGroupCallContextImpl(account: account, engine: engine, peerId: peerId, call: call, isMuted: isMuted, e2eContext: e2eContext)
                result = Record(context: context)
                self.contexts[key] = result
            }
            
            let index = result.subscribers.add(Void())
            result.removeTimer?.invalidate()
            result.removeTimer = nil
            return AccountGroupCallContextImpl.Proxy(context: result.context, removed: { [weak self, weak result] in
                Queue.mainQueue().async {
                    if let strongResult = result, let self, self.contexts[key] === strongResult {
                        strongResult.subscribers.remove(index)
                        if strongResult.subscribers.isEmpty {
                            let removeTimer = SwiftSignalKit.Timer(timeout: 30, repeat: false, completion: { [weak self] in
                                if let result = result, let self, self.contexts[key] === result, result.subscribers.isEmpty {
                                    self.contexts.removeValue(forKey: key)
                                }
                            }, queue: .mainQueue())
                            strongResult.removeTimer = removeTimer
                            removeTimer.start()
                        }
                    }
                }
            })
        }

        public func leaveInBackground(engine: TelegramEngine, id: Int64, accessHash: Int64, source: UInt32) {
            let key = Key(account: ObjectIdentifier(engine.account), call: id)
            let disposable = engine.calls.leaveGroupCall(callId: id, accessHash: accessHash, source: source).start(completed: { [weak self] in
                self?.contexts[key]?.context.participantsContext?.removeLocalPeerId()
            })
            self.leaveDisposables.add(disposable)
        }
    }
    
    public let impl = QueueLocalObject(queue: .mainQueue(), generate: { Impl() })

    private init() {}
}

public struct GroupCallInitialOutput {
    public var isMuted: Bool
    public var video: String?
    public var screencast: String?
    public init(isMuted: Bool, video: String? = nil, screencast: String? = nil) {
        self.isMuted = isMuted
        self.video = video
        self.screencast = screencast
    }
}

struct GroupCallAudioLevelsResult {
    let mappedLevels: [(EnginePeer.Id, UInt32, Float, Bool)]
    let reportedMyLevel: Float
    let reportedMyHasVoice: Bool
    let ssrcsToEnsure: Set<UInt32>
}

func mapGroupCallAudioLevels(
    levels: [GroupCallInstance.Voice],
    joinAsPeerId: EnginePeer.Id,
    ssrcMapping: [UInt32: GroupCallSsrcMapping],
    isMuted: Bool,
    isStream: Bool
) -> GroupCallAudioLevelsResult {
    var result: [(EnginePeer.Id, UInt32, Float, Bool)] = []
    var myLevel: Float = 0.0
    var myHasVoice = false
    var missingSsrcs = Set<UInt32>()
    for voice in levels {
        if voice.source == 0 {
            myLevel = voice.level
            myHasVoice = voice.isSpeaking
            result.append((joinAsPeerId, 0, voice.level, voice.isSpeaking))
        } else if let mapping = ssrcMapping[voice.source] {
            if !mapping.isPresentation {
                result.append((mapping.peerId, voice.source, voice.level, voice.isSpeaking))
            }
        } else {
            missingSsrcs.insert(voice.source)
        }
    }
    return GroupCallAudioLevelsResult(
        mappedLevels: result,
        reportedMyLevel: isMuted ? 0 : myLevel * 1.5,
        reportedMyHasVoice: isMuted ? false : myHasVoice,
        ssrcsToEnsure: isStream ? [] : missingSsrcs
    )
}

package protocol GroupCallPlayer: AnyObject {
    var networkState: Signal<GroupCallMedia.NetworkState, NoError> { get }
    func makeJoinPayload() -> (String, UInt32)
    func joined(_ stream: GroupCallBroadcastStream, engine: TelegramEngine)
    func stop()
}

package struct GroupCallPlatform {
    package typealias Devices = (input: String?, output: String?)

    package let engine: TelegramEngine
    package let configuration: () -> AppConfiguration
    package let devices: () -> Devices
    package let deviceChanges: Signal<Devices, NoError>
    package let isNoiseSuppressed: Signal<Bool, NoError>
    package let channelAdmins: (EnginePeer.Id) -> Signal<Set<EnginePeer.Id>, NoError>
    package let joinFailed: (String) -> Void
    package let endFailed: () -> Void
    package var makePlayer: ((@escaping () -> Void) -> GroupCallPlayer)?

    package init(engine: TelegramEngine, configuration: @escaping () -> AppConfiguration, devices: @escaping () -> Devices, deviceChanges: Signal<Devices, NoError>,
                 isNoiseSuppressed: Signal<Bool, NoError>, channelAdmins: @escaping (EnginePeer.Id) -> Signal<Set<EnginePeer.Id>, NoError>, joinFailed: @escaping (String) -> Void, endFailed: @escaping () -> Void, makePlayer: ((@escaping () -> Void) -> GroupCallPlayer)? = nil) {
        self.engine = engine
        self.configuration = configuration
        self.devices = devices
        self.deviceChanges = deviceChanges
        self.isNoiseSuppressed = isNoiseSuppressed
        self.channelAdmins = channelAdmins
        self.joinFailed = joinFailed
        self.endFailed = endFailed
        self.makePlayer = makePlayer
    }
}

open class GroupCallSession {
    public var isStream = false
    private let streamPeerId: EnginePeer.Id?
    
    public var peer: EngineRawPeer? = nil
    private let loadPeerDisposable = MetaDisposable()

    private let startDisposable = MetaDisposable()
    private let updateGroupCallJoinAsDisposable = MetaDisposable()
    private let sendAsDisposable = MetaDisposable()
    
    private let devicesDisposable = MetaDisposable()
    
    private let displayAsPeersValue: Promise<[FoundPeer]?> = Promise(nil)
    public var displayAsPeers: Signal<[FoundPeer]?, NoError> { displayAsPeersValue.get() }

    public var permissions: (PresentationGroupCallMuteAction, @escaping(Bool)->Void)->Void = { _, f in f(true) }

    private enum InternalState {
        case requesting
        case active(GroupCallInfo)
        case established(info: GroupCallInfo, connectionMode: JoinGroupCallResult.ConnectionMode, localSsrc: UInt32, initialState: GroupCallParticipantsContext.State)
        
        public var callInfo: GroupCallInfo? {
            switch self {
            case .requesting: return nil
            case let .active(info), let .established(info, _, _, _): return info
            }
        }

        var phase: GroupCallSessionPhase {
            switch self {
            case .requesting: return .requesting
            case let .active(info): return .active(scheduled: info.scheduleTimestamp != nil)
            case .established: return .established
            }
        }
    }
    
    private struct SummaryParticipantsState {
        var participantCount: Int
        var topParticipants: [GroupCallParticipantsContext.Participant]
        var activeSpeakers: Set<EnginePeer.Id>
    }

    private let platform: GroupCallPlatform
    public var engine: TelegramEngine { platform.engine }
    public var account: Account { engine.account }
    public var configuration: AppConfiguration { platform.configuration() }
    
    private var initialCall: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)?
    public let internalId: CallSessionInternalId
    public let peerId: EnginePeer.Id?
    private var invite: String?
    private var joinAsPeerIdSignal:ValuePromise<EnginePeer.Id> = ValuePromise(ignoreRepeated: true)
    public var joinAsPeerIdValue:Signal<EnginePeer.Id, NoError> { joinAsPeerIdSignal.get() }
    private var joinAsPeerId: EnginePeer.Id {
        didSet {
            joinAsPeerIdSignal.set(joinAsPeerId)
        }
    }
    private var ignorePreviousJoinAsPeerId: (EnginePeer.Id, UInt32)?
    
    public private(set) var callId: Int64?
    
    public private(set) var hasVideo: Bool

    public var e2eEncryptionKeyHash: Signal<Data?, NoError> { self.e2eContext?.e2eEncryptionKeyHash ?? .single(nil) }
        
    private let updateTitleDisposable = MetaDisposable()
    
    private var temporaryJoinTimestamp: Int32
    private var temporaryActivityTimestamp: Double?
    private var temporaryActivityRank: Int?
    private var temporaryRaiseHandRating: Int64?
    private var temporaryHasRaiseHand: Bool = false
    private var temporaryVideoJoined: Bool = true
    private var temporaryMuteState: GroupCallParticipantsContext.Participant.MuteState?
    
    private var internalState: InternalState = .requesting
    private let internalStatePromise = Promise<InternalState>(.requesting)
    private var currentLocalSsrc: UInt32?
    
    package private(set) var genericCallContext: GroupCallMedia?
    private var incomingAudioHandler: CallIncomingAudioHandler?
    package private(set) var streamPlayer: GroupCallPlayer?
    private let isLiveStream: Bool
    private var currentConnectionMode: BroadcastHandoffCoordinator.Mode = .none
    package private(set) var screencastCallContext: GroupCallMedia?
    private var engineSelection: GroupCallEngineSelection?
    private var dredJoinGate = GroupCallDredJoinGate()
    private var dredWeights: Data?
    private var dredWeightsDisposable: Disposable?
    
    private var ssrcMapping: [UInt32: GroupCallSsrcMapping] = [:]

    private let summaryInfoState = Promise<GroupCallInfo?>(nil)
    
    public var callInfo: Signal<GroupCallInfo?, NoError> { summaryInfoState.get() }
    
    private var summaryParticipantsState = Promise<SummaryParticipantsState?>(nil)
    
    private let summaryStatePromise = Promise<PresentationGroupCallSummaryState?>(nil)
    public var summaryState: Signal<PresentationGroupCallSummaryState?, NoError> { self.summaryStatePromise.get() |> distinctUntilChanged }
    
    private var isMutedValue: PresentationGroupCallMuteAction = .muted(isPushToTalkActive: false)
    private var muteActionVersion = 0
    private let isMutedPromise = ValuePromise<PresentationGroupCallMuteAction>(.muted(isPushToTalkActive: false))
    public var isMuted: Signal<Bool, NoError> { self.isMutedPromise.get() |> map { $0.isEffectivelyMuted } }

    private var settingsDisposable: Disposable?
        
    private var audioLevelsDisposable = MetaDisposable()
    
    private let speakingParticipantsContext = SpeakingParticipantsContext()
    private var speakingParticipantsReportTimestamp: [EnginePeer.Id: Double] = [:]
    public var audioLevels: Signal<[(EnginePeer.Id, UInt32, Float, Bool)], NoError> { self.speakingParticipantsContext.getAudioLevels() }
    
    private var participantsContextStateDisposable = MetaDisposable()
    private var temporaryParticipantsContext: GroupCallParticipantsContext?
    private var participantsContext: GroupCallParticipantsContext?
    
    private let myAudioLevelPipe = ValuePipe<Float>()
    public var myAudioLevel: Signal<Float, NoError> { self.myAudioLevelPipe.signal() }
        
    private let typingDisposable = MetaDisposable()
    
    private let _canBeRemoved = Promise<Bool>(false)
    public var canBeRemoved: Signal<Bool, NoError> { self._canBeRemoved.get() }
    private var markedAsCanBeRemoved = false
    
    private var leaving = false
    
    private var stateValue: PresentationGroupCallState { didSet { self.statePromise.set(self.stateValue) } }
    private let statePromise: ValuePromise<PresentationGroupCallState>
    public var state: Signal<PresentationGroupCallState, NoError> { self.statePromise.get() }
    
    private var stateVersionValue: Int = 0 { didSet { self.stateVersionPromise.set(self.stateVersionValue) } }
    private let stateVersionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    public var stateVersion: Signal<Int, NoError> { self.stateVersionPromise.get() }

    private var membersValue: PresentationGroupCallMembers? { didSet { self.membersPromise.set(self.membersValue) } }
    private let membersPromise = ValuePromise<PresentationGroupCallMembers?>(nil, ignoreRepeated: true)
    public var members: Signal<PresentationGroupCallMembers?, NoError> { self.membersPromise.get() }
    
    private var invitedPeersValue: [PresentationGroupCallInvitedPeer] = [] { didSet { self.inivitedPeersPromise.set(self.invitedPeersValue) } }
    private let inivitedPeersPromise = ValuePromise<[PresentationGroupCallInvitedPeer]>([], ignoreRepeated: true)
    public var invitedPeers: Signal<[PresentationGroupCallInvitedPeer], NoError> { self.inivitedPeersPromise.get() }
    
    private let invitationErrorsPipe = ValuePipe<InviteConferenceCallParticipantError>()
    public var invitationErrors: Signal<InviteConferenceCallParticipantError, NoError> { self.invitationErrorsPipe.signal() }

    private let joinDisposable = MetaDisposable()
    private let screencastJoinDisposable = MetaDisposable()
    private let screencastRequestDisposable = MetaDisposable()
    private let requestDisposable = MetaDisposable()
    private var groupCallParticipantUpdatesDisposable: Disposable?
    
    private let networkStateDisposable = MetaDisposable()
    private let leaveDisposable = MetaDisposable()

    private var isReconnectingAsSpeaker = false { didSet { self.isReconnectingAsSpeakerPromise.set(self.isReconnectingAsSpeaker) } }
    private let isReconnectingAsSpeakerPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    
    private var checkCallDisposable: Disposable?
    private var isCurrentlyConnecting: Bool?

    private var myAudioLevelTimer: SwiftSignalKit.Timer?
    
    private var videoCapturer: CallCamera?
    
    private var initialOutput: GroupCallInitialOutput
    private var didApplyInitialOutput = false
    
    private var screenCapturer: CallCamera?
    
    private var isScheduledStarted = false

    private var peerUpdatesSubscription: Disposable?
    
    private let keyPair: TelegramKeyPair?
    public let isConference: Bool
    
    private let conferenceSourceId: CallSessionInternalId?
    public var conferenceSource: CallSessionInternalId? { self.conferenceSourceId }
    
    private var conferenceInvitationContexts: [EnginePeer.Id: PendingConferenceInvitationContext] = [:]

    private let e2eContext: ConferenceCallE2EContext?
    private let conference: CallConference?

    private var messagesContext: GroupCallMessagesContext? {
        didSet {
            if let messagesContext = self.messagesContext {
                self.messagesStatePromise.set(messagesContext.state)
            }
        }
    }
    private let messagesStatePromise = Promise<GroupCallMessagesContext.State>(GroupCallMessagesContext.State(messages: [], pinnedMessages: [], topStars: [], totalStars: 0, pendingMyStars: 0))
    public var messagesState: Signal<GroupCallMessagesContext.State, NoError> { self.messagesStatePromise.get() }

    package init(
        platform: GroupCallPlatform,
        initialCall: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)?,
        internalId: CallSessionInternalId,
        peerId: EnginePeer.Id?,
        isChannel: Bool,
        invite: String?,
        joinAsPeerId: EnginePeer.Id?,
        initialInfo: GroupCallInfo?,
        isStream: Bool,
        streamPeerId: EnginePeer.Id?,
        keyPair: TelegramKeyPair?,
        conferenceSourceId: CallSessionInternalId?,
        isConference: Bool,
        initialOutput: GroupCallInitialOutput,
        isLiveStream: Bool
    ) {
        self.platform = platform
        let engine = platform.engine, account = engine.account, configuration = platform.configuration()

        self.initialOutput = initialOutput
        self.initialCall = initialCall
        self.internalId = internalId
        self.streamPeerId = streamPeerId
        self.peerId = peerId
        self.invite = invite
        self.conferenceSourceId = conferenceSourceId
        self.isStream = isStream
        self.isLiveStream = isLiveStream
        self.joinAsPeerId = joinAsPeerId ?? account.peerId
        self.joinAsPeerIdSignal.set(self.joinAsPeerId)
        self.isConference = isConference
        self.keyPair = keyPair
        
        if let keyPair, let initialCall {
            let conference = CallConference(key: keyPair.id, user: account.peerId.id._internalGetInt64Value())
            self.conference = conference
            self.e2eContext = ConferenceCallE2EContext(
                engine: engine,
                callId: initialCall.description.id,
                accessHash: initialCall.description.accessHash,
                userId: account.peerId.id._internalGetInt64Value(),
                reference: initialCall.reference,
                keyPair: keyPair,
                initializeState: { _, _, block in conference.apply(block) ? conference : nil }
            )
        } else {
            self.e2eContext = nil
            self.conference = nil
        }

        self.stateValue = PresentationGroupCallState.initialValue(myPeerId: self.joinAsPeerId, title: initialCall?.description.title, scheduledTimestamp: initialCall?.description.scheduleTimestamp, subscribedToScheduled: initialCall?.description.subscribedToScheduled ?? false, isStream: self.isStream, isChannel: isChannel, isConference: isConference, isMuted: self.initialOutput.isMuted, messagesEnabled: isChannel ? nil : .init(isEnabled: true, canChange: false, sendPaidMessagesStars: nil))
        self.statePromise = ValuePromise(self.stateValue, ignoreRepeated: true)
        
        self.temporaryJoinTimestamp = Int32(Date().timeIntervalSince1970)
        
        self.hasVideo = false

        if let initialCall {
            let messageLifetime = configuration.getGeneralValue("group_call_message_ttl", orElse: 10)
            let messagesContext = engine.messages.groupCallMessages(
                appConfig: configuration, callId: initialCall.description.id,
                reference: .id(id: initialCall.description.id, accessHash: initialCall.description.accessHash),
                e2eContext: self.e2eContext, messageLifetime: messageLifetime,
                isLiveStream: isLiveStream
            )
            self.messagesContext = messagesContext
            self.messagesStatePromise.set(messagesContext.state)
        }

        var devicesConnected = false
        var pendingInputDeviceId: String?
        var pendingOutputDeviceId: String?
        let applyPendingDevices: () -> Void = { [weak self] in
            guard let `self` = self, devicesConnected else { return }
            if let id = pendingInputDeviceId {
                pendingInputDeviceId = nil
                self.genericCallContext?.setAudioInput(id)
            }
            if let id = pendingOutputDeviceId {
                pendingOutputDeviceId = nil
                self.genericCallContext?.setAudioOutput(id)
            }
        }
        let devicesUpdates = DisposableSet()
        devicesUpdates.add((platform.deviceChanges |> deliverOnMainQueue).start(next: { devices in
            if let id = devices.input {
                pendingInputDeviceId = id
            }
            if let id = devices.output {
                pendingOutputDeviceId = id
            }
            applyPendingDevices()
        }))
        devicesUpdates.add((state |> map { $0.networkState == .connected } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { connected in
            devicesConnected = connected
            applyPendingDevices()
        }))
        devicesDisposable.set(devicesUpdates)
        
        if let peerId {
            let peerSignal = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> map { $0?._asPeer() }
            |> deliverOnMainQueue
            
            self.loadPeerDisposable.set(peerSignal.start(next: { [weak self] peer in
                self?.peer = peer
            }))
        }
        
        self.groupCallParticipantUpdatesDisposable = (account.stateManager.groupCallParticipantUpdates
        |> deliverOnMainQueue).start(next: { [weak self] updates in
            guard let self else { return }
            if case let .established(callInfo, _, _, _) = self.internalState {
                var removedSsrc: [UInt32] = []
                for (callId, update) in updates {
                    if callId == callInfo.id {
                        switch update {
                        case let .state(update):
                            for participantUpdate in update.participantUpdates {
                                if case .left = participantUpdate.participationStatusChange {
                                    if let ssrc = participantUpdate.ssrc {
                                        removedSsrc.append(ssrc)
                                    }
                                    
                                    if participantUpdate.peerId == self.joinAsPeerId {
                                        if case let .established(_, _, ssrc, _) = self.internalState, ssrc == participantUpdate.ssrc {
                                            self.markAsCanBeRemoved()
                                        }
                                    } else {
                                        self.e2eContext?.synchronizeRemovedParticipants()
                                    }
                                } else if participantUpdate.peerId == self.joinAsPeerId {
                                    if case let .established(_, connectionMode, ssrc, _) = self.internalState {
                                        if ssrc != participantUpdate.ssrc {
                                            self.markAsCanBeRemoved()
                                        } else if case .broadcast = connectionMode {
                                            if participantUpdate.muteState?.canUnmute ?? true, !self.isLiveStream {
                                                self.requestCall(movingFromBroadcastToRtc: true)
                                            }
                                        }
                                    }
                                }
                            }
                        case let .call(isTerminated, _, _, _, _, _, _, _, _):
                            if isTerminated {
                                self.markAsCanBeRemoved()
                            }
                        case let .conferenceChainBlocks(subChainId, blocks, nextOffset):
                            self.e2eContext?.addChainBlocksUpdate(subChainId: subChainId, blocks: blocks, nextOffset: nextOffset)
                        }
                    }
                }
                if !removedSsrc.isEmpty {
                    self.genericCallContext?.remove(removedSsrc)
                }
            }
        })

        if let peerId {
            self.displayAsPeersValue.set(engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId) |> map(Optional.init))
            
            if isLiveStream {
                let signal = engine.peers.liveStorySendAsAvailablePeers(peerId: peerId) |> deliverOnMainQueue
                self.sendAsDisposable.set(signal.startStrict(next: { [weak self] value in
                    self?.stateValue.sendAs = value
                }))
            }
        }

        self.summaryStatePromise.set(combineLatest(queue: .mainQueue(),
            self.summaryInfoState.get(),
            self.summaryParticipantsState.get(),
            self.statePromise.get()
        )
        |> map { infoState, participantsState, callState -> PresentationGroupCallSummaryState? in
            guard let participantsState = participantsState else { return nil }
            return PresentationGroupCallSummaryState(
                info: infoState,
                participantCount: participantsState.participantCount,
                callState: callState,
                topParticipants: participantsState.topParticipants,
                activeSpeakers: participantsState.activeSpeakers
            )
        })
        
        if let initialCall = initialCall, let peerId {
            let temporaryParticipantsContext = AccountGroupCallContextCacheImpl.shared.impl.syncWith({ impl in
                impl.get(account: account, engine: engine, peerId: peerId, call: initialCall.description, isMuted: initialOutput.isMuted, e2eContext: self.e2eContext)
            })
            self.switchToTemporaryParticipantsContext(sourceContext: temporaryParticipantsContext.context.participantsContext, oldMyPeerId: self.joinAsPeerId)
        } else {
            self.switchToTemporaryParticipantsContext(sourceContext: nil, oldMyPeerId: self.joinAsPeerId)
        }
        
        if let peerId {
            let _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let peer = peer?._asPeer() else { return }
                var canManageCall = false
                if let peer = peer as? TelegramGroup {
                    if case .creator = peer.role {
                        canManageCall = true
                    } else if case let .admin(rights, _) = peer.role, rights.rights.contains(.canManageCalls) {
                        canManageCall = true
                    }
                } else if let peer = peer as? TelegramChannel {
                    if peer.flags.contains(.isCreator) {
                        canManageCall = true
                    } else if (peer.adminRights?.rights.contains(.canManageCalls) == true) {
                        canManageCall = true
                    }
                    self.peerUpdatesSubscription = account.viewTracker.polledChannel(peerId: peer.id).start()
                }
                var updatedValue = self.stateValue
                updatedValue.canManageCall = canManageCall
                self.stateValue = updatedValue
            })
        }

        self.requestCall(movingFromBroadcastToRtc: false)
        if let initialInfo = initialInfo {
            summaryInfoState.set(.single(initialInfo))
        }
    }
    
    deinit {
        self.joinDisposable.dispose()
        self.requestDisposable.dispose()
        self.groupCallParticipantUpdatesDisposable?.dispose()
        self.leaveDisposable.dispose()
        self.networkStateDisposable.dispose()
        self.checkCallDisposable?.dispose()
        self.audioLevelsDisposable.dispose()
        self.participantsContextStateDisposable.dispose()
        self.screencastJoinDisposable.dispose()
        self.screencastRequestDisposable.dispose()
        self.myAudioLevelTimer?.invalidate()
        self.typingDisposable.dispose()
        self.updateTitleDisposable.dispose()
        self.sendAsDisposable.dispose()
        self.peerUpdatesSubscription?.dispose()
        self.devicesDisposable.dispose()
        self.loadPeerDisposable.dispose()
        self.startDisposable.dispose()
        self.updateGroupCallJoinAsDisposable.dispose()
        self.settingsDisposable?.dispose()
        self.dredWeightsDisposable?.dispose()
    }
    
    private func resolvedDredSettings() -> GroupCallDredSettings {
        let data = self.platform.configuration().data
        return GroupCallDredSettings.resolve(
            lossValue: data?[GroupCallDredSettings.lossAppConfigurationKey],
            receiveKillswitchValue: data?[GroupCallDredSettings.receiveKillswitchAppConfigurationKey]
        )
    }

    private func startSettlingDredWeights() {
        let loader = OpusDredWeightsLoader.shared
        let timeout = OpusDredWeightsLoader.groupCallStartTimeout
        let fetch = OpusDredWeightsLoader.voipModelsFetch(engine: self.engine)
        let settled: (Data?) -> Void = { [weak self] weights in
            guard let self else { return }
            self.dredWeights = weights
            if self.dredJoinGate.settle() {
                self.updateSessionState(internalState: self.internalState)
            }
        }
        let weights = GroupCallDredWeightsSettling.weights(loader: loader, deadline: OpusDredWeightsLoader.deadline(after: timeout), fetch: fetch, event: { event in
            switch event {
            case .readFromDisk:
                Logger.shared.log("GroupCall", "Opus DRED weights: read from disk, the call starts with them")
            case .downloading:
                Logger.shared.log("GroupCall", "Opus DRED weights: not cached, downloading; the join waits at most \(timeout) s")
            case .downloadedInTime:
                Logger.shared.log("GroupCall", "Opus DRED weights: downloaded in time, the call starts with them")
            case .startsWithout:
                Logger.shared.log("GroupCall", "Opus DRED weights: not here (failed, refused or over \(timeout) s), the call starts without DRED")
            }
        })
        self.dredWeightsDisposable = (weights
        |> runOn(Queue.concurrentDefaultQueue())
        |> deliverOnMainQueue).start(next: { weights in
            settled(weights)
        })
    }

    private func cancelDredJoin() {
        self.dredJoinGate.cancel()
        self.dredWeightsDisposable?.dispose()
        self.dredWeightsDisposable = nil
    }

    private func mediaConfiguration(video: GroupCallInstance.Video) -> GroupCallInstance.Configuration {
        var configuration = GroupCallInstance.Configuration()
        configuration.video = video
        configuration.logPath = "/dev/null"
        configuration.conference = self.conference
        configuration.isEncrypted = self.e2eContext != nil || self.isConference
        return configuration
    }

    private func channelCallAdminIdsSignal(peerId: EnginePeer.Id) -> Signal<Set<EnginePeer.Id>, NoError> {
        self.platform.channelAdmins(peerId) |> distinctUntilChanged |> runOn(.mainQueue())
    }

    private func callAdminIdsSignal(rawPeerId: EnginePeer.Id?, permissionPeerId: EnginePeer.Id?) -> Signal<Set<EnginePeer.Id>, NoError> {
        let (account, engine) = (self.account, self.engine)
        let rawAdminIds: Signal<Set<EnginePeer.Id>, NoError>
        if let rawPeerId {
            if rawPeerId.namespace == Namespaces.Peer.CloudChannel {
                rawAdminIds = self.channelCallAdminIdsSignal(peerId: rawPeerId)
            } else {
                rawAdminIds = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: rawPeerId))
                |> map { Set(groupAdminIds($0)) }
                |> distinctUntilChanged
            }
        } else {
            rawAdminIds = .single(Set())
        }
        guard let permissionPeerId else {
            return rawAdminIds
        }
        return combineLatest(queue: .mainQueue(),
            rawAdminIds,
            engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: permissionPeerId))
        )
        |> map { rawAdminIds, peer -> Set<EnginePeer.Id> in
            var rawAdminIds = rawAdminIds
            if case let .channel(peer) = peer {
                if peer.hasPermission(.manageCalls) {
                    rawAdminIds.insert(account.peerId)
                } else {
                    rawAdminIds.remove(account.peerId)
                }
            }
            return rawAdminIds
        }
        |> distinctUntilChanged
    }

    private func joinPeerAdminIdsSignal() -> Signal<[EnginePeer.Id], NoError> {
        guard let peerId = self.peerId else {
            return .single([])
        }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            return self.channelCallAdminIdsSignal(peerId: peerId) |> map(Array.init)
        }
        return self.engine.data.get(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: peerId)) |> map { groupAdminIds($0) }
    }

    private typealias MyPeer = (EngineRawPeer, EnginePeerCachedInfoItem<String?>)
    private func myPeerSignal(myPeerId: EnginePeer.Id) -> Signal<MyPeer?, NoError> {
        let engine = self.engine
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: myPeerId), TelegramEngine.EngineData.Item.Peer.AboutText(id: myPeerId))
        |> map { peer, about -> MyPeer? in
            peer.map { ($0._asPeer(), about) }
        }
        |> beforeNext { view in
            if let view, case .unknown = view.1 {
                let _ = engine.peers.fetchAndUpdateCachedPeerData(peerId: myPeerId).start()
            }
        }
    }

    private func streamChatPeerSignal(peerId: EnginePeer.Id?, isStream: Bool) -> Signal<EngineRawPeer?, NoError> {
        guard let peerId else {
            return .single(nil)
        }
        return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { isStream ? $0?._asPeer() : nil }
    }

    private func makeTemporaryLocalParticipant(
        myPeerId: EnginePeer.Id,
        peer: EngineRawPeer,
        about aboutInfo: EnginePeerCachedInfoItem<String?>,
        defaultMuteState: GroupCallParticipantsContext.Participant.MuteState? = .init(canUnmute: true, mutedByYou: false)
    ) -> GroupCallParticipantsContext.Participant {
        let about: String? = if case let .known(about) = aboutInfo, !(peer is TelegramGroup) { about } else { nil }
        return GroupCallParticipantsContext.Participant(
            id: .peer(myPeerId),
            peer: .init(peer),
            ssrc: nil,
            videoDescription: nil,
            presentationDescription: nil,
            joinTimestamp: self.temporaryJoinTimestamp,
            raiseHandRating: self.temporaryRaiseHandRating,
            hasRaiseHand: self.temporaryHasRaiseHand,
            activityTimestamp: self.temporaryActivityTimestamp,
            activityRank: self.temporaryActivityRank,
            muteState: self.temporaryMuteState ?? defaultMuteState,
            volume: nil,
            about: about,
            joinedVideo: self.temporaryVideoJoined,
            paidStarsTotal: nil
        )
    }

    private func makeGenerateE2EData() -> ((Data?) -> JoinGroupCallE2E?)? {
        guard let keyPair = self.keyPair else { return nil }
        let conference = CallConference(key: keyPair.id, user: self.joinAsPeerId.id._internalGetInt64Value())
        return { previous in conference.joinBlock(after: previous).map { JoinGroupCallE2E(publicKey: keyPair.publicKey, block: $0) } }
    }

    private func switchToTemporaryParticipantsContext(sourceContext: GroupCallParticipantsContext?, oldMyPeerId: EnginePeer.Id) {
        let myPeerId = self.joinAsPeerId
        let (account, engine) = (self.account, self.engine)
        let myPeer = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: myPeerId), TelegramEngine.EngineData.Item.Peer.AboutText(id: myPeerId)) |> map { peer, about -> MyPeer? in
            peer.map { ($0._asPeer(), about) }
        }
        let adminIds = self.callAdminIdsSignal(rawPeerId: self.peerId, permissionPeerId: self.peerId ?? self.streamPeerId)

        typealias Snapshot = (peer: MyPeer?, state: GroupCallParticipantsContext.State?, speakers: Set<EnginePeer.Id>, admins: Set<EnginePeer.Id>)
        let snapshot: Signal<Snapshot, NoError>
        if let sourceContext, let initialState = sourceContext.immediateState {
            let temporary = engine.calls.groupCall(peerId: self.peerId, myPeerId: myPeerId, id: sourceContext.id, reference: sourceContext.reference, state: initialState, previousServiceState: sourceContext.serviceState, e2eContext: self.e2eContext)
            self.temporaryParticipantsContext = temporary
            snapshot = combineLatest(queue: .mainQueue(), myPeer, temporary.state, temporary.activeSpeakers, adminIds)
            |> map { ($0, $1, $2, $3) }
        } else {
            self.temporaryParticipantsContext = nil
            snapshot = myPeer |> deliverOnMainQueue |> map { ($0, nil, [], []) }
        }

        self.participantsContextStateDisposable.set((snapshot |> take(1)).start(next: { [weak self] snapshot in
            guard let self else { return }
            var updatedInvitedPeers = snapshot.state == nil ? [] : self.invitedPeersValue
            let invitedCount = updatedInvitedPeers.count
            var participants = snapshot.state?.participants ?? []
            if oldMyPeerId != myPeerId, let index = participants.firstIndex(where: { $0.id == .peer(oldMyPeerId) }) {
                participants.remove(at: index)
            }
            if !participants.contains(where: { $0.id == .peer(myPeerId) }), let (peer, about) = snapshot.peer {
                let defaultMute: GroupCallParticipantsContext.Participant.MuteState? = self.initialOutput.isMuted ? .init(canUnmute: true, mutedByYou: false) : nil
                participants.append(self.makeTemporaryLocalParticipant(myPeerId: myPeerId, peer: peer, about: about, defaultMuteState: defaultMute))
                if let state = snapshot.state {
                    participants.sort { GroupCallParticipantsContext.Participant.compare(lhs: $0, rhs: $1, sortAscending: state.sortAscending) }
                }
            }

            guard let state = snapshot.state else {
                self.membersValue = .init(participants: participants, speakingParticipants: [], totalCount: 0, loadMoreToken: nil)
                var stateValue = self.stateValue
                stateValue.myPeerId = self.joinAsPeerId
                self.stateValue = stateValue
                return
            }

            for participant in participants {
                if let index = updatedInvitedPeers.firstIndex(where: { .peer($0.id) == participant.id }) {
                    updatedInvitedPeers.remove(at: index)
                }
            }
            self.membersValue = .init(participants: participants, speakingParticipants: [], totalCount: state.totalCount, loadMoreToken: state.nextParticipantsFetchOffset)
            var stateValue = self.stateValue
            stateValue.myPeerId = self.joinAsPeerId
            stateValue.adminIds = snapshot.admins
            let canManageCall = state.isCreator || snapshot.admins.contains(self.account.peerId)
            stateValue.canManageCall = canManageCall
            stateValue.defaultParticipantMuteState = state.defaultParticipantsAreMuted.isMuted ? .muted : .unmuted
            stateValue.sendPaidMessageStars = state.messagesAreEnabled.sendPaidMessagesStars
            stateValue.recordingStartTimestamp = state.recordingStartTimestamp
            stateValue.title = state.title
            stateValue.muteState = .init(canUnmute: canManageCall || !state.defaultParticipantsAreMuted.isMuted, mutedByYou: false)
            stateValue.scheduleTimestamp = state.scheduleTimestamp
            self.stateValue = stateValue
            self.summaryParticipantsState.set(.single(.init(participantCount: state.totalCount, topParticipants: Array(participants.prefix(3)), activeSpeakers: snapshot.speakers)))
            if updatedInvitedPeers.count != invitedCount {
                self.invitedPeersValue = updatedInvitedPeers
            }
        }))
    }

    private func updateSessionState(internalState: InternalState) {
        guard !self.leaving && !self.markedAsCanBeRemoved else { return }
        let previousInternalState = self.internalState
        self.internalState = internalState
        self.internalStatePromise.set(.single(internalState))

        let transition = GroupCallSessionTransition(previous: previousInternalState.phase, next: internalState.phase)
        if transition.resetsConnectingState {
            self.isCurrentlyConnecting = nil
        }

        if case let .active(callInfo) = internalState {
            let request = GroupCallDredJoinGate.Request(
                wantsJoin: transition.wantsJoin,
                usesStreamPlayer: self.platform.makePlayer != nil && GroupCallDredJoinGate.usesStreamPlayer(callIsStream: callInfo.isStream, isConference: self.isConference),
                hasEngine: self.genericCallContext != nil,
                waitsForWeights: self.resolvedDredSettings().needsWeights && OpusDredWeightsLoader.shared.inMemoryWeights() == nil
            )
            switch self.dredJoinGate.decide(request) {
            case .none:
                break
            case .join:
                self.startJoiningCall(callInfo: callInfo)
            case let .hold(startSettling):
                if startSettling {
                    self.startSettlingDredWeights()
                }
            }
        }

        switch transition.postTransition {
        case .established:
            if case let .established(callInfo, _, _, initialState) = internalState {
                self.subscribeEstablishedSession(callInfo: callInfo, initialState: initialState)
            }
        case .scheduledActive:
            if case let .active(callInfo) = internalState {
                self.subscribeScheduledSession(callInfo: callInfo)
            }
        case .none:
            break
        }
    }

    private typealias JoinedMedia = (joinPayload: Signal<(String, UInt32), NoError>, networkState: Signal<GroupCallMedia.NetworkState, NoError>, voices: Signal<[GroupCallInstance.Voice], NoError>)

    private func makeMediaImpl(callInfo: GroupCallInfo) -> JoinedMedia {
        if let makePlayer = self.platform.makePlayer, GroupCallDredJoinGate.usesStreamPlayer(callIsStream: callInfo.isStream, isConference: self.isConference) {
            let player = self.streamPlayer ?? makePlayer({ [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, case .established = self.internalState else { return }
                    self.requestCall(movingFromBroadcastToRtc: false)
                }
            })
            if self.streamPlayer == nil {
                self.streamPlayer = player
                self.stateVersionValue += 1
            }
            return (.single(player.makeJoinPayload()), player.networkState, .single([]))
        }
        if let context = self.genericCallContext {
            return (context.joinPayload, context.networkState, context.voices.signal())
        }
        let appConfiguration = self.platform.configuration()
        let prioritizeVP8 = appConfiguration.getBoolValue("macos_calls_prioritize_vp8", orElse: false)
        let dredSettings = self.resolvedDredSettings()
        let dredWeights = dredSettings.needsWeights ? (self.dredWeights ?? OpusDredWeightsLoader.shared.cachedWeights()) : nil
        Logger.shared.log("GroupCall", "Opus DRED: send \(dredSettings.fixedPacketLossPercent > 0 ? "\(dredSettings.fixedPacketLossPercent)%" : "off"), receive \(dredSettings.receiveEnabled ? "on" : "off") (server group_call_dred_loss: \(appConfiguration.data?[GroupCallDredSettings.lossAppConfigurationKey].flatMap { "\($0)" } ?? "absent"), weights: \(dredWeights.flatMap { "\($0.count) bytes" } ?? "none"))")
        let engineSelection = GroupCallEngineSelection.resolve(
            appConfigCustomEngine: GroupCallEngineSelection.appConfigSwitchIsOn(appConfiguration.data?[GroupCallEngineSelection.customEngineAppConfigurationKey]),
            isStream: self.isStream
        )
        self.engineSelection = engineSelection
        Logger.shared.log("GroupCall", engineSelection.usesReferenceEngine ? "engine: reference" : "engine: custom\(self.isStream ? ", stream" : "")")
        var configuration = self.mediaConfiguration(video: .camera)
        let devices = self.platform.devices()
        configuration.audio = .system(input: devices.input ?? "", output: devices.output ?? "")
        configuration.isListener = self.isStream || self.isLiveStream
        configuration.isConference = self.isConference
        configuration.usesReferenceEngine = engineSelection.usesReferenceEngine
        configuration.prefersVP8 = prioritizeVP8
        configuration.dredLossPercent = dredSettings.fixedPacketLossPercent
        configuration.receivesDred = dredSettings.receiveEnabled
        configuration.opusWeights = dredWeights
        let genericCallContext = GroupCallMedia(configuration, camera: self.videoCapturer, identify: { [weak self] ssrcs, completion in
            Queue.mainQueue().async {
                self?.identify(ssrcs: Set(ssrcs), completion: completion)
            }
        }, rejoin: { [weak self] in
            Queue.mainQueue().async {
                guard let self, case .established = self.internalState else { return }
                self.requestCall(movingFromBroadcastToRtc: false)
            }
        })
        self.genericCallContext = genericCallContext
        genericCallContext.tapAudio(self.incomingAudioHandler)
        genericCallContext.setRequestedVideo(self.suspendVideoChannelRequests ? [] : self.requestedVideoChannels)
        self.settingsDisposable = (self.platform.isNoiseSuppressed |> deliverOnMainQueue).start(next: { [weak self] in
            self?.genericCallContext?.setNoiseSuppressed($0)
        })
        self.stateVersionValue += 1
        return (genericCallContext.joinPayload, genericCallContext.networkState, genericCallContext.voices.signal())
    }

    private func startJoiningCall(callInfo: GroupCallInfo) {
        let media = self.makeMediaImpl(callInfo: callInfo)

        self.joinDisposable.set((media.joinPayload
        |> distinctUntilChanged(isEqual: { $0.0 == $1.0 && $0.1 == $1.1 })
        |> deliverOnMainQueue).start(next: { [weak self] joinPayload, ssrc in
            guard let self else { return }
            let reference = self.initialCall?.reference ?? .id(id: callInfo.id, accessHash: callInfo.accessHash)
            self.currentLocalSsrc = ssrc
            self.requestDisposable.set((self.engine.calls.joinGroupCall(
                peerId: self.peerId,
                joinAs: self.joinAsPeerId,
                callId: callInfo.id,
                reference: reference,
                isStream: self.isStream,
                streamPeerId: self.streamPeerId,
                preferMuted: true,
                joinPayload: joinPayload,
                peerAdminIds: self.joinPeerAdminIdsSignal(),
                inviteHash: self.invite,
                generateE2E: self.makeGenerateE2EData()
            ) |> deliverOnMainQueue).start(next: { [weak self] joinCallResult in
                self?.handleJoinResult(joinCallResult, callInfo: callInfo, ssrc: ssrc)
            }, error: { [weak self] error in
                guard let self else { return }
                if let code = groupCallJoinErrorCode(error) {
                    self.platform.joinFailed(code)
                }
                self.markAsCanBeRemoved()
            }))
        }))

        self.networkStateDisposable.set((media.networkState |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let transition = GroupCallNetworkTransition(isConnected: state.isConnected, isCurrentlyConnecting: self.isCurrentlyConnecting)
            if self.stateValue.networkState != transition.mappedState {
                self.stateValue.networkState = transition.mappedState
            }
            self.isCurrentlyConnecting = transition.nextIsCurrentlyConnecting
            switch transition.checkCallAction {
            case .start:
                self.startCheckingCallIfNeeded()
            case .stop:
                self.checkCallDisposable?.dispose()
                self.checkCallDisposable = nil
            case .none:
                break
            }
            self.isReconnectingAsSpeaker = state.isTransitioningFromBroadcastToRtc
        }))

        self.audioLevelsDisposable.set((media.voices |> deliverOnMainQueue).start(next: { [weak self] levels in
            guard let self else { return }
            let mapped = mapGroupCallAudioLevels(
                levels: levels,
                joinAsPeerId: self.joinAsPeerId,
                ssrcMapping: self.ssrcMapping,
                isMuted: self.stateValue.muteState != nil,
                isStream: self.isStream
            )
            self.speakingParticipantsContext.update(levels: mapped.mappedLevels)
            self.myAudioLevelPipe.putNext(mapped.reportedMyLevel)
            self.processMyAudioLevel(level: mapped.reportedMyLevel, hasVoice: mapped.reportedMyHasVoice)
            if !mapped.ssrcsToEnsure.isEmpty {
                self.participantsContext?.ensureHaveParticipants(ssrcs: mapped.ssrcsToEnsure)
            }
        }))
    }

    private func handleJoinResult(_ joinCallResult: JoinGroupCallResult, callInfo: GroupCallInfo, ssrc: UInt32) {
        let clientParams = joinCallResult.jsonParams
        self.ssrcMapping.removeAll()
        for participant in joinCallResult.state.participants {
            self.ssrcMapping.record(participant)
        }
        switch GroupCallJoinConnectionAction.resolve(connectionMode: joinCallResult.connectionMode, hasStreamPlayer: self.streamPlayer != nil) {
        case .rtc:
            self.currentConnectionMode = .rtc
            self.genericCallContext?.setMode(.rtc)
            self.genericCallContext?.join(response: clientParams)
        case let .streamPlayerBroadcast(isExternalStream):
            self.currentConnectionMode = .broadcast
            self.streamPlayer?.joined(.init(callId: callInfo.id, accessHash: callInfo.accessHash, isExternal: isExternalStream), engine: self.engine)
        case let .callContextBroadcast(isExternalStream):
            self.currentConnectionMode = .broadcast
            self.genericCallContext?.setStream(.init(callId: callInfo.id, accessHash: callInfo.accessHash, isExternal: isExternalStream), engine: self.engine)
            self.genericCallContext?.setMode(.broadcast)
        case .remove:
            self.markAsCanBeRemoved()
            return
        }
        self.updateSessionState(internalState: .established(info: joinCallResult.callInfo, connectionMode: joinCallResult.connectionMode, localSsrc: ssrc, initialState: joinCallResult.state))
        self.e2eContext?.begin(initialState: joinCallResult.e2eState)
    }

    private func subscribeEstablishedSession(callInfo: GroupCallInfo, initialState: GroupCallParticipantsContext.State) {
        self.summaryInfoState.set(.single(callInfo))
        var stateValue = self.stateValue
        stateValue.applyGroupCallState(initialState, adminIds: nil, accountPeerId: self.account.peerId)
        self.stateValue = stateValue

        let effectivePeerId = self.peerId ?? self.streamPeerId
        let adminIds = self.callAdminIdsSignal(rawPeerId: effectivePeerId, permissionPeerId: effectivePeerId)
        let myPeerId = self.joinAsPeerId
        var initialState = initialState
        var serviceState: GroupCallParticipantsContext.ServiceState?
        if let participantsContext = self.participantsContext, let immediateState = participantsContext.immediateState {
            initialState.mergeActivity(from: immediateState, myPeerId: myPeerId, previousMyPeerId: self.ignorePreviousJoinAsPeerId?.0, mergeActivityTimestamps: true)
            serviceState = participantsContext.serviceState
        }

        let participantsContext = self.engine.calls.groupCall(
            peerId: self.peerId,
            myPeerId: myPeerId,
            id: callInfo.id,
            reference: self.initialCall?.reference ?? .id(id: callInfo.id, accessHash: callInfo.accessHash),
            state: initialState,
            previousServiceState: serviceState,
            e2eContext: self.e2eContext
        )
        self.temporaryParticipantsContext = nil
        self.participantsContext = participantsContext

        if !self.didApplyInitialOutput {
            self.didApplyInitialOutput = true
            if !self.initialOutput.isMuted {
                self.setIsMuted(action: .unmuted)
            }
            if let video = self.initialOutput.video {
                self.requestVideo(deviceId: video)
            }
            if let video = self.initialOutput.screencast {
                self.requestScreencast(deviceId: video)
            }
            self.initialOutput.video = nil
            self.initialOutput.screencast = nil
        } else if self.hasVideo {
            participantsContext.updateVideoState(peerId: myPeerId, isVideoMuted: false, isVideoPaused: false, isPresentationPaused: nil)
        }

        self.participantsContextStateDisposable.set(combineLatest(queue: .mainQueue(),
            participantsContext.state,
            participantsContext.activeSpeakers,
            self.speakingParticipantsContext.get(),
            adminIds,
            self.myPeerSignal(myPeerId: myPeerId),
            self.streamChatPeerSignal(peerId: effectivePeerId, isStream: callInfo.isStream),
            self.isReconnectingAsSpeakerPromise.get()
        ).start(next: { [weak self] state, activeSpeakers, speakingParticipants, adminIds, myPeerAndCachedData, chatPeer, isReconnectingAsSpeaker in
            guard let self else { return }
            self.participantsContext?.updateAdminIds(adminIds)
            let reportSpeakingParticipants = collectSpeakingParticipantsToReport(
                speakingParticipants: speakingParticipants,
                previousTimestamps: &self.speakingParticipantsReportTimestamp,
                now: ProcessInfo.processInfo.systemUptime
            )
            if !reportSpeakingParticipants.isEmpty {
                Queue.mainQueue().justDispatch { [weak self] in
                    self?.participantsContext?.reportSpeakingParticipants(ids: reportSpeakingParticipants)
                }
            }

            var participants = state.participants
            if let (ignorePeerId, ignoreSsrc) = self.ignorePreviousJoinAsPeerId,
               let index = participants.firstIndex(where: { $0.id == .peer(ignorePeerId) && $0.ssrc == ignoreSsrc }) {
                participants.remove(at: index)
            }
            if !participants.contains(where: { $0.id == .peer(myPeerId) }) && !self.leaving,
               let (myPeer, about) = myPeerAndCachedData {
                participants.append(self.makeTemporaryLocalParticipant(myPeerId: myPeerId, peer: myPeer, about: about))
                participants.sort(by: { GroupCallParticipantsContext.Participant.compare(lhs: $0, rhs: $1, sortAscending: state.sortAscending) })
            }
            if let chatPeer {
                participants.appendStream(of: chatPeer, joinTimestamp: self.temporaryJoinTimestamp, sortAscending: state.sortAscending)
            }

            var topParticipants: [GroupCallParticipantsContext.Participant] = []
            var memberParticipants: [GroupCallParticipantsContext.Participant] = []
            var updatedInvitedPeers = self.invitedPeersValue
            var didUpdateInvitedPeers = false
            var otherParticipantsWithVideo = 0

            for var participant in participants {
                if topParticipants.count < 3 {
                    topParticipants.append(participant)
                }
                self.ssrcMapping.record(participant)
                if participant.id == .peer(self.joinAsPeerId) {
                    let filteredMuteState = filteredSelfMuteState(participant.muteState, isReconnectingAsSpeaker: isReconnectingAsSpeaker, isRtcConnection: self.currentConnectionMode == .rtc)
                    participant.muteState = filteredMuteState
                    if !(self.stateValue.muteState?.canUnmute ?? false) {
                        self.stateValue.raisedHand = participant.hasRaiseHand
                    }
                    self.applyParticipantMuteState(filteredMuteState)
                } else {
                    if let volume = participantAudioVolume(volume: participant.volume, mutedByYou: participant.muteState?.mutedByYou) {
                        if let ssrc = participant.ssrc {
                            self.genericCallContext?.setVolume(volume, of: ssrc)
                        }
                        if let presentationSsrc = participant.presentationDescription?.audioSsrc {
                            self.genericCallContext?.setVolume(volume, of: presentationSsrc)
                        }
                    }
                    if participant.videoDescription != nil || participant.presentationDescription != nil {
                        otherParticipantsWithVideo += 1
                    }
                }
                if let index = updatedInvitedPeers.firstIndex(where: { $0.id == participant.peer?.id }) {
                    updatedInvitedPeers.remove(at: index)
                    didUpdateInvitedPeers = true
                }
                memberParticipants.append(participant)
            }

            self.membersValue = PresentationGroupCallMembers(
                participants: memberParticipants,
                speakingParticipants: Set(speakingParticipants.keys),
                totalCount: state.totalCount,
                loadMoreToken: state.nextParticipantsFetchOffset
            )
            var stateValue = self.stateValue
            stateValue.applyGroupCallState(state, adminIds: adminIds, accountPeerId: self.account.peerId)
            stateValue.isVideoEnabled = state.isVideoEnabled && otherParticipantsWithVideo < state.unmutedVideoLimit
            self.stateValue = stateValue

            self.summaryInfoState.set(.single(callInfo.summaryInfo(from: state)))
            self.summaryParticipantsState.set(.single(SummaryParticipantsState(
                participantCount: state.totalCount,
                topParticipants: topParticipants,
                activeSpeakers: activeSpeakers
            )))
            if didUpdateInvitedPeers {
                self.invitedPeersValue = updatedInvitedPeers
            }
        }))

        if self.isCurrentlyConnecting == true {
            self.startCheckingCallIfNeeded()
        }
    }

    private func subscribeScheduledSession(callInfo: GroupCallInfo) {
        let adminIds = self.callAdminIdsSignal(rawPeerId: self.peerId, permissionPeerId: self.peerId)
        let myPeerId = self.joinAsPeerId
        let participantsContext = self.engine.calls.groupCall(
            peerId: self.peerId,
            myPeerId: myPeerId,
            id: callInfo.id,
            reference: .id(id: callInfo.id, accessHash: callInfo.accessHash),
            state: GroupCallParticipantsContext.State(
                participants: [],
                nextParticipantsFetchOffset: nil,
                adminIds: Set(),
                isCreator: false,
                defaultParticipantsAreMuted: callInfo.defaultParticipantsAreMuted ?? GroupCallParticipantsContext.State.DefaultParticipantsAreMuted(isMuted: self.stateValue.defaultParticipantMuteState == .muted, canChange: true),
                messagesAreEnabled: callInfo.messagesAreEnabled ?? .init(isEnabled: false, canChange: false, sendPaidMessagesStars: nil),
                sortAscending: true,
                recordingStartTimestamp: nil,
                title: self.stateValue.title,
                scheduleTimestamp: self.stateValue.scheduleTimestamp,
                subscribedToScheduled: self.stateValue.subscribedToScheduled,
                totalCount: 0,
                isVideoEnabled: callInfo.isVideoEnabled,
                unmutedVideoLimit: callInfo.unmutedVideoLimit,
                isStream: callInfo.isStream,
                sendPaidMessagesStars: self.stateValue.sendPaidMessageStars,
                defaultSendAs: self.stateValue.defaultSendAs,
                version: 0
            ),
            previousServiceState: nil,
            e2eContext: self.e2eContext
        )
        self.temporaryParticipantsContext = nil
        self.participantsContext = participantsContext

        let activeCall: Signal<EngineGroupCallDescription?, NoError> = self.peerId.map { self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.GroupCallDescription(id: $0)) } ?? .single(nil)

        self.participantsContextStateDisposable.set(combineLatest(queue: .mainQueue(),
            participantsContext.state,
            adminIds,
            self.myPeerSignal(myPeerId: myPeerId),
            self.streamChatPeerSignal(peerId: self.peerId, isStream: callInfo.isStream),
            activeCall
        ).start(next: { [weak self] state, adminIds, myPeerAndCachedData, chatPeer, activeCall in
            guard let self else { return }
            var participants: [GroupCallParticipantsContext.Participant] = []
            if let (myPeer, about) = myPeerAndCachedData {
                participants.append(self.makeTemporaryLocalParticipant(myPeerId: myPeerId, peer: myPeer, about: about))
            }
            if let chatPeer {
                participants.appendStream(of: chatPeer, joinTimestamp: self.temporaryJoinTimestamp, sortAscending: state.sortAscending)
            }
            self.membersValue = PresentationGroupCallMembers(
                participants: participants,
                speakingParticipants: Set(),
                totalCount: state.totalCount,
                loadMoreToken: state.nextParticipantsFetchOffset
            )

            var stateValue = self.stateValue
            stateValue.applyGroupCallState(state, adminIds: adminIds, accountPeerId: self.account.peerId, updateSubscribedToScheduled: false)
            stateValue.muteState = GroupCallParticipantsContext.Participant.MuteState(canUnmute: stateValue.canManageCall || !state.defaultParticipantsAreMuted.isMuted, mutedByYou: false)
            if let activeCall {
                stateValue.title = activeCall.title
            } else {
                stateValue.title = state.title
            }
            stateValue.scheduleTimestamp = self.isScheduledStarted ? nil : state.scheduleTimestamp
            self.stateValue = stateValue

            switch scheduledCallUpdateAction(serverScheduleTimestamp: state.scheduleTimestamp, isScheduledStarted: self.isScheduledStarted) {
            case .join:
                self.updateSessionState(internalState: .active(callInfo.startedInfo(from: state)))
            case .none:
                break
            case .updateSummary:
                self.summaryInfoState.set(.single(callInfo.summaryInfo(from: state)))
                self.summaryParticipantsState.set(.single(SummaryParticipantsState(
                    participantCount: state.totalCount,
                    topParticipants: Array(participants.prefix(3)),
                    activeSpeakers: Set()
                )))
            }
        }))
    }

    private func identify(ssrcs: Set<UInt32>, completion: @escaping ([UInt32: Int64]) -> Void) {
        let known = groupCallUsers(of: ssrcs, in: self.membersValue?.participants ?? [])
        let unknown = ssrcs.subtracting(known.keys)
        guard !unknown.isEmpty, let callInfo = self.internalState.callInfo else {
            completion(known)
            return
        }
        let found = engine.calls.getGroupCallParticipants(reference: .id(id: callInfo.id, accessHash: callInfo.accessHash), offset: "", ssrcs: Array(unknown), limit: 100, sortAscending: callInfo.sortAscending) |> map { groupCallUsers(of: ssrcs, in: $0.participants) }
        let _ = answeredEvenIfItFails(found, with: [:]).start(next: { completion(known.merging($0, uniquingKeysWith: { first, _ in first })) })
    }

    private func startCheckingCallIfNeeded() {
        if self.checkCallDisposable != nil {
            return
        }
        if case let .established(callInfo, connectionMode, ssrc, _) = self.internalState, case .rtc = connectionMode {
            let checkSignal = engine.calls.checkGroupCall(callId: callInfo.id, accessHash: callInfo.accessHash, ssrcs: [ssrc])
            
            self.checkCallDisposable = ((
                checkSignal
                |> castError(Bool.self)
                |> delay(4.0, queue: .mainQueue())
                |> mapToSignal { result -> Signal<Bool, Bool> in
                    return result.contains(ssrc) ? .fail(true) : .single(true)
                }
            )
            |> restartIfError
            |> take(1)
            |> deliverOnMainQueue).start(completed: { [weak self] in
                guard let self else { return }
                self.checkCallDisposable = nil
                self.requestCall(movingFromBroadcastToRtc: false)
            })
        }
    }

    private func markAsCanBeRemoved() {
        if self.markedAsCanBeRemoved {
            return
        }
        self.markedAsCanBeRemoved = true
        self.leaving = true
        self.cancelDredJoin()
        self.joinDisposable.dispose()
        self.requestDisposable.dispose()
        self.screencastJoinDisposable.dispose()
        self.screencastRequestDisposable.dispose()
        self.networkStateDisposable.dispose()
        self.audioLevelsDisposable.dispose()
        self.participantsContextStateDisposable.dispose()
        self.checkCallDisposable?.dispose()
        self.checkCallDisposable = nil
        self.myAudioLevelTimer?.invalidate()
        self.myAudioLevelTimer = nil
        self.typingDisposable.dispose()
        self.streamPlayer?.stop()
        self.streamPlayer = nil
        self.genericCallContext?.stop()
        self.screencastCallContext?.stop()
        self._canBeRemoved.set(.single(true))
    }
    
    public func joinAsSpeakerIfNeeded(_ joinHash: String) {
        self.invite = joinHash
        if let muteState = self.stateValue.muteState, !muteState.canUnmute {
            requestCall(movingFromBroadcastToRtc: true)
        }
    }
    public func resetSpeakerLink() -> Signal<Bool, RevokeConferenceInviteLinkError> {
        guard let reference = participantsContext?.reference else { return .fail(.generic) }
        return engine.calls.groupCallInviteLinks(reference: reference, isConference: true) |> castError(RevokeConferenceInviteLinkError.self)
        |> mapToSignal { [engine] links -> Signal<Bool, RevokeConferenceInviteLinkError> in
            guard let link = links?.speakerLink, !link.isEmpty else { return .fail(.generic) }
            return engine.calls.revokeConferenceInviteLink(reference: reference, link: link) |> map { $0.speakerLink.map { !$0.isEmpty && $0 != link } ?? false }
        } |> timeout(20, queue: .mainQueue(), alternate: .fail(.generic))
    }
    
    public func reconnect(as peerId: EnginePeer.Id) {
        if peerId == self.joinAsPeerId {
            return
        }
        
        var saved: Signal<Never, UpdateGroupCallJoinAsPeerError> = .complete()
        if self.stateValue.scheduleTimestamp != nil, let callPeerId = self.peerId {
            saved = engine.calls.updateGroupCallJoinAsPeer(peerId: callPeerId, joinAs: peerId)
        }
        updateGroupCallJoinAsDisposable.set((saved |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.invitationErrorsPipe.putNext(.generic)
        }, completed: { [weak self] in
            self?.switchJoinAs(peerId)
        }))
    }
    
    private func switchJoinAs(_ peerId: EnginePeer.Id) {
        let _ = (self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { [weak self] myPeer in
            guard let self, let _ = myPeer else { return }

            let previousPeerId = self.joinAsPeerId
            if let localSsrc = self.currentLocalSsrc {
                self.ignorePreviousJoinAsPeerId = (previousPeerId, localSsrc)
            }
            self.joinAsPeerId = peerId
            
            if let participantsContext = self.participantsContext, let immediateState = participantsContext.immediateState {
                for participant in immediateState.participants {
                    if participant.id == .peer(previousPeerId) {
                        self.temporaryJoinTimestamp = participant.joinTimestamp
                        self.temporaryActivityTimestamp = participant.activityTimestamp
                        self.temporaryVideoJoined = participant.joinedVideo
                        self.temporaryActivityRank = participant.activityRank
                        self.temporaryRaiseHandRating = participant.raiseHandRating
                        self.temporaryHasRaiseHand = participant.hasRaiseHand
                        self.temporaryMuteState = participant.muteState
                    }
                }
                self.switchToTemporaryParticipantsContext(sourceContext: participantsContext, oldMyPeerId: previousPeerId)
            } else {
                self.stateValue.myPeerId = peerId
            }
            
            self.requestCall(movingFromBroadcastToRtc: false)
        })
    }
    
    public func leave(terminateIfPossible: Bool) -> Signal<Bool, NoError> {
        self.leaving = true
        self.cancelDredJoin()
        let joined = groupCallToLeave(active: self.internalState.callInfo, known: self.initialCall?.description)
        if let joined, terminateIfPossible {
            self.leaveDisposable.set((engine.calls.stopGroupCall(peerId: self.peerId, callId: joined.id, accessHash: joined.accessHash)
            |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.platform.endFailed()
                self?.markAsCanBeRemoved()
            }, completed: { [weak self] in
                self?.markAsCanBeRemoved()
            }))
        } else {
            if let joined, let source = self.currentLocalSsrc {
                let engine = self.engine
                AccountGroupCallContextCacheImpl.shared.impl.with { impl in
                    impl.leaveInBackground(engine: engine, id: joined.id, accessHash: joined.accessHash, source: source)
                }
            }
            self.markAsCanBeRemoved()
        }
        return self._canBeRemoved.get()
    }

    public func toggleIsMuted() {
        if stateValue.networkState == .connecting || stateValue.scheduleTimestamp != nil {
            return
        }

        self.setIsMuted(action: self.isMutedValue == .unmuted ? .muted(isPushToTalkActive: false) : .unmuted)
    }
    
    private func applyParticipantMuteState(_ muteState: GroupCallParticipantsContext.Participant.MuteState?) {
        if muteState?.canUnmute == false || self.stateValue.muteState?.canUnmute == false {
            self.muteActionVersion += 1
            self.isMutedValue = .muted(isPushToTalkActive: false)
            self.isMutedPromise.set(self.isMutedValue)
            self.genericCallContext?.setMuted(true)
            self.stateValue.muteState = muteState ?? GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false)
        } else if muteState != nil, self.isMutedValue == .unmuted {
            let _ = self.updateMuteState(peerId: self.joinAsPeerId, isMuted: false)
        }
    }

    public func setIncomingAudioHandler(_ handler: CallIncomingAudioHandler?) {
        self.incomingAudioHandler = handler
        self.genericCallContext?.tapAudio(handler)
    }

    public func setIsMuted(action: PresentationGroupCallMuteAction) {
        self.muteActionVersion += 1
        let muteActionVersion = self.muteActionVersion
        self.permissions(action, { [weak self] permission in
            guard let self, !self.leaving, !self.markedAsCanBeRemoved, self.muteActionVersion == muteActionVersion,
                  permission, self.isMutedValue != action, self.stateValue.muteState?.canUnmute ?? true else { return }
            self.isMutedValue = action
            self.isMutedPromise.set(self.isMutedValue)
            let isEffectivelyMuted = self.isMutedValue.isEffectivelyMuted
            let isVisuallyMuted = self.isMutedValue != .unmuted
            _ = self.updateMuteState(peerId: self.joinAsPeerId, isMuted: isVisuallyMuted)
            self.genericCallContext?.setMuted(isEffectivelyMuted)
            self.stateValue.muteState = isVisuallyMuted ? .init(canUnmute: true, mutedByYou: false) : nil

            if !isEffectivelyMuted {
                let devices = self.platform.devices()
                devices.input.map { self.genericCallContext?.setAudioInput($0) }
                devices.output.map { self.genericCallContext?.setAudioOutput($0) }
            }
        })
    }
    
    public func raiseHand() {
        updateRaisedHand(true)
    }

    public func lowerHand() {
        updateRaisedHand(false)
    }

    private func updateRaisedHand(_ raised: Bool) {
        guard let membersValue = self.membersValue else { return }
        let myPeerId = GroupCallParticipantsContext.Participant.Id.peer(self.joinAsPeerId)
        guard membersValue.participants.first(where: { $0.id == myPeerId })?.hasRaiseHand != raised else { return }
        if raised {
            self.participantsContext?.raiseHand()
        } else {
            self.participantsContext?.lowerHand()
        }
    }

    public var mustStopSharing:(()->Void)?
    public var mustStopVideo:(()->Void)?
    
    public func requestScreencast(deviceId: String) {
        guard !self.leaving, !self.markedAsCanBeRemoved, self.screencastCallContext == nil, self.genericCallContext != nil, let engineSelection = self.engineSelection, let callInfo = self.internalState.callInfo else { return }
        self.screencastRequestDisposable.set(nil)
        self.screenCapturer = CallCamera(deviceId)
        
        self.stateValue.sources.screencast = deviceId
        
        self.screenCapturer?.onFailure = { [weak self] in
            self?.mustStopSharing?()
        }
        
        self.screenCapturer?.onPause = { [weak self] paused in
            guard let self else { return }
            self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: nil, isVideoPaused: false, isPresentationPaused: paused)
        }
        
        var configuration = self.mediaConfiguration(video: .screen)
        configuration.isListener = true
        configuration.usesReferenceEngine = engineSelection.shareUsesReferenceEngine
        let screencastCallContext = GroupCallMedia(configuration, camera: self.screenCapturer, identify: { _, completion in completion([:]) }, rejoin: nil)

        self.screencastCallContext = screencastCallContext

        self.screencastJoinDisposable.set((screencastCallContext.joinPayload
        |> distinctUntilChanged(isEqual: ==)
        |> deliverOnMainQueue).start(next: { [weak self, weak screencastCallContext] joinPayload, _ in
            guard let self, let screencastCallContext, self.screencastCallContext === screencastCallContext else { return }
            let join = self.engine.calls.joinGroupCallAsScreencast(callId: callInfo.id, accessHash: callInfo.accessHash, joinPayload: joinPayload)
            self.screencastRequestDisposable.set((join |> deliverOnMainQueue).start(next: { [weak self, weak screencastCallContext] result in
                guard let self, let screencastCallContext, self.screencastCallContext === screencastCallContext else { return }
                screencastCallContext.setMode(.rtc)
                screencastCallContext.join(response: result.jsonParams)
                self.stateValue.presentationEndpointId = result.endpointId
            }, error: { [weak self, weak screencastCallContext] _ in
                guard let self, let screencastCallContext, self.screencastCallContext === screencastCallContext else { return }
                self.disableScreencast()
                self.mustStopSharing?()
            }))
        }))
    }

    public func disableScreencast() {
        self.screencastRequestDisposable.set(nil)
        
        self.stateValue.presentationEndpointId = nil
        if let screencastCallContext = self.screencastCallContext {
            self.screencastJoinDisposable.set(nil)
            self.screencastCallContext = nil
            screencastCallContext.setCamera(nil)
            screencastCallContext.stop()

            if let callInfo = self.internalState.callInfo {
                self.screencastJoinDisposable.set(engine.calls.leaveGroupCallAsScreencast(
                    callId: callInfo.id,
                    accessHash: callInfo.accessHash
                ).start())
            }
        }
        self.screenCapturer = nil
        
        self.stateValue.sources.screencast = nil
    }
    
    public func toggleVideoFailed(failed: Bool) {
        self.stateValue.sources.failed = failed
    }

    public func requestVideo(deviceId: String) {
        guard !self.leaving, !self.markedAsCanBeRemoved, self.videoCapturer == nil else { return }
        let camera = CallCamera(deviceId)
        self.videoCapturer = camera

        self.videoCapturer?.onFailure = { [weak self] in
            self?.mustStopVideo?()
        }
        self.hasVideo = true
        self.genericCallContext?.setCamera(camera)
        self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: false, isVideoPaused: false, isPresentationPaused: nil)

        self.stateValue.sources.video = deviceId
    }
    
    public func disableVideo() {
        self.hasVideo = false
        if let _ = self.videoCapturer {
            self.videoCapturer = nil
            self.genericCallContext?.setCamera(nil)
            self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: true, isVideoPaused: false, isPresentationPaused: nil)
        }
        self.stateValue.sources.video = nil
    }

    public func setVolume(peerId: EnginePeer.Id, volume: Int32, sync: Bool) {
        var found = false
        for (ssrc, mapping) in self.ssrcMapping {
            if mapping.peerId == peerId {
                self.genericCallContext?.setVolume(Double(volume) / 10000.0, of: ssrc)
                found = true
            }
        }
        if found && sync {
            self.participantsContext?.updateMuteState(peerId: peerId, muteState: nil, volume: volume, raiseHand: nil)
        }
    }

    private var requestedVideoChannels: [GroupCallInstance.Channel] = []
    private var suspendVideoChannelRequests: Bool = false
    
    open func setSuspendVideoChannelRequests(_ value: Bool) {
        if self.suspendVideoChannelRequests != value {
            self.suspendVideoChannelRequests = value
            self.genericCallContext?.setRequestedVideo(value ? [] : self.requestedVideoChannels)
        }
    }
    
    public func setRequestedVideoList(items: [PresentationGroupCallRequestedVideo]) {
        guard self.requestedVideoChannels != items else { return }
        self.requestedVideoChannels = items
        if !self.suspendVideoChannelRequests {
            self.genericCallContext?.setRequestedVideo(items)
        }
    }

    public func updateMuteState(peerId: EnginePeer.Id, isMuted: Bool) -> GroupCallParticipantsContext.Participant.MuteState? {
        let muteState: GroupCallParticipantsContext.Participant.MuteState?
        let isLocal = peerId == self.joinAsPeerId
        if isMuted {
            let canManage = self.stateValue.canManageCall
            let isLocalOnly = !isLocal && !canManage && !self.stateValue.adminIds.contains(self.account.peerId)
            if isLocalOnly {
                self.setVolume(peerId: peerId, volume: 0, sync: false)
            }
            let canUnmute = isLocal || !canManage || self.stateValue.adminIds.contains(peerId)
            muteState = .init(canUnmute: canUnmute, mutedByYou: isLocalOnly)
        } else if isLocal {
            muteState = nil
        } else if self.stateValue.canManageCall || self.stateValue.adminIds.contains(self.account.peerId) {
            muteState = .init(canUnmute: true, mutedByYou: false)
        } else {
            self.setVolume(peerId: peerId, volume: 10000, sync: true)
            muteState = nil
        }
        self.participantsContext?.updateMuteState(peerId: peerId, muteState: muteState, volume: nil, raiseHand: nil)
        return muteState
    }

    public func setShouldBeRecording(_ shouldBeRecording: Bool, title: String?, videoOrientation: Bool?) {
        if !self.stateValue.canManageCall {
            return
        }
        if (self.stateValue.recordingStartTimestamp != nil) == shouldBeRecording {
            return
        }
        self.participantsContext?.updateShouldBeRecording(shouldBeRecording, title: title, videoOrientation: videoOrientation)
    }
    
    private func requestCall(movingFromBroadcastToRtc: Bool) {
        guard !self.leaving && !self.markedAsCanBeRemoved else { return }
        self.currentConnectionMode = .none
        self.genericCallContext?.setMode(.none, keepsBroadcast: movingFromBroadcastToRtc)
                
        self.internalState = .requesting
        self.internalStatePromise.set(.single(.requesting))
        self.isCurrentlyConnecting = nil
        
        enum CallError {
            case generic
        }
        
        let currentCall: Signal<GroupCallInfo?, CallError>
        if let initialCall = self.initialCall {
            currentCall = engine.calls.getCurrentGroupCall(reference: initialCall.reference)
            |> mapError { _ -> CallError in
                return .generic
            }
            |> map { summary -> GroupCallInfo? in
                return summary?.info
            }
        } else {
            currentCall = .single(nil)
        }
        
        self.networkStateDisposable.set(nil)
        self.joinDisposable.set(nil)
        
        self.checkCallDisposable?.dispose()
        self.checkCallDisposable = nil
        
        if movingFromBroadcastToRtc {
            self.stateValue.networkState = .connected
        } else {
            self.stateValue.networkState = .connecting
        }
        
        self.requestDisposable.set((currentCall
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            
            if let value = value {
                var reference: InternalGroupCallReference = .id(id: value.id, accessHash: value.accessHash)
                if let current = self.initialCall {
                    switch current.reference {
                    case .message, .link:
                        reference = current.reference
                    default:
                        break
                    }
                }
                self.initialCall = (EngineGroupCallDescription(id: value.id, accessHash: value.accessHash, title: value.title, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: value.isStream), reference)
                self.callId = value.id
                self.isStream = value.isStream
                self.stateValue.isStream = value.isStream
                self.updateSessionState(internalState: .active(value))
            } else {
                self.markAsCanBeRemoved()
            }
        }, error: { [weak self] _ in
            self?.markAsCanBeRemoved()
        }))
    }

    public func invitePeer(_ peerId: EnginePeer.Id, isVideo: Bool = false) -> Bool {
        if self.isConference {
            guard let initialCall = self.initialCall, self.conferenceInvitationContexts[peerId] == nil else { return false }
            var didEndAlready = false
            let invitationContext = PendingConferenceInvitationContext(
                engine: self.engine,
                reference: initialCall.reference,
                peerId: peerId,
                isVideo: isVideo,
                onRinging: { [weak self] in
                    self?.updateInvitedPeer(peerId, state: .ringing)
                },
                onEnded: { [weak self] accepted in
                    didEndAlready = true
                    guard let self, self.conferenceInvitationContexts.removeValue(forKey: peerId) != nil else { return }
                    if accepted {
                        self.updateInvitedPeer(peerId, state: .connecting)
                    } else {
                        self.invitedPeersValue.removeAll(where: { $0.id == peerId })
                    }
                },
                onError: { [weak self] error in
                    self?.invitationErrorsPipe.putNext(error)
                }
            )
            if !didEndAlready {
                self.conferenceInvitationContexts[peerId] = invitationContext
                if !self.invitedPeersValue.contains(where: { $0.id == peerId }) {
                    self.invitedPeersValue.append(PresentationGroupCallInvitedPeer(id: peerId, state: .requesting))
                }
            }
            return true
        } else {
            guard let callInfo = self.internalState.callInfo, !self.invitedPeersValue.contains(where: { $0.id == peerId }) else { return false }
            
            self.invitedPeersValue.insert(PresentationGroupCallInvitedPeer(id: peerId, state: nil), at: 0)
            
            let _ = (self.engine.calls.inviteToGroupCall(callId: callInfo.id, accessHash: callInfo.accessHash, peerId: peerId) |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.invitedPeersValue.removeAll(where: { $0.id == peerId })
                self?.invitationErrorsPipe.putNext(.generic)
            })
            
            return true
        }
    }
    
    private func updateInvitedPeer(_ peerId: EnginePeer.Id, state: PresentationGroupCallInvitedPeer.State) {
        if let index = self.invitedPeersValue.firstIndex(where: { $0.id == peerId }) {
            self.invitedPeersValue[index].state = state
        }
    }

    public func kickPeer(id: EnginePeer.Id) {
        if self.isConference {
            self.removedPeer(id)
            self.e2eContext?.kickPeer(id: id)
        }
    }

    public func removedPeer(_ peerId: EnginePeer.Id) {
        var updatedInvitedPeers = self.invitedPeersValue
        updatedInvitedPeers.removeAll(where: { $0.id == peerId})
        self.invitedPeersValue = updatedInvitedPeers
        
        if let conferenceInvitationContext = self.conferenceInvitationContexts[peerId] {
            self.conferenceInvitationContexts.removeValue(forKey: peerId)
            if let messageId = conferenceInvitationContext.messageId {
                self.account.callSessionManager.dropOutgoingConferenceRequest(messageId: messageId)
            }
        }
    }
    
    public func updateTitle(_ title: String, force: Bool) {
        guard let callInfo = self.internalState.callInfo else { return }
        let kept = self.participantsContext?.immediateState.map(\.title) ?? self.stateValue.title
        guard title != kept ?? "" else { return }
        self.stateValue.title = title.isEmpty ? nil : title
        
        var signal = engine.calls.editGroupCallTitle(callId: callInfo.id, accessHash: callInfo.accessHash, title: title)
        if !force {
            signal = signal |> delay(0.2, queue: .mainQueue())
        }
        updateTitleDisposable.set((signal |> deliverOnMainQueue).start(error: { [weak self] _ in
            guard let self else { return }
            self.stateValue.title = kept
            self.invitationErrorsPipe.putNext(.generic)
        }))
    }
    
    public var inviteLinks: Signal<GroupCallInviteLinks?, NoError> {
        let engine = self.engine, initialCall = self.initialCall, isConference = self.isConference
        return state |> map { $0.myPeerId } |> distinctUntilChanged |> mapToSignal { [weak self] _ -> Signal<GroupCallInviteLinks?, NoError> in
            guard let self else { return .complete() }
            return internalStatePromise.get() |> filter { $0.callInfo != nil } |> mapToSignal { state -> Signal<GroupCallInviteLinks?, NoError> in
                guard let info = state.callInfo else { return .complete() }
                return engine.calls.groupCallInviteLinks(reference: initialCall?.reference ?? .id(id: info.id, accessHash: info.accessHash), isConference: isConference)
            }
        }
    }

    private var currentMyAudioLevelTimestamp: Double = 0.0
    private var isSendingTyping: Bool = false

    private func restartMyAudioLevelTimer() {
        self.myAudioLevelTimer?.invalidate()
        
        guard let peerId = self.peerId else { return }

        let myAudioLevelTimer = SwiftSignalKit.Timer(timeout: 0.1, repeat: false, completion: { [weak self] in
            guard let self else { return }
            self.myAudioLevelTimer = nil
            
            let timestamp = ProcessInfo.processInfo.systemUptime
            
            let shouldBeSendingTyping = timestamp < self.currentMyAudioLevelTimestamp + 1.0
            if shouldBeSendingTyping {
                self.restartMyAudioLevelTimer()
            }
            if shouldBeSendingTyping != self.isSendingTyping {
                self.isSendingTyping = shouldBeSendingTyping
                if shouldBeSendingTyping {
                    self.typingDisposable.set(self.account.acquireLocalInputActivity(peerId: PeerActivitySpace(peerId: peerId, category: .voiceChat), activity: .speakingInGroupCall(timestamp: 0)))
                    self.restartMyAudioLevelTimer()
                } else {
                    self.typingDisposable.set(nil)
                }
            }
        }, queue: .mainQueue())
        self.myAudioLevelTimer = myAudioLevelTimer
        myAudioLevelTimer.start()
    }
    
    private func processMyAudioLevel(level: Float, hasVoice: Bool) {
        if level > 0.01 && hasVoice {
            self.currentMyAudioLevelTimestamp = ProcessInfo.processInfo.systemUptime
            
            if self.myAudioLevelTimer == nil {
                self.restartMyAudioLevelTimer()
            }
        }
    }
    
    public func updateDefaultParticipantsAreMuted(isMuted: Bool) {
        self.participantsContext?.updateDefaultParticipantsAreMuted(isMuted: isMuted)
    }
    
    public func loadMore() {
        if let token = self.membersValue?.loadMoreToken {
            self.participantsContext?.loadMore(token: token)
        }
    }
    public func startScheduled() {
        guard case let .active(callInfo) = self.internalState else { return }
        
        guard let peerId = self.peerId else { return }

        self.isScheduledStarted = true
        self.stateValue.scheduleTimestamp = nil
        
        self.startDisposable.set((engine.calls.startScheduledGroupCall(peerId: peerId, callId: callInfo.id, accessHash: callInfo.accessHash)
        |> deliverOnMainQueue).start(next: { [weak self] callInfo in
            guard let self else { return }
            self.updateSessionState(internalState: .active(callInfo))
        }, error: { [weak self] _ in
            guard let self else { return }
            self.isScheduledStarted = false
            self.stateValue.scheduleTimestamp = callInfo.scheduleTimestamp
            self.invitationErrorsPipe.putNext(.generic)
            self.requestCall(movingFromBroadcastToRtc: false)
        }))
    }
        
    public func toggleScheduledSubscription(_ subscribe: Bool) -> Signal<Void, ToggleScheduledGroupCallSubscriptionError> {
        guard case let .active(callInfo) = self.internalState, callInfo.scheduleTimestamp != nil, let peerId = self.peerId else { return .fail(.generic) }
        return engine.calls.toggleScheduledGroupCallSubscription(peerId: peerId, reference: .id(id: callInfo.id, accessHash: callInfo.accessHash), subscribe: subscribe)
            |> deliverOnMainQueue |> beforeNext { [weak self] _ in self?.stateValue.subscribedToScheduled = subscribe }
    }
    
    public func sendMessage(text: String, entities: [MessageTextEntity], paidStars: Int64?) {
        self.messagesContext?.send(fromId: stateValue.defaultSendAs ?? stateValue.myPeerId, isAdmin: self.stateValue.adminIds.contains(stateValue.myPeerId), randomId: nil, text: text, entities: entities, paidStars: paidStars)
    }
    
    public func sendStars(amount: Int64) {
        self.messagesContext?.sendStars(fromId: stateValue.defaultSendAs ?? stateValue.myPeerId, isAdmin: self.stateValue.adminIds.contains(stateValue.myPeerId), amount: amount, delay: true)
    }
    
    public func deleteMessage(id: GroupCallMessagesContext.Message.Id, authorId: EnginePeer.Id, reportSpam: Bool, deleteAll: Bool) {
        if let messagesContext = self.messagesContext {
            if deleteAll {
                messagesContext.deleteAllMessages(authorId: authorId, reportSpam: reportSpam)
            } else {
                messagesContext.deleteMessage(id: id, reportSpam: reportSpam)
            }
        }
    }

    public func setDefaultSendAs(_ peerId: EnginePeer.Id?) {
        self.stateValue.defaultSendAs = peerId
    }

    public func updateMessagesEnabled(isEnabled: Bool) {
        self.participantsContext?.updateMessagesEnabled(isEnabled: isEnabled, sendPaidMessageStars: nil)
    }
}
