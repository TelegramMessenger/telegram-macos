import TelegramContext
import InputDataUI
import LoomUI

public func Star_SubscriptionScreen(context: any AccountContextProtocol, subscription: Star_Subscription) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let tableText = LoomHostText(limit: 12, keepsTextForRegistration: true)
    return LoomScreens.make(
        .bundled(id: "stars.subscription", bundle: .module),
        environment: environment,
        account: context,
        state: StarSubscriptionHero.state(subscription: subscription),
        libraries: StarsLoomLibrary.make(context: context, subscription: subscription, tableText: tableText),
        media: StarSubscriptionHero.media(),
        images: StarSubscriptionHero.images(context: context, subscription: subscription),
        hostTextRegistry: tableText,
        aboveNativesInScrolls: true,
        meta: StarsLoomLibrary.subscriptionPresentation(subscription)
    ) as? LoomModalController
}
