import HiddenChats
import SwiftSignalKit
import TelegramScreenBackend
import TelegramUtils
import Foundation
import LoomUI; import PlatformServices; import TelegramTheme
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SettingsRules
import TelegramEngineBackend

struct PrivacyExceptions {
    let title: String
    let initialPeers: [PeerId: SelectivePrivacyPeer]
    var premiumUsers: Bool?
    var enableForBots: Bool?
    var feeExceptions = false
    let updated: ([PeerId: SelectivePrivacyPeer]) -> Void

    func open(_ context: any AccountContextProtocol, from call: LoomCall) {
        let visibility = HiddenChatsContext.context(for: context.account).current
        let hidden = initialPeers.filter { !visibility.allowsActivity(from: $0.key) }
        var visible = initialPeers.filter { hidden[$0.key] == nil }
        for (category, enabled) in [(ChatListFilterPeerCategories.premiumUsers, premiumUsers), (.miniApps, enableForBots)] where enabled == true {
            let peer = TelegramFilterCategory(category: category)
            visible[peer.id] = SelectivePrivacyPeer(peer: peer, participantCount: nil)
        }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        func data(_ peers: [SelectivePrivacyPeer]) -> Value {
            avatars.update(peers.map(\.peer))
            return ["ready": true, "items": .list(peers.map { entry in
                let category = (entry.peer as? TelegramFilterCategory)?.category
                let id = category == .premiumUsers ? "premiumUsers" : category == .miniApps ? "miniApps" : String(entry.peer.id.toInt64())
                return ["id": .string(id), "category": category == nil ? .null : .string(id),
                        "key": .string(String(entry.peer.id.toInt64())), "avatar": .string(LoomPeerAvatars.name(entry.peer.id)),
                        "participantCount": entry.participantCount.map { .int(Int($0)) } ?? .null].withPeerTitle(entry.peer)
            })]
        }
        var current = Array(visible.values)
        let picker = MetaDisposable()
        guard let screen = LoomScreens.open("settings.privacy.exceptions", context: context, state: ["data": data(current), "feeExceptions": .bool(feeExceptions)], native: ["title": title, "images": avatars],
                                      presentation: .push, navigation: call.ownerScreen?.navigationController, onClose: { picker.dispose() }) as? LoomScreenController else { return }
        screen.onPublish = { [weak screen] value in
            if let keys = value.asList {
                let ids = Set(keys.compactMap { Int64($0.text).map(PeerId.init) })
                current = current.filter { ids.contains($0.peer.id) }
                var result = hidden
                for entry in current { result[entry.peer.id] = entry }
                updated(result)
            } else if value.asString == "add" {
                let selected = LoomPeerPicker.present(window: context.window, context: context, title: title, source: .chats(settings: [.groups, .contacts, .remote, .bots], premiumBlock: premiumUsers != nil, miniappsBlock: enableForBots != nil), limit: 0, selectedPeerIds: Set(current.map { $0.peer.id }))
                let peers = selected |> deliverOnMainQueue |> mapToSignal { context.engine.mergePrivacyExceptionPeers(current, picked: $0) |> deliverOnMainQueue }
                picker.set(peers.start(next: { [weak screen] peers in
                    current = peers
                    screen?.handle("picked", [data(peers)])
                }))
            }
        }
    }
}

public final class MessageFeeExceptions: LoomBoundLibrary, LoomPageBackend {
    private let settings: GlobalPrivacySettings
    var exceptions: PrivacyFeeExceptions

    public init?(_ arguments: LoomScreenArguments) {
        guard let original: SelectivePrivacySettings = arguments.native("noPaidMessages"), let settings: GlobalPrivacySettings = arguments.native("globalSettings") else { return nil }
        (self.settings, exceptions) = (settings, PrivacyFeeExceptions(original))
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["initial"] = ["selection": settings.nonContactChatsPrivacy.loomSelection, "exceptionCounts": selectivePrivacyPeerUsers(exceptions.peers)]
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .privacyExceptions(list, title):
            guard list == "enable", let screen = call.ownerScreen, let context = screen.account as? any AccountContextProtocol else { return true }
            PrivacyExceptions(title: title, initialPeers: exceptions.peers, feeExceptions: true) { [weak self, weak screen] peers in
                guard let self else { return }
                self.exceptions.peers = peers
                screen?.handle("exceptionsUpdated", [selectivePrivacyPeerUsers(peers), .bool(self.exceptions.changed)])
            }.open(context, from: call)
        case let .setMessagePrivacy(inputSelection):
            var selection: GlobalPrivacySettings.NonContactChatsPrivacy?
            if let rule = inputSelection, let mode = rule["mode"]?.asString, let price = rule["price"]?.asInt, let nanos = rule["nanos"]?.asInt {
                selection = mode == "paid" ? .paidMessages(.init(value: Int64(price), nanos: Int32(nanos))) : mode == "contacts" ? .requirePremium : .everybody
            }
            let store = (call.ownerScreen?.account as? any AccountContextProtocol)?.privacyStore, exceptions = exceptions, privacy = backend.engine.privacy
            if let selection { backend.privacyChanges.edit("messages") { $0.nonContactChatsPrivacy = selection } }
            if exceptions.changed { backend.privacyChanges.change("messages") { now in exceptions.settings(over: now.noPaidMessages).map { [privacy.updateSelectiveAccountPrivacySettings(type: .noPaidMessages, settings: $0)] } ?? [] } }
            store?.updatePrivacySettings {
                if let selection { $0.globalSettings.nonContactChatsPrivacy = selection }
                if let changed = exceptions.settings(over: $0.noPaidMessages) { $0.noPaidMessages = changed }
            }
            store?.refreshPrivacy()
        default: return false
        }
        return true
    }
}
