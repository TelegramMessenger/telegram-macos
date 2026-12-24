#if CLIENT_CALLS
import CallEngine
import CLoomHost
import Foundation
import InAppSettings
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientRoomVideo: GroupCallPicture {
    let surface = ClientVideoSurface()
    let isNative = false
    let isMirrored: Bool
    var onMirrored: ((Bool) -> Void)?
    private let watching: Disposable

    init(_ pictures: Signal<CallPicture, NoError>, isMirrored: Bool) {
        self.isMirrored = isMirrored
        watching = pictures.start(next: { [surface] in $0.platformFrame.map(surface.show) })
    }

    deinit { watching.dispose() }
}

final class ClientGroupCall: GroupCallRoom, ClientRoom {
    private static let refused = ["openMessageEmoji", "setWindowPinned", "toggleWindowFullScreen"]
    private static let strip = "chat.reactions.bar", screen = "desktop_capturer_pipewire"

    private weak var calls: ClientCalls?
    private let call: GroupCallSession
    private let watching = DisposableSet(), offering = MetaDisposable()
    private let backend: LoomAppDataAccountBackend
    private let chosen = Atomic(value: LoomAppDataCallDevices.Chosen())
    private let isShown = ValuePromise(true, ignoreRepeated: true)
    private var isPassed = false
    private var reactionBar: Screen?
    lazy var capture: (_ device: String, _ isScreen: Bool) -> Void = { [weak call] in $1 ? call?.requestScreencast(deviceId: $0) : call?.requestVideo(deviceId: $0) }
    lazy var pictures: (_ endpoint: String, _ isOwnScreen: Bool) -> Signal<CallPicture, NoError>? = { [weak call] in ($1 ? call?.screencastCallContext : call?.genericCallContext)?.video(endpointId: $0) }
    let peerId: PeerId?
    private let isBroadcast: Bool
    private(set) var surface: Screen?
    private(set) var bar: Screen?

    init(_ calls: ClientCalls, _ target: ClientRoomTarget, engine: TelegramEngine, configuration: AppConfiguration, devices: LoomAppDataCallDevices, manager: AccountManager<TelegramAccountManagerTypes>) throws {
        (self.calls, peerId, isBroadcast) = (calls, target.peerId, target.isChannel)
        let chosen = chosen
        watching.add(devices.chosen.start(next: { _ = chosen.swap($0) }))
        let admins: (PeerId) -> Signal<Set<PeerId>, NoError> = { engine.peers.channelMembers(peerId: $0, category: .admins) |> map { members in
            Set((members ?? []).filter { member in if case let .member(_, _, info, _, _, _) = member.participant { info?.rights.rights.contains(.canManageCalls) == true } else { true } }.map(\.peer.id))
        } }
        let isConference = target.peerId == nil, contexts = calls.contexts as? AccountGroupCallContextCacheImpl ?? AccountGroupCallContextCacheImpl()
        calls.contexts = contexts
        call = GroupCallSession(platform: GroupCallPlatform(
            engine: engine, configuration: { configuration }, contexts: contexts, devices: { chosen.with { ($0.input, $0.output) } }, deviceChanges: devices.chosen |> map { ($0.input, $0.output) },
            isNoiseSuppressed: voiceCallSettings(manager) |> map(\.noiseSuppression), channelAdmins: admins, joinFailed: { [weak calls] in calls?.notice("groupJoinFailed", [.string($0)]) }
        ), initialCall: (target.call, target.reference), internalId: CallSessionInternalId(), peerId: target.peerId, isChannel: target.isChannel, invite: nil, joinAsPeerId: target.joinAs, initialInfo: nil, isStream: false, streamPeerId: target.peerId,
                                keyPair: isConference ? makeCallKeyPair() : nil, conferenceSourceId: nil, isConference: isConference, initialOutput: GroupCallInitialOutput(isMuted: target.isMuted), isLiveStream: false)
        backend = LoomAppDataAccountBackend(engine: engine, hooks: LoomAppDataAccountHooks(calls.avatars, sharing: LoomFolderSharingEngine(engine)))
        super.init(call)
        surface = try calls.app.screen("calls.groupcall", background: "#000000", state: ["session": .string(open(backend.callRoom))], backend: { [backend] _ in backend }) { [weak self] in
            $0.implementAction("ui.publish") { [weak self] arguments, _ in self?.publish(arguments.first ?? .null) }
            $0.implementAction("ui.toast") { [weak self] arguments, _ in self?.calls?.app.toast(arguments.first?.asString ?? "") }
            $0.implementAction("ui.pass") { [weak self] _, call in
                self?.isPassed = true
                (call.origin as? Screen)?.passEvent()
            }
        }
        bar = try calls.app.screen("calls.navigationbar", libraries: { _ in })
        surface?.embedded = { [weak self] in $0 == Self.strip ? self?.reactionBar : nil }
        surface?.draw { [weak self] name, canvas, rect in
            guard name.hasPrefix("gcVideo:") else { return self.map { $0.draw(name, canvas, rect) } ?? false }
            var canvas = canvas
            if !canvas.t.isStraight { canvas.t = .scale(canvas.t.magnitude, canvas.t.magnitude) }
            _ = (self?.picture(name) as? ClientRoomVideo)?.surface.draw(canvas, rect, Radii(), name.hasPrefix("gcVideo:main:") ? .fit : .fill)
            return true
        }
        surface?.resized = { [weak self] in self?.resize($0) }
        watching.add((call.barFacts |> deliverOnMainQueue).start(next: { [weak self] in _ = self?.bar?.send("call", [.record($0), true, .double(Date().timeIntervalSince1970)]) }))
        watching.add((call.barLevel(isVisible: .single(true)) |> deliverOnMainQueue).start(next: { [weak self] in _ = self?.bar?.send("audio", [.double(Double($0))]) }))
        watching.add((call.canBeRemoved |> filter { $0 } |> deliverOnMainQueue).start(next: { [weak self] _ in self.map { $0.calls?.ended($0) } }))
    }

