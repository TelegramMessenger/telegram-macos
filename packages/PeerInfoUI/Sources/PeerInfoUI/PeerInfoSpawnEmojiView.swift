import FoundationUtils
import InlineStickerLayer
import LoomCore
import LoomUI

final class PeerInfoPatternMount: LoomSlotLayer, LoomScrollPathContent {
    private let host = SimpleLayer()
    private var hostSize: CGSize = .zero
    private(set) var pattern: PeerInfoSpawnEmojiPattern?
    let source: String
    var onScrollPathsChange: (() -> Void)?
    var scrollPaths: [(layer: LoomHostLayer, path: LoomScrollPath)] { pattern?.scrollPaths ?? [] }

    init(source: String) {
        self.source = source
    }

    var nativeContent: LoomHostLayer { host }

    @discardableResult
    func show(_ next: PeerInfoSpawnEmojiPattern?) -> Bool {
        guard pattern !== next else { return false }
        pattern?.patternLayer.removeFromSuperlayer()
        pattern = next
        guard let next else { return true }
        next.patternLayer.removeAllAnimations()
        host.addSublayer(next.patternLayer)
        if hostSize != .zero { next.updateLayout(size: hostSize) }
        return true
    }

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard hostSize != size else { return }
        hostSize = size
        pattern?.updateLayout(size: size)
    }
}
