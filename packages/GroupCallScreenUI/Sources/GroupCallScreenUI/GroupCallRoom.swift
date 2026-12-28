import InputView
import FoundationUtils
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

protocol GroupCallPicture: AnyObject {
    var isNative: Bool { get }
    var isMirrored: Bool { get }
    var onMirrored: ((Bool) -> Void)? { get set }
}

public class GroupCallRoom: LoomPageBackend {
    public typealias Update = (Value) -> Void

    private let session: GroupCallSession
    public var disableSounds = false
    let actions = DisposableSet()
    private let videoRequests = ValuePromise<[GroupCallVideoRequest]>([], ignoreRepeated: true)
    private let shownVideos = ValuePromise<[GroupCallActiveVideo]>([], ignoreRepeated: true)
    private var videos: [(shown: GroupCallActiveVideo, picture: GroupCallPicture)] = [] {
        didSet { DispatchQueue.main.async { [shownVideos, shown = videos.map(\.shown)] in shownVideos.set(shown) } }
    }
    private var nextVideoOrder = 0
    private var reactions: [AvailableReactions.Reaction] = []
    private var offered: [RecentReactionItem] = []
    private(set) var facts: GroupCallFacts?
    private(set) var newestMessages = 0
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

    var isReady: Bool { true }
    var isVisible: Signal<Bool, NoError> { .single(true) }
    var isFullScreen: Signal<Bool, NoError> { .single(false) }

    @discardableResult
    func handle(_ event: String, _ arguments: [Value] = []) -> Bool { false }
    func willStart() {}
    func didStart() {}
    func didStop() {}
    func present(_ facts: GroupCallFacts) {}
    func makePicture(_ request: GroupCallVideoRequest, _ mode: GroupCallActiveVideo.Mode, beside other: GroupCallPicture?) -> GroupCallPicture? { nil }
    func place(_ rect: CGRect) -> CGRect { rect }
    func pickPeople(excluding: Set<PeerId>, limit: Int, _ done: @escaping ([PeerId]) -> Void) {}
    func ask(_ notice: String, _ arguments: [Value], _ done: @escaping (Value) -> Void) {}

