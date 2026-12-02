import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import AudioPlayerCore
import TelegramMedia

public protocol PeerInfoPremiumConfiguration {
    var minChannelAutotranslationLevel: Int32 { get }
}

public struct PeerInfoUIHooks {
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void
    public let showProfileMusicPlayerList: (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void
    public var profileMusicPlayback: (any AccountContextProtocol, PeerId) -> Signal<MediaPlayer?, NoError> = { _, _ in .single(nil) }
    public var profileMusicTrack: (any AccountContextProtocol, PeerId) -> Signal<ProfileMusicTrack?, NoError> = { _, _ in .single(nil) }
    public let activeProfileMusic: (any AccountContextProtocol, PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)?

    public init(showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void,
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
