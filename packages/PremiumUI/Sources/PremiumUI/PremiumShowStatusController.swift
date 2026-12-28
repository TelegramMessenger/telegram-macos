import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramEngineBackend

public final class PremiumPrivacy: LoomBoundLibrary {
    private let libraries = LoomLibraries([LoomTelegramLibraries.premiumPrivacy])

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        libraries.bindAsync("premiumPrivacy.update") { (readTime: Bool, peerId: PeerId, call) in
            guard let changes = (context as? any LoomAppDataAccountProviding)?.loomAppData.privacyChanges else { return call.reply(.null) }
            var unlisted = false
            let change: LoomPrivacyChanges.Change = {
                if readTime { return $0.globalSettings.hideReadTime = false }
                var never: [PeerId: SelectivePrivacyPeer] = [:]
                switch $0.presence {
                case let .enableEveryone(listed), let .enableContacts(_, listed, _, _): never = listed
                case .disableEveryone: break
                }
                if never.removeValue(forKey: peerId) != nil { unlisted = true }
                $0.presence = .enableEveryone(disableFor: never)
            }
            changes.change("presence", [(\.presence, .presence)], change)
            call.waiveTimeout()
            let saved = changes.rows |> filter { !$0.contains("presence") } |> take(1) |> mapToSignal { _ in changes.asked } |> deliverOnMainQueue |> map { now -> Value in
                var wanted = now
                change(&wanted)
                return wanted == now ? .bool(unlisted) : .null
            }
            call.onCancel(saved.start(next: { call.reply($0) }).dispose)
        }
        libraries.bindAction("premiumPrivacy.subscribe") { _ in
            context.showPremium(.last_seen, features: true)
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.libraries = libraries }
}
