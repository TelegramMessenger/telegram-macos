import TelegramEngineBackend
import OnDeviceSpeech
import FoundationUtils
import HotKey
import InAppSettings
import InputDataUI
import LoomUI
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class GroupCallSettingsInput: LoomScreenLibrary {
    public let call: PresentationGroupCall
    public weak var captions: CallCaptionsSession?
    public let settings: (Signal<Peer?, NoError>, Signal<Peer, NoError>) -> Signal<Value, NoError>
    private let permission = ValuePromise<Bool?>(nil, ignoreRepeated: true)
    private let permissionDisposable: Disposable
    private var recorder: KeyboardGlobalHandler?
    private var recorded: PushToTalkValue?
    private var release: (() -> Void)?

    init(call: PresentationGroupCall, captions: CallCaptionsSession?, facts: Signal<GroupCallFacts, NoError>, avatars: any LoomPeerAvatarSource) {
        self.call = call
        self.captions = captions
        let manager = call.sharedContext.accountManager
        let offset = call.accountContext.account.network.getApproximateRemoteTimestamp() - Int32(Date().timeIntervalSince1970)
        permissionDisposable = (KeyboardGlobalHandler.getPermission() |> deliverOnMainQueue).start(next: permission.set)
        settings = { [permission] peer, account in
            combineLatest(queue: prepareQueue, facts, Self.named(voiceCallSettings(manager)), peer, account, call.joinAsPeerIdValue, call.displayAsPeers, permission.get())
            |> map { facts, named, peer, account, joinAs, list, permission -> (Value, [Peer]) in
                let value = Self.record(facts: facts, settings: named.settings, shortcut: named.shortcut, peer: peer, accountPeer: account, joinAs: joinAs, list: list, permission: permission, timeOffset: offset)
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
        release?()
    }

    static func open(call: PresentationGroupCall, captions: CallCaptionsSession?, facts: Signal<GroupCallFacts, NoError>, window: PlatformWindow) {
        let presentation = darkAppearance, avatars = LoomPeerAvatars.make(account: call.accountContext.account)
        let input = GroupCallSettingsInput(call: call, captions: captions, facts: facts, avatars: avatars)
        guard let environment = InputDataUIHooks.loomEnvironment(presentation),
              let provider = call.accountContext as? any LoomAppDataAccountProviding else { return }
        let manager = call.sharedContext.accountManager
        let session = provider.loomAppData.activeCall(peerId: call.peerId, creator: call.peer?.groupAccess.isCreator == true, settings: input.settings, captions: input.captionState, edit: { [weak input] edit in
            guard let input else { return }
            switch edit {
            case let .title(title, force): call.updateTitle(title, force: force)
            case let .identity(id): call.reconnect(as: id)
            case let .comments(enabled): call.updateMessagesEnabled(isEnabled: enabled)
            case let .record(on, title, orientation): call.setShouldBeRecording(on, title: on ? title : nil, videoOrientation: on ? orientation : nil)
            case let .mute(muted): call.updateDefaultParticipantsAreMuted(isMuted: muted)
            case let .input(value):
                let mode: VoiceChatInputMode = value == "always" ? .always : value == "pushToTalk" ? .pushToTalk : .none
                _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedMode(mode) }.start()
            case let .noise(enabled):
                _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedNoiseSuppression(enabled) }.start()
            case let .captions(enabled): input.captions?.setEnabled(enabled, remember: true)
            case .resetLink: call.resetListenerLink()
            }
        }, end: { call.sharedContext.endGroupCall(terminate: true) })
        input.release = session.close
        guard let modal = LoomScreens.modal("calls.groupsettings", environment: environment, account: call.accountContext, native: ["source": session.key, "input": input, "images": avatars, "presentation": presentation]) else { return }
        LoomScreens.present(modal, for: window)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] in self?.shortcut($0, screen: screen) }
    }

    public func close() { release?() }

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
        case "openPermissions": Platform.current.workspace.openSettings(.inputMonitoring)
        case "stopShortcut": recorder = nil
        case "recordShortcut":
            let handler = KeyboardGlobalHandler(mode: .global)
            recorder = handler
            handler.recordShortcut { [weak self, weak handler, weak screen] value in
                guard let self, let handler, recorder === handler else { return }
                recorder = nil
                recorded = value
                _ = screen?.handle("shortcutRecorded", [value.map(pushToTalkKeyNames) ?? .null])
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

    static func named(_ settings: Signal<VoiceCallSettings, NoError>, by names: @escaping (PushToTalkValue) -> Value = pushToTalkKeyNames) -> Signal<(settings: VoiceCallSettings, shortcut: Value), NoError> {
        settings |> deliverOnMainQueue |> map { ($0, $0.pushToTalk.map(names) ?? .null) }
    }

    static func record(facts: GroupCallFacts, settings: VoiceCallSettings, shortcut: Value, peer: Peer?, accountPeer: Peer, joinAs: PeerId, list: [FoundPeer]?, permission: Bool?, timeOffset: Int32) -> Value {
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
            "shortcut": shortcut,
            "noise": .bool(settings.noiseSuppression),
            "permission": permission.map(Value.bool) ?? .null,
        ] as LoomRecord)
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

#if os(macOS)
private let systemKeyName = "⌘"
#elseif os(Windows)
private let systemKeyName = "Win"
#else
private let systemKeyName = "Super"
#endif

private func pushToTalkKeyNames(_ value: PushToTalkValue) -> Value {
    let character = Platform.current.input.latinCharacter(forKeyCode:)
    let modifier = value.modifierFlags.max { $0.flag < $1.flag }.map { KeyNames.text(keyCode: $0.keyCode, modifiers: $0.flag, character: character) } ?? ""
    return .record([
        "system": .string(systemKeyName),
        "modifier": .string(modifier),
        "keys": .list(value.keyCodes.map { .string(KeyNames.text(keyCode: $0, character: character)) }),
        "mouse": .list(value.otherMouse.map { .int($0) }),
    ])
}
