import Foundation
import Cocoa
import CoreLocation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import AppAnalytics

public enum PremiumBoardingSource: Equatable {
    case settings
    case noAds
    case gracePeriod
    case storyViewers
    case storiesStealthMode
    case storiesSaveToGallery
    case premiumStickers
    case premiumEmoji
    case storiesQuality
    case savedTags
    case messageEffects
    case aiCompose
    case translations
    case noforwards
    case channelBoost(PeerId)
}

public enum PremiumLimitKind: Equatable {
    case pin
    case pinInArchive
    case savedGifs
    case folders
    case chatInFolders
    case pinInFolders(PeerGroupId)
    case faveStickers
    case publicLink
    case channels
    case uploadFile(Int?)
    case caption(Int)
    case about(Int)
    case accounts(Int)
    case sharedFolders
    case sharedInvites
}

public enum InactiveChannelsReason {
    case join
    case create
    case upgrade
}

public enum DateSelectorRequest {
    case schedule(PeerId)
    case date(title: String, doneTitle: String)
}

public enum BoostInfoSource {
    case story
    case reactions
}

public enum PaymentCheckoutResult {
    case paid
    case cancelled
    case failed
}

public enum UserLocationRequestResult {
    case success(CLLocation)
    case restricted
    case notDetermined
    case denied
    case wifiRequired
    case disabled
}

public struct SponsoredReportOption: Equatable {
    public let text: String
    public let id: Data
    public init(text: String, id: Data) {
        self.text = text
        self.id = id
    }
}

public struct SponsoredReportPage: Equatable {
    public let title: String
    public let options: [SponsoredReportOption]
    public init(title: String, options: [SponsoredReportOption]) {
        self.title = title
        self.options = options
    }
}

public enum FeatureModalKind {
    case premiumBoarding
    case previewSender
}

