import ChatCore
import Foundation
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import AppAnalytics
import ChatModeTypes
import HostedRows
import TelegramMedia

public protocol PeerInfoMediaPhotosSearchable: PeerMediaSearchable {
    var onTheTop: Bool { get }
}

public enum PeerInfoVideoAvatarState {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error
}

public struct PeerInfoStoryMediaColors {
    public let textColor: PlatformColor
    public let grayTextColor: PlatformColor
    public let accentColor: PlatformColor
    public let backgroundColor: PlatformColor
    public let selectedImage: LoomPixelImage

    public init(textColor: PlatformColor, grayTextColor: PlatformColor, accentColor: PlatformColor, backgroundColor: PlatformColor, selectedImage: LoomPixelImage) {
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

public protocol PeerInfoGiftAlbums: AnyObject {
    func setAlbum(_ id: Int32)
    func setProfileColors(_ card: LoomColor?, _ text: LoomColor?)
    func menuItems() -> [ContextMenuItem]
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
    public var webAppLocationPermission: (any AccountContextProtocol, PeerId) -> Signal<Bool?, NoError> = { _, _ in .single(nil) }
    public var toggleWebAppLocationPermission: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var makeMediaPhotosPage: () -> (any PeerInfoMediaPhotosSearchable)? = { nil }

    public var openForum: (PeerId, Bool, any AccountContextProtocol) -> Void = { _, _, _ in }
    public var selectReportReason: (any AccountContextProtocol) -> Signal<ReportReasonValue, NoError> = { _ in .complete() }
    public var showAvatarConstructor: (any AccountContextProtocol, @escaping (Signal<LoomPixelImage, NoError>) -> Void, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void) -> Void = { _, _, _ in }
    public var selectVideoAvatar: (any AccountContextProtocol, String, String, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) -> Void = { _, _, _, _, _ in }
    public var isChatControllerForPeer: (LoomScreenHost?, PeerId, Bool) -> Bool = { _, _, _ in false }
    public var triggerChatTranslation: (LoomScreenHost?) -> Void = { _ in }
    public var openChatSearch: (LoomScreenHost?) -> Void = { _ in }
    public var showInlineAudioPlayerInChat: (LoomNavigationHost, AnyObject) -> Bool = { _, _ in false }
    public var selectionRestriction: (ChatPresentationInterfaceState) -> String = { _ in "" }
    public var makeBotProfileWidgetRow: (NSSize, AnyHashable, any AccountContextProtocol, TelegramUser, BotProfileWidget, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> HostedRowItem? = { _, _, _, _, _, _ in nil }
    public var addCaptureExclusion: (any AccountContextProtocol, PlatformWindow, PlatformHost) -> Any? = { _, _, _ in nil }
    public var removeCaptureExclusion: (any AccountContextProtocol, Any, PlatformWindow) -> Void = { _, _, _ in }
    public var diceAnimationEffect: (any AccountContextProtocol, String) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .single([]) }
    public var profileGiftDropSupportsClubLighting: () -> Bool = { false }
    public var makeProfileGiftDropSurface: (ProfileGiftDropPass) -> (any ProfileGiftDropSurface)? = { _ in nil }
    public var makeProfileGiftSymbolAtlas: (LoomPixelImage) -> AnyObject? = { _ in nil }

    public init(showInlineAudioPlayer: @escaping (AnyObject, any AccountContextProtocol) -> Void,
                showProfileMusicPlayerList: @escaping (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void,
                activeProfileMusic: @escaping (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?,
                profileGiftDropSupportsClubLighting: @escaping () -> Bool = { false },
                makeProfileGiftDropSurface: @escaping (ProfileGiftDropPass) -> (any ProfileGiftDropSurface)? = { _ in nil },
                makeProfileGiftSymbolAtlas: @escaping (LoomPixelImage) -> AnyObject? = { _ in nil }) {
        self.showInlineAudioPlayer = showInlineAudioPlayer
        self.showProfileMusicPlayerList = showProfileMusicPlayerList
        self.activeProfileMusic = activeProfileMusic
        self.profileGiftDropSupportsClubLighting = profileGiftDropSupportsClubLighting
        self.makeProfileGiftDropSurface = makeProfileGiftDropSurface
        self.makeProfileGiftSymbolAtlas = makeProfileGiftSymbolAtlas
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
        AppActions.register(.featureOpenProfile) { openProfile($0, $1) }
        AppActions.register(.featureOpenProfileGifts) { openProfileGifts($0, $1) }
        AppActions.register(.featureForumAction) { performForumAction(context: $0, peerId: $1.0, view: $1.1, action: $1.2) }
        AppActions.register(.featurePushMyStories) { context, _ in pushPeerMediaLoomMyStories(context: context) }
    }

    private static func openProfile<Context: AccountContextProtocol>(_ context: Context, _ input: (PeerId, LoomNavigationHost?, Bool, Bool)) {
        PeerInfoSession<Context>.push(navigation: input.1 ?? context.bindings.rootNavigation(), context: context, peerId: input.0, animated: input.2, shake: input.3)
    }

    private static func openProfileGifts<Context: AccountContextProtocol>(_ context: Context, _ input: (PeerId, ProfileGiftsContext?)) {
        PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0, mediaMode: .gifts, shake: false, starGiftsProfile: input.1)
    }

    public static let placeholder = PeerInfoUIHooks(showInlineAudioPlayer: { _, _ in
    }, showProfileMusicPlayerList: { _, _, _, _, _ in
    }, activeProfileMusic: { _, _ in
        nil
    })
}
