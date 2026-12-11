import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import HotKey
import BasicAlerts
import CallCaptions
import InputDataUI
import ShortPeerRow
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import PushToTalk
import LoomCore
import LoomTelegram

public enum GroupCallSettingsLoomLibrary {
    public static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var context = base.refresh()
            context.theme.colors["listGray"] = GroupCallTheme.grayStatusColor.cgColor
            context.theme.colors["track"] = GroupCallTheme.grayStatusColor.cgColor
            context.theme.colors["highlight"] = GroupCallTheme.windowBackground.withAlphaComponent(0.25).cgColor
            context.theme.colors["purple"] = GroupCallTheme.purple.cgColor
            let fallback = context.theme.images
            let avatar = TelegramThemeHooks.shared.image(.iconGroupCallRecordAvatar1)._cgImage
            let inactiveLevelBar = GroupCallScreenUIHooks.shared.makeCallLevelBarImage(GroupCallTheme.grayStatusColor)
            context.theme.images = { name in
                switch name {
                case "icon.callLevelOff": return inactiveLevelBar
                case "groupcall.recordAvatar1": return avatar
                case "groupcall.recordAvatar2", "groupcall.recordAvatar3", "groupcall.recordAvatar4":
                    return NSImage(named: "Icon_GroupCall_Record_Avatar" + name.suffix(1))?._cgImage
                default: return fallback?(name)
                }
            }
            return context
        }
    }

    public static func mode(_ mode: VoiceChatInputMode) -> String {
        switch mode {
        case .none: return "none"
        case .always: return "always"
        case .pushToTalk: return "pushToTalk"
        }
    }

    public static func record(state: GroupCallUIState, settings: VoiceCallSettings, peer: Peer?, accountPeer: Peer, joinAs: PeerId, list: [FoundPeer]?, permission: Bool?, credentials: GroupCallStreamCredentials?, revision: Int, timeOffset: Int32) -> Value {
        let call = state.state
        let muted: Value
        switch call.defaultParticipantMuteState {
        case .muted?: muted = .bool(true)
        case .unmuted?: muted = .bool(false)
        case nil: muted = .null
        }
        return .record([
            "ready": .bool(true),
            "title": call.title.map { .string($0) } ?? .null,
            "canManage": .bool(call.canManageCall),
            "isStream": .bool(call.isStream),
            "scheduledAt": call.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
            "peer": peer.map { .record(["isCreator": .bool($0.groupAccess.isCreator)]) } ?? .null,
            "callPeer": state.peer.map { .record(["isChannel": .bool($0.isChannel), "isGigagroup": .bool($0.isGigagroup)]) } ?? .null,
            "hasActiveVideo": .bool(!state.videoActive(.list).isEmpty),
            "recordingStart": call.recordingStartTimestamp.map { .int(Int($0)) } ?? .null,
            "timeOffset": .int(Int(timeOffset)),
            "mutedByDefault": muted,
            "messagesEnabled": call.messagesEnabled.map { .record(["canChange": .bool($0.canChange), "isEnabled": .bool($0.isEnabled)]) } ?? .null,
            "joinAs": .string(String(joinAs.toInt64())),
            "account": peerRecord(accountPeer, subscribers: nil),
            "peers": list.map { .list($0.map { peerRecord($0.peer._asPeer(), subscribers: $0.subscribers) }) } ?? .null,
            "mode": .string(mode(settings.mode)),
            "shortcut": settings.pushToTalk.map { .string($0.string) } ?? .null,
            "noise": .bool(settings.noiseSuppression),
            "permission": permission.map { .bool($0) } ?? .null,
            "credentials": credentials.map { .record(["keyLength": .int($0.streamKey.count), "revision": .int(revision)]) } ?? .null,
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

    public static func make(sharedContext: any SharedAccountContextProtocol, context: any AccountContextProtocol, callState: Signal<GroupCallUIState, NoError>, call: PresentationGroupCall, captions: CallCaptionsSession? = nil) -> (libraries: LoomLibraries, avatars: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupcall, LoomTelegramLibraries.calls])
        let avatars = LoomPeerAvatars(account: context.account)
        let permission = ValuePromise<Bool?>(nil, ignoreRepeated: true)
        let credentials = Promise<GroupCallStreamCredentials?>(nil)
        let loaded = Atomic<GroupCallStreamCredentials?>(value: nil)
        let lastTitle = Atomic<String?>(value: nil)
        let revision = Atomic<Int>(value: 0)
        let timeOffset = context.account.network.getApproximateRemoteTimestamp() - Int32(Date().timeIntervalSince1970)
        let recorder = Atomic<KeyboardGlobalHandler?>(value: nil)
        let accountManager = sharedContext.accountManager

        func updateSettings(_ f: @escaping (VoiceCallSettings) -> VoiceCallSettings) {
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: accountManager, f).start()
        }
        func credential(_ field: String) -> String {
            let value = loaded.with { $0 }
            switch field {
            case "server-url": return value?.url ?? ""
            case "stream-key": return value?.streamKey ?? ""
            default: return ""
            }
        }
        func window(_ call: LoomCall) -> Window? {
            (call.origin as? NSView)?.window as? Window
        }

        if let peerId = call.peerId, let peer = call.peer, peer.groupAccess.isCreator {
            credentials.set(.single(nil) |> then(call.engine.calls.getGroupCallStreamCredentials(peerId: .init(peerId.toInt64()), isLiveStream: false, revokePreviousCredentials: false)
                |> map(Optional.init)
                |> `catch` { _ -> Signal<GroupCallStreamCredentials?, NoError> in .single(nil) }))
        }

        libraries.implementSource("groupcall.state") { _, _, update in
            let peer: Signal<Peer?, NoError>
            if let peerId = call.peerId {
                peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { $0?._asPeer() }
            } else {
                peer = .single(nil)
            }
            let inputs = combineLatest(queue: prepareQueue, callState, voiceCallSettings(accountManager), peer, context.account.postbox.loadedPeerWithId(context.peerId), call.joinAsPeerIdValue, call.displayAsPeers, permission.get(), credentials.get())
            var last: Value?
            let signal = inputs |> map { state, settings, peer, accountPeer, joinAs, list, permission, credentials -> (Value, [Peer]) in
                let previous = loaded.swap(credentials)
                let current = previous?.url == credentials?.url && previous?.streamKey == credentials?.streamKey ? revision.with { $0 } : revision.modify { $0 + 1 }
                let value = record(state: state, settings: settings, peer: peer, accountPeer: accountPeer, joinAs: joinAs, list: list, permission: permission, credentials: credentials, revision: current, timeOffset: timeOffset)
                return (value, [accountPeer] + (list ?? []).map { $0.peer._asPeer() })
            } |> deliverOnMainQueue
            let stateDisposable = signal.start(next: { value, peers in
                if lastTitle.with({ $0 }) == nil, case let .record(r) = value, let title = r["title"]?.asString {
                    _ = lastTitle.swap(title)
                }
                guard value != last else { return }
                last = value
                avatars.update(peers)
                update(value)
            })
            let permissionDisposable = (KeyboardGlobalHandler.getPermission() |> deliverOnMainQueue).start(next: { value in
                permission.set(value)
            })
            return {
                stateDisposable.dispose()
                permissionDisposable.dispose()
                _ = recorder.swap(nil)
            }
        }
        libraries.implement("groupcall.credential") { args in
            return Value.string(credential(args.first?.asString ?? ""))
        }
        libraries.implementAction("groupcall.setTitle") { args, _ in
            guard let title = args.first?.asString else { return }
            let previous = lastTitle.swap(title)
            let force = args.count > 1 && args[1].isTruthy
            if force || previous != title {
                call.updateTitle(title, force: force)
            }
        }
        libraries.implementAction("groupcall.joinAs") { args, _ in
            guard let id = args.first?.asString.flatMap({ Int64($0) }) else { return }
            call.reconnect(as: PeerId(id))
        }
        libraries.implementAction("groupcall.setComments") { args, _ in
            call.updateMessagesEnabled(isEnabled: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("groupcall.record") { args, _ in
            guard let on = args.first?.isTruthy else { return }
            if on {
                let title = args.count > 1 ? args[1].asString : nil
                let portrait: Bool? = args.count > 2 && args[2] != .null ? args[2].isTruthy : nil
                call.setShouldBeRecording(true, title: title, videoOrientation: portrait)
            } else {
                call.setShouldBeRecording(false, title: nil, videoOrientation: nil)
            }
        }
        libraries.implementAction("groupcall.setMuted") { args, _ in
            call.updateDefaultParticipantsAreMuted(isMuted: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("groupcall.setMode") { args, _ in
            let mode: VoiceChatInputMode
            switch args.first?.asString {
            case "always": mode = .always
            case "pushToTalk": mode = .pushToTalk
            default: mode = .none
            }
            updateSettings { $0.withUpdatedMode(mode) }
        }
        libraries.implementAction("groupcall.checkPermission") { _, _ in
            permission.set(KeyboardGlobalHandler.hasPermission())
        }
        libraries.implementAction("groupcall.openPermissions") { _, _ in
            PermissionsManager.openInputMonitoringPrefs()
        }
        libraries.implementAction("groupcall.recordShortcut") { args, loomCall in
            let event = args.first?.asString ?? ""
            let handler = KeyboardGlobalHandler(mode: .global)
            _ = recorder.swap(handler)
            handler.setKeyUpHandler(nil, success: { [weak handler] result in
                guard let handler, recorder.with({ $0 === handler }) else { return }
                _ = recorder.swap(nil)
                let value = PushToTalkValue(keyCodes: result.keyCodes, otherMouse: result.otherMouse, modifierFlags: result.modifierFlags, string: result.string)
                updateSettings { $0.withUpdatedPushToTalk(value) }
                if !event.isEmpty {
                    loomCall.send(event, [])
                }
            })
            permission.set(KeyboardGlobalHandler.hasPermission())
        }
        libraries.implementAction("groupcall.stopShortcut") { _, _ in
            _ = recorder.swap(nil)
        }
        libraries.implementAction("groupcall.setNoise") { args, _ in
            let on = args.first?.isTruthy ?? false
            updateSettings { $0.withUpdatedNoiseSuppression(on) }
        }
        libraries.implementSource("groupcall.captions") { [weak captions] _, _, update in
            guard let captions else { return {} }
            let state = combineLatest(captions.isAvailable, captions.state)
                |> map { available, state -> Value in .record(["available": .bool(available), "enabled": .bool(state.isEnabled)]) }
                |> distinctUntilChanged
                |> deliverOnMainQueue
            let disposable = state.start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("groupcall.setCaptions") { [weak captions] args, _ in
            guard let captions, let enabled = args.first else { return }
            captions.setEnabled(enabled.isTruthy)
        }
        libraries.implementAction("groupcall.resetLink") { _, _ in
            call.resetListenerLink()
        }
        libraries.implementAction("groupcall.revokeKey") { _, loomCall in
            guard let peerId = call.peerId, let window = window(loomCall) else { return }
            let signal = call.engine.calls.getGroupCallStreamCredentials(peerId: .init(peerId.toInt64()), isLiveStream: false, revokePreviousCredentials: true)
            _ = showModalProgress(signal: signal, for: window).start(next: { value in
                credentials.set(.single(value))
            })
        }
        libraries.implementAction("groupcall.copy") { args, _ in
            let value = credential(args.first?.asString ?? "")
            guard !value.isEmpty else { return }
            copyToClipboard(value)
        }
        libraries.implementAction("groupcall.end") { _, loomCall in
            guard let window = window(loomCall) else { return }
            _ = showModalProgress(signal: call.sharedContext.endGroupCall(terminate: true), for: window).start()
        }
        libraries.implementAction("groupcall.confirm") { args, loomCall in
            guard args.count >= 4, let window = window(loomCall) else { return }
            let event = args[0].text
            let cancel = args.count > 4 && args[4] != .null ? args[4].text : nil
            if let cancel {
                verifyAlert_button(for: window, header: args[1].text, information: args[2].text, ok: args[3].text, cancel: cancel, successHandler: { _ in
                    loomCall.send(event, [])
                }, presentation: TelegramThemeHooks.shared.darkAppearance())
            } else {
                verifyAlert_button(for: window, header: args[1].text, information: args[2].text, ok: args[3].text, successHandler: { _ in
                    loomCall.send(event, [])
                }, presentation: TelegramThemeHooks.shared.darkAppearance())
            }
        }
        return (libraries, avatars)
    }
}
