import InlineStickerLayer
import LoomCore
import LoomUI
import PlatformServices
final class StoryViewerArtwork: LoomSlotArtwork {
    typealias Make = (CGSize, PlatformHost?) -> InlineStickerItemLayer?

    private let make: Make
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero

    init(playsMedia: Bool = false, _ make: @escaping Make) {
        self.make = make
        super.init(playsMedia: playsMedia)
    }

    override func hostChanged() { sticker?.superview = host }
    override func playbackChanged() { sticker?.isPlayable = isPlayable }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        sticker = make(size, host)
        guard let sticker else { return }
        sticker.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(sticker)
    }

    func replay() {
        sticker?.isPlayable = true
        sticker?.playAgain()
    }
}

final class StoryChromeHub {
    private struct WeakLayer {
        weak var value: StoryViewerArtwork?
    }

    var layerMakers: [String: StoryViewerArtwork.Make] = [:]
    private var layers: [String: WeakLayer] = [:]

    func hostedLayer(for element: any LoomMediaSlot) -> LoomHostedLayer? {
        let name = element.image
        guard let make = layerMakers[name] else { return nil }
        layers = layers.filter { $0.value.value != nil }
        let layer = StoryViewerArtwork(playsMedia: true, make)
        layers[name] = WeakLayer(value: layer)
        return layer
    }

    func replay(_ name: String) {
        layers[name]?.value?.replay()
    }
}
