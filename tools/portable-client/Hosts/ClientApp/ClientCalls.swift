import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

protocol ClientRoom: AnyObject {
    var peerId: PeerId? { get }
    var surface: Screen? { get }
    var bar: Screen? { get }
    func handle(_ event: String, _ arguments: [Value]) -> Bool
    func toggleMute()
    func show(_ isOpen: Bool)
    func end()
}

struct ClientRoomTarget {
    let call: EngineGroupCallDescription
    let reference: InternalGroupCallReference
    var peerId: PeerId?, joinAs: PeerId?
    var isChannel = false, isMuted = true
}

final class ClientCalls {
    private static let barHeight = 47.0

    unowned let app: ClientApp
    private let account: Account
    private let labels: ClientLabels
    let avatars: ClientAvatars
    private let versions: [CallSessionManagerImplementationVersion]
    var makeEngine: (CallSession, Account, ProxyServerSettings?, LoomAppDataCallDevices.Chosen) -> ClientCallEngine? = { ClientCallEngines.make($0, for: $1, proxy: $2, devices: $3) }
    private let tones: ClientTones
    private let watching = DisposableSet()
    private let asking = MetaDisposable()
    private let naming = MetaDisposable()
    private var proxy: ProxyServerSettings?
    private let devices: LoomAppDataCallDevices
    private var chosen = LoomAppDataCallDevices.Chosen()
    private var me: Peer?
    private var accounts = 1
    private var peer: Peer?
    private(set) var call: ClientCall?
    private(set) var room: ClientRoom?
    private var isOpen = true
    private var surface: Screen?
    private var bar: Screen?
    private var notices: [Screen] = []
    private var answered: CallSessionInternalId?
    var began: () -> Void = {}
    var contexts: AnyObject?
    var share: (String) -> Void = { _ in }
    weak var pages: ClientPages?

    private var canCall: Bool { !versions.isEmpty }

    static func canCall(_ view: PeerView, from account: PeerId, versions: [CallSessionManagerImplementationVersion] = ClientCallEngines.versions) -> Bool {
        guard !versions.isEmpty, view.peerId != account else { return false }
        if let active = activeCall(view) { return active.isStream != true }
        guard let user = peerViewMainPeer(view) as? TelegramUser, user.botInfo == nil, !["42777", "42470", "4240004"].contains(user.phone) else { return false }
        return (view.cachedData as? CachedUserData)?.voiceCallsAvailable == true
    }

    private static func activeCall(_ view: PeerView) -> CachedChannelData.ActiveCall? { (view.cachedData as? CachedChannelData)?.activeCall ?? (view.cachedData as? CachedGroupData)?.activeCall }

