import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import AppAnalytics
import InputDataUI

public struct ShareImage {
    public let data: Data, link: String

    public static func present(_ data: Data, link: String, context: any AccountContextProtocol, window: PlatformWindow) {
        LoomScreens.present("share.modal", context: context, native: ["image": ShareImage(data: data, link: link)], window: window)
    }
}

public typealias PeerFolderChoice = (title: String, included: Bool, enabled: Bool, pick: () -> Void)
public extension AppAction where Input == Peer, Output == Signal<[PeerFolderChoice], NoError> {
    static var featurePeerFolders: Self { .init("feature.peerFolders") }
}

public protocol EmojiPicker: AnyObject {
    var controller: LoomScreenController { get }
    func select(_ fileIds: [Int64])
    func showTopic(_ title: String, color: Int32)
}

public extension AppAction where Input == (mode: String, peerId: PeerId, selected: [Int64], pick: (StickerPackItem, CGRect?) -> Void), Output == (any EmojiPicker)? {
    static var featureEmojiPicker: Self { .init("feature.emojiPicker") }
}

public extension AppAction where Input == (peerId: PeerId, selected: [MessageReaction.Reaction], react: (StickerPackItem, CGRect?) -> Void, onClose: () -> Void, presentation: TelegramPresentationTheme, name: String, window: PlatformWindow?, source: StickerFrameSource), Output == Void {
    static var featureShowReactionsWindow: Self { .init("feature.showReactionsWindow") }
}

public enum PremiumLimitKind: Equatable {
    case pin
    case pinInArchive
    case savedGifs
    case folders, chatInFolders, pinInFolders(PeerGroupId)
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
    case dateAction(title: String, doneTitle: String, action: String, callback: () -> Void)
    case publishDate(title: String, doneTitleKey: String, info: String, action: String, callback: () -> Void)
    case schedule(PeerId)
    case date(title: String, doneTitle: String)
}

public enum BoostChannelSource: Equatable {
    case basic
    case story
    case reactions
    case nameColor(Int32)
    case nameIcon(Int32)
    case profileColor(Int32)
    case profileIcon(Int32)
    case emojiStatus(Int32)
    case emojiPack(Int32)
    case wallpaper(Int32)
    case unblockText(Int32)
    case unblockSlowmode(Int32)
    case noAds(Int32)
    case autotranslation(Int32)
    case wearStatus
}

public enum UserLocationRequestResult: Equatable {
    case success(PlatformLocationFix)
    case restricted
    case notDetermined
    case denied
    case wifiRequired
    case disabled
}

