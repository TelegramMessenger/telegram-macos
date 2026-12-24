#if CLIENT_CALLS
import CLoomHost
import Foundation
import InAppSettings
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientGroupCall: GroupCallRoom, ClientRoom {
    private static let refused = ["shareVideo", "shareScreencast", "inviteMembers", "shareInviteLinks", "openMessageEmoji", "shareLink", "setWindowPinned", "toggleWindowFullScreen"]

    private weak var calls: ClientCalls?
    private let call: GroupCallSession
    private let watching = DisposableSet()
    private var isPassed = false
    let peerId: PeerId?
    private(set) var surface: Screen?
    private(set) var bar: Screen?

    init(_ calls: ClientCalls, _ target: ClientRoomTarget, engine: TelegramEngine, configuration: AppConfiguration, devices: LoomAppDataCallDevices, manager: AccountManager<TelegramAccountManagerTypes>) throws {
        (self.calls, peerId) = (calls, target.peerId)
        var chosen = LoomAppDataCallDevices.Chosen()
        watching.add(devices.chosen.start(next: { chosen = $0 }))
        let admins: (PeerId) -> Signal<Set<PeerId>, NoError> = { engine.peers.channelMembers(peerId: $0, category: .admins) |> map { members in
            Set((members ?? []).filter { member in if case let .member(_, _, info, _, _, _) = member.participant { info?.rights.rights.contains(.canManageCalls) == true } else { true } }.map(\.peer.id))
        } }
        let isConference = target.peerId == nil, contexts = calls.contexts as? AccountGroupCallContextCacheImpl ?? AccountGroupCallContextCacheImpl()
        calls.contexts = contexts
        call = GroupCallSession(platform: GroupCallPlatform(
            engine: engine, configuration: { configuration }, contexts: contexts, devices: { (chosen.input, chosen.output) }, deviceChanges: devices.chosen |> map { ($0.input, $0.output) },
            isNoiseSuppressed: voiceCallSettings(manager) |> map(\.noiseSuppression), channelAdmins: admins, joinFailed: { [weak calls] in calls?.notice("groupJoinFailed", [.string($0)]) { _ in } }
        ), initialCall: (target.call, target.reference), internalId: CallSessionInternalId(), peerId: target.peerId, isChannel: target.isChannel, invite: nil, joinAsPeerId: target.joinAs, initialInfo: nil, isStream: false, streamPeerId: target.peerId,
                                keyPair: isConference ? makeCallKeyPair() : nil, conferenceSourceId: nil, isConference: isConference, initialOutput: GroupCallInitialOutput(isMuted: true), isLiveStream: false)
        super.init(call)
        let backend = LoomAppDataAccountBackend(engine: engine, hooks: LoomAppDataAccountHooks(calls.avatars, sharing: LoomFolderSharingEngine(engine)))
        surface = try calls.app.screen("calls.groupcall", background: "#000000", state: ["session": .string(open(backend.callRoom))], backend: { _ in backend }) { [weak self] in
            $0.implementAction("ui.publish") { [weak self] arguments, _ in self?.publish(arguments.first?.asList ?? []) }
            $0.implementAction("ui.pass") { [weak self] _, call in
                self?.isPassed = true
                (call.origin as? Screen)?.passEvent()
            }
        }
        bar = try calls.app.screen("calls.navigationbar", libraries: { _ in })
        surface.map(calls.avatars.attach)
        surface?.resized = { [weak self] in self?.resize($0) }
        watching.add((call.barFacts |> deliverOnMainQueue).start(next: { [weak self] in _ = self?.bar?.send("call", [.record($0), true, .double(Date().timeIntervalSince1970)]) }))
        watching.add((call.barLevel(isVisible: .single(true)) |> deliverOnMainQueue).start(next: { [weak self] in _ = self?.bar?.send("audio", [.double(Double($0))]) }))
        watching.add((call.canBeRemoved |> filter { $0 } |> deliverOnMainQueue).start(next: { [weak self] _ in self.map { $0.calls?.ended($0) } }))
    }

    deinit {
        watching.dispose()
        stop()
    }

    @discardableResult
    override func handle(_ event: String, _ arguments: [Value] = []) -> Bool {
        isPassed = false
        return surface?.send(event, arguments) == true && !isPassed
    }

    override func present(_ facts: GroupCallFacts) { facts.peers.forEach { _ = calls?.avatars.name($0) } }

    func end() { leave(terminate: false) }
    func toggleMute() { toggleSpeaker() }

    private func publish(_ command: [Value]) {
        guard let name = command.first?.asString else { return }
        let arguments = Array(command.dropFirst())
        switch name {
        case "openSettings": calls?.showSettings()
        case "openPeerInfo": peer(arguments).map { calls?.openProfile($0) }
        case "composerOpened": DispatchQueue.main.async { [weak self] in self?.handle("focusMessageInput") }
        case "showPeerMenu":
            guard arguments.count == 2 else { return }
            calls?.app.choose(arguments[1].asList ?? []) { [weak self] in self?.handle("peerMenuPicked", [$0, arguments[0]]) }
        case _ where Self.refused.contains(name): calls?.unavailable()
        default: break
        }
    }
}
#endif
