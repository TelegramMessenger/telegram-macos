import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import AppAnalytics
import ChatModeTypes
import HostedRows
import TelegramMedia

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

public protocol PeerInfoStoryMediaController: PeerMediaMyStoriesPage {
    var onRefreshParent: (() -> Void)? { get set }
    var onSelectionChanged: ((Bool) -> Void)? { get set }
    var parentToggleSelection: (() -> Void)? { get set }
    func selectAlbum(_ album: Int32)
    func setPeerInfoProfileTheme(_ colors: PeerInfoStoryMediaColors?)
}

public struct PeerInfoMediaGiftsExternalArguments {
    public let setAlbum: (Int32) -> Void
    public let setProfileColors: (CGColor?, CGColor?) -> Void
    public let menuItems: () -> [ContextMenuItem]

    public init(setAlbum: @escaping (Int32) -> Void, setProfileColors: @escaping (CGColor?, CGColor?) -> Void, menuItems: @escaping () -> [ContextMenuItem]) {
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

public typealias PeerInfoMediaSources = (
    stories: StoryListContext, archive: StoryListContext?,
    peer: Signal<PeerView, NoError>, tracked: Signal<PeerView, NoError>,
    messages: ([MessageId]) -> Signal<[Message], NoError>,
    history: (ChatLocationInput, HistoryViewInputTag?) -> Signal<(Bool, Bool), NoError>,
    hasSaved: Signal<Bool, NoError>, mainTab: Signal<TelegramProfileTab?, NoError>,
    commonGroups: Signal<Int32, NoError>, channels: Signal<(Bool, Int32), NoError>, bots: Signal<Int32, NoError>,
    savedMessages: Signal<Int32, NoError>, saved: Signal<Int32, NoError>, gifts: Signal<Int32, NoError>,
    summaries: (PeerId, Int64?, [MessageTags]) -> Signal<[MessageTags: Int32], NoError>,
    connect: (Signal<Value, NoError>, @escaping () -> Void) -> (String, () -> Void)
)

public struct PeerInfoUIHooks {
    public var profileMedia: ((any AccountContextProtocol, PeerId, Bool, Bool) -> PeerInfoMediaSources?)?
    public var members: ((any AccountContextProtocol, any ProfileMemberSource) -> (key: String, close: () -> Void)?)?
    public let showInlineAudioPlayer: (AnyObject, any AccountContextProtocol) -> Void
    public let showProfileMusicPlayerList: (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void
    public var startProfileMusic: (any AccountContextProtocol, EnginePeer, ProfileSavedMusicContext, TelegramMediaFile, ProfileSavedMusicContext.State?) -> Void = { _, _, _, _, _ in }
    public var profileMusicPlayback: (any AccountContextProtocol, PeerId) -> Signal<MediaPlayer?, NoError> = { _, _ in .single(nil) }
    public var profileMusicTrack: (any AccountContextProtocol, PeerId) -> Signal<ProfileMusicTrack?, NoError> = { _, _ in .single(nil) }
    public let activeProfileMusic: (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?
    public var makeVoiceChat: (any AccountContextProtocol, PeerId, CachedChannelData.ActiveCall?, PeerId?, @escaping () -> Void) -> Void = { _, _, _, _, _ in }
    public var startPhoneCall: (any AccountContextProtocol, PeerId, Bool) -> Signal<Void, NoError> = { _, _, _ in .complete() }
    public var addBotAsMember: (any AccountContextProtocol, Peer, Peer, @escaping (PeerId) -> Void, @escaping (String) -> Void) -> Void = { _, _, _, _, _ in }
    public var showPhotosGallery: (any AccountContextProtocol, PeerId, AnyHashable, InteractionContentViewProtocol?) -> Void = { _, _, _, _ in }
    public var webAppLocationPermission: (any AccountContextProtocol, PeerId) -> Signal<Bool?, NoError> = { _, _ in .single(nil) }
    public var toggleWebAppLocationPermission: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var makeMediaPhotosPage: () -> (any PeerInfoMediaPhotosSearchable)? = { nil }
    public var makeMediaPhotosController: (any AccountContextProtocol, AnyObject, Any?, PeerId, MessageTags, Bool, any PeerInfoMediaPhotosSearchable, Signal<PeerInfoMediaColors?, NoError>) -> LoomScreenController? = { _, _, _, _, _, _, _, _ in nil }
    public var makeMediaListController: (any AccountContextProtocol, PeerId, Any?, MessageTags, AnyObject, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext) -> (LoomScreenController?, any PeerMediaSearchable)? = { _, _, _, _, _, _, _ in nil }
    public var makeMediaSavedMessagesController: (any AccountContextProtocol, PeerId, Bool, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext?) -> LoomScreenController? = { _, _, _, _, _ in nil }
    public var makeMediaPollsController: (any AccountContextProtocol, PeerId, Bool, Signal<PeerInfoMediaColors?, NoError>, AnalyticsContext?) -> LoomScreenController? = { _, _, _, _, _ in nil }

    public var makeSavedPeersController: (any AccountContextProtocol) -> LoomScreenController? = { _ in nil }
    public var openForum: (PeerId, Bool, any AccountContextProtocol) -> Void = { _, _, _ in }
    public var showPremiumBoarding: (any AccountContextProtocol, PeerInfoPremiumSource, Bool, AnalyticsContext?) -> Void = { _, _, _, _ in }
    public var selectReportReason: (any AccountContextProtocol) -> Signal<ReportReasonValue, NoError> = { _ in .complete() }
    public var loadSquareAvatarImageEditor: (URL, any AccountContextProtocol, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?, @escaping (URL) -> Void, @escaping () -> Void, @escaping (ModalPresentable?) -> Void) -> Void = { _, _, _, _, _, completion in completion(nil) }
    public var selectVideoAvatar: (any AccountContextProtocol, String, String, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) -> Void = { _, _, _, _, _ in }
    public var showStories: (any AccountContextProtocol, StoryInitialIndex?, AnalyticsContext?) -> Void = { _, _, _ in }
    public var makeStandaloneArchivedStoriesController: (any AccountContextProtocol, PeerId, StoryListContext) -> LoomScreenHost? = { _, _, _ in nil }
    public var makeStoryMediaController: (any AccountContextProtocol, PeerId, StoryListContext, Bool, Bool) -> LoomScreenController? = { _, _, _, _, _ in nil }
    public var makeMediaGiftsController: (any AccountContextProtocol, PeerId, ProfileGiftsContext?, Bool, @escaping (PeerInfoMediaGiftsExternalArguments) -> Void) -> LoomScreenHost? = { _, _, _, _, _ in nil }
    public var makeChatController: (any AccountContextProtocol, PeerId, ChatInitialAction?) -> LoomScreenHost? = { _, _, _ in nil }
    public var makeChatAdditionController: (any AccountContextProtocol, PeerId, MessageId?, ChatInitialAction?) -> LoomScreenHost? = { _, _, _, _ in nil }
    public var isChatControllerForPeer: (LoomScreenHost?, PeerId, Bool) -> Bool = { _, _, _ in false }
    public var triggerChatTranslation: (LoomScreenHost?) -> Void = { _ in }
    public var openChatSearch: (LoomScreenHost?) -> Void = { _ in }
    public var showInlineAudioPlayerInChat: (LoomNavigationHost, AnyObject) -> Bool = { _, _ in false }
    public var makeMediaChatInteraction: (any AccountContextProtocol, PeerId) -> (any PeerInfoMediaChatInteraction)? = { _, _ in nil }
    public var makeBotProfileWidgetRow: (NSSize, AnyHashable, any AccountContextProtocol, TelegramUser, BotProfileWidget, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> HostedRowItem? = { _, _, _, _, _, _ in nil }
    public var removeChatInteractively: (any AccountContextProtocol, PeerId, PeerId?, Bool, Bool) -> Signal<Bool, NoError> = { _, _, _, _, _ in .single(false) }
    public var selectSearchMember: (any AccountContextProtocol, PeerId, String) -> Signal<[PeerId], NoError> = { _, _, _ in .complete() }
    public var selectAddMembers: (any AccountContextProtocol, String, [PeerId], Int32, @escaping ([PeerId]) -> Signal<Bool, NoError>, ((Int) -> Void)?) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _ in .complete() }
    public var selectVerifyAccount: (any AccountContextProtocol, String, PeerId, @escaping ([PeerId]) -> Signal<Bool, NoError>) -> Signal<[PeerId], NoError> = { _, _, _, _ in .complete() }
    public var selectGroupOrChannel: (any AccountContextProtocol, String) -> Signal<[PeerId], NoError> = { _, _ in .complete() }
    public var presentBotInvitePicker: (any AccountContextProtocol, Window, TelegramUser) -> Void = { _, _, _ in }
    public var addCaptureExclusion: (any AccountContextProtocol, NSWindow, NSView) -> Any? = { _, _, _ in nil }
    public var removeCaptureExclusion: (any AccountContextProtocol, Any, NSWindow) -> Void = { _, _, _ in }
    public var diceAnimationEffect: (any AccountContextProtocol, String) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .single([]) }
    public var detachedWindowReservedWidth: (NSWindow?) -> CGFloat = { _ in 0 }

    public init(showInlineAudioPlayer: @escaping (AnyObject, any AccountContextProtocol) -> Void,
                showProfileMusicPlayerList: @escaping (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void,
                activeProfileMusic: @escaping (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?) {
        self.showInlineAudioPlayer = showInlineAudioPlayer
        self.showProfileMusicPlayerList = showProfileMusicPlayerList
        self.activeProfileMusic = activeProfileMusic
    }

    private(set) static var _shared: PeerInfoUIHooks?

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
