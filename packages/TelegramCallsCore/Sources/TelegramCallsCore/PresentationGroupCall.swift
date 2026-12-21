import Metal
import Postbox
import TelegramCore
import InAppSettings
import SwiftSignalKit
import TelegramVoip
import LoomAppKit
import TgVoipWebrtc
import TdBinding
import TelegramContext
import TelegramUtils

private let discardedGroupCallLogPath = "/dev/null"

private enum CurrentImpl {
    case call(OngoingGroupCallContext)
    case stream(GroupCallStreamPlayer)
}

private extension CurrentImpl {
    var joinPayload: Signal<(String, UInt32), NoError> {
        switch self {
        case let .call(callContext):
            return callContext.joinPayload
        case .stream:
            let ssrcId = UInt32.random(in: 1 ..< UInt32(Int32.max - 1))
            let dict: [String: Any] = [
                "fingerprints": [] as [Any],
                "ufrag": "",
                "pwd": "",
                "ssrc": Int32(bitPattern: ssrcId),
                "ssrc-groups": [] as [Any]
            ]
            guard let jsonString = (try? JSONSerialization.data(withJSONObject: dict, options: [])).flatMap({ String(data: $0, encoding: .utf8) }) else {
                return .never()
            }
            return .single((jsonString, ssrcId))
        }
    }
    
    var networkState: Signal<OngoingGroupCallContext.NetworkState, NoError> {
        switch self {
        case let .call(callContext):
            return callContext.networkState
        case let .stream(player):
            return player.networkState
        }
    }
    
    var audioLevels: Signal<[(OngoingGroupCallContext.AudioLevelKey, Float, Bool)], NoError> {
        switch self {
        case let .call(callContext):
            return callContext.audioLevels
        case .stream:
            return .single([])
        }
    }
    
}

private final class ConferenceCallE2EContextStateImpl: ConferenceCallE2EContextState {
    private let call: TdCall

    init(call: TdCall) {
        self.call = call
    }

    func getEmojiState() -> Data? {
        return self.call.emojiState()
    }
    
    func getParticipantLatencies() -> [Int64: Double] {
        let dict = self.call.participantLatencies()
        var result: [Int64: Double] = [:]
        for (k, v) in dict {
            result[k.int64Value] = v.doubleValue
        }
        return result
    }
    
    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] {
        return self.call.participants().map { ConferenceCallE2EContext.BlockchainParticipant(userId: $0.userId, internalId: $0.internalId) }
    }

    func getParticipantIds() -> [Int64] {
        return self.call.participants().map { $0.userId }
    }

    func applyBlock(block: Data) -> Bool {
        return self.call.applyBlock(block)
    }

    func applyBroadcastBlock(block: Data) {
        self.call.applyBroadcastBlock(block)
    }

    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? {
        return self.call.generateRemoveParticipantsBlock(participantIds.map { $0 as NSNumber })
    }

    func takeOutgoingBroadcastBlocks() -> [Data] {
        return self.call.takeOutgoingBroadcastBlocks()
    }

    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? {
        return self.call.encrypt(message, channelId: channelId, plaintextPrefixLength: plaintextPrefixLength)
    }

    func decrypt(message: Data, userId: Int64) -> Data? {
        return self.call.decrypt(message, userId: userId)
    }
}

class OngoingGroupCallEncryptionContextImpl: OngoingGroupCallEncryptionContext {
    private let e2eCall: Atomic<ConferenceCallE2EContext.ContextStateHolder>
    private let channelId: Int32
    
    init(e2eCall: Atomic<ConferenceCallE2EContext.ContextStateHolder>, channelId: Int32) {
        self.e2eCall = e2eCall
        self.channelId = channelId
    }
    
    func encrypt(message: Data, plaintextPrefixLength: Int) -> Data? {
        let channelId = self.channelId
        return self.e2eCall.with({ $0.state?.encrypt(message: message, channelId: channelId, plaintextPrefixLength: plaintextPrefixLength) })
    }

    
    func decrypt(message: Data, userId: Int64) -> Data? {
        return self.e2eCall.with({ $0.state?.decrypt(message: message, userId: userId) })
    }
}

public final class TelegramE2EEncryptionProviderImpl: TelegramE2EEncryptionProvider {
    public static let shared = TelegramE2EEncryptionProviderImpl()
    
    public func generateKeyPair() -> TelegramKeyPair? {
        guard let keyPair = TdKeyPair.generate() else {
            return nil
        }
        guard let publicKey = TelegramPublicKey(data: keyPair.publicKey) else {
            return nil
        }
        return TelegramKeyPair(id: keyPair.keyId, publicKey: publicKey)
    }
    
    public func generateCallZeroBlock(keyPair: TelegramKeyPair, userId: Int64) -> Data? {
        guard let keyPair = TdKeyPair(keyId: keyPair.id, publicKey: keyPair.publicKey.data) else {
            return nil
        }
        return tdGenerateZeroBlock(keyPair, userId)
    }
}

private final class PendingConferenceInvitationContext {
    enum State {
        case ringing
    }
    
    private var requestDisposable: Disposable?
    private var stateDisposable: Disposable?
    private(set) var messageId: EngineMessage.Id?
    
    private var hadMessage: Bool = false
    private var didNotifyEnded: Bool = false
    
