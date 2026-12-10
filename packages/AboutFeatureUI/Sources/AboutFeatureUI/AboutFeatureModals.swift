import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Strings
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import FeatureNavigation
import InputDataUI
import LocalAnimations
import AppAnalytics

public extension AppAction where Input == (String, AnalyticsContext), Output == Bool {
    static var aboutFeatureOpenLink: Self { .init("aboutFeature.openLink") }
}

public func showAboutCocoonModal<Context: AccountContextProtocol>(context: Context, analyticsContext: AnalyticsContext? = nil) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let openLink: (String) -> Bool = { link in
        return AppActions.perform(.aboutFeatureOpenLink, context, (link, origin)) ?? false
    }
    let configuration = AboutFeatureConfiguration(
        headerImage: TelegramThemeHooks.shared.image(.cocoon120).precomposed(),
        headerBackgroundColor: .clear,
        title: L.aboutCocoon.title,
        description: L.aboutCocoon.description,
        features: [
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionLock).precomposed(theme.colors.accent),
                title: L.aboutCocoon.featurePrivateTitle,
                description: L.aboutCocoon.featurePrivateDescription
            ),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionStatistics).precomposed(theme.colors.accent),
                title: L.aboutCocoon.featureEfficientTitle,
                description: L.aboutCocoon.featureEfficientDescription
            ),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionGift).precomposed(theme.colors.accent),
                title: L.aboutCocoon.featureForEveryoneTitle,
                description: L.aboutCocoon.featureForEveryoneDescription,
                linkCallback: openLink
            )
        ],
        footerText: L.aboutCocoon.footer,
        buttonTitle: L.monetization.introUnderstood,
        footerLinkCallback: openLink
    )

    if let controller = AboutFeatureModalController(context: context, configuration: configuration, analyticsContext: origin) {
        showModal(with: controller, for: context.window)
    }
}

public func showDisableSharingModal(context: any AccountContextProtocol, peerId: PeerId, toggle: @escaping(Bool) -> Void) {
    let isPremium = context.isPremium
    let configuration = AboutFeatureConfiguration(
        headerImage: TelegramThemeHooks.shared.image(.hand120).precomposed(),
        headerBackgroundColor: .clear,
        title: L.aboutFeature.disableSharingTitle,
        description: "",
        features: [
            .init(icon: TelegramThemeHooks.shared.image(.iconOptionNoScreenshots).precomposed(theme.colors.accent), title: L.aboutFeature.disableSharingNoScreenshots, description: L.aboutFeature.disableSharingNoScreenshotsDesc),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionNoForwarding).precomposed(theme.colors.accent),
                title: L.aboutFeature.disableSharingNoForwarding,
                description: L.aboutFeature.disableSharingNoForwardingDesc
            ),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionNoSaving).precomposed(theme.colors.accent),
                title: L.aboutFeature.disableSharingNoSaving,
                description: L.aboutFeature.disableSharingNoSavingDesc
            )
        ],
        buttonTitle: isPremium ? L.aboutFeature.disableSharingDisableButton : L.aboutFeature.disableSharingUnlockButton,
        buttonCallback: {
            if !isPremium {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noforwards, true, nil, nil))
                return
            }
            toggle(true)
        }
    )

    if let controller = AboutFeatureModalController(context: context, configuration: configuration, buttonImage: isPremium ? nil : "icon.premiumLock") {
        showModal(with: controller, for: context.window)
    }
}

public func showFirstGramsModal(context: any AccountContextProtocol, window: Window) {
    let description: String
    if let rate = context.appConfiguration.data?["ton_usd_rate"] as? Double, rate.isFinite, rate > 0 {
        let rateText = "\(rate)".prettyCurrencyNumberUsd
        description = L.aboutFeature.modalControllerFirstGramsRate(rateText)
    } else {
        description = L.aboutFeature.modalControllerFirstGramsYouCan
    }
    let configuration = AboutFeatureConfiguration(
        headerSticker: LocalAnimatedSticker.diamond,
        headerBackgroundColor: .clear,
        title: L.aboutFeature.modalControllerFirstGramsTitle,
        description: description,
        features: [
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionTelegram).precomposed(theme.colors.accent),
                title: L.aboutFeature.modalControllerFirstGramsSend,
                description: L.aboutFeature.modalControllerFirstGramsSendInfo
            ),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionCash).precomposed(theme.colors.accent),
                title: L.aboutFeature.modalControllerFirstGramsTrade,
                description: L.aboutFeature.modalControllerFirstGramsTradeInfo
            ),
            .init(
                icon: TelegramThemeHooks.shared.image(.iconOptionGram).precomposed(theme.colors.accent),
                title: L.aboutFeature.modalControllerFirstGramsStore,
                description: L.aboutFeature.modalControllerFirstGramsStoreInfo
            )
        ],
        buttonTitle: L.aboutFeature.modalControllerFirstGramsGotIt
    )

    if let controller = AboutFeatureModalController(context: context, configuration: configuration) {
        showModal(with: controller, for: window)
    }
}
