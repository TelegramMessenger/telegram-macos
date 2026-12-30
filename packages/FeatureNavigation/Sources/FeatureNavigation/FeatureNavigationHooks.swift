import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import TelegramCore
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
public extension AppAction {
    static var featurePeerFolders: AppAction<EnginePeer, Signal<[PeerFolderChoice], NoError>> { .init("feature.peerFolders") }
    static var featureEmojiPicker: AppAction<(mode: String, peerId: EnginePeer.Id, selected: [Int64], pick: (StickerPackItem, CGRect?) -> Void), (any EmojiPicker)?> { .init("feature.emojiPicker") }
    static var featureShowReactionsWindow: AppAction<(peerId: EnginePeer.Id, selected: [MessageReaction.Reaction], react: (StickerPackItem, CGRect?) -> Void, onClose: () -> Void, presentation: TelegramPresentationTheme, name: String, window: PlatformWindow?, source: StickerFrameSource), Void> { .init("feature.showReactionsWindow") }
    static var featureExternalContext: AppAction<EnginePeer.Id, (any AccountContextProtocol)?> { .init("feature.externalContext") }
    static var featureShowCommunityView: AppAction<EnginePeer.Id, Void> { .init("feature.showCommunityView") }
    static var featureShowPremiumLimit: AppAction<(PremiumLimitKind, AnalyticsContext?), Void> { .init("feature.showPremiumLimit") }
    static var featureShowInactiveChannels: AppAction<(InactiveChannelsReason, AnalyticsContext?), Void> { .init("feature.showInactiveChannels") }
    static var featureReportContent: AppAction<(ReportContentSubject, String), Void> { .init("feature.reportContent") }
    static var featureReportPhoto: AppAction<(EnginePeer.Id, Int64, () -> PlatformWindow?), Void> { .init("feature.reportPhoto") }
    static var featureReportAd: AppAction<(() -> PlatformWindow?, Data, () -> Void), Signal<Never, NoError>> { .init("feature.reportAd") }
    static var featureOpenInstantView: AppAction<(String, TelegramMediaWebpage, String?), Void> { .init("feature.openInstantView") }
    static var settingsDictatorOpen: AppAction<Void, Void> { .init("settings.dictatorOpen") }
    static var featureBringMiniAppsToFront: AppAction<Void, Void> { .init("feature.bringMiniAppsToFront") }
    static var featureOpenMainMiniApp: AppAction<EnginePeer, Void> { .init("feature.openMainMiniApp") }
    static var featureHasOpenMiniApps: AppAction<Void, Signal<Bool, NoError>> { .init("feature.hasOpenMiniApps") }
    static var featureConfirmLockdownChatExtendedSignal: AppAction<EnginePeer.Id, Signal<Bool, NoError>> { .init("feature.confirmLockdownChatExtendedSignal") }
    static var featureOpenAttachMenuBot: AppAction<(AttachMenuBot, AnalyticsContext), Void> { .init("feature.openAttachMenuBot") }
    static var featureOpenProfileGifts: AppAction<(EnginePeer.Id, ProfileGiftsContext?), Void> { .init("feature.openProfileGifts") }
    static var featureForumAction: AppAction<(EnginePeer.Id, (activeCall: CachedChannelData.ActiveCall?, callJoinPeerId: EnginePeer.Id?), String), Disposable> { .init("feature.forumAction") }
    static var featureShowSavedToDownloads: AppAction<(PlatformWindow, String, () -> Void), Void> { .init("feature.showSavedToDownloads") }
    static var featureParticipantModerationMenuItems: AppAction<(TelegramChannel, EnginePeer, ChannelParticipant?), [ContextMenuItem]> { .init("feature.participantModerationMenuItems") }
    static var featureParticipantPromoteMenuItems: AppAction<(TelegramChannel, EnginePeer), [ContextMenuItem]> { .init("feature.participantPromoteMenuItems") }
    static var featureMakeGroupCallAvatarMenuItem: AppAction<EnginePeer, ContextMenuItem?> { .init("feature.makeGroupCallAvatarMenuItem") }
    static var featureFileSizeLimitExceed: AppAction<Int64, Bool> { .init("feature.fileSizeLimitExceed") }
    static var featureShowFileLimit: AppAction<Int64?, Void> { .init("feature.showFileLimit") }
    static var featureAccountUnreadCount: AppAction<Account, Signal<Int32, NoError>> { .init("feature.accountUnreadCount") }
    static var featurePeerColors: AppAction<EnginePeer?, Value> { .init("feature.peerColors") }
    static var featureCommunityViewSnapshot: AppAction<(EnginePeer.Id, Bool), Signal<CommunityViewSnapshot, NoError>> { .init("feature.communityViewSnapshot") }
    static var featureShowMultigift: AppAction<([EnginePeer.Id], (() -> PlatformHost?)?), Void> { .init("feature.showMultigift") }
    static var featurePreloadStoryMedia: AppAction<StoryPreloadInfo, Signal<Never, NoError>> { .init("feature.preloadStoryMedia") }
    static var featureShowStoryCreator: AppAction<(PlatformWindow, PlatformHost?, EnginePeer.Id?), Void> { .init("feature.showStoryCreator") }
    static var featurePushMyStories: AppAction<Void, Void> { .init("feature.pushMyStories") }
    static var featurePushArchivedStories: AppAction<Void, Void> { .init("feature.pushArchivedStories") }
    static var featureHasWallet: AppAction<Void, Bool> { .init("feature.hasWallet") }
    static var featureOpenQrStudio: AppAction<(EnginePeer.Id, (() -> LoomHost?)?, AnalyticsContext), Void> { .init("feature.openQrStudio") }
    static var featureShowStories: AppAction<(StoryInitialIndex?, Bool, Bool, AnalyticsContext?), Void> { .init("feature.showStories") }
    static var featureOpenProfile: AppAction<(EnginePeer.Id, LoomNavigationHost?, Bool, Bool), Void> { .init("feature.openProfile") }
}