    init(engine: TelegramEngine, reference: InternalGroupCallReference, peerId: PeerId, isVideo: Bool, onStateUpdated: @escaping (State) -> Void, onEnded: @escaping (Bool) -> Void, onError: @escaping (InviteConferenceCallParticipantError) -> Void) {
        self.requestDisposable = (engine.calls.inviteConferenceCallParticipant(reference: reference, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).startStrict(next: { [weak self] messageId in
            guard let self else {
                return
            }

            self.messageId = messageId
            
            onStateUpdated(.ringing)
            
            let timeout: Double = 30.0
            let timerSignal = Signal<Void, NoError>.single(Void()) |> then(
                Signal<Void, NoError>.single(Void())
                |> delay(1.0, queue: .mainQueue())
            ) |> restart
            
            let startTime = CFAbsoluteTimeGetCurrent()
            self.stateDisposable = (combineLatest(queue: .mainQueue(),
                engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Messages.Message(id: messageId)
                ),
                timerSignal
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] message, _ in
                guard let self else {
                    return
                }
                let status: ConferenceInvitationStatus
                if let message {
                    self.hadMessage = true
                    let expired = message.timestamp + Int32(timeout) <= Int32(Date().timeIntervalSince1970)
                    status = expired ? .ended : ConferenceInvitationStatus(media: message.media)
                } else {
                    guard self.hadMessage || CFAbsoluteTimeGetCurrent() > startTime + 1.0 else { return }
                    status = .ended
                }
                if status != .ringing, !self.didNotifyEnded {
                    self.didNotifyEnded = true
                    onEnded(status == .accepted)
                }
            })
        }, error: { [weak self] error in
            guard let self, !self.didNotifyEnded else {
                return
            }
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
        
        public func keep() {
        }
    }
    
    public var disposable: Disposable?
    public var participantsContext: GroupCallParticipantsContext?
    
    private let panelDataPromise = Promise<GroupCallPanelData?>()
    public var panelData: Signal<GroupCallPanelData?, NoError> {
        return self.panelDataPromise.get()
    }
    
    public init(account: Account, engine: TelegramEngine, peerId: PeerId?, call: EngineGroupCallDescription, isMuted: Bool, e2eContext: ConferenceCallE2EContext?) {
        self.panelDataPromise.set(.single(nil))
        let state = engine.calls.getGroupCallParticipants(reference: .id(id: call.id, accessHash: call.accessHash), offset: "", ssrcs: [], limit: 100, sortAscending: nil)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<GroupCallParticipantsContext.State?, NoError> in
            return .single(nil)
        }
        
        let peer: Signal<EnginePeer?, NoError>
        if let peerId {
            peer = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        } else {
            peer = .single(nil)
        }
        self.disposable = (combineLatest(queue: .mainQueue(),
            state,
            peer
        )
        |> deliverOnMainQueue).start(next: { [weak self] state, peer in
            guard let self, let state = state else {
                return
            }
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
                        groupCall: nil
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
    public class Impl {
        private class Record {
            public let context: AccountGroupCallContextImpl
            public let subscribers = Bag<Void>()
            public var removeTimer: SwiftSignalKit.Timer?
            
            public init(context: AccountGroupCallContextImpl) {
                self.context = context
            }
        }
        
        private var contexts: [Int64: Record] = [:]

        private let leaveDisposables = DisposableSet()
        
        init() {
        }
        
        public func get(account: Account, engine: TelegramEngine, peerId: PeerId, isChannel _: Bool, call: EngineGroupCallDescription, isMuted: Bool, e2eContext: ConferenceCallE2EContext?) -> AccountGroupCallContextImpl.Proxy {
            let result: Record
            if let current = self.contexts[call.id] {
                result = current
            } else {
                let context = AccountGroupCallContextImpl(account: account, engine: engine, peerId: peerId, call: call, isMuted: isMuted, e2eContext: e2eContext)
                result = Record(context: context)
                self.contexts[call.id] = result
            }
            
            let index = result.subscribers.add(Void())
            result.removeTimer?.invalidate()
            result.removeTimer = nil
            return AccountGroupCallContextImpl.Proxy(context: result.context, removed: { [weak self, weak result] in
                Queue.mainQueue().async {
                    if let strongResult = result, let self, self.contexts[call.id] === strongResult {
                        strongResult.subscribers.remove(index)
                        if strongResult.subscribers.isEmpty {
                            let removeTimer = SwiftSignalKit.Timer(timeout: 30, repeat: false, completion: { [weak self] in
                                if let result = result, let self, self.contexts[call.id] === result, result.subscribers.isEmpty {
                                    self.contexts.removeValue(forKey: call.id)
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
            let disposable = engine.calls.leaveGroupCall(callId: id, accessHash: accessHash, source: source).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                if let context = self.contexts[id] {
                    context.context.participantsContext?.removeLocalPeerId()
                }
            })
            self.leaveDisposables.add(disposable)
        }
    }
    
    public let queue: Queue = .mainQueue()
    public let impl: QueueLocalObject<Impl>
    
    public init() {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl()
        })
    }
}

private extension PresentationGroupCallState {
    static func initialValue(myPeerId: PeerId, title: String?, scheduledTimestamp: Int32?, subscribedToScheduled: Bool, isStream: Bool, isChannel: Bool, isConference: Bool, isMuted: Bool, messagesEnabled: GroupCallParticipantsContext.State.MessagesAreEnabled?) -> PresentationGroupCallState {
        return PresentationGroupCallState(
            myPeerId: myPeerId,
            networkState: .connecting,
            canManageCall: false,
            adminIds: Set(),
            muteState: isMuted ? GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false) : nil,
            defaultParticipantMuteState: nil,
            messagesEnabled: messagesEnabled,
            recordingStartTimestamp: nil,
            title: title,
            raisedHand: false,
            scheduleTimestamp: scheduledTimestamp,
            subscribedToScheduled: subscribedToScheduled,
            isVideoEnabled: false,
            isStream: isStream,
            isChannel: isChannel,
            isConference: isConference,
            defaultSendAs: nil,
            sendPaidMessageStars: nil,
            sendAs: []
        )
    }

    mutating func applyGroupCallState(
        _ state: GroupCallParticipantsContext.State,
        adminIds: Set<PeerId>?,
        accountPeerId: PeerId,
        updateSubscribedToScheduled: Bool = true
    ) {
        if let adminIds {
            self.adminIds = adminIds
        }
        let effectiveAdminIds = adminIds ?? state.adminIds
        self.canManageCall = state.isCreator || effectiveAdminIds.contains(accountPeerId)
        if self.canManageCall && state.defaultParticipantsAreMuted.canChange {
            self.defaultParticipantMuteState = state.defaultParticipantsAreMuted.isMuted ? .muted : .unmuted
        }
        self.messagesEnabled = state.messagesAreEnabled
        self.defaultSendAs = state.defaultSendAs
        self.sendPaidMessageStars = state.messagesAreEnabled.sendPaidMessagesStars
        self.recordingStartTimestamp = state.recordingStartTimestamp
        self.title = state.title
        self.scheduleTimestamp = state.scheduleTimestamp
        if updateSubscribedToScheduled {
            self.subscribedToScheduled = state.subscribedToScheduled
        }
    }
}

private extension GroupCallInfo {
    func summaryInfo(from state: GroupCallParticipantsContext.State) -> GroupCallInfo {
        var info = self
        info.participantCount = state.totalCount
        info.streamDcId = nil
        info.title = state.title
        info.scheduleTimestamp = state.scheduleTimestamp
        info.subscribedToScheduled = state.subscribedToScheduled
        info.recordingStartTimestamp = state.recordingStartTimestamp
        info.sortAscending = state.sortAscending
        info.defaultParticipantsAreMuted = state.defaultParticipantsAreMuted
        info.messagesAreEnabled = state.messagesAreEnabled
        info.isVideoEnabled = state.isVideoEnabled
        info.unmutedVideoLimit = state.unmutedVideoLimit
        return info
    }
}

public struct GroupCallInitialOutput {
    public struct Video {
        public var capturer: OngoingCallVideoCapturer
        public var source: VideoSourceMac
        public init(capturer: OngoingCallVideoCapturer, source: VideoSourceMac) {
            self.capturer = capturer
            self.source = source
        }
    }
    public var isMuted: Bool
    public var video: Video?
    public var screencast: Video?
    public init(isMuted: Bool, video: Video? = nil, screencast: Video? = nil) {
        self.isMuted = isMuted
        self.video = video
        self.screencast = screencast
    }
}

enum GroupCallSessionPhase: Equatable {
    case requesting
    case active(scheduled: Bool)
    case established
}

struct GroupCallSessionTransition: Equatable {
    enum PostTransition: Equatable {
        case none
        case established
        case scheduledActive
    }

    let wantsJoin: Bool
    let resetsConnectingState: Bool
    let postTransition: PostTransition

    init(previous: GroupCallSessionPhase, next: GroupCallSessionPhase) {
        self.wantsJoin = next == .active(scheduled: false) && previous != next
        self.resetsConnectingState = previous != .requesting && next == .requesting
        self.postTransition = switch (previous, next) {
        case (.established, _): .none
        case (_, .established): .established
        case (_, .active(scheduled: true)): .scheduledActive
        default: .none
        }
    }
}

enum GroupCallJoinConnectionAction: Equatable {
    case rtc
    case streamPlayerBroadcast(isExternalStream: Bool)
    case callContextBroadcast(isExternalStream: Bool)
    case remove

    static func resolve(connectionMode: JoinGroupCallResult.ConnectionMode, hasStreamPlayer: Bool) -> GroupCallJoinConnectionAction {
        switch (connectionMode, hasStreamPlayer) {
        case (.rtc, false):
            return .rtc
        case (.broadcast(isExternalStream: true), true):
            return .streamPlayerBroadcast(isExternalStream: true)
        case (.broadcast(isExternalStream: false), false):
            return .callContextBroadcast(isExternalStream: false)
        default:
            return .remove
        }
    }
}

func groupCallJoinErrorCode(_ error: JoinGroupCallError) -> String? {
    switch error {
    case .anonymousNotAllowed:
        return "anonymousNotAllowed"
    case .tooManyParticipants:
        return "tooManyParticipants"
    default:
        return nil
    }
}

struct GroupCallNetworkTransition: Equatable {
    enum CheckCallAction: Equatable {
        case none
        case start
        case stop
    }

    let mappedState: PresentationGroupCallState.NetworkState
    let nextIsCurrentlyConnecting: Bool
    let checkCallAction: CheckCallAction

    init(isConnected: Bool, isCurrentlyConnecting: Bool?) {
        let isConnecting = !isConnected
        self.mappedState = isConnected ? .connected : .connecting
        self.nextIsCurrentlyConnecting = isConnecting
        if isCurrentlyConnecting != isConnecting {
            self.checkCallAction = isConnecting ? .start : .stop
        } else {
            self.checkCallAction = .none
        }
    }
}

struct GroupCallSsrcMapping: Equatable {
    var peerId: PeerId
    var isPresentation: Bool
}

enum GroupCallAudioLevelKey: Equatable {
    case local
    case source(UInt32)

    init(_ key: OngoingGroupCallContext.AudioLevelKey) {
        switch key {
        case .local:
            self = .local
        case let .source(ssrc):
            self = .source(ssrc)
        }
    }
}

struct GroupCallAudioLevelsResult {
    let mappedLevels: [(PeerId, UInt32, Float, Bool)]
    let reportedMyLevel: Float
    let reportedMyHasVoice: Bool
    let ssrcsToEnsure: Set<UInt32>
}

func mapGroupCallAudioLevels(
    levels: [(GroupCallAudioLevelKey, Float, Bool)],
    joinAsPeerId: PeerId,
    ssrcMapping: [UInt32: GroupCallSsrcMapping],
    isMuted: Bool,
    isStream: Bool
) -> GroupCallAudioLevelsResult {
    var result: [(PeerId, UInt32, Float, Bool)] = []
    var myLevel: Float = 0.0
    var myHasVoice = false
    var missingSsrcs = Set<UInt32>()
    for (ssrcKey, level, hasVoice) in levels {
        switch ssrcKey {
        case .local:
            myLevel = level
            myHasVoice = hasVoice
            result.append((joinAsPeerId, 0, level, hasVoice))
        case let .source(ssrc):
            if let mapping = ssrcMapping[ssrc] {
                if !mapping.isPresentation {
                    result.append((mapping.peerId, ssrc, level, hasVoice))
                }
            } else if ssrc != 0 {
                missingSsrcs.insert(ssrc)
            }
        }
    }
    return GroupCallAudioLevelsResult(
        mappedLevels: result,
        reportedMyLevel: isMuted ? 0 : myLevel * 1.5,
        reportedMyHasVoice: isMuted ? false : myHasVoice,
        ssrcsToEnsure: isStream ? [] : missingSsrcs
    )
}

func collectSpeakingParticipantsToReport(
    speakingParticipants: [PeerId: UInt32],
    previousTimestamps: inout [PeerId: Double],
    now: Double
) -> [PeerId: UInt32] {
    var report: [PeerId: UInt32] = [:]
    for (peerId, ssrc) in speakingParticipants {
        if let previous = previousTimestamps[peerId], previous + 1.0 >= now {
            continue
        }
        previousTimestamps[peerId] = now
        report[peerId] = ssrc
    }
    return report
}

func participantAudioVolume(volume: Int32?, mutedByYou: Bool?) -> Double? {
    if let volume {
        return Double(volume) / 10000.0
    } else if mutedByYou == true {
        return 0.0
    }
    return nil
}

func filteredSelfMuteState(
    _ muteState: GroupCallParticipantsContext.Participant.MuteState?,
    isReconnectingAsSpeaker: Bool,
    isRtcConnection: Bool
) -> GroupCallParticipantsContext.Participant.MuteState? {
    if isReconnectingAsSpeaker || !isRtcConnection {
        return GroupCallParticipantsContext.Participant.MuteState(canUnmute: false, mutedByYou: false)
    }
    return muteState
}

public final class PresentationGroupCallImpl: PresentationGroupCall {

    public var isStream = false
    private let streamPeerId: EnginePeer.Id?
    
    public var peer: Peer? = nil
    private let loadPeerDisposable = MetaDisposable()

    private let startDisposable = MetaDisposable()
    private let subscribeDisposable = MetaDisposable()
    private let updateGroupCallJoinAsDisposable = MetaDisposable()
    private let sendAsDisposable = MetaDisposable()
    
    private let devicesContext: DevicesContext
    private let devicesDisposable = MetaDisposable()
    
    private let displayAsPeersValue: Promise<[FoundPeer]?> = Promise(nil)
    public var displayAsPeers: Signal<[FoundPeer]?, NoError> {
        return displayAsPeersValue.get()
    }
    
    
    
    public var permissions: (PresentationGroupCallMuteAction, @escaping(Bool)->Void)->Void = { _, f in f(true) }

    public var sharedContext: (any SharedAccountContextProtocol) {
        return accountContext.sharedContext
    }
    
    private enum InternalState {
        case requesting
        case active(GroupCallInfo)
        case established(info: GroupCallInfo, connectionMode: JoinGroupCallResult.ConnectionMode, localSsrc: UInt32, initialState: GroupCallParticipantsContext.State)
        
        public var callInfo: GroupCallInfo? {
            switch self {
            case .requesting:
                return nil
            case let .active(info), let .established(info, _, _, _):
                return info
            }
        }

        var phase: GroupCallSessionPhase {
            switch self {
            case .requesting:
                return .requesting
            case let .active(info):
                return .active(scheduled: info.scheduleTimestamp != nil)
            case .established:
                return .established
            }
        }
    }
    
    private struct SummaryParticipantsState {
        var participantCount: Int
        var topParticipants: [GroupCallParticipantsContext.Participant]
        var activeSpeakers: Set<PeerId>
    }

    private class SpeakingParticipantsContext {
        private let speakingLevelThreshold: Float = 0.1
        private let cutoffTimeout: Int32 = 3
        private let silentTimeout: Int32 = 2
        
        public struct Participant {
            public let ssrc: UInt32
            public let timestamp: Int32
            public init(ssrc: UInt32, timestamp: Int32) {
                self.ssrc = ssrc
                self.timestamp = timestamp
            }
        }
        
        private var participants: [PeerId: Participant] = [:]
        private let speakingParticipantsPromise = ValuePromise<[PeerId: UInt32]>(ignoreRepeated: true)
        private var speakingParticipants = [PeerId: UInt32]() {
            didSet {
                self.speakingParticipantsPromise.set(self.speakingParticipants)
            }
        }
        
        private let audioLevelsPromise = Promise<[(PeerId, UInt32, Float, Bool)]>()
        
        public init() {
        }
        
        public func update(levels: [(PeerId, UInt32, Float, Bool)]) {
            let timestamp = Int32(CFAbsoluteTimeGetCurrent())
            let currentParticipants: [PeerId: Participant] = self.participants
            
            var validSpeakers: [PeerId: Participant] = [:]
            var silentParticipants = Set<PeerId>()
            var speakingParticipants = [PeerId: UInt32]()
            for (peerId, ssrc, level, hasVoice) in levels {
                if level > speakingLevelThreshold && hasVoice {
                    validSpeakers[peerId] = Participant(ssrc: ssrc, timestamp: timestamp)
                    speakingParticipants[peerId] = ssrc
                } else {
                    silentParticipants.insert(peerId)
                }
            }
            
            for (peerId, participant) in currentParticipants {
                if let _ = validSpeakers[peerId] {
                } else {
                    let delta = timestamp - participant.timestamp
                    if silentParticipants.contains(peerId) {
                        if delta < silentTimeout {
                            validSpeakers[peerId] = participant
                            speakingParticipants[peerId] = participant.ssrc
                        }
                    } else if delta < cutoffTimeout {
                        validSpeakers[peerId] = participant
                        speakingParticipants[peerId] = participant.ssrc
                    }
                }
            }
            
            var audioLevels: [(PeerId, UInt32, Float, Bool)] = []
            for (peerId, source, level, hasVoice) in levels {
                if level > 0.001 {
                    audioLevels.append((peerId, source, level, hasVoice))
                }
            }
            
            self.participants = validSpeakers
            self.speakingParticipants = speakingParticipants
            self.audioLevelsPromise.set(.single(audioLevels))
        }
        
        public func get() -> Signal<[PeerId: UInt32], NoError> {
            return self.speakingParticipantsPromise.get()
        }
        
        public func getAudioLevels() -> Signal<[(PeerId, UInt32, Float, Bool)], NoError> {
            return self.audioLevelsPromise.get() |> distinctUntilChanged(isEqual: { lhs, rhs in
                if lhs.count != rhs.count {
                    return false
                } else {
                    for (i, lhsValue) in lhs.enumerated() {
                        let rhsValue = rhs[i]
                        if lhsValue != rhsValue {
                            return false
                        }
                    }
                }
                return true
            })
        }
    }
    
    public let account: Account
    public let accountContext: (any AccountContextProtocol)
    
    public var engine: TelegramEngine {
        return accountContext.engine
    }
    
    private var initialCall: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)?
    public let internalId: CallSessionInternalId
    public let peerId: PeerId?
    private var invite: String?
    private var joinAsPeerIdSignal:ValuePromise<PeerId> = ValuePromise(ignoreRepeated: true)
    public var joinAsPeerIdValue:Signal<PeerId, NoError> {
        return joinAsPeerIdSignal.get()
    }
    private var joinAsPeerId: PeerId {
        didSet {
            joinAsPeerIdSignal.set(joinAsPeerId)
        }
    }
    private var ignorePreviousJoinAsPeerId: (PeerId, UInt32)?
    
    public private(set) var callId: Int64?
    
    public private(set) var hasVideo: Bool

    public var e2eEncryptionKeyHash: Signal<Data?, NoError> {
        return self.e2eContext?.e2eEncryptionKeyHash ?? .single(nil)
    }
        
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
    
    private var genericCallContext: OngoingGroupCallContext?
    private var incomingAudioHandler: CallIncomingAudioHandler?
    private var streamPlayer: GroupCallStreamPlayer?
    private let supportsMetalVideo = MTLCreateSystemDefaultDevice() != nil
    private let isLiveStream: Bool
    private var currentConnectionMode: OngoingGroupCallContext.ConnectionMode = .none
    private var screencastCallContext: OngoingGroupCallContext?
    private var engineSelection: GroupCallEngineSelection?
    private var dredJoinGate = GroupCallDredJoinGate()
    private var dredWeights: Data?
    private var dredWeightsDisposable: Disposable?
    
    private var ssrcMapping: [UInt32: GroupCallSsrcMapping] = [:]

    private let summaryInfoState = Promise<GroupCallInfo?>(nil)
    
    public var callInfo: Signal<GroupCallInfo?, NoError> {
        return summaryInfoState.get()
    }
    
    private var summaryParticipantsState = Promise<SummaryParticipantsState?>(nil)
    
    private let summaryStatePromise = Promise<PresentationGroupCallSummaryState?>(nil)
    public var summaryState: Signal<PresentationGroupCallSummaryState?, NoError> {
        return self.summaryStatePromise.get() |> distinctUntilChanged
    }
    
    private var isMutedValue: PresentationGroupCallMuteAction = .muted(isPushToTalkActive: false)
    private var muteActionVersion = 0
    private let isMutedPromise = ValuePromise<PresentationGroupCallMuteAction>(.muted(isPushToTalkActive: false))
    public var isMuted: Signal<Bool, NoError> {
        self.isMutedPromise.get() |> map { $0.isEffectivelyMuted }
    }

    private var settingsDisposable: Disposable?
        
    private var audioLevelsDisposable = MetaDisposable()
    
    private let speakingParticipantsContext = SpeakingParticipantsContext()
    private var speakingParticipantsReportTimestamp: [PeerId: Double] = [:]
    public var audioLevels: Signal<[(PeerId, UInt32, Float, Bool)], NoError> {
        return self.speakingParticipantsContext.getAudioLevels()
    }
    
    private var participantsContextStateDisposable = MetaDisposable()
    private var temporaryParticipantsContext: GroupCallParticipantsContext?
    private var participantsContext: GroupCallParticipantsContext?
    
    private let myAudioLevelPipe = ValuePipe<Float>()
    public var myAudioLevel: Signal<Float, NoError> {
        return self.myAudioLevelPipe.signal()
    }
        
    private let typingDisposable = MetaDisposable()
    
    private let _canBeRemoved = Promise<Bool>(false)
    public var canBeRemoved: Signal<Bool, NoError> {
        return self._canBeRemoved.get()
    }
    private var markedAsCanBeRemoved = false
    
    private var leaving = false
    
    private var stateValue: PresentationGroupCallState {
        didSet {
            if self.stateValue != oldValue {
                self.statePromise.set(self.stateValue)
            }
        }
    }
    private let statePromise: ValuePromise<PresentationGroupCallState>
    public var state: Signal<PresentationGroupCallState, NoError> {
        return self.statePromise.get()
    }
    
    private var stateVersionValue: Int = 0 {
        didSet {
            if self.stateVersionValue != oldValue {
                self.stateVersionPromise.set(self.stateVersionValue)
            }
        }
    }
    private let stateVersionPromise = ValuePromise<Int>(0)
    public var stateVersion: Signal<Int, NoError> {
        return self.stateVersionPromise.get()
    }

    
    private var membersValue: PresentationGroupCallMembers? {
        didSet {
            if self.membersValue != oldValue {
                self.membersPromise.set(self.membersValue)
            }
        }
    }
    private let membersPromise = ValuePromise<PresentationGroupCallMembers?>(nil)
    public var members: Signal<PresentationGroupCallMembers?, NoError> {
        return self.membersPromise.get()
    }
    
    private var invitedPeersValue: [PresentationGroupCallInvitedPeer] = [] {
        didSet {
            if self.invitedPeersValue != oldValue {
                self.inivitedPeersPromise.set(self.invitedPeersValue)
            }
        }
    }
    private let inivitedPeersPromise = ValuePromise<[PresentationGroupCallInvitedPeer]>([])
    public var invitedPeers: Signal<[PresentationGroupCallInvitedPeer], NoError> {
        return self.inivitedPeersPromise.get()
    }
    
    private let invitationErrorsPipe = ValuePipe<InviteConferenceCallParticipantError>()
    public var invitationErrors: Signal<InviteConferenceCallParticipantError, NoError> {
        return self.invitationErrorsPipe.signal()
    }

    private let joinDisposable = MetaDisposable()
    private let screencastJoinDisposable = MetaDisposable()
    private let screencastRequestDisposable = MetaDisposable()
    private let requestDisposable = MetaDisposable()
    private var groupCallParticipantUpdatesDisposable: Disposable?
    
    private let networkStateDisposable = MetaDisposable()
    private let leaveDisposable = MetaDisposable()

    private var isReconnectingAsSpeaker = false {
        didSet {
            if self.isReconnectingAsSpeaker != oldValue {
                self.isReconnectingAsSpeakerPromise.set(self.isReconnectingAsSpeaker)
            }
        }
    }
    private let isReconnectingAsSpeakerPromise = ValuePromise<Bool>(false)
    
    private var checkCallDisposable: Disposable?
    private var isCurrentlyConnecting: Bool?

    private var myAudioLevelTimer: SwiftSignalKit.Timer?
    
    private var videoCapturer: OngoingCallVideoCapturer?
    
    private var initialOutput: GroupCallInitialOutput
    private var didApplyInitialOutput = false
    
    private var screenCapturer: OngoingCallVideoCapturer?
    
    private var isScheduledStarted = false

    private var peerUpdatesSubscription: Disposable?
    
    private let keyPair: TelegramKeyPair?
    public let isConference: Bool
    
    private let conferenceSourceId: CallSessionInternalId?
    public var conferenceSource: CallSessionInternalId? {
        return self.conferenceSourceId
    }
    
    var upgradedConferenceCall: PCallSession?
    private var conferenceInvitationContexts: [PeerId: PendingConferenceInvitationContext] = [:]

    private let e2eContext: ConferenceCallE2EContext?

    private var messagesContext: GroupCallMessagesContext? {
        didSet {
            if let messagesContext = self.messagesContext {
                self.messagesStatePromise.set(messagesContext.state)
            }
        }
    }
    private let messagesStatePromise = Promise<GroupCallMessagesContext.State>(GroupCallMessagesContext.State(messages: [], pinnedMessages: [], topStars: [], totalStars: 0, pendingMyStars: 0))
    public var messagesState: Signal<GroupCallMessagesContext.State, NoError> {
        return self.messagesStatePromise.get()
    }

    
    public init(
        accountContext: (any AccountContextProtocol),
        initialCall: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)?,
        internalId: CallSessionInternalId,
        peerId: PeerId?,
        isChannel: Bool,
        invite: String?,
        joinAsPeerId: PeerId?,
        initialInfo: GroupCallInfo?,
        isStream: Bool,
        streamPeerId: PeerId?,
        keyPair: TelegramKeyPair?,
        conferenceSourceId: CallSessionInternalId?,
        isConference: Bool,
        initialOutput: GroupCallInitialOutput,
        isLiveStream: Bool
    ) {
        self.account = accountContext.account
        self.accountContext = accountContext
        
        self.initialOutput = initialOutput
        self.initialCall = initialCall
        self.internalId = internalId
        self.streamPeerId = streamPeerId
        self.peerId = peerId
        self.invite = invite
        self.conferenceSourceId = conferenceSourceId
        self.isStream = isStream
        self.isLiveStream = isLiveStream
        self.joinAsPeerId = joinAsPeerId ?? accountContext.account.peerId
        self.joinAsPeerIdSignal.set(self.joinAsPeerId)
        self.isConference = isConference
        self.keyPair = keyPair
        
        if let keyPair, let initialCall {
            self.e2eContext = ConferenceCallE2EContext(
                engine: accountContext.engine,
                callId: initialCall.description.id,
                accessHash: initialCall.description.accessHash,
                userId: accountContext.account.peerId.id._internalGetInt64Value(),
                reference: initialCall.reference,
                keyPair: keyPair,
                initializeState: { keyPair, userId, block in
                    guard let keyPair = TdKeyPair(keyId: keyPair.id, publicKey: keyPair.publicKey.data) else {
                        return nil
                    }
                    guard let call = TdCall.make(with: keyPair, userId: userId, latestBlock: block) else {
                        return nil
                    }
                    return ConferenceCallE2EContextStateImpl(call: call)
                }

            )
        } else {
            self.e2eContext = nil
        }
        
        

        

        self.stateValue = PresentationGroupCallState.initialValue(myPeerId: self.joinAsPeerId, title: initialCall?.description.title, scheduledTimestamp: initialCall?.description.scheduleTimestamp, subscribedToScheduled: initialCall?.description.subscribedToScheduled ?? false, isStream: self.isStream, isChannel: isChannel, isConference: isConference, isMuted: self.initialOutput.isMuted, messagesEnabled: isChannel ? nil : .init(isEnabled: true, canChange: false, sendPaidMessagesStars: nil))
        self.statePromise = ValuePromise(self.stateValue)
        
        self.temporaryJoinTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        
        self.hasVideo = false

        self.devicesContext = CallsCoreHooks.shared.devicesContext(accountContext.sharedContext)
        
        
        if let initialCall {
            let messageLifetime = accountContext.appConfiguration.getGeneralValue("group_call_message_ttl", orElse: 10)
            let messagesContext = accountContext.engine.messages.groupCallMessages(
                appConfig: accountContext.appConfiguration, callId: initialCall.description.id,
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
            guard let `self` = self, devicesConnected else {
                return
            }
            if let id = pendingInputDeviceId {
                pendingInputDeviceId = nil
                self.genericCallContext?.switchAudioInput(id)
            }
            if let id = pendingOutputDeviceId {
                pendingOutputDeviceId = nil
                self.genericCallContext?.switchAudioOutput(id)
            }
        }
        let devicesUpdates = DisposableSet()
        devicesUpdates.add((devicesContext.updater() |> deliverOnMainQueue).start(next: { devices in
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
            let peerSignal = account.postbox.peerView(id: peerId)
                |> map { peerViewMainPeer($0) }
            |> deliverOnMainQueue
            
            self.loadPeerDisposable.set(peerSignal.start(next: { [weak self] peer in
                self?.peer = peer
            }))
        }
        
        self.groupCallParticipantUpdatesDisposable = (self.account.stateManager.groupCallParticipantUpdates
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
                            if let e2eContext = self.e2eContext {
                                e2eContext.addChainBlocksUpdate(subChainId: subChainId, blocks: blocks, nextOffset: nextOffset)
                            }
                        }
                    }
                }
                if !removedSsrc.isEmpty {
                    self.genericCallContext?.removeSsrcs(ssrcs: removedSsrc)
                }
            }
        })
        
        
        if let peerId {
            self.displayAsPeersValue.set(accountContext.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId) |> map(Optional.init))
            
            if isLiveStream {
                let signal = accountContext.engine.peers.liveStorySendAsAvailablePeers(peerId: peerId) |> deliverOnMainQueue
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
            guard let participantsState = participantsState else {
                return nil
            }
            return PresentationGroupCallSummaryState(
                info: infoState,
                participantCount: participantsState.participantCount,
                callState: callState,
                topParticipants: participantsState.topParticipants,
                activeSpeakers: participantsState.activeSpeakers
            )
        })
        
        if let initialCall = initialCall, let peerId, let cachedContexts = AppActions.perform(.callsCoreCachedGroupCallContexts, self.accountContext) {
            let temporaryParticipantsContext = cachedContexts.impl.syncWith({ impl in
                impl.get(account: accountContext.account, engine: accountContext.engine, peerId: peerId, isChannel: isChannel, call: initialCall.description, isMuted: initialOutput.isMuted, e2eContext: self.e2eContext)
            })
            self.switchToTemporaryParticipantsContext(sourceContext: temporaryParticipantsContext.context.participantsContext, oldMyPeerId: self.joinAsPeerId)
        } else {
            self.switchToTemporaryParticipantsContext(sourceContext: nil, oldMyPeerId: self.joinAsPeerId)
        }
        
        if let peerId {
            let _ = (self.account.postbox.loadedPeerWithId(peerId)
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self else { return }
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
                    self.peerUpdatesSubscription = self.accountContext.account.viewTracker.polledChannel(peerId: peer.id).start()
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
        self.subscribeDisposable.dispose()
        self.updateGroupCallJoinAsDisposable.dispose()
        self.settingsDisposable?.dispose()
        self.dredWeightsDisposable?.dispose()
    }
    
    private func resolvedDredSettings() -> GroupCallDredSettings {
        let data = self.accountContext.appConfiguration.data
        return GroupCallDredSettings.resolve(
            lossValue: data?[GroupCallDredSettings.lossAppConfigurationKey],
            receiveKillswitchValue: data?[GroupCallDredSettings.receiveKillswitchAppConfigurationKey]
        ).available(bridgeSupportsDred: OngoingGroupCallContext.supportsOpusDred)
    }

    private func startSettlingDredWeights() {
        let loader = OpusDredWeightsLoader.shared
        let timeout = OpusDredWeightsLoader.groupCallStartTimeout
        let fetch = OpusDredWeightsLoader.voipModelsFetch(engine: self.accountContext.engine)
        let settled: (Data?) -> Void = { [weak self] weights in
            guard let self else {
                return
            }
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

    private func makeEncryptionContext(channelId: Int32) -> OngoingGroupCallEncryptionContext? {
        if let e2eContext = self.e2eContext {
            return OngoingGroupCallEncryptionContextImpl(e2eCall: e2eContext.state, channelId: channelId)
        } else if self.isConference {
            return OngoingGroupCallEncryptionContextImpl(e2eCall: Atomic(value: ConferenceCallE2EContext.ContextStateHolder()), channelId: channelId)
        }
        return nil
    }

    private func channelCallAdminIdsSignal(peerId: PeerId) -> Signal<Set<PeerId>, NoError> {
        let accountContext = self.accountContext
        return Signal { subscriber in
            let (disposable, _) = accountContext.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { list in
                var peerIds = Set<PeerId>()
                for item in list.list {
                    if let adminInfo = item.participant.adminInfo, adminInfo.rights.rights.contains(.canManageCalls) {
                        peerIds.insert(item.peer.id)
                    }
                }
                subscriber.putNext(peerIds)
            })
            return disposable
        }
        |> distinctUntilChanged
        |> runOn(.mainQueue())
    }

    private func callAdminIdsSignal(rawPeerId: PeerId?, permissionPeerId: PeerId?) -> Signal<Set<PeerId>, NoError> {
        let accountContext = self.accountContext
        let rawAdminIds: Signal<Set<PeerId>, NoError>
        if let rawPeerId {
            if rawPeerId.namespace == Namespaces.Peer.CloudChannel {
                rawAdminIds = self.channelCallAdminIdsSignal(peerId: rawPeerId)
            } else {
                rawAdminIds = accountContext.account.postbox.combinedView(keys: [.cachedPeerData(peerId: rawPeerId)])
                |> map { views -> Set<PeerId> in
                    guard let view = views.views[.cachedPeerData(peerId: rawPeerId)] as? CachedPeerDataView,
                          let cachedData = view.cachedPeerData as? CachedGroupData,
                          let participants = cachedData.participants else {
                        return Set()
                    }
                    return Set(participants.participants.compactMap { item -> PeerId? in
                        switch item {
                        case .creator, .admin:
                            return item.peerId
                        default:
                            return nil
                        }
                    })
                }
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
            accountContext.account.postbox.combinedView(keys: [.basicPeer(permissionPeerId)])
        )
        |> map { rawAdminIds, view -> Set<PeerId> in
            var rawAdminIds = rawAdminIds
            if let peerView = view.views[.basicPeer(permissionPeerId)] as? BasicPeerView, let peer = peerView.peer as? TelegramChannel {
                if peer.hasPermission(.manageCalls) {
                    rawAdminIds.insert(accountContext.account.peerId)
                } else {
                    rawAdminIds.remove(accountContext.account.peerId)
                }
            }
            return rawAdminIds
        }
        |> distinctUntilChanged
    }

    private func joinPeerAdminIdsSignal() -> Signal<[PeerId], NoError> {
        guard let peerId = self.peerId else {
            return .single([])
        }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            return self.channelCallAdminIdsSignal(peerId: peerId) |> map(Array.init)
        }
        return self.account.postbox.transaction { transaction -> [PeerId] in
            guard let cachedData = transaction.getPeerCachedData(peerId: peerId) as? CachedGroupData,
                  let participants = cachedData.participants else {
                return []
            }
            return participants.participants.compactMap { participant -> PeerId? in
                switch participant {
                case .creator, .admin:
                    return participant.peerId
                default:
                    return nil
                }
            }
        }
    }

    private func myPeerSignal(myPeerId: PeerId) -> Signal<(Peer, CachedPeerData?)?, NoError> {
        let accountContext = self.accountContext
        return accountContext.account.postbox.peerView(id: myPeerId)
        |> map { view -> (Peer, CachedPeerData?)? in
            peerViewMainPeer(view).map { ($0, view.cachedData) }
        }
        |> beforeNext { view in
            if let view, view.1 == nil {
                let _ = accountContext.engine.peers.fetchAndUpdateCachedPeerData(peerId: myPeerId).start()
            }
        }
    }

    private func streamChatPeerSignal(peerId: PeerId?, isStream: Bool) -> Signal<Peer?, NoError> {
        guard let peerId else {
            return .single(nil)
        }
        return self.accountContext.account.postbox.peerView(id: peerId)
        |> map { view -> Peer? in
            if let peer = peerViewMainPeer(view), isStream {
                return peer
            }
            return nil
        }
    }

    private func makeTemporaryLocalParticipant(
        myPeerId: PeerId,
        peer: Peer,
        cachedData: CachedPeerData?,
        defaultMuteState: GroupCallParticipantsContext.Participant.MuteState?
    ) -> GroupCallParticipantsContext.Participant {
        let about = (cachedData as? CachedUserData)?.about ?? (cachedData as? CachedChannelData)?.about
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

    private func appendStreamChatPeerParticipant(
        _ chatPeer: Peer,
        to participants: inout [GroupCallParticipantsContext.Participant],
        sortAscending: Bool
    ) {
        participants.removeAll(where: { $0.id == .peer(chatPeer.id) })
        participants.append(GroupCallParticipantsContext.Participant(
            id: .peer(chatPeer.id),
            peer: .init(chatPeer),
            ssrc: 100,
            videoDescription: GroupCallParticipantsContext.Participant.VideoDescription(
                endpointId: "unified",
                ssrcGroups: [],
                audioSsrc: 100,
                isPaused: false
            ),
            presentationDescription: nil,
            joinTimestamp: self.temporaryJoinTimestamp,
            raiseHandRating: nil,
            hasRaiseHand: false,
            activityTimestamp: nil,
            activityRank: nil,
            muteState: GroupCallParticipantsContext.Participant.MuteState(canUnmute: false, mutedByYou: false),
            volume: nil,
            about: nil,
            joinedVideo: false,
            paidStarsTotal: nil
        ))
        participants.sort(by: { GroupCallParticipantsContext.Participant.compare(lhs: $0, rhs: $1, sortAscending: sortAscending) })
    }

    private func recordSsrcMapping(for participant: GroupCallParticipantsContext.Participant) {
        guard let participantPeer = participant.peer else {
            return
        }
        if let ssrc = participant.ssrc {
            self.ssrcMapping[ssrc] = GroupCallSsrcMapping(peerId: participantPeer.id, isPresentation: false)
        }
        if let presentationSsrc = participant.presentationDescription?.audioSsrc {
            self.ssrcMapping[presentationSsrc] = GroupCallSsrcMapping(peerId: participantPeer.id, isPresentation: true)
        }
    }

    private func makeGenerateE2EData() -> ((Data?) -> JoinGroupCallE2E?)? {
        guard let keyPair = self.keyPair,
              let mappedKeyPair = TdKeyPair(keyId: keyPair.id, publicKey: keyPair.publicKey.data) else {
            return nil
        }
        let userId = self.joinAsPeerId.id._internalGetInt64Value()
        return { block -> JoinGroupCallE2E? in
            let resultBlock = block.flatMap { tdGenerateSelfAddBlock(mappedKeyPair, userId, $0) } ?? (block == nil ? tdGenerateZeroBlock(mappedKeyPair, userId) : nil)
            guard let resultBlock else {
                return nil
            }
            return JoinGroupCallE2E(publicKey: keyPair.publicKey, block: resultBlock)
        }
    }

    private func switchToTemporaryParticipantsContext(sourceContext: GroupCallParticipantsContext?, oldMyPeerId: PeerId) {
        let myPeerId = self.joinAsPeerId
        let accountContext = self.accountContext
        let myPeer = accountContext.account.postbox.transaction { transaction -> (Peer, CachedPeerData?)? in
            transaction.getPeer(myPeerId).map { ($0, transaction.getPeerCachedData(peerId: myPeerId)) }
        }
        let adminIds = self.callAdminIdsSignal(rawPeerId: self.peerId, permissionPeerId: self.peerId ?? self.streamPeerId)

        typealias Snapshot = (peer: (Peer, CachedPeerData?)?, state: GroupCallParticipantsContext.State?, speakers: Set<PeerId>, admins: Set<PeerId>)
        let snapshot: Signal<Snapshot, NoError>
        if let sourceContext, let initialState = sourceContext.immediateState {
            let temporary = accountContext.engine.calls.groupCall(peerId: self.peerId, myPeerId: myPeerId, id: sourceContext.id, reference: sourceContext.reference, state: initialState, previousServiceState: sourceContext.serviceState, e2eContext: self.e2eContext)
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
            if !participants.contains(where: { $0.id == .peer(myPeerId) }), let (peer, cachedData) = snapshot.peer {
                let defaultMute: GroupCallParticipantsContext.Participant.MuteState? = self.initialOutput.isMuted ? .init(canUnmute: true, mutedByYou: false) : nil
                participants.append(self.makeTemporaryLocalParticipant(myPeerId: myPeerId, peer: peer, cachedData: cachedData, defaultMuteState: defaultMute))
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
            let canManageCall = state.isCreator || snapshot.admins.contains(accountContext.account.peerId)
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
        guard !self.leaving && !self.markedAsCanBeRemoved else {
            return
        }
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
                usesStreamPlayer: GroupCallDredJoinGate.usesStreamPlayer(callIsStream: callInfo.isStream, isConference: self.isConference),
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

    private func makeMediaImpl(callInfo: GroupCallInfo) -> CurrentImpl {
        if GroupCallDredJoinGate.usesStreamPlayer(callIsStream: callInfo.isStream, isConference: self.isConference) {
            let player = self.streamPlayer ?? GroupCallStreamPlayer(account: self.account, rejoin: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, case .established = self.internalState else { return }
                    self.requestCall(movingFromBroadcastToRtc: false)
                }
            })
            if self.streamPlayer == nil {
                self.streamPlayer = player
                self.stateVersionValue += 1
            }
            return .stream(player)
        }
        if let context = self.genericCallContext {
            return .call(context)
        }
        let appConfiguration = self.accountContext.appConfiguration
        let prioritizeVP8 = appConfiguration.getBoolValue("macos_calls_prioritize_vp8", orElse: false)
        let dredSettings = self.resolvedDredSettings()
        let dredWeights = dredSettings.needsWeights ? (self.dredWeights ?? OpusDredWeightsLoader.shared.cachedWeights()) : nil
        Logger.shared.log("GroupCall", "Opus DRED: send \(dredSettings.fixedPacketLossPercent > 0 ? "\(dredSettings.fixedPacketLossPercent)%" : "off"), receive \(dredSettings.receiveEnabled ? "on" : "off") (server group_call_dred_loss: \(appConfiguration.data?[GroupCallDredSettings.lossAppConfigurationKey].flatMap { "\($0)" } ?? "absent"), weights: \(dredWeights.flatMap { "\($0.count) bytes" } ?? "none")\(OngoingGroupCallContext.supportsOpusDred ? "" : ", not in this build"))")
        let engineSelection = GroupCallEngineSelection.resolve(
            appConfigCustomEngine: GroupCallEngineSelection.appConfigSwitchIsOn(appConfiguration.data?[GroupCallEngineSelection.customEngineAppConfigurationKey]),
            isStream: self.isStream
        )
        self.engineSelection = engineSelection
        Logger.shared.log("GroupCall", engineSelection.buildsReferenceEngine(bridgeSupportsReferenceEngine: OngoingGroupCallContext.supportsReferenceEngine) ? "engine: reference" : "engine: custom\(self.isStream ? ", stream" : "")\(engineSelection.usesReferenceEngine ? ", reference selected but not in this build" : "")")
        let genericCallContext = OngoingGroupCallContext(
            inputDeviceId: devicesContext.currentMicroId ?? "",
            outputDeviceId: devicesContext.currentOutputId ?? "",
            audioSessionActive: .single(true),
            video: self.videoCapturer,
            requestMediaChannelDescriptions: { [weak self] ssrcs, completion in
                let disposable = MetaDisposable()
                Queue.mainQueue().async {
                    guard let self else { return }
                    disposable.set(self.requestMediaChannelDescriptions(ssrcs: ssrcs, completion: completion))
                }
                return disposable
            },
            rejoinNeeded: { [weak self] in
                Queue.mainQueue().async {
                    guard let strongSelf = self, case .established = strongSelf.internalState else {
                        return
                    }
                    strongSelf.requestCall(movingFromBroadcastToRtc: false)
                }
            },
            outgoingAudioBitrateKbit: nil,
            videoContentType: .generic,
            enableNoiseSuppression: false,
            disableAudioInput: self.isStream || self.isLiveStream,
            enableSystemMute: false,
            useReferenceImpl: engineSelection.usesReferenceEngine,
            prioritizeVP8: prioritizeVP8,
            logPath: discardedGroupCallLogPath,
            onMutedSpeechActivityDetected: { _ in },
            isConference: self.isConference,
            audioIsActiveByDefault: !self.initialOutput.isMuted,
            isStream: false,
            sharedAudioDevice: nil,
            encryptionContext: self.makeEncryptionContext(channelId: 0),
            broadcastPlayer: true,
            dredFixedPacketLossPercent: dredSettings.fixedPacketLossPercent,
            dredReceiveEnabled: dredSettings.receiveEnabled,
            opusDnnWeights: dredWeights
        )
        self.genericCallContext = genericCallContext
        if let incomingAudioHandler = self.incomingAudioHandler {
            genericCallContext.setIncomingAudioHandler(makeNativeIncomingAudioHandler(incomingAudioHandler))
        }
        genericCallContext.setRequestedVideoChannels(self.suspendVideoChannelRequests ? [] : self.requestedVideoChannels)
        self.settingsDisposable = (voiceCallSettings(self.sharedContext.accountManager) |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.genericCallContext?.setIsNoiseSuppressionEnabled(settings.noiseSuppression)
        })
        self.stateVersionValue += 1
        return .call(genericCallContext)
    }

    private func startJoiningCall(callInfo: GroupCallInfo) {
        let media = self.makeMediaImpl(callInfo: callInfo)

        self.joinDisposable.set((media.joinPayload
        |> distinctUntilChanged(isEqual: { $0.0 == $1.0 && $0.1 == $1.1 })
        |> deliverOnMainQueue).start(next: { [weak self] joinPayload, ssrc in
            guard let self else { return }
            let reference = self.initialCall?.reference ?? .id(id: callInfo.id, accessHash: callInfo.accessHash)
            self.currentLocalSsrc = ssrc
            self.requestDisposable.set((self.accountContext.engine.calls.joinGroupCall(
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
                    CallsCoreHooks.shared.notice(self.accountContext.window, "groupJoinFailed", [code], { _ in })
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

        self.audioLevelsDisposable.set((media.audioLevels |> deliverOnMainQueue).start(next: { [weak self] levels in
            guard let self else { return }
            let mapped = mapGroupCallAudioLevels(
                levels: levels.map { (GroupCallAudioLevelKey($0.0), $0.1, $0.2) },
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
            self.recordSsrcMapping(for: participant)
        }
        switch GroupCallJoinConnectionAction.resolve(connectionMode: joinCallResult.connectionMode, hasStreamPlayer: self.streamPlayer != nil) {
        case .rtc:
            self.currentConnectionMode = .rtc
            self.genericCallContext?.setConnectionMode(.rtc, keepBroadcastConnectedIfWasEnabled: false)
            self.genericCallContext?.setJoinResponse(payload: clientParams)
        case let .streamPlayerBroadcast(isExternalStream):
            self.currentConnectionMode = .broadcast
            let data = OngoingGroupCallContext.AudioStreamData(engine: self.accountContext.engine, callId: callInfo.id, accessHash: callInfo.accessHash, isExternalStream: isExternalStream)
            self.streamPlayer?.joined(data)
        case let .callContextBroadcast(isExternalStream):
            self.currentConnectionMode = .broadcast
            let data = OngoingGroupCallContext.AudioStreamData(engine: self.accountContext.engine, callId: callInfo.id, accessHash: callInfo.accessHash, isExternalStream: isExternalStream)
            self.genericCallContext?.setAudioStreamData(audioStreamData: data)
            self.genericCallContext?.setConnectionMode(.broadcast, keepBroadcastConnectedIfWasEnabled: false)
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
        stateValue.applyGroupCallState(initialState, adminIds: nil, accountPeerId: self.accountContext.account.peerId)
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

        let participantsContext = self.accountContext.engine.calls.groupCall(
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
                self.requestVideo(deviceId: video.capturer, source: video.source)
            }
            if let video = self.initialOutput.screencast {
                self.requestScreencast(deviceId: video.capturer, source: video.source)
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
                now: CACurrentMediaTime()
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
               let (myPeer, cachedData) = myPeerAndCachedData {
                participants.append(self.makeTemporaryLocalParticipant(
                    myPeerId: myPeerId,
                    peer: myPeer,
                    cachedData: cachedData,
                    defaultMuteState: GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false)
                ))
                participants.sort(by: { GroupCallParticipantsContext.Participant.compare(lhs: $0, rhs: $1, sortAscending: state.sortAscending) })
            }
            if let chatPeer {
                self.appendStreamChatPeerParticipant(chatPeer, to: &participants, sortAscending: state.sortAscending)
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
                self.recordSsrcMapping(for: participant)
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
                            self.genericCallContext?.setVolume(ssrc: ssrc, volume: volume)
                        }
                        if let presentationSsrc = participant.presentationDescription?.audioSsrc {
                            self.genericCallContext?.setVolume(ssrc: presentationSsrc, volume: volume)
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
            stateValue.applyGroupCallState(state, adminIds: adminIds, accountPeerId: self.accountContext.account.peerId)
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
        let participantsContext = self.accountContext.engine.calls.groupCall(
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

        let peerView: Signal<PeerView?, NoError>
        if let peerId = self.peerId {
            peerView = self.accountContext.account.postbox.peerView(id: peerId) |> map(Optional.init)
        } else {
            peerView = .single(nil)
        }

        self.participantsContextStateDisposable.set(combineLatest(queue: .mainQueue(),
            participantsContext.state,
            adminIds,
            self.myPeerSignal(myPeerId: myPeerId),
            self.streamChatPeerSignal(peerId: self.peerId, isStream: callInfo.isStream),
            peerView
        ).start(next: { [weak self] state, adminIds, myPeerAndCachedData, chatPeer, view in
            guard let self else { return }
            var participants: [GroupCallParticipantsContext.Participant] = []
            if let (myPeer, cachedData) = myPeerAndCachedData {
                participants.append(self.makeTemporaryLocalParticipant(
                    myPeerId: myPeerId,
                    peer: myPeer,
                    cachedData: cachedData,
                    defaultMuteState: GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false)
                ))
            }
            if let chatPeer {
                self.appendStreamChatPeerParticipant(chatPeer, to: &participants, sortAscending: state.sortAscending)
            }
            self.membersValue = PresentationGroupCallMembers(
                participants: participants,
                speakingParticipants: Set(),
                totalCount: state.totalCount,
                loadMoreToken: state.nextParticipantsFetchOffset
            )

            var stateValue = self.stateValue
            stateValue.applyGroupCallState(state, adminIds: adminIds, accountPeerId: self.accountContext.account.peerId, updateSubscribedToScheduled: false)
            stateValue.muteState = GroupCallParticipantsContext.Participant.MuteState(canUnmute: stateValue.canManageCall || !state.defaultParticipantsAreMuted.isMuted, mutedByYou: false)
            if let activeCall = (view?.cachedData as? CachedGroupData)?.activeCall ?? (view?.cachedData as? CachedChannelData)?.activeCall {
                stateValue.title = activeCall.title
            } else {
                stateValue.title = state.title
            }
            stateValue.scheduleTimestamp = self.isScheduledStarted ? nil : state.scheduleTimestamp
            self.stateValue = stateValue

            switch scheduledCallUpdateAction(serverScheduleTimestamp: state.scheduleTimestamp, isScheduledStarted: self.isScheduledStarted) {
            case .join:
                var activeCall = callInfo
                activeCall.participantCount = state.totalCount
                activeCall.title = state.title
                activeCall.scheduleTimestamp = nil
                activeCall.subscribedToScheduled = false
                activeCall.recordingStartTimestamp = nil
                activeCall.sortAscending = true
                activeCall.defaultParticipantsAreMuted = callInfo.defaultParticipantsAreMuted ?? state.defaultParticipantsAreMuted
                activeCall.messagesAreEnabled = state.messagesAreEnabled
                activeCall.isCreator = state.isCreator
                self.updateSessionState(internalState: .active(activeCall))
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

    private func requestMediaChannelDescriptions(ssrcs: Set<UInt32>, completion: @escaping ([OngoingGroupCallContext.MediaChannelDescription]) -> Void) -> Disposable {
        func extractMediaChannelDescriptions(remainingSsrcs: inout Set<UInt32>, participants: [GroupCallParticipantsContext.Participant], into result: inout [OngoingGroupCallContext.MediaChannelDescription]) {
            func consume(_ ssrc: UInt32, participant: GroupCallParticipantsContext.Participant) {
                guard remainingSsrcs.remove(ssrc) != nil, let peer = participant.peer else { return }
                result.append(.init(kind: .audio, peerId: peer.id.id._internalGetInt64Value(), audioSsrc: ssrc, videoDescription: nil))
            }

            for participant in participants {
                guard let audioSsrc = participant.ssrc else { continue }
                consume(audioSsrc, participant: participant)
                if let presentationSsrc = participant.presentationDescription?.audioSsrc {
                    consume(presentationSsrc, participant: participant)
                }
            }
        }

        var remainingSsrcs = ssrcs
        var result: [OngoingGroupCallContext.MediaChannelDescription] = []

        if let membersValue = self.membersValue {
            extractMediaChannelDescriptions(remainingSsrcs: &remainingSsrcs, participants: membersValue.participants, into: &result)
        }

        if !remainingSsrcs.isEmpty, let callInfo = self.internalState.callInfo {
            return (accountContext.engine.calls.getGroupCallParticipants(reference: .id(id: callInfo.id, accessHash: callInfo.accessHash), offset: "", ssrcs: Array(remainingSsrcs), limit: 100, sortAscending: callInfo.sortAscending)
            |> deliverOnMainQueue).start(next: { state in
                extractMediaChannelDescriptions(remainingSsrcs: &remainingSsrcs, participants: state.participants, into: &result)

                completion(result)
            })
        } else {
            completion(result)
            return EmptyDisposable
        }
    }

    
    private func startCheckingCallIfNeeded() {
        if self.checkCallDisposable != nil {
            return
        }
        if case let .established(callInfo, connectionMode, ssrc, _) = self.internalState, case .rtc = connectionMode {
            let checkSignal = accountContext.engine.calls.checkGroupCall(callId: callInfo.id, accessHash: callInfo.accessHash, ssrcs: [ssrc])
            
            self.checkCallDisposable = ((
                checkSignal
                |> castError(Bool.self)
                |> delay(4.0, queue: .mainQueue())
                |> mapToSignal { result -> Signal<Bool, Bool> in
                    var foundAll = true
                    for value in [ssrc] {
                        if !result.contains(value) {
                            foundAll = false
                            break
                        }
                    }
                    if foundAll {
                        return .fail(true)
                    } else {
                        return .single(true)
                    }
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
        self.genericCallContext?.stop(account: account, reportCallId: nil, debugLog: .init(nil))
        self.screencastCallContext?.stop(account: account, reportCallId: nil, debugLog: .init(nil))
        self._canBeRemoved.set(.single(true))
    }
    
    public func joinAsSpeakerIfNeeded(_ joinHash: String) {
        self.invite = joinHash
        if let muteState = self.stateValue.muteState, !muteState.canUnmute {
            requestCall(movingFromBroadcastToRtc: true)
        }
    }
    public func resetListenerLink() {
        self.participantsContext?.resetInviteLinks()
    }
    
    public func reconnect(as peerId: PeerId) {
        if peerId == self.joinAsPeerId {
            return
        }
        
        if self.stateValue.scheduleTimestamp != nil, let callPeerId = self.peerId {
            updateGroupCallJoinAsDisposable.set(accountContext.engine.calls.updateGroupCallJoinAsPeer(peerId: callPeerId, joinAs: peerId).start())
        }
        
        let _ = (self.accountContext.account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        }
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
        if let callInfo = self.internalState.callInfo, terminateIfPossible {
            self.leaveDisposable.set((accountContext.engine.calls.stopGroupCall(peerId: self.peerId, callId: callInfo.id, accessHash: callInfo.accessHash)
            |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.markAsCanBeRemoved()
            }, completed: { [weak self] in
                self?.markAsCanBeRemoved()
            }))
        } else {
            if let callInfo = self.internalState.callInfo, let source = self.currentLocalSsrc,
               let contexts = AppActions.perform(.callsCoreCachedGroupCallContexts, self.accountContext) {
                let accountContext = self.accountContext
                contexts.impl.with { impl in
                    impl.leaveInBackground(engine: accountContext.engine, id: callInfo.id, accessHash: callInfo.accessHash, source: source)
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
        
        
        
        switch self.isMutedValue {
        case .muted:
            self.setIsMuted(action: .unmuted)
        case .unmuted:
            self.setIsMuted(action: .muted(isPushToTalkActive: false))
        }
    }
    
    private func applyParticipantMuteState(_ muteState: GroupCallParticipantsContext.Participant.MuteState?) {
        if muteState?.canUnmute == false || self.stateValue.muteState?.canUnmute == false {
            self.muteActionVersion += 1
            self.isMutedValue = .muted(isPushToTalkActive: false)
            self.isMutedPromise.set(self.isMutedValue)
            self.genericCallContext?.setIsMuted(true)
            self.stateValue.muteState = muteState ?? GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false)
        } else if muteState != nil, self.isMutedValue == .unmuted {
            let _ = self.updateMuteState(peerId: self.joinAsPeerId, isMuted: false)
        }
    }

    public func setIncomingAudioHandler(_ handler: CallIncomingAudioHandler?) {
        self.incomingAudioHandler = handler
        self.genericCallContext?.setIncomingAudioHandler(makeNativeIncomingAudioHandler(handler))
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
            let isVisuallyMuted: Bool
            if case .muted = self.isMutedValue {
                isVisuallyMuted = true
            } else {
                isVisuallyMuted = false
            }
            _ = self.updateMuteState(peerId: self.joinAsPeerId, isMuted: isVisuallyMuted)
            self.genericCallContext?.setIsMuted(isEffectivelyMuted)
            self.stateValue.muteState = isVisuallyMuted ? .init(canUnmute: true, mutedByYou: false) : nil

            if !isEffectivelyMuted {
                if let id = self.devicesContext.currentMicroId {
                    self.genericCallContext?.switchAudioInput(id)
                }
                if let id = self.devicesContext.currentOutputId {
                    self.genericCallContext?.switchAudioOutput(id)
                }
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
    
    private func requestScreencast(deviceId: OngoingCallVideoCapturer, source: VideoSourceMac) {
        guard !self.leaving, !self.markedAsCanBeRemoved, self.screencastCallContext == nil, self.genericCallContext != nil, let engineSelection = self.engineSelection, let callInfo = self.internalState.callInfo else {
            return
        }
        self.screencastRequestDisposable.set(nil)
        self.screenCapturer = deviceId
        
        self.stateValue.sources.screencast = source
        
        self.screenCapturer?.setOnFatalError({ [weak self] in
            self?.mustStopSharing?()
        })
        
        self.screenCapturer?.setOnPause({ [weak self] paused in
            guard let self else { return }
            self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: nil, isVideoPaused: false, isPresentationPaused: paused)
        })
        
        let screencastCallContext = OngoingGroupCallContext(audioSessionActive: .single(true), video: self.screenCapturer, requestMediaChannelDescriptions: { _, completion in
            completion([])
            return EmptyDisposable
        },
            rejoinNeeded: {},
            outgoingAudioBitrateKbit: nil,
            videoContentType: .screencast,
            enableNoiseSuppression: false,
            disableAudioInput: true,
            enableSystemMute: false,
            useReferenceImpl: engineSelection.shareUsesReferenceEngine,
            prioritizeVP8: false,
            logPath: discardedGroupCallLogPath,
            onMutedSpeechActivityDetected: { _ in },
            isConference: false,
            audioIsActiveByDefault: false,
            isStream: false,
            sharedAudioDevice: nil,
            encryptionContext: self.makeEncryptionContext(channelId: 1)
        )

        self.screencastCallContext = screencastCallContext

        self.screencastJoinDisposable.set((screencastCallContext.joinPayload
        |> distinctUntilChanged(isEqual: ==)
        |> deliverOnMainQueue).start(next: { [weak self, weak screencastCallContext] joinPayload, _ in
            guard let strongSelf = self, let screencastCallContext, strongSelf.screencastCallContext === screencastCallContext else {
                return
            }

            strongSelf.screencastRequestDisposable.set((strongSelf.accountContext.engine.calls.joinGroupCallAsScreencast(
                callId: callInfo.id,
                accessHash: callInfo.accessHash,
                joinPayload: joinPayload
            )
            |> deliverOnMainQueue).start(next: { [weak self, weak screencastCallContext] joinCallResult in
                guard let strongSelf = self, let screencastCallContext, strongSelf.screencastCallContext === screencastCallContext else {
                    return
                }
                let clientParams = joinCallResult.jsonParams

                screencastCallContext.setConnectionMode(.rtc, keepBroadcastConnectedIfWasEnabled: false)
                screencastCallContext.setJoinResponse(payload: clientParams)
                                
                strongSelf.stateValue.presentationEndpointId = joinCallResult.endpointId

            }, error: { [weak self, weak screencastCallContext] _ in
                guard let strongSelf = self, let screencastCallContext, strongSelf.screencastCallContext === screencastCallContext else {
                    return
                }
                strongSelf.disableScreencast()
                strongSelf.mustStopSharing?()
            }))
        }))
        
    }

    
    public func requestScreencast(deviceId: String, source: VideoSourceMac) {
        guard self.screencastCallContext == nil, self.genericCallContext != nil, self.engineSelection != nil else {
            return
        }

        let screenCapturer = OngoingCallVideoCapturer(deviceId)
        requestScreencast(deviceId: screenCapturer, source: source)
    }
    
    public func disableScreencast() {
        self.screencastRequestDisposable.set(nil)
        
        self.stateValue.presentationEndpointId = nil
        if let screencastCallContext = self.screencastCallContext {
            self.screencastJoinDisposable.set(nil)
            self.screencastCallContext = nil
            screencastCallContext.disableVideo()
            screencastCallContext.stop(account: account, reportCallId: nil, debugLog: .init(nil))

            if let callInfo = self.internalState.callInfo {
                self.screencastJoinDisposable.set(accountContext.engine.calls.leaveGroupCallAsScreencast(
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

    private func requestVideo(deviceId: OngoingCallVideoCapturer, source: VideoSourceMac) {
        guard !self.leaving && !self.markedAsCanBeRemoved else {
            return
        }
        self.videoCapturer = deviceId

        self.videoCapturer?.setOnFatalError({ [weak self] in
            self?.mustStopVideo?()
        })
        self.hasVideo = true
        self.genericCallContext?.requestVideo(deviceId)
        self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: false, isVideoPaused: false, isPresentationPaused: nil)

        self.stateValue.sources.video = source
    }

    
    public func requestVideo(deviceId: String, source: VideoSourceMac) {
        if self.videoCapturer != nil {
            return
        }

        let videoCapturer = OngoingCallVideoCapturer(deviceId)
        self.requestVideo(deviceId: videoCapturer, source: source)
    }
    
    public func disableVideo() {
        self.hasVideo = false
        if let _ = self.videoCapturer {
            self.videoCapturer = nil
            self.genericCallContext?.disableVideo()
            self.participantsContext?.updateVideoState(peerId: self.joinAsPeerId, isVideoMuted: true, isVideoPaused: false, isPresentationPaused: nil)
        }
        self.stateValue.sources.video = nil
    }

    
    public func setVolume(peerId: PeerId, volume: Int32, sync: Bool) {
        var found = false
        for (ssrc, mapping) in self.ssrcMapping {
            if mapping.peerId == peerId {
                self.genericCallContext?.setVolume(ssrc: ssrc, volume: Double(volume) / 10000.0)
                found = true
            }
        }
        if found && sync {
            self.participantsContext?.updateMuteState(peerId: peerId, muteState: nil, volume: volume, raiseHand: nil)
        }
        
    }

    private var requestedVideoChannels: [OngoingGroupCallContext.VideoChannel] = []
    private var suspendVideoChannelRequests: Bool = false
    
    public func setSuspendVideoChannelRequests(_ value: Bool) {
        if CallsCoreHooks.shared.isCallVideoOptimized(), self.suspendVideoChannelRequests != value {
            self.suspendVideoChannelRequests = value
            self.genericCallContext?.setRequestedVideoChannels(value ? [] : self.requestedVideoChannels)
        }
    }
    
    public func setRequestedVideoList(items: [PresentationGroupCallRequestedVideo]) {
        guard self.requestedVideoChannels != items else { return }
        self.requestedVideoChannels = items
        if !self.suspendVideoChannelRequests {
            self.genericCallContext?.setRequestedVideoChannels(items)
        }
    }

    
    public func updateMuteState(peerId: PeerId, isMuted: Bool) -> GroupCallParticipantsContext.Participant.MuteState? {
        let muteState: GroupCallParticipantsContext.Participant.MuteState?
        let isLocal = peerId == self.joinAsPeerId
        if isMuted {
            let canManage = self.stateValue.canManageCall
            let isLocalOnly = !isLocal && !canManage && !self.stateValue.adminIds.contains(self.accountContext.account.peerId)
            if isLocalOnly {
                self.setVolume(peerId: peerId, volume: 0, sync: false)
            }
            let canUnmute = isLocal || !canManage || self.stateValue.adminIds.contains(peerId)
            muteState = .init(canUnmute: canUnmute, mutedByYou: isLocalOnly)
        } else if isLocal {
            muteState = nil
        } else if self.stateValue.canManageCall || self.stateValue.adminIds.contains(self.accountContext.account.peerId) {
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
        guard !self.leaving && !self.markedAsCanBeRemoved else {
            return
        }
        self.currentConnectionMode = .none
        self.genericCallContext?.setConnectionMode(.none, keepBroadcastConnectedIfWasEnabled: movingFromBroadcastToRtc)
                
        self.internalState = .requesting
        self.internalStatePromise.set(.single(.requesting))
        self.isCurrentlyConnecting = nil
        
        enum CallError {
            case generic
        }
        
        let currentCall: Signal<GroupCallInfo?, CallError>
        if let initialCall = self.initialCall {
            currentCall = accountContext.engine.calls.getCurrentGroupCall(reference: initialCall.reference)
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
    
    
    public func invitePeer(_ peerId: PeerId, isVideo: Bool = false) -> Bool {
        if self.isConference {
            
            guard let initialCall = self.initialCall else {
                return false
            }
            
            if self.conferenceInvitationContexts[peerId] != nil {
                return false
            }
            var onStateUpdated: ((PendingConferenceInvitationContext.State) -> Void)?
            var onEnded: ((Bool) -> Void)?
            var didEndAlready = false
            let invitationContext = PendingConferenceInvitationContext(
                engine: self.accountContext.engine,
                reference: initialCall.reference,
                peerId: peerId,
                isVideo: isVideo,
                onStateUpdated: { state in
                    onStateUpdated?(state)
                },
                onEnded: { success in
                    didEndAlready = true
                    onEnded?(success)
                },
                onError: { [weak self] error in
                    self?.invitationErrorsPipe.putNext(error)
                }
            )
            if !didEndAlready {
                conferenceInvitationContexts[peerId] = invitationContext
                if !self.invitedPeersValue.contains(where: { $0.id == peerId }) {
                    self.invitedPeersValue.append(PresentationGroupCallInvitedPeer(id: peerId, state: .requesting))
                }
                onStateUpdated = { [weak self] _ in
                    guard let self else {
                        return
                    }
                    if let index = self.invitedPeersValue.firstIndex(where: { $0.id == peerId }) {
                        self.invitedPeersValue[index].state = .ringing
                    }
                }
                onEnded = { [weak self, weak invitationContext] success in
                    guard let self, let invitationContext else {
                        return
                    }
                    if self.conferenceInvitationContexts[peerId] === invitationContext {
                        self.conferenceInvitationContexts.removeValue(forKey: peerId)
                        
                        if success {
                            if let index = self.invitedPeersValue.firstIndex(where: { $0.id == peerId }) {
                                self.invitedPeersValue[index].state = .connecting
                            }
                        } else {
                            self.invitedPeersValue.removeAll(where: { $0.id == peerId })
                        }
                    }
                }
            }
            
            return true

        } else {
            guard let callInfo = self.internalState.callInfo, !self.invitedPeersValue.contains(where: { $0.id == peerId }) else {
                return false
            }
            
            var updatedInvitedPeers = self.invitedPeersValue
            updatedInvitedPeers.insert(PresentationGroupCallInvitedPeer(id: peerId, state: nil), at: 0)
            self.invitedPeersValue = updatedInvitedPeers
            
            let _ = self.accountContext.engine.calls.inviteToGroupCall(callId: callInfo.id, accessHash: callInfo.accessHash, peerId: peerId).start()
            
            return true
        }
    }
    
    public func kickPeer(id: EnginePeer.Id) {
        if self.isConference {
            self.removedPeer(id)
            self.e2eContext?.kickPeer(id: id)
        }
    }

    
    public func removedPeer(_ peerId: PeerId) {
        var updatedInvitedPeers = self.invitedPeersValue
        updatedInvitedPeers.removeAll(where: { $0.id == peerId})
        self.invitedPeersValue = updatedInvitedPeers
        
        if let conferenceInvitationContext = self.conferenceInvitationContexts[peerId] {
            self.conferenceInvitationContexts.removeValue(forKey: peerId)
            if let messageId = conferenceInvitationContext.messageId {
                self.accountContext.engine.account.callSessionManager.dropOutgoingConferenceRequest(messageId: messageId)
            }
        }

    }
    
    public func updateTitle(_ title: String, force: Bool) {
        guard let callInfo = self.internalState.callInfo else {
            return
        }
        self.stateValue.title = title.isEmpty ? nil : title
        
        var signal = accountContext.engine.calls.editGroupCallTitle(callId: callInfo.id, accessHash: callInfo.accessHash, title: title)
        if !force {
            signal = signal |> delay(0.2, queue: .mainQueue())
        }
        updateTitleDisposable.set(signal.start())
    }
    
    public var inviteLinks: Signal<GroupCallInviteLinks?, NoError> {
        let engine = self.accountContext.engine
        let initialCall = self.initialCall
        let isConference = self.isConference

        return self.state
        |> map { $0.myPeerId }
        |> distinctUntilChanged
        |> mapToSignal { [weak self] _ -> Signal<GroupCallInviteLinks?, NoError> in
            guard let self else { return .complete() }
            return self.internalStatePromise.get()
            |> filter { $0.callInfo != nil }
            |> mapToSignal { state -> Signal<GroupCallInviteLinks?, NoError> in
                guard let callInfo = state.callInfo else { return .complete() }
                let reference = initialCall?.reference ?? .id(id: callInfo.id, accessHash: callInfo.accessHash)
                return engine.calls.groupCallInviteLinks(reference: reference, isConference: isConference)
            }
        }
    }
    
    private var currentMyAudioLevelTimestamp: Double = 0.0
    private var isSendingTyping: Bool = false
    
    
    private func restartMyAudioLevelTimer() {
        self.myAudioLevelTimer?.invalidate()
        
        guard let peerId = self.peerId else {
            return
        }

        let myAudioLevelTimer = SwiftSignalKit.Timer(timeout: 0.1, repeat: false, completion: { [weak self] in
            guard let self else { return }
            self.myAudioLevelTimer = nil
            
            let timestamp = CACurrentMediaTime()
            
            let shouldBeSendingTyping = timestamp < self.currentMyAudioLevelTimestamp + 1.0
            if shouldBeSendingTyping {
                self.restartMyAudioLevelTimer()
            }
            if shouldBeSendingTyping != self.isSendingTyping {
                self.isSendingTyping = shouldBeSendingTyping
                if shouldBeSendingTyping {
                    self.typingDisposable.set(self.accountContext.account.acquireLocalInputActivity(peerId: PeerActivitySpace(peerId: peerId, category: .voiceChat), activity: .speakingInGroupCall(timestamp: 0)))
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
            self.currentMyAudioLevelTimestamp = CACurrentMediaTime()
            
            if self.myAudioLevelTimer == nil {
                self.restartMyAudioLevelTimer()
            }
        }
    }
    
    public func updateDefaultParticipantsAreMuted(isMuted: Bool) {
        self.participantsContext?.updateDefaultParticipantsAreMuted(isMuted: isMuted)
    }
    
    private final class SharedVideoSource {
        weak var value: AnyObject?
        weak var context: OngoingGroupCallContext?
        init(_ value: AnyObject, context: OngoingGroupCallContext) {
            self.value = value
            self.context = context
        }
    }
    private var sharedVideoSources: [String: SharedVideoSource] = [:]
    
    private func sharedVideoSource(context: OngoingGroupCallContext, endpointId: String, videoMode: GroupCallVideoMode) -> AnyObject? {
        self.sharedVideoSources = self.sharedVideoSources.filter { $0.value.value != nil && $0.value.context != nil }
        let key = "\(videoMode)-\(endpointId)"
        if CallsCoreHooks.shared.isCallVideoOptimized(), let current = self.sharedVideoSources[key], current.context === context, let value = current.value {
            return value
        }
        guard let source = CallsCoreHooks.shared.makeMetalVideoSource(context.video(endpointId: endpointId)) else {
            return nil
        }
        self.sharedVideoSources[key] = SharedVideoSource(source, context: context)
        return source
    }
    
    public func makeVideoView(endpointId: String, videoMode: GroupCallVideoMode, completion: @escaping (PresentationCallVideoView?) -> Void) {
        if endpointId == "unified", let streamPlayer = self.streamPlayer {
            completion(streamPlayer.makeVideoView())
            return
        }
        let context: OngoingGroupCallContext?
        switch videoMode {
        case .video:
            context = self.genericCallContext
        case .screencast:
            context = self.screencastCallContext
        }
        
        guard let context = context else {
            completion(nil)
            return
        }
        
#if arch(arm64)
        let useMetal = self.supportsMetalVideo
#else
        let useMetal = self.supportsMetalVideo && !self.isConference && context === self.genericCallContext
#endif
        if useMetal, let source = self.sharedVideoSource(context: context, endpointId: endpointId, videoMode: videoMode), let videoView = CallsCoreHooks.shared.makeMetalVideoView(source) {
            completion(videoView)
            return
        }
        context.makeIncomingVideoView(endpointId: endpointId, requestClone: false, completion: { view, _ in
            guard let view else {
                completion(nil)
                return
            }
            let setOnOrientationUpdated = view.setOnOrientationUpdated
            let setOnIsMirroredUpdated = view.setOnIsMirroredUpdated
            completion(PresentationCallVideoView(
                holder: view,
                view: view.view,
                setOnFirstFrameReceived: view.setOnFirstFrameReceived,
                getOrientation: { [weak view] in view.map { PresentationCallVideoView.Orientation($0.getOrientation()) } ?? .rotation0 },
                getAspect: { [weak view] in view?.getAspect() ?? 0 },
                setVideoContentMode: { [weak view] in view?.setVideoContentMode($0) },
                setOnOrientationUpdated: { handler in
                    setOnOrientationUpdated { handler?(PresentationCallVideoView.Orientation($0), $1) }
                },
                setOnIsMirroredUpdated: { handler in setOnIsMirroredUpdated { handler?($0) } },
                setIsPaused: { [weak view] in view?.setIsPaused($0) },
                renderToSize: { [weak view] in view?.renderToSize($0, $1) }
            ))
        })
    }

    public func loadMore() {
        if let token = self.membersValue?.loadMoreToken {
            self.participantsContext?.loadMore(token: token)
        }
    }
    public func startScheduled() {
        guard case let .active(callInfo) = self.internalState else {
            return
        }
        
        guard let peerId = self.peerId else {
            return
        }

        
        self.isScheduledStarted = true
        self.stateValue.scheduleTimestamp = nil
        
        self.startDisposable.set((accountContext.engine.calls.startScheduledGroupCall(peerId: peerId, callId: callInfo.id, accessHash: callInfo.accessHash)
        |> deliverOnMainQueue).start(next: { [weak self] callInfo in
            guard let self else { return }
            self.updateSessionState(internalState: .active(callInfo))
        }, error: { [weak self] _ in
            guard let self else {
                return
            }
            self.isScheduledStarted = false
            self.stateValue.scheduleTimestamp = callInfo.scheduleTimestamp
            self.requestCall(movingFromBroadcastToRtc: false)
        }))
    }
        
    public func toggleScheduledSubscription(_ subscribe: Bool) {
        guard case let .active(callInfo) = self.internalState, callInfo.scheduleTimestamp != nil, self.peerId != nil else {
            return
        }
        
        guard let peerId = self.peerId else {
            return
        }
        
        self.stateValue.subscribedToScheduled = subscribe
        
        self.subscribeDisposable.set((accountContext.engine.calls.toggleScheduledGroupCallSubscription(peerId: peerId, reference: .id(id: callInfo.id, accessHash: callInfo.accessHash), subscribe: subscribe)
        |> deliverOnMainQueue).start())
    }
    
    public func sendMessage(text: String, entities: [MessageTextEntity], paidStars: Int64?) {
        if let messagesContext = self.messagesContext {
            messagesContext.send(fromId: stateValue.defaultSendAs ?? stateValue.myPeerId, isAdmin: self.stateValue.adminIds.contains(stateValue.myPeerId), randomId: nil, text: text, entities: entities, paidStars: paidStars)
        }
    }
    
    public func sendStars(amount: Int64) {
        if let messagesContext = self.messagesContext {
            messagesContext.sendStars(fromId: stateValue.defaultSendAs ?? stateValue.myPeerId, isAdmin: self.stateValue.adminIds.contains(stateValue.myPeerId), amount: amount, delay: true)
        }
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

    
    public func setDefaultSendAs(_ peerId: PeerId?) {
        self.stateValue.defaultSendAs = peerId
    }

    public func updateMessagesEnabled(isEnabled: Bool) {
        self.participantsContext?.updateMessagesEnabled(isEnabled: isEnabled, sendPaidMessageStars: nil)
    }
    
}


private extension PresentationCallVideoView.Orientation {
    init(_ orientation: OngoingCallVideoOrientation) {
        switch orientation {
        case .rotation0: self = .rotation0
        case .rotation90: self = .rotation90
        case .rotation180: self = .rotation180
        case .rotation270: self = .rotation270
        }
    }
}
