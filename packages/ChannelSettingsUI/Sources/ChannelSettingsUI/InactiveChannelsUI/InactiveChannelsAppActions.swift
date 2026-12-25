import AppAnalytics; import ChatModeTypes
import InputDataUI
import TelegramContext

public enum InactiveSource: String {
    case join = "Join.ChannelsTooMuch"
    case create = "Create.ChannelsTooMuch"
    case upgrade = "Upgrade.ChannelsTooMuch"
    case invite = "Invite.ChannelsTooMuch"
}

public func showInactiveChannels(context: any AccountContextProtocol, source: InactiveSource, analyticsContext: AnalyticsContext? = nil) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    guard let controller = LoomScreens.modal("channel.inactive", context: context, state: ["reason": .string(source.rawValue)]) else { return }
    controller.analyticsContext = origin
    controller.screen.analyticsContext = origin
    LoomScreens.present(controller, for: context.window)
}

public enum InactiveChannelsAppActions {
    public static func install() {
        AppActions.register(.chatWelcomeContents) { WelcomeMessageSetupChatContents(context: $0, peerId: $1) }
        AppActions.register(.featureShowInactiveChannels) { context, input in
            let source: InactiveSource
            switch input.0 {
            case .join: source = .join
            case .create: source = .create
            case .upgrade: source = .upgrade
            }
            if let analyticsContext = input.1 {
                showInactiveChannels(context: context, source: source, analyticsContext: analyticsContext)
            } else {
                showInactiveChannels(context: context, source: source)
            }
        }
    }
}
