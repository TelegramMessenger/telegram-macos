import AppAnalytics
import TelegramContext
import TelegramTheme
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InputDataUI
import PremiumUI
import StarsUI
import DateSelectorUI
import InactiveChannelsUI
import ReportUI
import StatisticsUI
import BoostUI
import CalendarUI
import PaymentsUI
import WidgetUI
import InstantPageUI
import WebAppUI
import LocationUI
import BusinessUI
import MapKit
import ChatExportUI
import CallsUI
import GalleryUI
import PeerInfoUI
import SettingsUI
import ComposeUI
import ShareUI
import TelegramCallsCore
import PreviewSenderUI
import ChatUI

extension PremiumBoardingSource {
    var logSource: PremiumLogEventsSource {
        switch self {
        case .settings: return .settings
        case .noAds: return .no_ads
        case .gracePeriod: return .grace_period
        case .storyViewers: return .story_viewers
        case .storiesStealthMode: return .stories__stealth_mode
        case .storiesSaveToGallery: return .stories__save_to_gallery
        case .premiumStickers: return .premium_stickers
        case .premiumEmoji: return .premium_emoji
        case .storiesQuality: return .stories_quality
        case .savedTags: return .saved_tags
        case .messageEffects: return .message_effects
        case .aiCompose: return .ai_compose
        case .translations: return .translations
        case .noforwards: return .noforwards
        case let .channelBoost(peerId): return .channel_boost(peerId)
        }
    }
}

extension PremiumLimitKind {
    var limitType: PremiumLimitController.LimitType {
        switch self {
        case .pin: return .pin
        case .pinInArchive: return .pinInArchive
        case .savedGifs: return .savedGifs
        case .folders: return .folders
        case .chatInFolders: return .chatInFolders
        case let .pinInFolders(groupId): return .pinInFolders(groupId)
        case .faveStickers: return .faveStickers
        case .publicLink: return .publicLink
        case .channels: return .channels
        case let .uploadFile(size): return .uploadFile(size)
        case let .caption(length): return .caption(length)
        case let .about(length): return .about(length)
        case let .accounts(count): return .accounts(count)
        case .sharedFolders: return .sharedFolders
        case .sharedInvites: return .sharedInvites
        }
    }
}

func complicatedReport(_ page: SponsoredReportPage) -> ComplicatedReport {
    return .init(subject: .list(page.options.map { .init(string: $0.text, id: $0.id) }), title: page.title)
}

func makeFeatureDateSelector(context: any AccountContextProtocol, defaultDate: Date?, repeatPeriod: Int32?, request: DateSelectorRequest, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) -> ModalViewController? {
    let mode: DateSelectorMode
    switch request {
    case let .schedule(peerId):
        mode = .schedule(peerId)
    case let .date(title, doneTitle):
        mode = .date(title: title, doneTitle: doneTitle)
    }
    if let defaultDate {
        return DateSelectorModalController(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, mode: mode, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
    }
    return DateSelectorModalController(context: context, repeatPeriod: repeatPeriod, mode: mode, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
}

func installFeatureNavigationHooks() {
    var hooks = FeatureNavigationHooks()
    hooks.hasFeatureModal = { kind, modal in
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            let modals = activeModalControllers(for: modal?.window ?? mainWindow)
            let candidates: ArraySlice<ViewController>
            if let modal, let index = modals.firstIndex(where: { $0 === modal }) {
                candidates = modals[(index + 1)...]
            } else {
                candidates = modals[...]
            }
            return candidates.contains(where: PreviewSenderLoomLibrary.isPreviewSenderModal)
        }
    }
    hooks.emptyChatControllerType = {
        return EmptyChatViewController.self
    }
    hooks.isEmptyChatController = isEmptyChatPane
    hooks.requestUserLocation = {
        return requestUserLocation() |> map { result -> UserLocationRequestResult in
            switch result {
            case let .success(location):
                return .success(location)
            }
        } |> `catch` { error -> Signal<UserLocationRequestResult, NoError> in
            switch error {
            case .restricted: return .single(.restricted)
            case .notDetermined: return .single(.notDetermined)
            case .denied: return .single(.denied)
            case .wifiRequired: return .single(.wifiRequired)
            case .disabled: return .single(.disabled)
            }
        }
    }
    hooks.fullExportRowTitle = {
        return fullExportRowTitle()
    }
    hooks.fullExportRowInfo = {
        return fullExportRowInfo()
    }
    hooks.applyGroupCallResult = { sharedContext, callContext in
        GroupCallUIHooks.shared.applyGroupCallResult(sharedContext, callContext as! (any GroupCallContextProtocol))
    }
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
    hooks.showGiveaway = { context, peerId, prepaid, isGroup in
        if let giveaway = GiveawayModalController(context: context, peerId: peerId, prepaid: prepaid, isGroup: isGroup) {
            showModal(with: giveaway, for: context.window)
        }
    }
    hooks.showBoostChannel = { context, peer, status, myStatus, onlyFeatures in
        if let boost = BoostChannelModalController(context: context, peer: peer, boosts: status, myStatus: myStatus, onlyFeatures: onlyFeatures) {
            showModal(with: boost, for: context.window)
        }
    }
    hooks.counterBadgeWidth = { count in
        return BoostLoomLibrary.counterBadgeWidth(count)
    }
    hooks.lightningIcon = {
        return BoostHooks.shared.iconBoostLighting().precomposed()
    }
    hooks.giveawayTypeImage = { index in
        return generateGiveawayTypeImage(TelegramThemeHooks.shared.image(.iconGiveawayRandom), colorIndex: index)
    }
    StatisticsBoostHooks.install(hooks)
}

private final class BusinessLocationPickerAdapter: LocationChatInteraction {
    let locationContext: (any AccountContextProtocol)
    var onPick: ((CLLocationCoordinate2D, MapVenue?) -> Void)?

    init(context: any AccountContextProtocol) {
        self.locationContext = context
    }

    var locationPeerId: PeerId {
        return locationContext.peerId
    }

    func sendPickedLocation(_ coordinate: CLLocationCoordinate2D, _ venue: MapVenue?) {
        onPick?(coordinate, venue)
    }
}

private func installBusinessLocationHooks() {
    BusinessLocationHooks.install(BusinessLocationHooks(
        showLocationPicker: { context, current, onPick in
            let picker = BusinessLocationPickerAdapter(context: context)
            picker.onPick = { coordinate, _ in
                onPick(coordinate)
            }
            guard let modal = LocationModalController(picker, destination: .business(current)) else { return }
            showModal(with: modal, for: context.window)
        },
        reverseGeocodeAddress: { lat, lon in
            return reverseGeocodeLocation(latitude: lat, longitude: lon) |> map { $0?.fullAddress }
        },
        configureMapView: { mapView, coordinate in
            mapView.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.reuseIdentifier)
            mapView.focusVenue(at: coordinate)
        },
        dequeueMapPinView: { mapView, annotation in
            return mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.reuseIdentifier, for: annotation)
        }
    ))
}