    init(_ app: ClientApp, account: Account, labels: ClientLabels, avatars: ClientAvatars, versions: [CallSessionManagerImplementationVersion] = ClientCallEngines.versions) {
        (self.app, self.account, self.labels, self.avatars, self.versions) = (app, account, labels, avatars, versions)
        tones = ClientTones(app.sounds)
        devices = LoomAppDataCallDevices(app.session.manager)
        guard canCall else { return }
        account.callSessionManager.updateVersions(versions: versions)
        let settings = app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) }
        watching.add((settings |> deliverOnMainQueue).start(next: { [weak self] settings in
            guard let settings, settings.useForCalls, let server = settings.effectiveActiveServer, case .socks5 = server.connection else { self?.proxy = nil; return }
            self?.proxy = server
        }))
        watching.add(devices.chosen.start(next: { [weak self] in
            self?.chosen = $0
            self?.call?.use($0)
        }))
        watching.add((account.postbox.loadedPeerWithId(account.peerId) |> deliverOnMainQueue).start(next: { [weak self] in self?.me = $0 }))
        watching.add((app.session.accounts |> deliverOnMainQueue).start(next: { [weak self] in self?.accounts = $0.count }))
        let ringing = combineLatest(account.stateManager.isUpdating, account.callSessionManager.ringingStates()) |> mapToSignal { isUpdating, states -> Signal<(CallSessionRingingState, Bool), NoError> in
            guard !isUpdating, let state = states.first else { return .complete() }
            return state.conferenceSource == nil ? .single((state, true)) : currentSessionAcceptsIncomingCalls(TelegramEngine(account: account)) |> map { (state, $0) }
        }
        watching.add((ringing |> deliverOnMainQueue).start(next: { [weak self] in self?.ring($0, isAccepted: $1) }))
    }

    deinit {
        watching.dispose()
        asking.dispose()
        naming.dispose()
    }

    func shutdown() {
        call?.end()
        let left = room
        room = nil
        left?.end()
    }

    private func ring(_ state: CallSessionRingingState, isAccepted: Bool) {
        switch incomingRingingAction(state.id, hasActiveCall: call != nil || room != nil, activeCallId: call?.id, activeConferenceSourceId: answered, presentingId: nil, acceptedOnThisDevice: isAccepted) {
        case .dropAsMissed: account.callSessionManager.drop(internalId: state.id, reason: .missed, debugLog: .single(nil))
        case .ignore: break
        case .present:
            guard state.peerId != account.peerId else { return }
            let invited = state.conferenceSource.map { ConferenceInvitation(account.callSessionManager, conferenceInvitationStates(TelegramEngine(account: account), $0)) }
            begin(state.id, with: state.peerId, isOutgoing: false, invitation: state.conferenceSource.map { ($0, state.otherParticipants) }, sessions: invited)
        }
    }

    func place(_ peerId: PeerId) {
        guard canCall else { return pages?.unavailable() ?? () }
        guard peerId.namespace == Namespaces.Peer.CloudUser else { return join(peerId) }
        if let room { return replace(room.peerId, "voice", with: peerId, "call", ending: { room.end() }) { [weak self] in self?.request(peerId) } }
        guard let call else { return request(peerId) }
        if call.peerId == peerId, !call.canCallAgain { return open() }
        if call.canCallAgain { return redial(peerId) }
        replace(call.peerId, "call", with: peerId, "call", ending: { call.end() }) { [weak self] in self?.request(peerId) }
    }

    private func replace(_ current: PeerId?, _ kind: String, with next: PeerId?, _ nextKind: String, ending: @escaping () -> Void, _ start: @escaping () -> Void) {
        let names = account.postbox.transaction { transaction in [current, next].map { $0.flatMap(transaction.getPeer) } }
        asking.set((names |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            self.notice("replaceCall", [.string(kind), .string(nextKind)] + peers.map { .string($0.map(self.labels.title) ?? self.labels.text("Call.GroupCall")) }) {
                guard $0.isTruthy else { return }
                ending()
                start()
            }
        }))
    }

    func join(_ peerId: PeerId) {
        asking.set((account.postbox.peerView(id: peerId) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] view in
            guard let self, let active = Self.activeCall(view), active.isStream != true else { self?.pages?.unavailable(); return }
            let channel = peerViewMainPeer(view) as? TelegramChannel, joinAs = (view.cachedData as? CachedChannelData)?.callJoinPeerId ?? (view.cachedData as? CachedGroupData)?.callJoinPeerId
            var target = ClientRoomTarget(call: EngineGroupCallDescription(active), reference: .id(id: active.id, accessHash: active.accessHash), peerId: peerId, joinAs: joinAs)
            if case .broadcast? = channel?.info { target.isChannel = true }
            self.enter(target)
        }))
    }

    func join(_ reference: InternalGroupCallReference, isMuted: Bool = true) {
        find(reference) { [weak self] found in
            let call = EngineGroupCallDescription(id: found.info.id, accessHash: found.info.accessHash, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false)
            self?.enter(ClientRoomTarget(call: call, reference: reference, isMuted: isMuted))
        }
    }

    func offer(_ slug: String) {
        find(.link(slug: slug)) { [weak self] found in
            let people = found.topParticipants.compactMap(\.peer).map { peer -> Value in
                _ = self?.avatars.name(peer._asPeer())
                return .record(LoomPeerRecord.name(peer).merging(["id": .string(String(peer.id.toInt64()))]) { $1 })
            }
            guard let self else { return }
            app.sheet.show("calls.joinconference", ["hasInviter": true, "participants": .list(people)], ClientSheet.Style(button: labels.text("GroupCall.Join.Title"), closes: false), backend: devices, draw: avatars.draw) { [weak self] in if $0 == true { self?.join(.link(slug: slug)) } }
        }
    }

    private func find(_ reference: InternalGroupCallReference, _ done: @escaping (GroupCallSummary) -> Void) {
        guard canCall else { return pages?.unavailable() ?? () }
        let failed = { [weak self] in _ = self?.notice("joinFailed", []) { _ in } }
        asking.set((TelegramEngine(account: account).calls.getCurrentGroupCall(reference: reference) |> deliverOnMainQueue).start(next: { $0.map(done) ?? failed() }, error: { _ in failed() }))
    }

    private func enter(_ target: ClientRoomTarget) {
        if let room, room.peerId == target.peerId, target.peerId != nil { return open() }
        if let room { return replace(room.peerId, "voice", with: target.peerId, "voice", ending: { room.end() }) { [weak self] in self?.enter(target) } }
        if let call { return replace(call.peerId, "call", with: target.peerId, "voice", ending: { call.end() }) { [weak self] in self?.enter(target) } }
        began()
        naming.set((account.postbox.transaction(currentAppConfiguration) |> deliverOnMainQueue).start(next: { [weak self] configuration in
            guard let self, self.call == nil, self.room == nil else { return }
            do {
                self.room = try ClientCallEngines.join(self, target, engine: TelegramEngine(account: self.account), configuration: configuration, devices: self.devices, manager: self.app.session.manager)
                self.place(self.room?.surface, self.room?.bar)
                self.show(true)
            } catch { Log.warn("\(error)") }
        }))
    }

    func ended(_ room: ClientRoom) {
        guard self.room === room else { return }
        self.room = nil
        app.appearance.isInRoom = false
        place(nil, nil)
    }

    private func place(_ surface: Screen?, _ bar: Screen?) {
        bar?.emitted = { [weak self] name, _ in self?.press(name) ?? false }
        bar?.resized = { [weak bar] in _ = bar?.send("resize", [.double(Double($0.width)), .double(Self.barHeight)]) }
        app.show(["call": surface == nil ? .null : ["open": true]])
        app.place(surface, "call")
        app.place(bar, "callbar")
    }

    private func redial(_ peerId: PeerId) {
        call?.end()
        request(peerId)
    }

    private func request(_ peerId: PeerId) {
        let request = account.callSessionManager.request(peerId: peerId, isVideo: false, enableVideo: false)
        asking.set((request |> deliverOnMainQueue).start(next: { [weak self] id in
            guard let self else { return }
            guard self.call == nil else { return self.account.callSessionManager.drop(internalId: id, reason: .disconnect, debugLog: .single(nil)) }
            self.begin(id, with: peerId, isOutgoing: true)
        }))
    }

    func begin(_ id: CallSessionInternalId, with peerId: PeerId, isOutgoing: Bool, invitation: (source: MessageId, others: [EnginePeer])? = nil, sessions: CallSessions? = nil) {
        began()
        let call = ClientCall(id, with: peerId, isOutgoing: isOutgoing, sessions: sessions ?? account.callSessionManager, play: { [weak self] in self?.tones.play($0) },
                              engine: { [weak self] session in self.flatMap { $0.makeEngine(session, $0.account, $0.proxy, $0.chosen) } }) { [weak self] in self?.report($0, $1) }
        call.invitation = invitation
        (self.call, isOpen, peer) = (call, true, nil)
        do {
            surface = try app.screen("call.peer", background: "#000000") { [weak self] in self?.bind($0) }
            bar = try app.screen("calls.navigationbar", libraries: { _ in })
        } catch {
            Log.warn("\(error)")
            return call.end()
        }
        surface.map(avatars.attach)
        surface?.resized = { [weak self] _ in self?.present() }
        place(surface, bar)
        naming.set((account.postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue).start(next: { [weak self, weak call] in
            guard let self, let call, self.call === call else { return }
            self.peer = $0
            self.present()
        }))
        present()
        call.start()
        if !isOutgoing { loom_host_activate() }
    }

    private func bind(_ libraries: LoomLibraries) {
        let actions: [String: (ClientCalls) -> Void] = ["mute": { $0.call?.toggleMute() }, "accept": { $0.call?.accept() }, "end": { $0.call?.end() }, "settings": { $0.showSettings() },
                                                        "redial": { calls in calls.call.map { calls.redial($0.peerId) } }]
        for (name, action) in actions { libraries.implementAction("peerCall." + name) { [weak self] _, _ in self.map(action) } }
    }

    private func press(_ name: String) -> Bool {
        switch name {
        case "open": open()
        case "mute": room?.toggleMute() ?? call?.toggleMute()
        case "leave": room?.end() ?? call?.end()
        default: return false
        }
        return true
    }

    func showSettings() {
        app.sheet.show("calls.settings", ["modal": true], ClientSheet.Style(title: app.strings.localized("CallSettings.Title"), isDark: true), backend: devices)
    }

    func open() { show(true) }

    func openProfile(_ id: PeerId) { show(false); pages?.profile(id) }

    func hide() {
        if let room { return room.handle("escape", []) ? () : show(false) }
        guard surface?.value("keyShown").isTruthy != true else { _ = surface?.send("windowKey", ["escape"]); return }
        show(false)
    }

    func key(_ name: String) -> Bool {
        guard call != nil, isOpen, ["space", "enter"].contains(name) else { return false }
        _ = surface?.send("windowKey", [.string(name == "enter" ? "return" : name)])
        return true
    }

    private func show(_ open: Bool) {
        guard call != nil || room != nil else { return }
        isOpen = open
        app.show(["call": ["open": .bool(open)]])
        app.appearance.isInRoom = open && room != nil
        room?.show(open)
        present()
    }

    private func report(_ call: ClientCall, _ event: ClientCall.Event) {
        guard self.call === call else { return }
        switch event {
        case .changed: present()
        case let .level(level):
            surface?.show(["level": .double(Double(max(0, min(1, level))))])
            _ = bar?.send("audio", [.double(Double(level))])
            loom_host_redraw()
        case let .failed(error):
            let (kind, message) = callErrorFacts(error)
            notice("callFailed", [kind, .string(labels.title(peer)), message]) { _ in }
        case let .moved(slug):
            answered = call.id
            call.close()
            join(call.invitation.map { .message(id: $0.source) } ?? .link(slug: slug), isMuted: call.isMuted)
        case .closed:
            (self.call, surface, bar) = (nil, nil, nil)
            place(nil, nil)
        }
    }

    private func present() {
        guard let call, let surface, let bar else { return }
        let size = surface.size
        var state = PeerCallState()
        (state.peer, state.accountPeer) = (peer.map(EnginePeer.init), me.map(EnginePeer.init))
        state = peerCallState(state, applying: mapCallState(call.state, canBeRemoved: call.isClosed, supportsConference: false))
        let facts = CallFacts(state, size: size, scale: Screen.scale, animated: true, appearance: PeerCallSurfaceAppearance(metal: false, avatar: peer.map(avatars.name) ?? ""))
        if size.width > 0 { _ = surface.send("callChanged", [facts.loomValue]) }
        surface.show(["animating": .bool(isOpen)])
        let line = callBarFacts(call.state, title: peer.map(labels.title), accountName: me.map(labels.person), accountUsername: me?.addressName, accountCount: accounts)
        _ = bar.send("call", [.record(line), true, .double(Date().timeIntervalSince1970)])
        _ = bar.send("callVisibility", [.bool(!isOpen)])
        loom_host_redraw()
    }

    func play(_ sound: String) { tones.play((sound, "mp3", 0)) }
    func notice(_ event: String, _ arguments: [Value], from document: String = "calls.notices", _ done: @escaping (Value) -> Void = { _ in }) {
        var notice: Screen?
        notice = try? app.screen(document, libraries: { [weak self] libraries in
            libraries.implementAction("ui.done") { [weak self] arguments, _ in
                done(arguments.first ?? .null)
                self?.notices.removeAll { $0 === notice }
                notice = nil
            }
        })
        guard let notice else { return done(.null) }
        notices.append(notice)
        _ = notice.send(event, arguments)
    }
}
