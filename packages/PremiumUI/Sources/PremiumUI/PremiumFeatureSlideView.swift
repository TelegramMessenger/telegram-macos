import Foundation
import LoomCore
import LoomUI
import MediaPlayerCore
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum PremiumDemoPhone {
    public static func giftMedia(_ name: String, context: any AccountContextProtocol) -> LoomNativeControl? {
        if name == "premiumVideo:gifts" {
            let control = PremiumFeatureSlideView().video()
            let promo = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()) |> deliverOnMainQueue
            control.configuration.set(promo.start(next: { [weak control] configuration in
                control?.play(context: context, file: configuration.videos["gifts"])
            }))
            return control
        }
        return PremiumFeatureSlideView.decoration(name)
    }
}

final class PremiumFeatureSlideView {
    private lazy var videoView = MediaPlayerView()

    func video(timestamp: ((Value) -> Void)? = nil) -> PremiumFeatureNativeControl {
        PremiumFeatureNativeControl(videoView, videoView: videoView, timestamp: timestamp)
    }

    static func decoration(_ name: String) -> PremiumFeatureNativeControl? {
        let particles: PremiumParticleSceneView
        switch name {
        case "premiumScene:dataRain", "premiumScene:swirlStars": particles = SwirlStarsView(frame: .zero)
        case "premiumScene:fasterStars": particles = FasterStarsView(frame: .zero)
        case "premiumScene:badgeStars": particles = BadgeStarsView(frame: .zero)
        default: return nil
        }
        return PremiumFeatureNativeControl(particles.sceneView, decoration: particles)
    }
}

final class PremiumFeatureNativeControl: LoomNativeControl {
    private let hosted: LoomHostedControl
    lazy var view = hosted.view
    fileprivate let configuration = MetaDisposable()
    private let playback = MetaDisposable()
    private var player: MediaPlayer?
    private let videoView: MediaPlayerView?
    private let decoration: PremiumDecorationProtocol?
    private var appeared = false
    private let timestamp: ((Value) -> Void)?
    var hitPolicy: LoomNativeHitPolicy { .none }
    var drawsOutsideFrame: Bool { true }

    init(_ view: LoomHost, videoView: MediaPlayerView? = nil, decoration: PremiumDecorationProtocol? = nil, timestamp: ((Value) -> Void)? = nil) {
        self.hosted = LoomHostedControl(view)
        self.videoView = videoView
        self.decoration = decoration
        self.timestamp = timestamp
    }

    deinit {
        configuration.dispose()
        playback.dispose()
        decoration?.setVisible(false)
    }

    func play(context: any AccountContextProtocol, file: TelegramMediaFile?) {
        guard let video = file, let videoView else { return }
        let mediaPlayer = MediaPlayer(postbox: context.account.postbox, userLocation: .other, userContentType: .video, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true, appliesContentFilter: false)
        mediaPlayer.attachPlayerView(videoView)
        mediaPlayer.play()
        mediaPlayer.actionAtEnd = .loop(nil)
        player = mediaPlayer
        if let timestamp {
            playback.set((mediaPlayer.status |> deliverOnMainQueue).start(next: { timestamp(.double($0.timestamp)) }))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let decoration else { return }
        if !appeared {
            appeared = true
            decoration.setVisible(true)
        }
        guard case let .record(options) = element.style.playback else { return }
        switch options["effect"]?.asString {
        case "start": decoration.startAnimation()
        case "reset": decoration.resetAnimation()
        default: break
        }
    }
}
