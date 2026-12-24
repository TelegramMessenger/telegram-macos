import FoundationUtils
import Foundation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore

public class GroupCallRoom {
    public typealias Update = (Value) -> Void
    public typealias Watch = (@escaping Update) -> () -> Void
    public typealias Binding = (String, () -> Void, ([PeerId]) -> Signal<[PeerId: Peer], NoError>, (PeerId) -> Signal<PeerView, NoError>)
    public typealias Register = (PeerId?, @escaping (Int, @escaping Update) -> () -> Void, @escaping Watch, @escaping Watch, @escaping (String, [Value]) -> Void, @escaping (PeerId, PeerId) -> Void) -> Binding

    private let session: GroupCallSession
    public var disableSounds = false
    let actions = DisposableSet()
    let shownVideos = ValuePromise<[GroupCallActiveVideo]>([], ignoreRepeated: true)
    private(set) var facts: GroupCallFacts?
    private(set) var newestMessages = 0
    private(set) var binding: Binding?
    private(set) var isStopped = false
    private var isStarted = false
    var size = CGSize()

    private let openedAt = Date().timeIntervalSince1970
    private let messages = ValuePromise<[GroupCallMessagesContext.Message]>([], ignoreRepeated: true)
    private let invitationFailureDisposable = MetaDisposable()
    private var invitationFailures = ConferenceInvitationFailureBatch()
    private var invitationLink: String?
    private var subscribers: [Int: Update] = [:]
    private var levelSubscribers: [Int: Update] = [:]
    private var nextSubscriberId = 0
    private var published: Value?

    init(_ session: GroupCallSession) { self.session = session }

    deinit { binding?.1() }

    var isReady: Bool { true }
    var isVisible: Signal<Bool, NoError> { .single(true) }
    var isFullScreen: Signal<Bool, NoError> { .single(false) }

    @discardableResult
    func handle(_ event: String, _ arguments: [Value] = []) -> Bool { false }
    func willStart() {}
    func didStart() {}
    func didStop() {}
    func present(_ facts: GroupCallFacts) {}

    func leave(terminate: Bool) { _ = session.leave(terminateIfPossible: terminate).start() }
    func toggleSpeaker() { session.toggleIsMuted() }
    func ban(_ peer: PeerId, _ member: PeerId) {
        _ = session.engine.peers.updateChannelMemberBannedRights(peerId: peer, memberId: member, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).start()
    }

    func open(_ register: Register) -> String {
        let binding = register(session.peerId, { [weak self] in self?.subscribe(messages: $0, update: $1) ?? {} }, { [weak self] in self?.subscribeLevels($0) ?? {} }, { [weak self] in self?.subscribeConnection($0) ?? {} },
                               { [weak self] in self?.perform($0, $1) }, { [weak self] in self?.ban($0, $1) })
        self.binding = binding
        return binding.0
    }

    func peer(_ arguments: [Value]) -> PeerId? { arguments.first?.asString.flatMap(Int64.init).map { PeerId($0) } }

    func perform(_ name: String, _ arguments: [Value]) {
        switch name {
        case "leave": leave(terminate: arguments.first?.isTruthy ?? false)
        case "toggleSpeaker": toggleSpeaker()
        case "raiseHand": arguments.first?.isTruthy == true ? session.raiseHand() : session.lowerHand()
        case "startVoiceChat": session.startScheduled()
        case "toggleReminder": session.toggleScheduledSubscription(arguments.first?.isTruthy ?? false)
        case "stopRecording": session.setShouldBeRecording(false, title: nil, videoOrientation: nil)
        case "invitePeer": peer(arguments).map { _ = session.invitePeer($0) }
        case "mutePeer": if arguments.count == 2, let id = peer(arguments) { _ = session.updateMuteState(peerId: id, isMuted: arguments[1].isTruthy) }
        case "setVolume":
            if arguments.count == 3, let id = peer(arguments), let volume = arguments[1].asInt.flatMap(Int32.init(exactly:)) { session.setVolume(peerId: id, volume: volume, sync: arguments[2].isTruthy) }
        case "removeFromCall": peer(arguments).map(session.removedPeer)
        case "discardInvite": peer(arguments).map(session.kickPeer)
        case "sendMessage":
            let text = arguments.first?.asString ?? ""
            session.sendMessage(text: text, entities: LoomInputRichText.messageEntities(text, arguments.count > 1 ? arguments[1] : .list([])), paidStars: nil)
        case "loadMore": session.loadMore()
        default: break
        }
    }