    func leave(terminate: Bool) { _ = session.leave(terminateIfPossible: terminate).start() }
    func toggleSpeaker() { session.toggleIsMuted() }
    func ban(_ peer: PeerId, _ member: PeerId) -> Signal<Void, RemovePeerMemberError> {
        session.engine.peers.removeChannelMember(peerId: peer, memberId: member, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)) |> map { _ in }
    }

    func peer(_ id: String) -> PeerId? { Int64(id).map { PeerId($0) } }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let update: Update = { emit(LoomAppDataUpdate($0)) }
        switch read.fields {
        case let .room(messages): return subscribe(messages: messages, update: update)
        case .roomLevels: return subscribeLevels(update)
        case .roomConnection: return subscribeConnection(update)
        default: return nil
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .roomLeave(terminate): leave(terminate: terminate)
        case .roomToggleSpeaker: toggleSpeaker()
        case let .roomRaiseHand(raised): raised ? session.raiseHand() : session.lowerHand()
        case .roomStartVoiceChat: session.startScheduled()
        case .roomStopRecording: session.setShouldBeRecording(false, title: nil, videoOrientation: nil)
        case let .roomInvitePeer(id): peer(id).map { _ = session.invitePeer($0) }
        case let .roomMutePeer(id, muted): peer(id).map { _ = session.updateMuteState(peerId: $0, isMuted: muted) }
        case let .roomSetVolume(id, volume, final): peer(id).map { session.setVolume(peerId: $0, volume: Int32(volume), sync: final) }
        case let .roomRemoveFromCall(id): peer(id).map(session.removedPeer)
        case let .roomDiscardInvite(id): peer(id).map(session.kickPeer)
        case let .roomSendMessage(text, entities): session.sendMessage(text: text, entities: ChatTextRecords.messageEntities(text, .list(entities)), paidStars: nil)
        case .roomLoadMore: session.loadMore()
        case let .roomSendStripReaction(reaction, from):
            guard case let .record(reaction) = reaction else { break }
            let rect = from.asList?.compactMap(\.asDouble) ?? []
            let place = rect.count == 4 ? CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]) : nil
            let item = reaction["emoji"]?.asString.map(UpdateMessageReaction.builtin) ?? reaction["fileId"]?.asString.flatMap(Int64.init).map { .custom(fileId: $0, file: nil) }
            if let item { DispatchQueue.main.async { [weak self] in self?.send(item, from: place) } }
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case let .roomToggleReminder(subscribe) = write.fields { call.complete(session.toggleScheduledSubscription(subscribe)); return true }
        guard case let .roomRemoveParticipant(id) = write.fields else { return false }
        guard let chat = session.peerId, let member = peer(id) else { call.fail("peer"); return true }
        call.complete(chat.namespace == Namespaces.Peer.CloudChannel ? ban(chat, member) : session.engine.peers.removePeerMember(peerId: chat, memberId: member))
        return true
    }

    func publish(_ value: Value) {
        if let command = value.asList, let name = command.first?.asString { run(name, Array(command.dropFirst())) }
    }

    func run(_ command: String, _ arguments: [Value]) {
        switch command {
        case "requestVideo": videoRequests.set((arguments.first?.asList ?? []).compactMap(GroupCallVideoRequest.init))
        case "inviteMembers": inviteMembers()
        case "cancelShareVideo": session.disableVideo()
        case "cancelShareScreencast": session.disableScreencast()
        default: break
        }
    }

    func picture(_ source: String) -> GroupCallPicture? {
        let parts = source.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "gcVideo" else { return nil }
        return videos.first { $0.shown.endpointId == parts[2] && $0.shown.mode.rawValue == parts[1] }?.picture
    }

    func inviteMembers() {
        actions.add((combineLatest(queue: .mainQueue(), session.invitationCapacity, session.members, session.invitedPeers) |> take(1)).start(next: { [weak self] freePlaces, members, invited in
            guard let self else { return }
            guard let limit = session.audience.pickerLimit(freePlaces: freePlaces) else { return ask("conferenceFull", []) { _ in } }
            pickPeople(excluding: session.guests.inCall(members?.peerIds ?? []).union(invited.map(\.id)), limit: limit) { [weak self] people in
                guard let self else { return }
                guard session.audience == .group, let person = people.first else { return invite(people) }
                actions.add(session.admit(person) { [weak self] person, chat in
                    Signal { subscriber in
                        self?.ask("addToGroup", [.string(person.displayTitle), .string(chat.displayTitle)]) { subscriber.putNext($0.isTruthy) }
                        return EmptyDisposable
                    }
                }.start(next: { [weak self] admission in
                    if admission == .admitted { self?.invite(people) }
                    if case let .refused(refusal) = admission { self?.ask("refused", [.string(refusal.rawValue)]) { _ in } }
                }))
            }
        }))
    }

    func invite(_ peers: [PeerId], isVideo: Bool = false) {
        let ids = conferenceInvitationPeerIds(peers), people = session.guests.called(among: ids) { $0.namespace == Namespaces.Peer.CloudUser }
        switch session.audience.outcome(picked: ids.count, invited: people.filter { session.invitePeer($0, isVideo: isVideo) }.count) {
        case .invited: handle("membersInvited", [.bool(session.isConference)])
        case .failed: handle("notice", ["inviteFailed"])
        case nil: break
        }
    }

    var enabledReactions: [AvailableReactions.Reaction] { reactions.filter(\.isEnabled) }

    func use(_ reactions: AvailableReactions?) { self.reactions = reactions?.reactions ?? [] }

    func offerReactions(cell: Double, _ done: @escaping () -> Void) -> Disposable {
        let account = session.account, top = account.postbox.transaction { transaction in
            (transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions).compactMap { $0.contents.get(RecentReactionItem.self) }, transaction.getPeer(account.peerId)?.isPremium == true)
        }
        return (combineLatest(queue: .mainQueue(), session.engine.stickers.availableReactions(), top) |> take(1)).start(next: { [weak self] known, top in
            guard let self else { return }
            use(known)
            offered = top.0.isEmpty ? enabledReactions.compactMap { if case let .builtin(emoji) = $0.value { RecentReactionItem(.builtin(emoji)) } else { nil } } : top.0
            let rows: [Value] = offered.map {
                switch $0.content {
                case let .builtin(emoji): ["kind": "builtin", "emoji": .string(emoji)]
                case .custom: ["kind": "custom"]
                case .stars: ["kind": "stars"]
                }
            }
            let enabled: [Value] = enabledReactions.map { if case let .builtin(emoji) = $0.value { ["builtin": true, "emoji": .string(emoji)] } else { ["builtin": false] } }
            handle("reactionsOffered", [.list(rows), .list(enabled), .bool(top.1), .double(cell)])
            done()
        })
    }

    func pickedReactions(_ strip: Value?) -> [RecentReactionItem.Content] {
        guard case let .record(strip)? = strip else { return [] }
        return (strip["picks"]?.asList ?? []).compactMap { pick in
            guard case let .record(pick) = pick, let row = pick["row"]?.asInt, offered.indices.contains(row) else { return nil }
            return offered[row].content
        }
    }

    func send(_ item: UpdateMessageReaction, from place: CGRect?) {
        let known = reactions.first { $0.value == item.reaction }, file = known.map { $0.centerAnimation?._parse() ?? $0.selectAnimation._parse() }
        var (id, text) = (file?.fileId.id, known?.title)
        if known == nil, case let .custom(fileId, file) = item {
            let kept = offered.lazy.compactMap { if case let .custom(file) = $0.content, file.fileId.id == fileId { file._parse() } else { nil } }.first
            (id, text) = (fileId, (file ?? kept)?.attributes.lazy.compactMap { if case let .CustomEmoji(_, _, alt, _) = $0 { alt } else { nil } }.first)
        }
        guard let id, let text else { return }
        let from: Value = place.map(self.place).map { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) } ?? .null
        handle("reactionSent", [.string(String(id)), from, known?.aroundAnimation.map { .string(String($0._parse().fileId.id)) } ?? .null, .bool(known == nil)])
        session.sendMessage(text: text, entities: [MessageTextEntity(range: 0 ..< text.utf16.count, type: .CustomEmoji(stickerPack: nil, fileId: id))], paidStars: nil)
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
        followVideos()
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

    private func followVideos() {
        func stopping(_ notice: String, _ stop: @escaping (GroupCallSession) -> () -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                session.toggleVideoFailed(failed: true)
                stop(session)()
                handle("notice", [.string(notice)])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.session.toggleVideoFailed(failed: false) }
            }
        }
        session.mustStopVideo = stopping("videoFailed", GroupCallSession.disableVideo)
        session.mustStopSharing = stopping("screencastFailed", GroupCallSession.disableScreencast)
        let tick: Signal<Bool, NoError> = (.single(true) |> then(.single(true) |> delay(1, queue: .mainQueue()))) |> restart
        actions.add(combineLatest(queue: .mainQueue(), session.members, videoRequests.get(), tick).start(next: { [weak self] members, requests, _ in
            self?.show(requests)
            self?.session.setRequestedVideoList(items: requests.compactMap { $0.channel(in: members?.participants ?? []) })
        }))
    }

    private func show(_ requests: [GroupCallVideoRequest]) {
        var kept = videos.filter { video in requests.contains { $0.endpointId == video.shown.endpointId } }
        for request in requests {
            for mode in request.modes where !kept.contains(where: { $0.shown.endpointId == request.endpointId && $0.shown.mode == mode }) {
                guard let picture = makePicture(request, mode, beside: kept.first { $0.shown.endpointId == request.endpointId }?.picture) else { continue }
                kept.append((GroupCallActiveVideo(endpointId: request.endpointId, mode: mode, order: nextVideoOrder, isMirrored: picture.isMirrored, isNative: picture.isNative), picture))
                nextVideoOrder += 1
                picture.onMirrored = { [weak self, weak picture] isMirrored in
                    guard let self, let index = videos.firstIndex(where: { $0.picture === picture }) else { return }
                    videos[index].shown.isMirrored = isMirrored
                }
            }
        }
        if kept.map(\.shown) != videos.map(\.shown) { videos = kept }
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
        let session = session, engine = session.engine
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
            engine.data.get(EngineDataMap(invited.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.id) })) |> map { peers in invited.compactMap { item in peers[item.id].flatMap { $0 }.map { ($0._asPeer(), item) } } }
        }
        let account: Signal<(Peer, String?), NoError> = session.joinAsPeerIdValue |> mapToSignal { id in
            engine.loomProfileView(peerId: id) |> mapToSignal { view -> Signal<(Peer, String?), NoError> in
                guard let peer = peerViewMainPeer(view) else { return .complete() }
                return .single((peer, (view.cachedData as? CachedChannelData)?.about ?? (view.cachedData as? CachedUserData)?.about))
            }
        }
        let chat: Signal<PeerView?, NoError> = session.peerId.map { engine.loomProfileView(peerId: $0) |> map(Optional.init) } ?? .single(nil)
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

