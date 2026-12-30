import TelegramEngineBackend
import OnDeviceSpeech
import FoundationUtils
import InAppSettings
import InputDataUI
import Foundation
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class GroupCallSettingsInput: LoomScreenLibrary, LoomPageBackend {
    private let call: PresentationGroupCall
    private weak var captions: CallCaptionsSession?
    private let settings: Signal<Value, NoError>
    private let credentials = Promise<GroupCallStreamCredentials?>(nil)
    private let streamPeer: EnginePeer.Id?
    private let permission = ValuePromise<Bool?>(nil, ignoreRepeated: true)
    private let permissionDisposable: Disposable
    private var recorder: KeyboardGlobalHandler?
    private var recorded: PushToTalkValue?

    init(call: PresentationGroupCall, captions: CallCaptionsSession?, facts: Signal<GroupCallFacts, NoError>, avatars: any LoomPeerAvatarSource) {
        self.call = call
        self.captions = captions
        let manager = call.sharedContext.accountManager
        let offset = call.accountContext.account.network.getApproximateRemoteTimestamp() - Int32(Date().timeIntervalSince1970)
        permissionDisposable = (KeyboardGlobalHandler.getPermission() |> deliverOnMainQueue).start(next: permission.set)
        let engine = call.engine, accountId = engine.account.peerId, chatId = call.peerId
        streamPeer = call.peer?.groupAccess.isCreator == true ? chatId : nil
        let people = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: accountId), TelegramEngine.EngineData.Item.Peer.Peer(id: chatId ?? accountId))
        settings = combineLatest(queue: prepareQueue, facts, Self.named(voiceCallSettings(manager)), people, call.joinAsPeerIdValue, call.displayAsPeers, permission.get())
            |> mapToSignal { facts, named, people, joinAs, list, permission -> Signal<(Value, [EnginePeer]), NoError> in
                guard let account = people.0 else { return .complete() }
                let value = Self.record(facts: facts, settings: named.settings, shortcut: named.shortcut, peer: chatId == nil ? nil : people.1, accountPeer: account, joinAs: joinAs, list: list, permission: permission, timeOffset: offset)
                return .single((value, [account] + (list ?? []).map(\.peer)))
            }
            |> distinctUntilChanged(isEqual: { $0.0 == $1.0 })
            |> deliverOnMainQueue
            |> map { value, peers in
                avatars.update(peers)
                return value
            }
        if let streamPeer { credentials.set(.single(nil) |> then(engine.calls.getGroupCallStreamCredentials(peerId: streamPeer, isLiveStream: false, revokePreviousCredentials: false) |> map(Optional.init) |> `catch` { _ in .single(nil) })) }
    }

    deinit {
        permissionDisposable.dispose()
    }

    static func open(call: PresentationGroupCall, captions: CallCaptionsSession?, facts: Signal<GroupCallFacts, NoError>, window: PlatformWindow) {
        let presentation = darkAppearance, avatars = LoomPeerAvatars.make(account: call.accountContext.account)
        let input = GroupCallSettingsInput(call: call, captions: captions, facts: facts, avatars: avatars)
        guard let environment = InputDataUIHooks.loomEnvironment(presentation),
              let modal = LoomScreens.modal("calls.groupsettings", environment: environment, account: call.accountContext, native: ["input": input, "images": avatars, "presentation": presentation]) else { return }
        LoomScreens.present(modal, for: window)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] in self?.shortcut($0, screen: screen) }
    }

    private var captionState: Signal<Value, NoError> {
        guard let captions else { return .never() }
        return combineLatest(captions.isAvailable, captions.state)
            |> map { Value.record(["available": .bool($0), "enabled": .bool($1.isEnabled)]) }
            |> distinctUntilChanged
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let values: Signal<Value, NoError>
        switch read.operation {
        case .groupSettings: values = settings
        case .groupCaptions: values = captionState
        case .groupCredentials: values = credentials.get() |> map { $0.map { LoomAppData.streamCredentials(url: $0.url, key: $0.streamKey) } ?? .null }
        default: return nil
        }
        return (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ request: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        func save(_ change: @escaping (VoiceCallSettings) -> VoiceCallSettings) { _ = updateVoiceCallSettingsSettingsInteractively(accountManager: call.sharedContext.accountManager, change).start() }
        switch action.fields {
        case let .setGroupTitle(title, force): call.updateTitle(title, force: force)
        case let .joinGroupAs(id): Int64(id).map { call.reconnect(as: EnginePeer.Id($0)) }
        case let .setGroupComments(enabled): call.updateMessagesEnabled(isEnabled: enabled)
        case let .recordGroup(on, title, portrait): call.setShouldBeRecording(on, title: on ? title : nil, videoOrientation: on ? portrait : nil)
        case let .muteNewMembers(muted): call.updateDefaultParticipantsAreMuted(isMuted: muted)
        case let .setInputMode(mode): save { $0.with(\.mode, mode == "always" ? .always : mode == "pushToTalk" ? .pushToTalk : .none) }
        case let .setNoiseSuppression(enabled): save { $0.with(\.noiseSuppression, enabled) }
        case let .setGroupCaptions(enabled): captions?.setEnabled(enabled, remember: true)
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ request: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.operation {
        case .resetGroupLink: request.complete(call.resetSpeakerLink(), value: Value.bool)
        case .endGroup: request.complete(call.sharedContext.endGroupCall(terminate: true))
        case .revokeGroupKey:
            guard let streamPeer else { request.fail("peer"); break }
            request.complete(call.engine.calls.getGroupCallStreamCredentials(peerId: streamPeer, isLiveStream: false, revokePreviousCredentials: true) |> afterNext { [credentials] in credentials.set(.single($0)) })
        default: return false
        }
        return true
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
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: call.sharedContext.accountManager) { $0.with(\.pushToTalk, saved) }.start()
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
        withKeyboardLayout(settings) |> map { ($0, $0.pushToTalk.map(names) ?? .null) }
    }

    static func record(facts: GroupCallFacts, settings: VoiceCallSettings, shortcut: Value, peer: EnginePeer?, accountPeer: EnginePeer, joinAs: EnginePeer.Id, list: [FoundPeer]?, permission: Bool?, timeOffset: Int32) -> Value {
        let call = facts.state
        return .record([
            "ready": .bool(true),
            "title": call.title.map(Value.string) ?? .null,
            "canManage": .bool(call.canManageCall),
            "isStream": .bool(call.isStream),
            "scheduledAt": call.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
            "peer": peer.map { .record(["isCreator": .bool($0._asPeer().groupAccess.isCreator)]) } ?? .null,
            "callPeer": facts.chatPeer.map { .record(["isChannel": .bool($0._asPeer().isChannel), "isGigagroup": .bool($0._asPeer().isGigagroup)]) } ?? .null,
            "hasActiveVideo": .bool(facts.activeVideos.contains { $0.mode == .list }),
            "recordingStart": call.recordingStartTimestamp.map { .int(Int($0)) } ?? .null,
            "timeOffset": .int(Int(timeOffset)),
            "mutedByDefault": call.defaultParticipantMuteState.map { .bool($0 == .muted) } ?? .null,
            "messagesEnabled": call.messagesEnabled.map { .record(["canChange": .bool($0.canChange), "isEnabled": .bool($0.isEnabled)]) } ?? .null,
            "joinAs": .string(String(joinAs.toInt64())),
            "account": peerRecord(accountPeer, subscribers: nil),
            "peers": list.map { .list($0.map { peerRecord($0.peer, subscribers: $0.subscribers) }) } ?? .null,
            "mode": .string(mode(settings.mode)),
            "shortcut": shortcut,
            "noise": .bool(settings.noiseSuppression),
            "permission": permission.map(Value.bool) ?? .null,
        ] as LoomRecord)
    }

    private static func peerRecord(_ peer: EnginePeer, subscribers: Int32?) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "kind": .string(peer._asPeer().isChannel ? "channel" : (peer._asPeer().isSupergroup || peer._asPeer().isGroup ? "group" : "")),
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

struct PushToTalkShortcut: LoomEncodableRecord {
    struct Key: Encodable {
        let code: UInt16
        let character: String?
        let control, option, shift, command: Bool
    }

    let system = systemKeyName
    let modifier: Key?
    let keys: [Key]
    let mouse: [Int]

    init(_ value: PushToTalkValue, character: (UInt16) -> String? = Platform.current.input.latinCharacter(forKeyCode:)) {
        func key(_ code: UInt16, flags: PlatformModifierFlags = []) -> Key {
            Key(code: code, character: character(code),
                control: flags.contains(.control), option: flags.contains(.option),
                shift: flags.contains(.shift), command: flags.contains(.command))
        }
        modifier = value.modifierFlags.max { $0.flag < $1.flag }.map { key($0.keyCode, flags: .init(rawValue: $0.flag)) }
        keys = value.keyCodes.map { key($0) }
        mouse = value.otherMouse
    }
}

private func pushToTalkKeyNames(_ value: PushToTalkValue) -> Value {
    PushToTalkShortcut(value).loomValue
}
