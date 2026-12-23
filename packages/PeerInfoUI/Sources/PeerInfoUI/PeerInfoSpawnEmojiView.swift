import Foundation
import FoundationUtils
import InlineStickerLayer
import LoomUI

extension PeerInfoSpawnEmojiPattern {
    @discardableResult
    func placeProfilePattern(in host: SimpleLayer) -> Bool {
        let bounds = host.bounds.size
        let resized = size != bounds
        if resized {
            size = bounds
        }
        guard patternLayer.superlayer !== host else {
            if resized {
                updateLayout(size: bounds, transition: .immediate)
            }
            return false
        }
        patternLayer.removeAllAnimations()
        patternLayer.removeFromSuperlayer()
        for stale in host.sublayers ?? [] { stale.removeFromSuperlayer() }
        host.addSublayer(patternLayer)
        updateLayout(size: bounds, transition: .immediate)
        return true
    }

    func restoreOwnPattern(in own: SimpleLayer, size: NSSize) {
        let resized = self.size != size
        guard patternLayer.superlayer !== own else {
            if resized {
                updateLayout(size: size, transition: .immediate)
            }
            return
        }
        patternLayer.removeAllAnimations()
        patternLayer.removeFromSuperlayer()
        own.addSublayer(patternLayer)
        updateLayout(size: size, transition: .immediate)
    }

    func hostedProfilePattern(own: SimpleLayer) -> SimpleLayer? {
        guard let host = patternLayer.superlayer, host !== own else { return nil }
        return patternLayer
    }

    func updateProfilePattern(center: CGPoint, scrollOffset: CGFloat, headerHeight: CGFloat) {
        patternCenter = center
        fraction = min(1, 0.341 + max(0, scrollOffset) / headerHeight)
    }
}
