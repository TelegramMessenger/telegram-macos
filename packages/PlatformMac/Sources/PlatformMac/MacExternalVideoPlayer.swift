import AVKit
import PlatformServices

final class MacExternalVideoPlayer: NSObject, PlatformExternalVideoPlayer {
    private let view: VideoPlayerView
    private var observations: [NSKeyValueObservation] = []
    var host: PlatformHost { view }

    override init() {
        view = .init(frame: .zero)
        super.init()
        view.showsFullScreenToggleButton = true
        view.showsFrameSteppingButtons = true
        view.controlsStyle = .floating
        view.autoresizingMask = []
        view.autoresizesSubviews = false
    }

    func load(url: URL, onBufferingChanged: @escaping (Bool) -> Void) {
        stopObserving()
        let item = AVPlayerItem(url: url)
        NotificationCenter.default.addObserver(self, selector: #selector(playerDidEnd(_:)), name: .AVPlayerItemDidPlayToEndTime, object: item)
        onBufferingChanged(true)
        let keys: [KeyPath<AVPlayerItem, Bool>] = [\.isPlaybackBufferEmpty, \.isPlaybackLikelyToKeepUp, \.isPlaybackBufferFull]
        observations = keys.map { key in
            item.observe(key, options: [.new]) { item, _ in onBufferingChanged(!item.isPlaybackLikelyToKeepUp) }
        }
        view.player = AVPlayer(playerItem: item)
    }

    private func stopObserving() {
        observations.forEach { $0.invalidate() }
        NotificationCenter.default.removeObserver(self)
    }

    deinit { stopObserving() }

    @objc private func playerDidEnd(_: Notification) {
        view.player?.seek(to: CMTime(seconds: 0, preferredTimescale: 1000000000))
    }

    @discardableResult func play() -> Bool {
        guard let player = view.player else { return false }
        player.play()
        return true
    }

    func pause() { view.player?.pause() }
    func seek(seconds: Double) { view.player?.seek(to: CMTimeMake(value: Int64(seconds * 1000), timescale: 1000)) }

    func togglePlayPause() {
        if view.player?.rate == 0 { play() } else { pause() }
    }

    func toggleFullScreen() {
        guard let controls = movableControls(view.subviews, \.subviews) else { return }
        let button = controls.subviews.first?.subviews.first?.subviews.first?.subviews.last?.subviews.first?.subviews.last as? NSButton
        button?.performClick(self)
    }
}

private final class VideoPlayerView: AVPlayerView {
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); updateLayout() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); updateLayout() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); updateLayout() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); updateLayout() }
    override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); updateLayout() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateLayout() }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); updateLayout() }
    override func layout() { super.layout(); updateLayout() }

    private func updateLayout() {
        guard let controls = movableControls(subviews, \.subviews) else { return }
        let alpha: CGFloat = mouseInside ? 1 : 0
        guard controls.alphaValue != alpha else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            controls.animator().alphaValue = alpha
        }
    }

    private var mouseInside: Bool {
        guard let window else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        guard let hit = window.contentView?.hitTest(point) else { return false }
        return (hit === self || hit.isDescendant(of: self)) && bounds.contains(convert(point, from: nil))
    }
}

private func movableControls<Node: NSObject>(_ nodes: [Node], _ children: KeyPath<Node, [Node]>) -> Node? {
    nodes.reduce(nil) { $0 ?? ($1.className == "AVMovableView" ? $1 : movableControls($1[keyPath: children], children)) }
}