    private func subscribe(messages: Int, update: @escaping Update) -> () -> Void {
        newestMessages = messages
        nextSubscriberId += 1
        let id = nextSubscriberId
        subscribers[id] = update
        startIfNeeded()
        published.map(update)
        return { [weak self] in
            guard let self else { return }
            self.subscribers.removeValue(forKey: id)
            if self.subscribers.isEmpty { self.stop() }
        }
    }

    private func subscribeConnection(_ update: @escaping Update) -> () -> Void {
        var revision = 0
        let disposable = combineLatest(queue: .mainQueue(), session.state, session.isMuted, session.canBeRemoved).start(next: { [weak self] state, _, canBeRemoved in
            revision += 1
            update(.record([
                "revision": .int(revision),
                "networkState": .string(state.networkState == .connected ? "connected" : "connecting"),
                "scheduled": .bool(state.scheduleTimestamp != nil),
                "canBeRemoved": .bool(canBeRemoved),
                "disableSounds": .bool(self?.disableSounds ?? true),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeLevels(_ update: @escaping Update) -> () -> Void {
        nextSubscriberId += 1
        let id = nextSubscriberId
        levelSubscribers[id] = update
        return { [weak self] in self?.levelSubscribers.removeValue(forKey: id) }
    }

    func startIfNeeded() {
        guard !isStarted, !isStopped, isReady, !subscribers.isEmpty else { return }
        isStarted = true
        willStart()
        followInvitations()
        followState()
        didStart()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        invitationFailureDisposable.dispose()
        _ = invitationFailures.take()
        session.setSuspendVideoChannelRequests(true)
        actions.dispose()
        didStop()
    }

    private func followInvitations() {
        actions.add((session.inviteLinks |> deliverOnMainQueue).start(next: { [weak self] in self?.invitationLink = $0?.listenerLink }))
        actions.add((session.invitationErrors |> deliverOnMainQueue).start(next: { [weak self] error in
            guard let self, !self.isStopped else { return }
            guard case let .privacy(peer?) = error else { return _ = self.handle("notice", [.string("unknownError")]) }
            self.invitationFailures.append(peer)
            self.invitationFailureDisposable.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in self?.presentInvitationFailures() }))
        }))
    }

    private func presentInvitationFailures() {
        let peers = invitationFailures.take()
        guard !isStopped, !peers.isEmpty else { return }
        handle("invitationsRestricted", [
            .list(peers.map { .record(["id": .string("\($0.id.toInt64())"), "name": .string($0._asPeer().compactDisplayTitle)]) }),
            .string(invitationLink ?? ""),
        ])
    }

    private func followState() {
        guard let (_, _, invitedPeers, peerView) = binding else { return }
        let session = session
        actions.add((session.messagesState |> deliverOnMainQueue).start(next: { [messages] in messages.set($0.messages) }))
        actions.add((isVisible |> deliverOnMainQueue).start(next: { [weak session] in session?.setSuspendVideoChannelRequests(!$0) }))

        let ownLevel = combineLatest(isVisible, (.single(Float(0)) |> then(session.myAudioLevel)))
            |> map { $0 ? $1 : 0 }
            |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) }
            |> distinctUntilChanged |> deliverOnMainQueue
        let levels = combineLatest(isVisible, session.audioLevels)
            |> map { visible, values -> [PeerId: Float] in visible ? Dictionary(values.map { ($0.0, $0.2) }, uniquingKeysWith: { _, last in last }) : [:] }
            |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) }
            |> deliverOnMainQueue
        actions.add(combineLatest(queue: .mainQueue(), ownLevel, levels).start(next: { [weak self] own, others in
            let peers = Dictionary(uniqueKeysWithValues: others.map { ("\($0.key.toInt64())", Value.double(Double($0.value))) })
            self?.levelSubscribers.values.forEach { $0(.record(["own": .double(Double(own)), "peers": .record(LoomRecord(peers))])) }
        }))

