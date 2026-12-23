import Foundation
import LoomCore
import LoomUI
import MediaPlayerCore
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum PremiumDemoPhone {
    public static func giftMedia(_ name: String, context: any AccountContextProtocol) -> LoomNativeControl? {
        guard name == "premiumVideo:gifts" else { return nil }
        let control = PremiumFeatureNativeControl()
        let promo = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()) |> deliverOnMainQueue
        control.configuration.set(promo.start(next: { [weak control] configuration in
            control?.play(context: context, file: configuration.videos["gifts"])
        }))
        return control
    }
}

final class PremiumFeatureNativeControl: LoomHostProvider {
    private let videoView = MediaPlayerView()
    var nativeHost: LoomHost { videoView }
    fileprivate let configuration = MetaDisposable()
    private let playback = MetaDisposable()
    private var player: MediaPlayer?
    private let timestamp: ((Value) -> Void)?
    var hitPolicy: LoomNativeHitPolicy { .none }
    var drawsOutsideFrame: Bool { true }

    init(timestamp: ((Value) -> Void)? = nil) {
        self.timestamp = timestamp
    }

    deinit {
        configuration.dispose()
        playback.dispose()
    }

    func play(context: any AccountContextProtocol, file: TelegramMediaFile?) {
        guard let video = file else { return }
        let mediaPlayer = MediaPlayer(postbox: context.account.postbox, userLocation: .other, userContentType: .video, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true, appliesContentFilter: false)
        mediaPlayer.attachPlayerView(videoView)
        mediaPlayer.play()
        mediaPlayer.actionAtEnd = .loop(nil)
        player = mediaPlayer
        if let timestamp {
            playback.set((mediaPlayer.status |> deliverOnMainQueue).start(next: { timestamp(.double($0.timestamp)) }))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