    deinit {
        watching.dispose()
        offering.dispose()
        stop()
    }

    @discardableResult
    override func handle(_ event: String, _ arguments: [Value] = []) -> Bool {
        isPassed = false
        return surface?.send(event, arguments) == true && !isPassed
    }

    override var isVisible: Signal<Bool, NoError> { isShown.get() }

    func show(_ isOpen: Bool) {
        isShown.set(isOpen)
        _ = bar?.send("callVisibility", [.bool(!isOpen)])
    }

    override var hostRecord: LoomRecord { super.hostRecord.merging(["reactionsReady": .bool(reactionBar != nil)]) { $1 } }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool { calls?.avatars.draw(name, canvas, rect, on: surface) == true || calls?.pages?.emoji(name, canvas, rect, surface) == true }

    override func makePicture(_ request: GroupCallVideoRequest, _ mode: GroupCallActiveVideo.Mode, beside other: GroupCallPicture?) -> GroupCallPicture? {
        let isOwnScreen = request.isLocal && request.isScreencast
        return other ?? pictures(request.endpointId, isOwnScreen).map { ClientRoomVideo($0, isMirrored: request.isLocal && !isOwnScreen) }
    }

    override func present(_ facts: GroupCallFacts) { facts.peers.forEach { _ = calls?.avatars.name($0) } }

    func end() { leave(terminate: false) }
    func toggleMute() { toggleSpeaker() }

    override func run(_ name: String, _ arguments: [Value]) {
        switch name {
        case "openSettings": calls?.showSettings()
        case "openPeerInfo": peer(arguments).map { calls?.openProfile($0) }
        case "composerOpened":
            DispatchQueue.main.async { [weak self] in self?.handle("focusMessageInput") }
            offering.set(offerReactions(cell: 40) { [weak self] in self?.showReactions() })
        case "composerClosed":
            offering.set(nil); reactionBar = nil
            publish()
        case "showPeerMenu":
            if arguments.count == 2 { calls?.app.choose(arguments[1].asList ?? []) { [weak self] in self?.handle("peerMenuPicked", [$0, arguments[0]]) } }
        case "playSound": arguments.first?.asString.map { calls?.play($0) }
        case "shareVideo", "shareScreencast":
            let device: String? = name == "shareVideo" ? chosen.with { $0.camera } : Self.screen
            device.map { capture($0, name != "shareVideo") }
            handle(device == nil ? "notice" : "sourcePicked", ["noCamera"])
        case "shareLink": arguments.first?.asString.map { calls?.share($0) }
        case "shareInviteLinks": watching.add(call.sharedLink.start(next: { [weak self] in self?.offer($1) }))
        case _ where Self.refused.contains(name): calls?.pages?.unavailable()
        default: super.run(name, arguments)
        }
    }

    private func offer(_ link: [String: Value]) {
        calls?.app.sheet.show("calls.groupinvitelink", link, ClientSheet.Style(closes: false, isDark: true), backend: backend) { [weak calls] in
            guard let link = $0.asString else { return }
            calls?.app.sheet.close()
            calls?.share(link)
        }
    }

    override func inviteMembers() {
        guard isBroadcast else { return super.inviteMembers() }
        watching.add(call.sharedLink.start(next: { [weak self] link, _ in self?.calls?.share(link) }))
    }

    override func pickPeople(excluding: Set<PeerId>, limit: Int, _ done: @escaping ([PeerId]) -> Void) { calls?.pages?.pickMembers("", excluding: excluding, limit: limit) { done($0.map(\.id)) } }
    override func ask(_ notice: String, _ arguments: [Value], _ done: @escaping (Value) -> Void) { calls?.notice(notice, arguments, from: "calls.groupcall.notices", done) }

    private func showReactions() {
        reactionBar = calls?.app.reactionBar(pickedReactions(surface?.value("reactionStrip")).map { ReactionRules.item(.init($0)) }) { [weak self] in ReactionRules.reaction($0).map { self?.send(ReactionRules.update($0), from: nil) } }
        publish()
    }
}
#endif
