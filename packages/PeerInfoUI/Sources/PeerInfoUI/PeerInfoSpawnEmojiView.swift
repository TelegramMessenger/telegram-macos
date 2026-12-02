import Foundation
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramUtils
import InlineStickerLayer

extension PeerInfoSpawnEmojiView {
    func placeProfilePattern(in host: CALayer, transition: ContainedViewLayoutTransition) {
        if superview != nil {
            removeFromSuperview()
        }
        let bounds = CGRect(origin: .zero, size: host.bounds.size)
        let resized = frame != bounds
        if resized {
            frame = bounds
        }
        guard patternLayer.superlayer !== host else {
            if resized {
                updateLayout(size: bounds.size, transition: .immediate)
            }
            return
        }
        patternLayer.removeAllAnimations()
        patternLayer.removeFromSuperlayer()
        host.addSublayer(patternLayer)
        updateLayout(size: bounds.size, transition: .immediate)
        if transition.isAnimated {
            patternLayer.animateAlpha(from: 0, to: 1, duration: transition.duration, timingFunction: transition.timingFunction)
        }
    }

    func restoreOwnPattern() {
        guard let layer, patternLayer.superlayer !== layer else { return }
        patternLayer.removeAllAnimations()
        patternLayer.removeFromSuperlayer()
        layer.addSublayer(patternLayer)
        updateLayout(size: frame.size, transition: .immediate)
    }

    func removeProfilePattern(animated: Bool) {
        let pattern = patternLayer
        guard let host = pattern.superlayer, host !== layer else { return }
        guard animated else {
            pattern.removeFromSuperlayer()
            return
        }
        let from = CGFloat(pattern.presentation()?.opacity ?? pattern.opacity)
        pattern.animateAlpha(from: from, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak pattern, weak host] _ in
            guard let pattern, pattern.superlayer === host else { return }
            pattern.removeFromSuperlayer()
        })
    }

    func updateProfilePattern(center: CGPoint, scrollOffset: CGFloat, headerHeight: CGFloat) {
        patternCenter = center
        fraction = min(1, 0.341 + max(0, scrollOffset) / headerHeight)
    }

    public func set(fileId: Int64, color: NSColor, context: any AccountContextProtocol, animated: Bool) {
        set(fileId: fileId, color: color, context: context, inlinePacksContext: context.inlinePacksContext, animated: animated)
    }
}
