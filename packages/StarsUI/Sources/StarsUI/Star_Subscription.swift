import TelegramContext
import InputDataUI
import LoomUI

func Star_SubscriptionScreen(context: any AccountContextProtocol, id: String) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "stars.subscription", bundle: .module),
        environment: environment,
        account: context,
        state: ["subscriptionId": .string(id)],
        media: StarsSceneView.media,
        aboveNativesInScrolls: true
    ) as? LoomScreenModal
}
