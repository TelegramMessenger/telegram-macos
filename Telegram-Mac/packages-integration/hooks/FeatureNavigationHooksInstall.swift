import Cocoa
import TelegramTheme
import FeatureNavigation
import PremiumUI
import StatisticsUI
import BoostUI
import LocationUI
import MessageTextUtils
import BusinessUI
import ChatExportUI
import PreviewSenderUI
import ChatUI
import AvatarUI
import LoomCore
import LoomUI

private final class StatisticsStoryRingAdapter: LoomHostedLayer {
    private let ring = AvatarStoryIndicatorComponent.IndicatorLayer()
    private let live: Bool

    init(live: Bool) {
        self.live = live
    }

    var layer: CALayer { ring }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        let component = AvatarStoryIndicatorComponent(stats: .init(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: live), presentation: theme)
        ring.update(component: component, availableSize: size, transition: .immediate)
    }
}

func installFeatureNavigationHooks() {
    var hooks = FeatureNavigationHooks()
    hooks.hasFeatureModal = { kind, modal in
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return PreviewSenderLoomLibrary.hasPreviewSenderModal(above: modal)
        }
    }
    hooks.emptyChatControllerType = { EmptyChatViewController.self }
    hooks.isEmptyChatController = isEmptyChatPane
    hooks.emptyChatTakesTyping = { ($0 as? TelegramLoomPluginEmptyChatController)?.takeTyping() ?? false }
    hooks.requestUserLocation = LocationNavigation.requestLocation
    hooks.fullExportRowTitle = fullExportRowTitle
    hooks.fullExportRowInfo = fullExportRowInfo
    hooks.makePreviewSenderWithContext = { urls, interaction, asMedia, attributedString, presentation, analyticsContext in
        guard let interaction = interaction as? ChatInteraction else { return nil }
        return PreviewSenderController(urls: urls, chatInteraction: interaction, asMedia: asMedia, attributedString: attributedString, presentation: presentation, analyticsContext: analyticsContext, storyAttachment: true)
    }
    FeatureNavigationHooks.install(hooks)
    installBusinessLocationHooks()
    installStatisticsBoostHooks()
}

private func installStatisticsBoostHooks() {
    var hooks = StatisticsBoostHooks()
    hooks.showGiveaway = BoostHooks.showGiveaway
    hooks.showBoostChannel = BoostHooks.showBoostChannel
    hooks.counterBadgeWidth = BoostLoomLibrary.counterBadgeWidth
    hooks.lightningIcon = BoostHooks.lightningImage
    hooks.giveawayTypeImage = BoostHooks.giveawayTypeImage
    hooks.pullMessageText = { message in
        return pullText(from: message).string as String
    }
    hooks.makeStoryRingLayer = { live in
        return StatisticsStoryRingAdapter(live: live)
    }
    StatisticsBoostHooks.install(hooks)
}

private func installBusinessLocationHooks() {
    BusinessLocationHooks.install(BusinessLocationHooks(
        showLocationPicker: LocationNavigation.showBusinessPicker,
        reverseGeocodeAddress: LocationNavigation.reverseGeocodeAddress,
        configureMapView: LocationNavigation.configureMapView,
        dequeueMapPinView: LocationNavigation.dequeueMapPinView
    ))
}