public extension AppAction where Input == (Window, PremiumBoardingSource?, Bool, TelegramPresentationTheme?, AnalyticsContext?), Output == Void {
    static var featureShowPremiumBoarding: Self { .init("feature.showPremiumBoarding") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var featureShowProfilePremiumBoarding: Self { .init("feature.showProfilePremiumBoarding") }
}

public extension AppAction where Input == (AnalyticsContext, (() -> NSView?)?), Output == Void {
    static var featureShowSavedTagsPremiumBoarding: Self { .init("feature.showSavedTagsPremiumBoarding") }
}

public extension AppAction where Input == (PremiumLimitKind, AnalyticsContext?), Output == Void {
    static var featureShowPremiumLimit: Self { .init("feature.showPremiumLimit") }
}

public extension AppAction where Input == (Window, CurrencyAmount.Currency, String?, Int64?, AnalyticsContext?), Output == Void {
    static var featureShowStarsPurchase: Self { .init("feature.showStarsPurchase") }
}

public extension AppAction where Input == (Window, Int64, AnalyticsContext, (Bool) -> Void), Output == Void {
    static var featureShowStarsPurchaseForStoryReply: Self { .init("feature.showStarsPurchaseForStoryReply") }
}

public extension AppAction where Input == (Window, Date?, Int32?, DateSelectorRequest, AnalyticsContext?, (Date, Int32?) -> Void, (() -> Void)?, (() -> Void)?), Output == Void {
    static var featureSelectDate: Self { .init("feature.selectDate") }
}

public extension AppAction where Input == (Window, TimePickerOption, TimePickerOption, String, String, String, String, (TimePickerOption, TimePickerOption) -> Void), Output == Void {
    static var featureSelectTimeRange: Self { .init("feature.selectTimeRange") }
}

public extension AppAction where Input == (InactiveChannelsReason, AnalyticsContext?), Output == Void {
    static var featureShowInactiveChannels: Self { .init("feature.showInactiveChannels") }
}

public extension AppAction where Input == (ReportContentSubject, String), Output == Void {
    static var featureReportContent: Self { .init("feature.reportContent") }
}

public extension AppAction where Input == (Window, String, String?, String, SponsoredReportPage, (SponsoredReportOption) -> Signal<SponsoredReportPage?, NoError>), Output == Void {
    static var featureShowSponsoredReport: Self { .init("feature.showSponsoredReport") }
}

public extension AppAction where Input == (EngineStoryItem, EnginePeer, AnalyticsContext?), Output == Void {
    static var featureOpenStoryStats: Self { .init("feature.openStoryStats") }
}

public extension AppAction where Input == (Window, Peer, ChannelBoostStatus, MyBoostStatus?, BoostInfoSource, TelegramPresentationTheme?), Output == Void {
    static var featureShowBoostInfo: Self { .init("feature.showBoostInfo") }
}

public extension AppAction where Input == (Date, Int, Bool, CGFloat?, (Date) -> Void), Output == ViewController? {
    static var featureMakeCalendarController: Self { .init("feature.makeCalendarController") }
}

public extension AppAction where Input == (BotPaymentInvoiceSource, TelegramMediaInvoice, AnalyticsContext?, ((PaymentCheckoutResult) -> Void)?), Output == ModalViewController? {
    static var featureMakePaymentsCheckoutController: Self { .init("feature.makePaymentsCheckoutController") }
}

public extension AppAction where Input == (String, TelegramMediaWebpage), Output == Void {
    static var featureOpenInstantView: Self { .init("feature.openInstantView") }
}

public extension AppAction where Input == String, Output == Signal<ModalViewController?, NoError> {
    static var featureMakeLocationPreviewController: Self { .init("feature.makeLocationPreviewController") }
}

public extension AppAction where Input == Void, Output == Void {
    static var featureShowFullExportModal: Self { .init("feature.showFullExportModal") }
}

public extension AppAction where Input == (PeerId, String?, Int64, PeerId?, AnalyticsContext?), Output == Void {
    static var featureOpenJoinChatBotWebView: Self { .init("feature.openJoinChatBotWebView") }
}

public extension AppAction where Input == Peer, Output == ContextMenuItem? {
    static var featureMakeGroupCallAvatarMenuItem: Self { .init("feature.makeGroupCallAvatarMenuItem") }
}

public extension AppAction where Input == String, Output == Signal<PeerId?, NoError> {
    static var featureCreateSupergroup: Self { .init("feature.createSupergroup") }
}

public extension AppAction where Input == (Window, String), Output == Void {
    static var featureShareLink: Self { .init("feature.shareLink") }
}

public extension AppAction where Input == Int64, Output == Bool {
    static var featureFileSizeLimitExceed: Self { .init("feature.fileSizeLimitExceed") }
}

public extension AppAction where Input == Int64?, Output == Void {
    static var featureShowFileLimit: Self { .init("feature.showFileLimit") }
}

public extension AppAction where Input == Date, Output == Void {
    static var featureUpdateAccountBirthday: Self { .init("feature.updateAccountBirthday") }
}

public enum FeatureNavigationAppActions {
    public static func showPremiumBoardingObserved(_ context: any AccountContextProtocol, _ window: Window, _ source: PremiumBoardingSource?, _ openFeatures: Bool, _ theme: TelegramPresentationTheme?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.featureShowPremiumBoarding, context, (window, source, openFeatures, theme, analyticsContext))
    }

    public static func showPremiumLimitObserved(_ context: any AccountContextProtocol, _ kind: PremiumLimitKind, analyticsContext: AnalyticsContext) {
        AppActions.perform(.featureShowPremiumLimit, context, (kind, analyticsContext))
    }

    public static func selectDateObserved(_ context: any AccountContextProtocol, _ window: Window, _ defaultDate: Date?, _ repeatPeriod: Int32?, _ request: DateSelectorRequest, analyticsContext: AnalyticsContext, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void, dismissed: @escaping () -> Void) {
        if AppActions.perform(.featureSelectDate, context, (window, defaultDate, repeatPeriod, request, analyticsContext, selectedAt, cancelled, dismissed)) == nil {
            dismissed()
        }
    }