        let invited: Signal<[(Peer, PresentationGroupCallInvitedPeer)], NoError> = session.invitedPeers |> mapToSignal { invited in
            invitedPeers(invited.map(\.id)) |> map { peers in invited.compactMap { item in peers[item.id].map { ($0, item) } } }
        }
        let account: Signal<(Peer, String?), NoError> = session.joinAsPeerIdValue |> mapToSignal { id in
            peerView(id) |> mapToSignal { view -> Signal<(Peer, String?), NoError> in
                guard let peer = peerViewMainPeer(view) else { return .complete() }
                return .single((peer, (view.cachedData as? CachedChannelData)?.about ?? (view.cachedData as? CachedUserData)?.about))
            }
        }
        let chat: Signal<PeerView?, NoError> = session.peerId.map { peerView($0) |> map(Optional.init) } ?? .single(nil)
        let screen = combineLatest(queue: .mainQueue(), isFullScreen, shownVideos.get(), messages.get(), session.e2eEncryptionKeyHash)
        let facts = combineLatest(queue: .mainQueue(), session.state, session.isMuted, session.members, invited, session.summaryState, chat, account, screen) |> map { state, isMuted, members, invited, summary, chat, account, screen in
            GroupCallFacts(
                state: state, isMuted: isMuted, members: members, invited: invited.map { ($0.0, $0.1.state) }, summary: summary,
                chatPeer: chat.flatMap { peerViewMainPeer($0) }, account: account, activeVideos: screen.1,
                encryptionKeyEmoji: screen.3.map { callKeyEmoji(Data($0.prefix(32))) } ?? [],
                messages: screen.2, windowIsFullscreen: screen.0
            )
        }
        actions.add((facts |> deliverOnMainQueue).start(next: { [weak self] in
            self?.present($0)
            self?.facts = $0
            self?.publish()
        }))
    }

    var hostRecord: LoomRecord { ["windowPinned": false, "windowShown": true, "reactionsReady": false, "captions": [], "captionStatus": "unavailable"] }

    func publish() {
        guard let facts else { return }
        let configuration = session.configuration
        var record = facts.record
        for (key, value) in hostRecord { record[key] = value }
        record["width"] = .double(Double(size.width))
        record["height"] = .double(Double(size.height))
        record["hasChat"] = .bool(session.peerId != nil)
        record["callStartedAt"] = .double(openedAt)
        record["videoLimit"] = .int((configuration.data?["groupcall_video_participants_max"] as? Double).flatMap(Int.init(exactly:)) ?? 30)
        record["conferenceLimit"] = .int(Int(configuration.getGeneralValue("conference_call_size_limit", orElse: 10)))
        record["messageLimit"] = .int(Int(configuration.getGeneralValue("group_call_message_length_limit", orElse: 128)))
        record["messages"] = .list(facts.messages.suffix(newestMessages).map { GroupCallFacts.messageRecord($0) })
        let value = Value.record(record)
        guard value != published else { return }
        published = value
        subscribers.values.forEach { $0(value) }
    }

    func resize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        publish()
    }
}

extension GroupCallSession {
    public var barFacts: Signal<LoomRecord, NoError> {
        let summary = summaryState |> filter { $0 != nil } |> map { $0! }
        return combineLatest(queue: .mainQueue(), state, isMuted, summary, Signal<Peer?, NoError>.single(peer), members) |> map { state, isMuted, summary, peer, members -> LoomRecord in
            let top: [Value] = summary.topParticipants.compactMap(\.peer).map { peer in
                .record(["name": .string(peer._asPeer().compactDisplayTitle), "speaking": .bool(members?.speakingParticipants.contains(peer.id) ?? false)])
            }
            return [
                "group": true,
                "callTitle": state.title.map(Value.string) ?? .null,
                "chatTitle": peer.map { .string($0.displayTitle) } ?? .null,
                "connected": .bool(state.networkState == .connected),
                "schedule": state.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
                "top": .list(top),
                "count": .int(summary.participantCount),
                "isStream": .bool(state.isStream),
                "muted": .bool(isMuted),
                "canUnmute": .bool(state.muteState?.canUnmute ?? true),
            ]
        }
    }

    public func barLevel(isVisible: Signal<Bool, NoError>) -> Signal<Float, NoError> {
        combineLatest(isVisible, .single([]) |> then(audioLevels))
            |> map { isVisible, audioLevels -> Float in
                guard isVisible, !audioLevels.isEmpty else { return 0 }
                let level = audioLevels.reduce(0) { $0 + $1.2 } / Float(audioLevels.count)
                return (level * 50).rounded() / 50
            }
            |> distinctUntilChanged
    }
}
