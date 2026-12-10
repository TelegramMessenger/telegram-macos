import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

enum StoryStealthModeLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.storyStealthMode])
        libraries.implementSource("storyStealthMode.status") { [weak context] _, _, update in
            guard let context else { return {} }
            let configuration = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState())
            let accountPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let disposable = combineLatest(queue: .mainQueue(), configuration, accountPeer).start(next: { [weak context] configuration, peer in
                guard let context else { return }
                let peerPremium = peer.map { Value.bool($0.isPremium) } ?? .null
                let cooldownUntil: Value = configuration.stealthModeState.cooldownUntilTimestamp.map { .int(Int($0)) } ?? .null
                update(.record(["peerPremium": peerPremium, "accountPremium": .bool(context.isPremium), "cooldownUntil": cooldownUntil, "timeDifference": .double(context.timeDifference)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("storyStealthMode.openPremium") { [weak context] _, _ in
            guard let context else { return }
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .storiesStealthMode, false, TelegramThemeHooks.shared.darkAppearance(), nil))
        }
        return libraries
    }
}
