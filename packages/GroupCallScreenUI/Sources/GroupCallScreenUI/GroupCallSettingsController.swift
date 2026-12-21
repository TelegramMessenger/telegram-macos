import OnDeviceSpeech
import FoundationUtils
import HotKey
import InAppSettings
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import TelegramTheme
import TelegramUtils


public final class GroupCallSettingsInput {
    public let call: PresentationGroupCall
    public weak var captions: CallCaptionsSession?
    public let settings: (Signal<Peer?, NoError>, Signal<Peer, NoError>) -> Signal<Value, NoError>
    private let permission = ValuePromise<Bool?>(nil, ignoreRepeated: true)
    private let permissionDisposable: Disposable
    private var recorder: KeyboardGlobalHandler?
    private var recorded: PushToTalkValue?
    var close: (() -> Void)?

    init(call: PresentationGroupCall, captions: CallCaptionsSession?, facts: Signal<GroupCallFacts, NoError>, avatars: any LoomPeerAvatarSource) {
        self.call = call
        self.captions = captions
        let manager = call.sharedContext.accountManager
        let offset = call.accountContext.account.network.getApproximateRemoteTimestamp() - Int32(Date().timeIntervalSince1970)
        permissionDisposable = (KeyboardGlobalHandler.getPermission() |> deliverOnMainQueue).start(next: permission.set)
        settings = { [permission] peer, account in
            combineLatest(queue: prepareQueue, facts, voiceCallSettings(manager), peer, account, call.joinAsPeerIdValue, call.displayAsPeers, permission.get())
            |> map { facts, settings, peer, account, joinAs, list, permission -> (Value, [Peer]) in
                let value = Self.record(facts: facts, settings: settings, peer: peer, accountPeer: account, joinAs: joinAs, list: list, permission: permission, timeOffset: offset)
                return (value, [account] + (list ?? []).map { $0.peer._asPeer() })
            }
            |> distinctUntilChanged(isEqual: { $0.0 == $1.0 })
            |> deliverOnMainQueue
            |> map { value, peers in
                avatars.update(peers)
                return value
            }
        }
    }

    deinit {
        permissionDisposable.dispose()
        close?()
    }

    public var captionState: Signal<Value, NoError> {
        guard let captions else { return .never() }
        return combineLatest(captions.isAvailable, captions.state)
            |> map { Value.record(["available": .bool($0), "enabled": .bool($1.isEnabled)]) }
            |> distinctUntilChanged
    }

    func shortcut(_ value: Value, screen: LoomScreenController?) {
        guard let args = value.asList else { return }
        switch args.first?.asString {
        case "checkPermission": permission.set(KeyboardGlobalHandler.hasPermission())
        case "openPermissions": PermissionsManager.openInputMonitoringPrefs()
        case "stopShortcut": recorder = nil
        case "recordShortcut":
            let handler = KeyboardGlobalHandler(mode: .global)
            recorder = handler
            handler.setKeyUpHandler(nil) { [weak self, weak handler, weak screen] result in
                guard let self, let handler, recorder === handler else { return }
                recorder = nil
                let value = PushToTalkValue(keyCodes: result.keyCodes, otherMouse: result.otherMouse, modifierFlags: result.modifierFlags, string: "")
                recorded = value
                _ = screen?.handle("shortcutRecorded", [pushToTalkKeyNames(value)])
            }
            permission.set(KeyboardGlobalHandler.hasPermission())
        case "saveShortcut":
            guard var saved = recorded, args.count == 2, let text = args[1].asString else { return }
            recorded = nil
            saved.string = text
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: call.sharedContext.accountManager) { $0.withUpdatedPushToTalk(saved) }.start()
        default: break
        }
    }

    static func mode(_ mode: VoiceChatInputMode) -> String {
        switch mode {
        case .none: return "none"
        case .always: return "always"
        case .pushToTalk: return "pushToTalk"
        }
    }

    static func record(facts: GroupCallFacts, settings: VoiceCallSettings, peer: Peer?, accountPeer: Peer, joinAs: PeerId, list: [FoundPeer]?, permission: Bool?, timeOffset: Int32) -> Value {
        let call = facts.state
        return .record([
            "ready": .bool(true),
            "title": call.title.map(Value.string) ?? .null,
            "canManage": .bool(call.canManageCall),
            "isStream": .bool(call.isStream),
            "scheduledAt": call.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
            "peer": peer.map { .record(["isCreator": .bool($0.groupAccess.isCreator)]) } ?? .null,
            "callPeer": facts.chatPeer.map { .record(["isChannel": .bool($0.isChannel), "isGigagroup": .bool($0.isGigagroup)]) } ?? .null,
            "hasActiveVideo": .bool(facts.activeVideos.contains { $0.mode == .list }),
            "recordingStart": call.recordingStartTimestamp.map { .int(Int($0)) } ?? .null,
            "timeOffset": .int(Int(timeOffset)),
            "mutedByDefault": call.defaultParticipantMuteState.map { .bool($0 == .muted) } ?? .null,
            "messagesEnabled": call.messagesEnabled.map { .record(["canChange": .bool($0.canChange), "isEnabled": .bool($0.isEnabled)]) } ?? .null,
            "joinAs": .string(String(joinAs.toInt64())),
            "account": peerRecord(accountPeer, subscribers: nil),
            "peers": list.map { .list($0.map { peerRecord($0.peer._asPeer(), subscribers: $0.subscribers) }) } ?? .null,
            "mode": .string(mode(settings.mode)),
            "shortcut": settings.pushToTalk.map(pushToTalkKeyNames) ?? .null,
            "noise": .bool(settings.noiseSuppression),
            "permission": permission.map(Value.bool) ?? .null,
        ])
    }

    private static func peerRecord(_ peer: Peer, subscribers: Int32?) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "kind": .string(peer.isChannel ? "channel" : (peer.isSupergroup || peer.isGroup ? "group" : "")),
            "subscribers": subscribers.map { .int(Int($0)) } ?? .null,
        ])
    }
}

private func pushToTalkKeyNames(_ value: PushToTalkValue) -> Value {
    let modifier = value.modifierFlags.max { $0.flag < $1.flag }.flatMap { StringFromKeyCode($0.keyCode, $0.flag) } ?? ""
    return .record([
        "modifier": .string(modifier),
        "keys": .list(value.keyCodes.map { .string(StringFromKeyCode($0, 0) ?? "") }),
        "mouse": .list(value.otherMouse.map { .int($0) }),
    ])
}

func GroupCallSettingsController(facts: Signal<GroupCallFacts, NoError>, call: PresentationGroupCall, captions: CallCaptionsSession? = nil) -> LoomPresentable? {
    let context = call.accountContext
    let presentation = TelegramThemeHooks.shared.darkAppearance()
    let avatars = LoomPeerAvatars.make(account: context.account)
    let input = GroupCallSettingsInput(call: call, captions: captions, facts: facts, avatars: avatars)
    guard let base = InputDataUIHooks.shared.loomEnvironment(presentation),
          let session = GroupCallScreenUIHooks.shared.settingsSession?(context, input) else { return nil }
    input.close = session.close
    let controller = LoomScreens.make(.bundled(id: "calls.groupsettings", bundle: .module), environment: base, account: context,
        state: ["source": .string(session.key)], images: avatars, presentation: presentation, onClose: session.close)
    guard let screen = (controller as? LoomScreenModal)?.screen else { return nil }
    screen.onPublish = { [weak screen] value in input.shortcut(value, screen: screen) }
    return controller
}