public protocol EmojiPicker: AnyObject {
    var controller: LoomScreenController { get }
    func select(_ fileIds: [Int64])
    func showTopic(_ title: String, color: Int32)
}

public enum PremiumLimitKind: Equatable {
    case pin
    case pinInArchive
    case savedGifs
    case folders, chatInFolders, pinInFolders(Int32)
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
    case schedule(EnginePeer.Id)
    case date(title: String, doneTitle: String)
}

public enum BoostChannelSource: Equatable {
    case basic
    case story
    case reactions(Int32)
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

public struct CommunityViewPreview {
    public let messages: [EngineMessage]
    public let readCounters: EnginePeerReadCounters
    public let isMuted: Bool
    public let unseen: (mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32)

    public init(messages: [EngineMessage], readCounters: EnginePeerReadCounters, isMuted: Bool, unseen: (mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32)) {
        self.messages = messages
        self.readCounters = readCounters
        self.isMuted = isMuted
        self.unseen = unseen
    }
}

public struct CommunityViewSnapshot {
    public let community: TelegramCommunity?
    public let cachedData: CachedCommunityData?
    public let peers: [EnginePeer.Id: EnginePeer]
    public let memberCounts: [EnginePeer.Id: Int32]
    public let previews: [EnginePeer.Id: CommunityViewPreview]

    public init(community: TelegramCommunity?, cachedData: CachedCommunityData?, peers: [EnginePeer.Id: EnginePeer], memberCounts: [EnginePeer.Id: Int32], previews: [EnginePeer.Id: CommunityViewPreview]) {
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

public extension AccountContextProtocol {
    func openProfile(_ peerId: EnginePeer.Id, in navigation: LoomNavigationHost? = nil, animated: Bool = true, shake: Bool = true) {
        AppActions.perform(.featureOpenProfile, self, (peerId, navigation, animated, shake))
    }

    func addBirthday(height: Int, suggested: Date? = nil, from source: LoomModalSource = .automatic, picked: @escaping () -> Void = {}) {
        LoomScreens.open("calendar.picker", context: self, state: ["height": .int(height), "lowYear": 1900, "canBeNoYear": true, "suggested": .bool(suggested != nil), "initialDate": .int(Int((suggested ?? Date()).timeIntervalSince1970))], source: source) { [weak self] result in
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