public func requestUserLocation(accuracy: PlatformLocationAccuracy = .neighborhood) -> Signal<UserLocationRequestResult, NoError> {
    Signal { subscriber in
        let request = Platform.current.location.requestFix(accuracy: accuracy) { result in
            switch result {
            case let .success(fix): subscriber.putNext(.success(fix))
            case .failure(.disabled): subscriber.putNext(.disabled)
            case .failure(.restricted): subscriber.putNext(.restricted)
            case .failure(.denied): subscriber.putNext(.denied)
            case .failure(.unavailable): subscriber.putNext(.wifiRequired)
            }
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    }
}

public func presentDateSelector(context: any AccountContextProtocol, window: PlatformWindow, defaultDate: Date? = nil, repeatPeriod: Int32? = nil,
                                request: DateSelectorRequest, analyticsContext: AnalyticsContext? = nil, selectedAt: @escaping (Date, Int32?) -> Void,
                                cancelled: (() -> Void)? = nil, dismissed: (() -> Void)? = nil) {
    let presentation = analyticsContext?.beginPresentation()
    guard let controller = LoomScreens.modal("app.date_picker", context: context,
        state: ["start": defaultDate.map { .double($0.timeIntervalSince1970) } ?? .null, "period": repeatPeriod.map { .int(Int($0)) } ?? .null],
        native: ["mode": request, "selected": selectedAt, "cancelled": (analyticsContext == nil ? nil : cancelled) as Any, "dismissed": (analyticsContext == nil ? nil : dismissed) as Any]) else {
        presentation?.end()
        return
    }
    if let analyticsContext, let presentation {
        controller.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            presentation.end()
        }
    }
    LoomScreens.present(controller, for: window)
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

public struct CommunityViewPreview {
    public let messages: [Message]
    public let readCounters: EnginePeerReadCounters
    public let unseen: (mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32)

    public init(messages: [Message], readCounters: EnginePeerReadCounters, unseen: (mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32)) {
        self.messages = messages
        self.readCounters = readCounters
        self.unseen = unseen
    }
}

public struct CommunityViewSnapshot {
    public let community: TelegramCommunity?
    public let cachedData: CachedCommunityData?
    public let peers: [PeerId: EnginePeer]
    public let memberCounts: [PeerId: Int32]
    public let previews: [PeerId: CommunityViewPreview]

    public init(community: TelegramCommunity?, cachedData: CachedCommunityData?, peers: [PeerId: EnginePeer], memberCounts: [PeerId: Int32], previews: [PeerId: CommunityViewPreview]) {
        self.community = community
        self.cachedData = cachedData
        self.peers = peers
        self.memberCounts = memberCounts
        self.previews = previews
    }
}

public enum FeatureModalKind {
    case premiumBoarding
    case previewSender
}

public extension AppAction where Input == PeerId, Output == (any AccountContextProtocol)? {
    static var featureExternalContext: Self { .init("feature.externalContext") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var featureShowCommunityView: Self { .init("feature.showCommunityView") }
}

public extension AppAction where Input == (PremiumLimitKind, AnalyticsContext?), Output == Void {
    static var featureShowPremiumLimit: Self { .init("feature.showPremiumLimit") }
}

public extension AppAction where Input == (InactiveChannelsReason, AnalyticsContext?), Output == Void {
    static var featureShowInactiveChannels: Self { .init("feature.showInactiveChannels") }
}

public extension AppAction where Input == (ReportContentSubject, String), Output == Void {
    static var featureReportContent: Self { .init("feature.reportContent") }
}

public extension AppAction where Input == (PlatformWindow, String, String?, String, SponsoredReportPage, (SponsoredReportOption) -> Signal<SponsoredReportPage?, NoError>), Output == Void {
    static var featureShowSponsoredReport: Self { .init("feature.showSponsoredReport") }
}

public extension AppAction where Input == (String, TelegramMediaWebpage, String?), Output == Void {
    static var featureOpenInstantView: Self { .init("feature.openInstantView") }
}

public extension AppAction where Input == Void, Output == Void {
    static var settingsDictatorOpen: Self { .init("settings.dictatorOpen") }
    static var featureBringMiniAppsToFront: Self { .init("feature.bringMiniAppsToFront") }
}

public extension AppAction where Input == EnginePeer, Output == Void {
    static var featureOpenMainMiniApp: Self { .init("feature.openMainMiniApp") }
}

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var featureHasOpenMiniApps: Self { .init("feature.hasOpenMiniApps") }
}

public extension AppAction where Input == PeerId, Output == Signal<Bool, NoError> {
    static var featureConfirmLockdownChatExtendedSignal: Self { .init("feature.confirmLockdownChatExtendedSignal") }
}

public extension AppAction where Input == (AttachMenuBot, AnalyticsContext), Output == Void {
    static var featureOpenAttachMenuBot: Self { .init("feature.openAttachMenuBot") }
}

public extension AppAction where Input == (PeerId, ProfileGiftsContext?), Output == Void {
    static var featureOpenProfileGifts: Self { .init("feature.openProfileGifts") }
}

public extension AppAction where Input == (PeerId, PeerView?, String), Output == Disposable {
    static var featureForumAction: Self { .init("feature.forumAction") }
}

public extension AppAction where Input == (PlatformWindow, String, () -> Void), Output == Void {
    static var featureShowSavedToDownloads: Self { .init("feature.showSavedToDownloads") }
}

public extension AppAction where Input == (TelegramChannel, Peer, ChannelParticipant?), Output == [ContextMenuItem] {
    static var featureParticipantModerationMenuItems: Self { .init("feature.participantModerationMenuItems") }
}

public extension AppAction where Input == Peer, Output == ContextMenuItem? {
    static var featureMakeGroupCallAvatarMenuItem: Self { .init("feature.makeGroupCallAvatarMenuItem") }
}

public extension AppAction where Input == Int64, Output == Bool {
    static var featureFileSizeLimitExceed: Self { .init("feature.fileSizeLimitExceed") }
}

public extension AppAction where Input == Int64?, Output == Void {
    static var featureShowFileLimit: Self { .init("feature.showFileLimit") }
}

public extension AppAction where Input == Account, Output == Signal<Int32, NoError> {
    static var featureAccountUnreadCount: Self { .init("feature.accountUnreadCount") }
}

public extension AppAction where Input == Peer?, Output == Value {
    static var featurePeerColors: Self { .init("feature.peerColors") }
}

public extension AppAction where Input == (PeerId, Bool), Output == Signal<CommunityViewSnapshot, NoError> {
    static var featureCommunityViewSnapshot: Self { .init("feature.communityViewSnapshot") }
}

public extension AppAction where Input == ([PeerId], (() -> PlatformHost?)?), Output == Void {
    static var featureShowMultigift: Self { .init("feature.showMultigift") }
}

public extension AppAction where Input == StoryPreloadInfo, Output == Signal<Never, NoError> {
    static var featurePreloadStoryMedia: Self { .init("feature.preloadStoryMedia") }
}

public extension AppAction where Input == (PlatformWindow, PlatformHost?, PeerId?), Output == Void {
    static var featureShowStoryCreator: Self { .init("feature.showStoryCreator") }
}

public extension AppAction where Input == Void, Output == Void {
    static var featurePushMyStories: Self { .init("feature.pushMyStories") }
    static var featurePushArchivedStories: Self { .init("feature.pushArchivedStories") }
}

public extension AppAction where Input == Void, Output == Bool {
    static var featureHasWallet: Self { .init("feature.hasWallet") }
}

public extension AppAction where Input == (PeerId, (() -> LoomHost?)?, AnalyticsContext), Output == Void {
    static var featureOpenQrStudio: Self { .init("feature.openQrStudio") }
}

public extension AppAction where Input == (StoryInitialIndex?, Bool, Bool, AnalyticsContext?), Output == Void {
    static var featureShowStories: Self { .init("feature.showStories") }
}

public extension AppAction where Input == (PeerId, LoomNavigationHost?, Bool, Bool), Output == Void {
    static var featureOpenProfile: Self { .init("feature.openProfile") }
}

public extension AccountContextProtocol {
    func openProfile(_ peerId: PeerId, in navigation: LoomNavigationHost? = nil, animated: Bool = true, shake: Bool = true) {
        AppActions.perform(.featureOpenProfile, self, (peerId, navigation, animated, shake))
    }

    func addBirthday(height: Int, from source: LoomModalSource = .automatic, picked: @escaping () -> Void = {}) {
        LoomScreens.open("calendar.picker", context: self, state: ["height": .int(height), "lowYear": 1900, "canBeNoYear": true], source: source) { [weak self] result in
            guard let self, let seconds = result.asDouble else { return }
            let toast: (String) -> Void = { [weak window] text in if let window { LoomAppUI.toast(text, for: window) } }
            DispatchQueue.main.async { [engine] in
                _ = (engine.accountData.updateBirthday(birthday: Date(timeIntervalSince1970: seconds).birthday) |> deliverOnMainQueue)
                    .startStandalone(error: { toast($0 == .flood ? L.login.floodWait : L.unscoped.unknownError) }, completed: { toast(L.birthday.alertAdded) })
                picked()
            }
        }
    }

    func freezeAlert() {
        LoomScreens.open("passkeys.frozenaccount", context: self, presentation: .modal)
    }

    func showStories(_ initialId: StoryInitialIndex?, isHidden: Bool = false, singlePeer: Bool = true, analyticsContext: AnalyticsContext? = nil) {
        AppActions.perform(.featureShowStories, self, (initialId, isHidden, singlePeer, analyticsContext))
    }
}

public enum FeatureNavigationAppActions {
    public static func showPremiumLimitObserved(_ context: any AccountContextProtocol, _ kind: PremiumLimitKind, analyticsContext: AnalyticsContext) {
        AppActions.perform(.featureShowPremiumLimit, context, (kind, analyticsContext))
    }

    public static func selectDateObserved(_ context: any AccountContextProtocol, _ window: PlatformWindow, _ defaultDate: Date?, _ repeatPeriod: Int32?, _ request: DateSelectorRequest, analyticsContext: AnalyticsContext, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void, dismissed: @escaping () -> Void) {
        presentDateSelector(context: context, window: window, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: request, analyticsContext: analyticsContext, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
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
        LoomScreens.open("statistics.message", context: context, state: ["isStory": true, "postId": .string("story:\(peer.id.toInt64()):\(item.id)")], native: ["peerId": peer.id, "analyticsContext": origin], presentation: .push)
    }

}

public enum FeatureNavigationHooks {
    public static var hasFeatureModal: (FeatureModalKind, ModalPresentable?) -> Bool = { _, _ in false }
    public static var isEmptyChatController: (LoomScreenHost) -> Bool = { _ in false }
    public static var emptyChatTakesTyping: (LoomScreenHost) -> Bool = { _ in false }
}
