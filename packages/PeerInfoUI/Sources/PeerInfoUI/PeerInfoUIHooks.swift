import Cocoa
import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramUtils
import InputDataUI
import AppAnalytics
import ChatModeTypes
import HostedRows
import TelegramMedia

public protocol PeerInfoUniqueGiftBackgroundHost: AnyObject {
    var view: NSView { get }
    var patternTransitionFraction: CGFloat { get set }
    func setEmojiStatus(_ emojiStatus: PeerEmojiStatus)
    func updateProfile(context: any AccountContextProtocol, avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint)
}

public protocol PeerInfoPremiumConfiguration {
    var minChannelAutotranslationLevel: Int32 { get }
}

public struct PeerInfoMediaColors {
    public let backgroundColor: NSColor
    public let textColor: NSColor
    public let accentColor: NSColor
    public let borderColor: NSColor
    public let grayForeground: NSColor
    public let grayTextColor: NSColor
    public let selectedImage: CGImage
    public let unselectedImage: CGImage

    public init(backgroundColor: NSColor, textColor: NSColor, accentColor: NSColor, borderColor: NSColor, grayForeground: NSColor, grayTextColor: NSColor, selectedImage: CGImage, unselectedImage: CGImage) {
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.borderColor = borderColor
        self.grayForeground = grayForeground
        self.grayTextColor = grayTextColor
        self.selectedImage = selectedImage
        self.unselectedImage = unselectedImage
    }
}

public protocol PeerInfoMediaPhotosSearchable: PeerMediaSearchable {
    var onTheTop: Bool { get }
}

public enum PeerInfoPremiumSource {
    case settings
    case noforwards
    case profile(PeerId)
    case recommendedChannels
}

public enum PeerInfoVideoAvatarState {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error
}

public struct PeerInfoStoryMediaColors {
    public let textColor: NSColor
    public let grayTextColor: NSColor
    public let accentColor: NSColor
    public let backgroundColor: NSColor
    public let selectedImage: CGImage

    public init(textColor: NSColor, grayTextColor: NSColor, accentColor: NSColor, backgroundColor: NSColor, selectedImage: CGImage) {
        self.textColor = textColor
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
        self.backgroundColor = backgroundColor
        self.selectedImage = selectedImage
    }
}

public protocol PeerInfoStoryMediaParent: AnyObject {
    var mainTable: PageScrollable? { get }
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? { get }
    func changeState()
}

public protocol PeerInfoStoryMediaController: ViewController, PeerMediaMyStoriesPage {
    var onSelectionChanged: ((Bool) -> Void)? { get set }
    var parentToggleSelection: (() -> Void)? { get set }
    var storyPageScrollable: PageScrollable? { get }
    func selectAlbum(_ album: Int32)
    func setPeerInfoProfileTheme(_ colors: PeerInfoStoryMediaColors?)
}

public struct PeerInfoMediaGiftsExternalArguments {
    public let setAlbum: (Int32) -> Void
    public let setProfileColors: (NSColor?, NSColor?) -> Void
    public let menuItems: () -> [ContextMenuItem]

    public init(setAlbum: @escaping (Int32) -> Void, setProfileColors: @escaping (NSColor?, NSColor?) -> Void, menuItems: @escaping () -> [ContextMenuItem]) {
        self.setAlbum = setAlbum
        self.setProfileColors = setProfileColors
        self.menuItems = menuItems
    }
}

public struct PeerInfoMediaPresentation {
    public let selectionState: Set<MessageId>?
    public let isSelecting: Bool
    public let isReporting: Bool
    public let canDelete: Bool
    public let canForward: Bool

    public init(selectionState: Set<MessageId>?, isSelecting: Bool, isReporting: Bool, canDelete: Bool, canForward: Bool) {
        self.selectionState = selectionState
        self.isSelecting = isSelecting
        self.isReporting = isReporting
        self.canDelete = canDelete
        self.canForward = canForward
    }
}

public protocol PeerInfoMediaChatInteraction: AnyObject {
    var underlying: AnyObject { get }
    var chatLocation: ChatLocation { get }
    var inheritedAnalyticsContext: AnalyticsContext? { get set }
    var presentation: PeerInfoMediaPresentation { get }
    var presentationUpdates: Signal<PeerInfoMediaPresentation, NoError> { get }
    func forwardSelectedOrShowRestrictionToast()
    func deleteSelectedMessages()
    func updateBasicActions(_ actions: (delete: Bool, forward: Bool))
    func canForwardMessage(_ message: Message) -> Bool
    func clearSelection()
    func enterSelection()
    func configureCallbacks(
        forwardMessages: @escaping ([Message]) -> Void,
        focusMessageId: @escaping (ChatFocusTarget) -> Void,
        inlineAudioPlayer: @escaping (AnyObject) -> Void,
        openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void,
        deleteMessages: @escaping ([MessageId]) -> Void
    )
}

