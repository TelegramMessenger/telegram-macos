import AppKit
import AVFoundation
import LoomUI
import PlatformServices

public final class LoomInstantVideoLayer: LoomHostedLayer {
    public let layer: CALayer = AVPlayerLayer()
    public var playsMedia: Bool { true }
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private weak var host: LoomView?
    private weak var element: Element?
    private weak var observedWindow: PlatformWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var playable = true
    private(set) var isPlayingRequested = false

    public init(path: String, host: LoomView? = nil) {
        self.host = host
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: URL(fileURLWithPath: path)))
        player.isMuted = true
        if let playerLayer = layer as? AVPlayerLayer {
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
        }
        layer.cornerRadius = 20
        layer.masksToBounds = true
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        self.element = element
        updateWindowObservers()
        refresh()
    }

    public func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        refresh()
    }

    private func updateWindowObservers() {
        let window = host?.window
        guard window !== observedWindow else { return }
        removeObservers()
        observedWindow = window
        guard let window else { return }
        for name in [Platform.current.application.notification(.windowDidBecomeKey), Platform.current.application.notification(.windowDidResignKey)] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    private func refresh() {
        guard playable, let host, host.window?.isKeyWindow == true, let element, let scroll = host.firstScroll(),
              host.rect(of: element).intersects(host.rect(of: scroll)) else {
            isPlayingRequested = false
            player.pause()
            return
        }
        isPlayingRequested = true
        if player.rate == 0 { player.play() }
    }

    private func removeObservers() {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
    }

    deinit {
        removeObservers()
        player.pause()
    }
}