    public static func selectDateObserved(_ context: any AccountContextProtocol, _ window: Window, _ defaultDate: Date?, _ repeatPeriod: Int32?, _ request: DateSelectorRequest, analyticsContext: AnalyticsContext, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void) {
        AppActions.perform(.featureSelectDate, context, (window, defaultDate, repeatPeriod, request, analyticsContext, selectedAt, cancelled, nil))
    }

    public static func showInactiveChannelsObserved(_ context: any AccountContextProtocol, _ reason: InactiveChannelsReason, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.featureShowInactiveChannels, context, (reason, origin))
    }

    public static func openStoryStatsObserved(_ context: any AccountContextProtocol, _ item: EngineStoryItem, _ peer: EnginePeer, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        AppActions.perform(.featureOpenStoryStats, context, (item, peer, origin))
    }

    public static func makePaymentsCheckoutObserved(_ context: any AccountContextProtocol, _ source: BotPaymentInvoiceSource, _ invoice: TelegramMediaInvoice, analyticsContext inheritedAnalyticsContext: AnalyticsContext, completion: ((PaymentCheckoutResult) -> Void)?) -> ModalViewController? {
        let analyticsContext: AnalyticsContext
        if case let .message(messageId) = source {
            analyticsContext = inheritedAnalyticsContext.restricting(peerId: messageId.peerId)
        } else {
            analyticsContext = inheritedAnalyticsContext
        }
        let lifetime = analyticsContext.beginPresentation()
        let observedCompletion: ((PaymentCheckoutResult) -> Void)? = completion.map { completion in
            return { result in
                let delivery = analyticsContext.beginPresentation()
                defer { delivery.end() }
                completion(result)
            }
        }
        let controller = AppActions.perform(.featureMakePaymentsCheckoutController, context, (source, invoice, analyticsContext, observedCompletion)) ?? nil
        guard let controller else {
            lifetime.end()
            return nil
        }
        controller.analyticsContext = analyticsContext
        (controller as? LoomModalController)?.currentPage.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            lifetime.end()
        }
        return controller
    }

    public static func openJoinChatBotWebViewObserved(_ context: any AccountContextProtocol, _ botId: PeerId, _ url: String?, _ queryId: Int64, _ joinedPeerId: PeerId?, analyticsContext: AnalyticsContext) {
        let inherited = joinedPeerId == nil ? Analytics.shared.unresolvedContext() : analyticsContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: joinedPeerId ?? botId, inherited: inherited).restricting(peerId: botId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.featureOpenJoinChatBotWebView, context, (botId, url, queryId, joinedPeerId, origin))
    }
}

public struct FeatureNavigationHooks {
    public var hasFeatureModal: (FeatureModalKind, ModalViewController?) -> Bool = { _, _ in false }
    public var emptyChatControllerType: () -> ViewController.Type? = { nil }
    public var isEmptyChatController: (ViewController) -> Bool = { _ in false }
    public var requestUserLocation: () -> Signal<UserLocationRequestResult, NoError> = { .single(.disabled) }
    public var fullExportRowTitle: () -> String = { "" }
    public var fullExportRowInfo: () -> String = { "" }
    public var applyGroupCallResult: (any SharedAccountContextProtocol, AnyObject) -> Void = { _, _ in }
    public var makePreviewSenderWithContext: ([URL], AnyObject, Bool, NSAttributedString?, TelegramPresentationTheme?, AnalyticsContext) -> ModalViewController? = { _, _, _, _, _, _ in nil }

    public init() {}

    private static var installed: FeatureNavigationHooks?

    public static var shared: FeatureNavigationHooks {
        return installed ?? FeatureNavigationHooks()
    }

    public static var isInstalled: Bool {
        return installed != nil
    }

    public static func install(_ hooks: FeatureNavigationHooks) {
        installed = hooks
    }
}
