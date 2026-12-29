import FeatureNavigation
import ChatCore
import Foundation
import PlatformServices
import TelegramCore
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import AppAnalytics
import ChatModeTypes
import TelegramMedia

public protocol PeerInfoStoryMediaController: PeerMediaMyStoriesPage {
    var onRefreshParent: (() -> Void)? { get set }
    var onSelectionChanged: ((Bool) -> Void)? { get set }
    var parentToggleSelection: (() -> Void)? { get set }
    func selectAlbum(_ album: Int32)
    func setProfileTheme(_ colors: ProfileColors?)
}

public protocol PeerInfoGiftAlbums: AnyObject {
    func setAlbum(_ id: Int32)
    func setProfileColors(_ card: LoomColor?, _ text: LoomColor?)
    func menuItems() -> [ContextMenuItem]
}

public enum PeerInfoUIHooks {
    public static var addBotAsMember: (any AccountContextProtocol, EnginePeer, EnginePeer, @escaping (EnginePeer.Id) -> Void, @escaping (String) -> Void) -> Void = { _, _, _, _, _ in }

    public static var openForum: (EnginePeer.Id, Bool, any AccountContextProtocol) -> Void = { _, _, _ in }

    public static func install() {
        MediaPlayerAudioFeatureHooks.install { MediaPlayerAudioFeatureTap() }
        AppActions.register(.featureOpenProfile) { openProfile($0, $1) }
        AppActions.register(.featureOpenProfileGifts) { openProfileGifts($0, $1) }
        AppActions.register(.featureForumAction) { performForumAction(context: $0, peerId: $1.0, call: $1.1, action: $1.2) }
        AppActions.register(.featurePushMyStories) { context, _ in pushPeerMediaLoomMyStories(context: context) }
    }

    private static func openProfile<Context: AccountContextProtocol>(_ context: Context, _ input: (EnginePeer.Id, LoomNavigationHost?, Bool, Bool)) {
        PeerInfoSession<Context>.push(navigation: input.1 ?? context.bindings.rootNavigation(), context: context, peerId: input.0, animated: input.2, shake: input.3)
    }

    private static func openProfileGifts<Context: AccountContextProtocol>(_ context: Context, _ input: (EnginePeer.Id, ProfileGiftsContext?)) {
        PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0, mediaMode: .gifts, shake: false, starGiftsProfile: input.1)
    }
}
