import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

public enum PeerInfoLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("peer.editbotusername", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            return EditBotUsernameLoomLibrary.make(context: context, peerId: peerId)
        })
        LoomScreenRegistry.register("peerinfo.agentprovider", bundle: .module, makeLibraries: { _, arguments in
            guard let service = arguments.native("service", as: (any AgentService).self) else {
                return nil
            }
            let start = arguments.native("start", as: (() -> Void).self) ?? {}
            return AgentProviderLoomLibrary.make(service: service, start: start)
        })
        LoomScreenRegistry.register("peerinfo.secretkey", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            return SecretChatKeyLoomLibrary.make(context: context, peerId: peerId)
        })
        LoomScreenRegistry.register("peerinfo.similarbots", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            let recommendedBots = arguments.native("recommendedBots", as: RecommendedBots.self)
            let profileTheme = arguments.native("profileTheme", as: Signal<PeerInfoRowTheme?, NoError>.self) ?? .single(nil)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            return SimilarBotsLoomLibrary.make(
                context: context,
                peerId: peerId,
                recommendedBots: recommendedBots,
                profileTheme: profileTheme,
                analyticsContext: analyticsContext
            )
        })
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
