import FeatureNavigation
import SwiftSignalKit
import TelegramUtils
import Foundation
import LoomAppKit; import TelegramTheme
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import AppAnalytics
import LoomCore

struct PrivacyExceptions {
    let title: String
    let initialPeers: [PeerId: SelectivePrivacyPeer]
    var premiumUsers: Bool?
    var enableForBots: Bool?
    var feeExceptions = false
    let updated: ([PeerId: SelectivePrivacyPeer]) -> Void

    func open(_ context: any AccountContextProtocol, from call: LoomCall) {
        LoomScreens.open("settings.privacy.exceptions", context: context, native: ["exceptions": self], presentation: .push, navigation: call.ownerScreen?.navigationController)
    }

    func configuration(_ context: any AccountContextProtocol) -> LoomScreenConfiguration {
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
        let analytics: AnalyticsScreen = feeExceptions ? .settingsPrivacyMessagesFeeExceptions : .settingsPrivacyExceptions
        var current = Array(visible.values)
        let picker = MetaDisposable()
        return LoomScreenConfiguration(title: title, state: ["data": data(current)], images: avatars, meta: ["analytics": .string(analytics.rawValue)], onClose: { picker.dispose() }, configure: { controller in
            guard let screen = controller as? LoomScreenController else { return }
            screen.onPublish = { [weak screen] value in
                if let keys = value.asList {
                    let ids = Set(keys.compactMap { Int64($0.text).map(PeerId.init) })
                    current = current.filter { ids.contains($0.peer.id) }
                    var result = hidden
                    for entry in current { result[entry.peer.id] = entry }
                    updated(result)
                } else if value.asString == "add", let selected = AppActions.perform(.settingsSelectPrivacyPeers, context, (context.window, title, premiumUsers != nil, enableForBots != nil, Set(current.map { $0.peer.id }))) {
                    let peers = selected |> deliverOnMainQueue |> mapToSignal { context.engine.mergePrivacyExceptionPeers(current, picked: $0) } |> deliverOnMainQueue
                    picker.set(peers.start(next: { [weak screen] peers in
                        current = peers
                        screen?.handle("picked", [data(peers)])
                    }))
                }
            }
        })
    }
}

extension GlobalPrivacySettings.NonContactChatsPrivacy {
    var loomSelection: Value {
        switch self {
        case .everybody: return ["mode": "everyone", "price": 0, "nanos": 0]
        case .requirePremium: return ["mode": "contacts", "price": 0, "nanos": 0]
        case let .paidMessages(amount): return ["mode": "paid", "price": .int(Int(amount.value)), "nanos": .int(Int(amount.nanos))]
        }
    }
}

public final class MessageFeeExceptions {
    private let original: SelectivePrivacySettings
    private let settings: GlobalPrivacySettings
    private let updated: ((SelectivePrivacySettings, GlobalPrivacySettings) -> Void)?
    private let initial: [PeerId: SelectivePrivacyPeer]
    var peers: [PeerId: SelectivePrivacyPeer]
    var changed: Bool { peers != initial }

    init(_ original: SelectivePrivacySettings, _ settings: GlobalPrivacySettings, _ updated: ((SelectivePrivacySettings, GlobalPrivacySettings) -> Void)?) {
        self.original = original
        self.settings = settings
        self.updated = updated
        if case let .enableContacts(peers, _, _, _) = original { initial = peers } else { initial = [:] }
        peers = initial
    }

    public static func commit(_ call: LoomCall, _ selection: GlobalPrivacySettings.NonContactChatsPrivacy?) -> SelectivePrivacySettings? {
        guard let draft: MessageFeeExceptions = call.ownerScreen?.hostObject("feeExceptions") else { return nil }
        var settings = draft.settings
        if let selection { settings.nonContactChatsPrivacy = selection }
        let exceptions: SelectivePrivacySettings? = draft.changed ? .enableContacts(enableFor: draft.peers, disableFor: [:], enableForPremium: false, enableForBots: false) : nil
        draft.updated?(exceptions ?? draft.original, settings)
        return exceptions
    }
}
