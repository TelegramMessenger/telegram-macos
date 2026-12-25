import FeatureNavigation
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
import SettingsRules

struct PrivacyExceptions {
    let title: String
    let initialPeers: [PeerId: SelectivePrivacyPeer]
    var premiumUsers: Bool?
    var enableForBots: Bool?
    var feeExceptions = false
    let updated: ([PeerId: SelectivePrivacyPeer]) -> Void

    func open(_ context: any AccountContextProtocol, from call: LoomCall) {
        let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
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
        let opened = LoomScreens.open("settings.privacy.exceptions", context: context, state: ["data": data(current), "feeExceptions": .bool(feeExceptions)], native: ["title": title, "images": avatars],
                                      presentation: .push, navigation: call.ownerScreen?.navigationController, onClose: { picker.dispose() })
        guard let screen = opened as? LoomScreenController else { return }
        screen.onPublish = { [weak screen] value in
            if let keys = value.asList {
                let ids = Set(keys.compactMap { Int64($0.text).map(PeerId.init) })
                current = current.filter { ids.contains($0.peer.id) }
                var result = hidden
                for entry in current { result[entry.peer.id] = entry }
                updated(result)
            } else if value.asString == "add" {
                let selected = LoomPeerPicker.present(window: context.window, context: context, title: title, source: .chats(settings: [.groups, .contacts, .remote, .bots], premiumBlock: premiumUsers != nil, miniappsBlock: enableForBots != nil), limit: 0, selectedPeerIds: Set(current.map { $0.peer.id }))
                let peers = selected |> deliverOnMainQueue |> mapToSignal { context.engine.mergePrivacyExceptionPeers(current, picked: $0) } |> deliverOnMainQueue
                picker.set(peers.start(next: { [weak screen] peers in
                    current = peers
                    screen?.handle("picked", [data(peers)])
                }))
            }
        }
    }
}

public final class MessageFeeExceptions: LoomBoundLibrary {
    private let original: SelectivePrivacySettings
    private let settings: GlobalPrivacySettings
    private let updated: ((SelectivePrivacySettings, GlobalPrivacySettings) -> Void)?
    var exceptions: PrivacyFeeExceptions

    public init?(_ arguments: LoomScreenArguments) {
        guard let original: SelectivePrivacySettings = arguments.native("noPaidMessages"), let settings: GlobalPrivacySettings = arguments.native("globalSettings") else { return nil }
        (self.original, self.settings, updated) = (original, settings, arguments.native("updated"))
        exceptions = PrivacyFeeExceptions(original)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["initial"] = ["selection": settings.nonContactChatsPrivacy.loomSelection, "exceptionCounts": selectivePrivacyPeerUsers(exceptions.peers)]
    }

    public static func commit(_ call: LoomCall, _ selection: GlobalPrivacySettings.NonContactChatsPrivacy?) -> SelectivePrivacySettings? {
        guard let draft: MessageFeeExceptions = call.ownerScreen?.hostObject("feeExceptions") else { return nil }
        var settings = draft.settings
        if let selection { settings.nonContactChatsPrivacy = selection }
        let exceptions = draft.exceptions.settings
        draft.updated?(exceptions ?? draft.original, settings)
        return exceptions
    }
}
