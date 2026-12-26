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

public enum PeerInfoUIHooks {
    public static var addBotAsMember: (any AccountContextProtocol, Peer, Peer, @escaping (PeerId) -> Void, @escaping (String) -> Void) -> Void = { _, _, _, _, _ in }
    public static var webAppLocationPermission: (any AccountContextProtocol, PeerId) -> Signal<Bool?, NoError> = { _, _ in .single(nil) }
    public static var toggleWebAppLocationPermission: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public static var makeMediaPhotosPage: () -> (any PeerInfoMediaPhotosSearchable)? = { nil }

    public static var openForum: (PeerId, Bool, any AccountContextProtocol) -> Void = { _, _, _ in }
    public static var selectReportReason: (any AccountContextProtocol) -> Signal<ReportReasonValue, NoError> = { _ in .complete() }
    public static var showAvatarConstructor: (any AccountContextProtocol, @escaping (Signal<LoomPixelImage, NoError>) -> Void, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void) -> Void = { _, _, _ in }
    public static var selectVideoAvatar: (any AccountContextProtocol, String, String, @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void, ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) -> Void = { _, _, _, _, _ in }
    public static var makeBotProfileWidgetRow: (NSSize, AnyHashable, any AccountContextProtocol, TelegramUser, BotProfileWidget, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> HostedRowItem? = { _, _, _, _, _, _ in nil }

    public static func install() {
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
}