extension PresentationGroupCallMembers {
    var peerIds: [PeerId] { participants.compactMap { if case let .peer(id) = $0.id { id } else { nil } } }
}

private extension GroupCallAdmission.Refusal {
    init(_ error: AddChannelMemberError) {
        switch error {
        case .restricted: self = .restricted
        case .notMutualContact: self = .notMutualContact
        case .limitExceeded: self = .limitExceeded
        case .tooMuchJoined: self = .tooMuchJoined
        case .kicked: self = .kicked
        case .generic, .bot, .botDoesntSupportGroups, .tooMuchBots: self = .generic
        }
    }

    init(_ error: AddGroupMemberError) {
        switch error {
        case .privacy: self = .restricted
        case .notMutualContact: self = .notMutualContact
        case .groupFull: self = .limitExceeded
        case .tooManyChannels: self = .tooMuchJoined
        case .generic: self = .generic
        }
    }
}

extension GroupCallSession {
    var audience: GroupCallAudience { GroupCallAudience(isConference: isConference, isChannel: peer?.isBroadcast == true) }
    var guests: GroupCallGuests<PeerId> { GroupCallGuests(audience: audience, account: account.peerId) }

    public var invitationCapacity: Signal<Int, NoError> {
        combineLatest(queue: .mainQueue(), members, invitedPeers) |> take(1) |> map { [configuration] members, invited in
            conferenceInvitationCapacity(limit: Int(configuration.getGeneralValue("conference_call_size_limit", orElse: 10)), participantCount: members?.totalCount ?? 1, participantPeerIds: members?.peerIds ?? [], invitedPeerIds: invited.map(\.id))
        }
    }

