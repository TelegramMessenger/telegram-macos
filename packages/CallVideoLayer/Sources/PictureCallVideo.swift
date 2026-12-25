import LoomCore
import LoomUI
#if canImport(MetalEngine)
import MetalEngine
#endif

public final class PictureCallVideo {
    private let content = SimpleLayer()
    private let pictures: CallVideoPictures
    private weak var slot: LoomLayerHostSlot?
    private var stopWatching: (() -> Void)?

    public static func make(_ pictures: CallVideoPictures) -> (video: PictureCallVideo, slot: LoomLayerHostSlot) {
        let slot = LoomLayerHostSlot(plane: .content, name: "call.video"), video = PictureCallVideo(pictures, slot)
        slot.onChange = { video.show() }
        return (video, slot)
    }

    private init(_ pictures: CallVideoPictures, _ slot: LoomLayerHostSlot) {
        (self.pictures, self.slot) = (pictures, slot)
        slot.layer.masksToBounds = true
        slot.layer.addSublayer(content)
        setGravity(fills: false)
        pictures.videoMetricsDidUpdate = { [weak self] _ in self?.place() }
    }

    deinit { stopWatching?() }

    public var isPaused: Bool {
        get { pictures.isPaused }
        set { pictures.isPaused = newValue }
    }

    public func setGravity(fills: Bool) { content.contentsGravity = fills ? .resizeAspectFill : .resizeAspect }

    private func show() {
        guard let slot else { return }
        place()
        stopWatching?()
        let size = slot.layer.bounds.size, scale = max(1, slot.scale)
        stopWatching = pictures.watch(size: CGSize(width: size.width * scale, height: size.height * scale)) { [weak self] in self?.content.contents = $0 }
    }

    private func place() {
        guard let size = slot?.layer.bounds.size else { return }
        let turns = pictures.videoMetrics?.turns ?? 0
        content.setAffineTransform(.identity)
        content.frame = turns % 2 == 0 ? CGRect(origin: .zero, size: size) : CGRect(x: (size.width - size.height) / 2, y: (size.height - size.width) / 2, width: size.height, height: size.width)
        content.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2 * CGFloat(turns)).scaledBy(x: pictures.videoMetrics?.isMirrored == true ? -1 : 1, y: 1))
    }
}
