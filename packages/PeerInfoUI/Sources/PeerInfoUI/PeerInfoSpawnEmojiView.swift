import FoundationUtils
import InlineStickerLayer
import LoomCore
import LoomUI
import PeerInfoLayout

final class PeerInfoPatternMount: LoomLayerProvider {
    private let host = SimpleLayer()
    private var hostSize: CGSize = .zero
    private(set) var pattern: PeerInfoSpawnEmojiPattern?
    let source: String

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
        if hostSize != .zero { next.updateLayout(size: hostSize, transition: .immediate) }
        return true
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard hostSize != size else { return }
        hostSize = size
        pattern?.updateLayout(size: size, transition: .immediate)
    }
}

extension PeerInfoSpawnEmojiPattern {
    func updateProfilePattern(center: CGPoint, scrollOffset: CGFloat, headerHeight: CGFloat) {
        patternCenter = center
        fraction = PeerInfoCoverGeometry.patternFraction(scrollOffset: scrollOffset, headerHeight: headerHeight)
    }
}