    func inviteLink(_ link: GroupCallInviteLink) -> Signal<String?, NoError> {
        guard link == .chat, let peerId else { return inviteLinks |> take(1) |> map { link == .speaker ? $0?.speakerLink : $0?.listenerLink } }
        let kept = account.postbox.transaction { transaction -> ExportedInvitation? in
            let cached = transaction.getPeerCachedData(peerId: peerId)
            return (cached as? CachedChannelData)?.exportedInvitation ?? (cached as? CachedGroupData)?.exportedInvitation
        }
        return kept |> mapToSignal { [engine] in $0.map(Signal.single) ?? engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId) } |> map { $0?.link }
    }

    public var sharedLink: Signal<(link: String, state: [String: Value]), NoError> {
        combineLatest(queue: .mainQueue(), callInfo, inviteLinks) |> take(1) |> mapToSignal { info, links in
            guard let info, let links else { return .complete() }
            return .single((links.listenerLink, ["link": .string(links.listenerLink), "shareMode": true, "conference": .string("\(info.id):\(info.accessHash)"), "canRevoke": .bool(info.isCreator)]))
        }
    }

    func admit(_ member: PeerId, ask: @escaping (Peer, Peer) -> Signal<Bool, NoError>) -> Signal<GroupCallAdmission, NoError> {
        guard let chat = peerId else { return .single(.admitted) }
        let peers = engine.peers, isChannel = chat.namespace == Namespaces.Peer.CloudChannel
        let isIn: Signal<Bool, NoError> = isChannel ? peers.fetchChannelParticipant(peerId: chat, participantId: member) |> map { if case let .member(_, _, _, ban, _, _)? = $0 { ban?.isMember != false } else { $0 != nil } }
            : account.postbox.peerView(id: chat) |> take(1) |> map { ($0.cachedData as? CachedGroupData)?.participants?.participants.contains { $0.peerId == member } == true }
        let names = account.postbox.transaction { ($0.getPeer(member), $0.getPeer(chat)) }
        return combineLatest(queue: .mainQueue(), isIn, names) |> mapToSignal { isIn, names in
            if let known = GroupCallAdmission(isMember: isIn, mayAdd: names.1?.groupAccess.canAddMembers == true) { return .single(known) }
            guard let person = names.0, let group = names.1 else { return .single(.refused(.generic)) }
            return ask(person, group) |> take(1) |> mapToSignal { isSure in
                guard isSure else { return .single(.declined) }
                return isChannel ? peers.addChannelMember(peerId: chat, memberId: member) |> map { _ in .admitted } |> `catch` { .single(.refused(.init($0))) }
                    : peers.addGroupMember(peerId: chat, memberId: member) |> map { .admitted } |> `catch` { .single(.refused(.init($0))) }
            } |> deliverOnMainQueue
        }
    }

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
