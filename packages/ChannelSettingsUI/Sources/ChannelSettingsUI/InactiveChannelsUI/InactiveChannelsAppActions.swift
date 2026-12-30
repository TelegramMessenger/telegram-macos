import AppAnalytics; import ChatModeTypes
import InputDataUI
import TelegramContext

public enum InactiveChannelsAppActions {
    public static func install() {
        AppActions.register(.chatWelcomeContents) { WelcomeMessageEditor.chat(context: $0, peerId: $1) }
        AppActions.register(.featureShowInactiveChannels) { context, input in
            let reason: String = switch input.0 {
            case .join: "Join.ChannelsTooMuch"
            case .create: "Create.ChannelsTooMuch"
            case .upgrade: "Upgrade.ChannelsTooMuch"
            }
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: input.1 ?? Analytics.shared.unresolvedContext())
            origin.withPresentation {
                _ = LoomScreens.open("channel.inactive", context: context, state: ["reason": .string(reason)], native: ["analyticsContext": origin], window: context.hostWindow)
            }
        }
    }
}