final class PeerInfoPlaceholderMediaChatInteraction: PeerInfoMediaChatInteraction {
    let chatLocation: ChatLocation
    var inheritedAnalyticsContext: AnalyticsContext?

    init(peerId: PeerId) {
        self.chatLocation = .peer(peerId)
    }

    var underlying: AnyObject { self }
    var presentation: PeerInfoMediaPresentation {
        PeerInfoMediaPresentation(selectionState: nil, isSelecting: false, isReporting: false, canDelete: false, canForward: false)
    }
    var presentationUpdates: Signal<PeerInfoMediaPresentation, NoError> { .complete() }
    func forwardSelectedOrShowRestrictionToast() {}
    func deleteSelectedMessages() {}
    func updateBasicActions(_ actions: (delete: Bool, forward: Bool)) {}
    func canForwardMessage(_ message: Message) -> Bool { false }
    func clearSelection() {}
    func enterSelection() {}
    func configureCallbacks(
        forwardMessages: @escaping ([Message]) -> Void,
        focusMessageId: @escaping (ChatFocusTarget) -> Void,
        inlineAudioPlayer: @escaping (AnyObject) -> Void,
        openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void,
        deleteMessages: @escaping ([MessageId]) -> Void
    ) {}
}

public struct PeerInfoUIHooks {
    public let showInlineAudioPlayer: (AnyObject, any AccountContextProtocol) -> Void
    public let showProfileMusicPlayerList: (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void
    public var startProfileMusic: (any AccountContextProtocol, EnginePeer, ProfileSavedMusicContext, TelegramMediaFile, ProfileSavedMusicContext.State?) -> Void = { _, _, _, _, _ in }
    public var profileMusicPlayback: (any AccountContextProtocol, PeerId) -> Signal<MediaPlayer?, NoError> = { _, _ in .single(nil) }
    public var profileMusicTrack: (any AccountContextProtocol, PeerId) -> Signal<ProfileMusicTrack?, NoError> = { _, _ in .single(nil) }
    public let activeProfileMusic: (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?
    public var makeVoiceChat: (any AccountContextProtocol, PeerId, CachedChannelData.ActiveCall?, PeerId?, @escaping () -> Void) -> Void = { _, _, _, _, _ in }
    public var startPhoneCall: (any AccountContextProtocol, PeerId, Bool) -> Signal<Void, NoError> = { _, _, _ in .complete() }
    public var makeChannelEventLogController: (any AccountContextProtocol, EnginePeer) -> ViewController? = { _, _ in nil }
    public var makeChannelBotAdminController: (any AccountContextProtocol, Peer, Peer, @escaping (PeerId) -> Void) -> ModalViewController? = { _, _, _, _ in nil }
    public var addBotAsMember: (any AccountContextProtocol, Peer, Peer, @escaping (PeerId) -> Void, @escaping (String) -> Void) -> Void = { _, _, _, _, _ in }
    public var makeBoostChannelModalController: (any AccountContextProtocol, Peer, ChannelBoostStatus, MyBoostStatus?, Bool, Int32?) -> ModalViewController? = { _, _, _, _, _, _ in nil }
    public var showPhotosGallery: (any AccountContextProtocol, PeerId, AnyHashable, InteractionContentViewProtocol?) -> Void = { _, _, _, _ in }
    public var makeEmojiPackPreviewModalController: (any AccountContextProtocol, StickerPackReference) -> ModalViewController? = { _, _ in nil }
    public var openMainWebApp: (any AccountContextProtocol, Peer) -> Void = { _, _ in }
    public var webAppLocationPermission: (any AccountContextProtocol, PeerId) -> Signal<Bool?, NoError> = { _, _ in .single(nil) }
    public var toggleWebAppLocationPermission: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var makeMediaPhotosPage: () -> (any PeerInfoMediaPhotosSearchable)? = { nil }
    public var makeMediaPhotosController: (any AccountContextProtocol, AnyObject, Any?, PeerId, MessageTags, Bool, any PeerInfoMediaPhotosSearchable, Signal<PeerInfoMediaColors?, NoError>) -> LoomScreenController? = { _, _, _, _, _, _, _, _ in nil }
    public var makeMediaListController: (any AccountContextProtocol, PeerId, Any?, MessageTags, AnyObject, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext) -> (LoomScreenController?, any PeerMediaSearchable)? = { _, _, _, _, _, _, _ in nil }
    public var makeMediaSavedMessagesController: (any AccountContextProtocol, PeerId, Bool, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext?) -> LoomScreenController? = { _, _, _, _, _ in nil }
    public var makeMediaPollsController: (any AccountContextProtocol, PeerId, Bool, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext?) -> LoomScreenController? = { _, _, _, _, _ in nil }
    public var makeSavedPeersSearch: () -> (any PeerMediaSearchable)? = { nil }
    public var makeSavedPeersController: (any AccountContextProtocol, any PeerMediaSearchable) -> LoomScreenController? = { _, _ in nil }
    public var openForum: (PeerId, Bool, any AccountContextProtocol) -> Void = { _, _, _ in }
    public var makeForumIconFile: (String, Int32, Bool) -> TelegramMediaFile? = { _, _, _ in nil }
    public var showPremiumBoarding: (any AccountContextProtocol, PeerInfoPremiumSource, Bool, AnalyticsContext?) -> Void = { _, _, _, _ in }
    public var makePremiumShowStatusController: (any AccountContextProtocol, EnginePeer) -> ModalViewController? = { _, _ in nil }
    public var makeShareLinkModal: (any AccountContextProtocol, String) -> ModalViewController? = { _, _ in nil }
    public var makeShareContactModal: (any AccountContextProtocol, TelegramUser, AnalyticsContext?, AnalyticsShareJourney?) -> ModalViewController? = { _, _, _, _ in nil }
    public var makeForwardMessagesModal: (any AccountContextProtocol, [Message]) -> ModalViewController? = { _, _ in nil }
    public var selectReportReason: (any AccountContextProtocol) -> Signal<ReportReasonValue, NoError> = { _ in .complete() }
    public var reportComplicated: (any AccountContextProtocol, ReportContentSubject, String) -> Void = { _, _, _ in }
    public var showCommunityView: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var loadSquareAvatarImageEditor: (URL, any AccountContextProtocol, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?, @escaping (URL) -> Void, @escaping () -> Void, @escaping (ModalViewController?) -> Void) -> Void = { _, _, _, _, _, completion in completion(nil) }
    public var selectVideoAvatar: (any AccountContextProtocol, String, String, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) -> Void = { _, _, _, _, _ in }
    public var makeAvatarConstructorController: (any AccountContextProtocol, @escaping (Signal<NSImage, NoError>) -> Void, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void) -> ModalViewController? = { _, _, _ in nil }
    public var showStories: (any AccountContextProtocol, StoryInitialIndex?, AnalyticsContext?) -> Void = { _, _, _ in }
    public var makeStandaloneArchivedStoriesController: (any AccountContextProtocol, PeerId, StoryListContext) -> ViewController? = { _, _, _ in nil }
    public var makeStoryMediaController: (any AccountContextProtocol, PeerId, StoryListContext, Bool, Bool, (any PeerInfoStoryMediaParent)?) -> (controller: any PeerInfoStoryMediaController, parentAdapter: AnyObject?)? = { _, _, _, _, _, _ in nil }
    public var makeGiftingController: (any AccountContextProtocol, PeerId, Bool, ProfileGiftsContext?) -> ModalViewController? = { _, _, _, _ in nil }
    public var makeStarGiftNftController: (any AccountContextProtocol, EnginePeer, StarGift.UniqueGift, ProfileGiftsContext.State.StarGift, ProfileGiftsContext?) -> ModalViewController? = { _, _, _, _, _ in nil }
    public var makeMediaGiftsController: (any AccountContextProtocol, PeerId, ProfileGiftsContext?, Bool, @escaping (PeerInfoMediaGiftsExternalArguments) -> Void) -> ViewController? = { _, _, _, _, _ in nil }
    public var makeChatController: (any AccountContextProtocol, PeerId, ChatInitialAction?) -> ViewController? = { _, _, _ in nil }
    public var makeChatAdditionController: (any AccountContextProtocol, PeerId, MessageId?, ChatInitialAction?) -> ViewController? = { _, _, _, _ in nil }
    public var isChatControllerForPeer: (ViewController?, PeerId, Bool) -> Bool = { _, _, _ in false }
    public var triggerChatTranslation: (ViewController?) -> Void = { _ in }
    public var openChatSearch: (ViewController?) -> Void = { _ in }
    public var showInlineAudioPlayerInChat: (NavigationViewController, AnyObject) -> Bool = { _, _ in false }
    public var makeMediaChatInteraction: (any AccountContextProtocol, PeerId) -> (any PeerInfoMediaChatInteraction)? = { _, _ in nil }
    public var makeBotProfileWidgetRow: (NSSize, AnyHashable, any AccountContextProtocol, TelegramUser, BotProfileWidget, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> HostedRowItem? = { _, _, _, _, _, _ in nil }
    public var executeInAppLink: (String, any AccountContextProtocol, PeerId, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void = { _, _, _, _ in }
    public var detectLinksOnly: (NSMutableAttributedString, NSColor) -> Void = { _, _ in }
    public var detectAllLinks: (NSMutableAttributedString, Bool, any AccountContextProtocol, NSColor, ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)?, ((String) -> Void)?, ((ProxyServerSettings) -> Void)?) -> Void = { _, _, _, _, _, _, _ in }
    public var inAppLinkString: (Any) -> String? = { _ in nil }
    public var makePeerInfoLink: (PeerId, @escaping (PeerId) -> Void) -> Any? = { _, _ in nil }
    public var applyMessageEntities: ([MessageTextEntity], String, any AccountContextProtocol, CGFloat, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, NSColor?, NSColor?, Bool, Bool) -> NSAttributedString = { _, text, _, _, _, _, _, _, _ in NSAttributedString(string: text) }
    public var multigift: (any AccountContextProtocol, [PeerId]) -> Void = { _, _ in }
    public var generateUrlTextEntities: (String) -> [MessageTextEntity] = { _ in [] }
    public var removeChatInteractively: (any AccountContextProtocol, PeerId, PeerId?, Bool, Bool) -> Signal<Bool, NoError> = { _, _, _, _, _ in .single(false) }
    public var joinChannel: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var selectSearchMember: (any AccountContextProtocol, PeerId, String) -> Signal<[PeerId], NoError> = { _, _, _ in .complete() }
    public var selectAddMembers: (any AccountContextProtocol, String, [PeerId], Int32, @escaping ([PeerId]) -> Signal<Bool, NoError>, ((Int) -> Void)?) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _ in .complete() }
    public var selectVerifyAccount: (any AccountContextProtocol, String, PeerId, @escaping ([PeerId]) -> Signal<Bool, NoError>) -> Signal<[PeerId], NoError> = { _, _, _, _ in .complete() }
    public var selectGroupOrChannel: (any AccountContextProtocol, String) -> Signal<[PeerId], NoError> = { _, _ in .complete() }
    public var presentBotInvitePicker: (any AccountContextProtocol, Window, TelegramUser) -> Void = { _, _, _ in }
    public var addCaptureExclusion: (any AccountContextProtocol, NSWindow, NSView) -> Any? = { _, _, _ in nil }
    public var removeCaptureExclusion: (any AccountContextProtocol, Any, NSWindow) -> Void = { _, _, _ in }
    public var diceAnimationEffect: (any AccountContextProtocol, String) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .single([]) }
    public var availableReactions: (any AccountContextProtocol) -> Signal<AvailableReactions?, NoError> = { _ in .single(nil) }
    public var playConfetti: (Window) -> Void = { _ in }
    public var detectLanguage: (String) -> String? = { _ in nil }
    public var chatListText: (Account, Message?) -> NSAttributedString = { _, _ in NSAttributedString() }
    public var selectMediaFilePanel: (Window, @escaping ([String]?) -> Void) -> Void = { _, completion in completion(nil) }
    public var detachedWindowReservedWidth: (NSWindow?) -> CGFloat = { _ in 0 }
    public var detachedWindowSideInset: CGFloat = 12
    public var detachedWindowUsesCompactLayout: (CGFloat) -> Bool = { $0 < 650 }
    public var hasUniqueGiftBackground: (PeerEmojiStatus) -> Bool = { _ in false }
    public var makeUniqueGiftBackground: (NSRect, PeerEmojiStatus) -> (any PeerInfoUniqueGiftBackgroundHost)? = { _, _ in nil }

    public init(showInlineAudioPlayer: @escaping (AnyObject, any AccountContextProtocol) -> Void,
                showProfileMusicPlayerList: @escaping (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void,
                activeProfileMusic: @escaping (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?) {
        self.showInlineAudioPlayer = showInlineAudioPlayer
        self.showProfileMusicPlayerList = showProfileMusicPlayerList
        self.activeProfileMusic = activeProfileMusic
    }

    private static var _shared: PeerInfoUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: PeerInfoUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("PeerInfoUIHooks.install must be called before peer info screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PeerInfoUIHooks) {
        assert(Thread.isMainThread, "PeerInfoUIHooks.install must be called on the main thread")
        _shared = hooks
        MediaPlayerAudioFeatureHooks.install { MediaPlayerAudioFeatureTap() }
    }

    public static let placeholder = PeerInfoUIHooks(showInlineAudioPlayer: { _, _ in
    }, showProfileMusicPlayerList: { _, _, _, _, _ in
    }, activeProfileMusic: { _, _ in
        nil
    })
}

struct PeerInfoPlaceholderPremiumConfiguration: PeerInfoPremiumConfiguration {
    var minChannelAutotranslationLevel: Int32 { return 3 }
}
