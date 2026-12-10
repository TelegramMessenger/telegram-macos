import Cocoa
import MediaPlayerCore
import TelegramCore
import SwiftSignalKit
import TelegramContext

final class PremiumDemoVideo {
    let view = MediaPlayerView()
    private var player: MediaPlayer?
    private(set) var status: Signal<MediaPlayerStatus, NoError>?

    init() {
        view.cornerRadius = 0
    }

    func setup(context: (any AccountContextProtocol), video: TelegramMediaFile?) {
        guard let video = video else {
            return
        }
        let mediaPlayer = MediaPlayer(postbox: context.account.postbox, userLocation: .other, userContentType: .video, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true, appliesContentFilter: false)
        mediaPlayer.attachPlayerView(view)
        player = mediaPlayer
        mediaPlayer.play()
        mediaPlayer.actionAtEnd = .loop(nil)
        status = mediaPlayer.status
    }
}

public enum PremiumDemoPosition {
    case top
    case bottom
}
