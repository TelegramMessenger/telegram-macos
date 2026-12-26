import CallVideoCore
import LoomCore
import LoomUI

public final class PictureCallVideo {
    private let backdrop = SimpleLayer()
    private let content = SimpleLayer()
    private let pictures: CallVideoPictures
    private weak var slot: LoomLayerHostSlot?
    private var stopWatching: (() -> Void)?
    private var stopObserving: (() -> Void)?
    private var playback = CallVideoPlayback()
    private var fills = false
    private var watchesBackdrop = false

    public static func make(_ pictures: CallVideoPictures) -> (video: PictureCallVideo, slot: LoomLayerHostSlot) {
        let slot = LoomLayerHostSlot(plane: .content, name: "call.video"), video = PictureCallVideo(pictures, slot)
        slot.onChange = { video.show() }
        return (video, slot)
    }

    private init(_ pictures: CallVideoPictures, _ slot: LoomLayerHostSlot) {
        (self.pictures, self.slot) = (pictures, slot)
        slot.layer.masksToBounds = true
        backdrop.opacity = CallVideoBackdrop.opacity
        backdrop.contentsGravity = .resize
        backdrop.isHidden = true
        slot.layer.addSublayer(backdrop)
        slot.layer.addSublayer(content)
        setGravity(fills: false)
        stopObserving = pictures.observeMetrics { [weak self] in self?.metricsChanged() }
    }

    deinit {
        stopWatching?()
        stopObserving?()
    }

    public var isPaused: Bool {
        get { pictures.isPaused }
        set { pictures.isPaused = newValue }
    }

    public func setGravity(fills: Bool) {
        self.fills = fills
        content.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        metricsChanged()
    }

    private func show() {
        watchesBackdrop = place()
        watch()
    }

    private func metricsChanged() {
        let needsBackdrop = place()
        guard needsBackdrop != watchesBackdrop else { return }
        watchesBackdrop = needsBackdrop
        watch()
    }

    private func watch() {
        stopWatching?()
        stopWatching = nil
        guard let slot, !playback.received || slot.isShown else { return }
        let size = slot.layer.bounds.size, scale = max(1, slot.scale)
        var behind: ((LoomPixelImage) -> Void)?
        if watchesBackdrop { behind = { [weak self] picture in self?.backdrop.contents = picture } }
        stopWatching = pictures.watch(size: CGSize(width: size.width * scale, height: size.height * scale), backdrop: behind) { [weak self] picture in
            self?.playback.received = true
            self?.content.contents = picture
        }
    }

    private func place() -> Bool {
        guard let size = slot?.layer.bounds.size else { return false }
        let metrics = pictures.videoMetrics, turns = metrics?.turns ?? 0, isMirrored = metrics?.isMirrored == true
        put(content, CallVideoPlacement(area: CGRect(origin: .zero, size: size), turns: turns, isMirrored: isMirrored))
        guard let metrics, let area = CallVideoBackdropLayout.area(in: size, display: metrics.displayResolution, fills: fills) else {
            backdrop.isHidden = true
            return false
        }
        put(backdrop, CallVideoPlacement(area: area, turns: turns, isMirrored: isMirrored))
        backdrop.isHidden = false
        return true
    }

    private func put(_ layer: SimpleLayer, _ placement: CallVideoPlacement) {
        layer.setAffineTransform(.identity)
        layer.frame = placement.frame
        layer.setAffineTransform(CGAffineTransform(rotationAngle: placement.rotation).scaledBy(x: placement.scaleX, y: 1))
    }
}
