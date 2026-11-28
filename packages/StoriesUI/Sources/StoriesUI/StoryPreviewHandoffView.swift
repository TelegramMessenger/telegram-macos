import AppKit
import TGUIKit

struct StoryPreviewHandoffFrame {
    let rect: CGRect
    let image: CGImage
    let radius: CGFloat

    func position(in container: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: rect.midX, y: flipped ? rect.midY : container.maxY - (rect.midY - container.minY))
    }
}

final class StoryPreviewHandoffView: View {
    private static let duration: CFTimeInterval = 0.4

    func animate(from start: StoryPreviewHandoffFrame, to end: StoryPreviewHandoffFrame, completion: @escaping () -> Void) {
        guard let layer else {
            completion()
            return
        }

        layer.masksToBounds = true
        let initial = CGRect(origin: .zero, size: start.rect.size)
        let final = CGRect(origin: .zero, size: end.rect.size)
        let startPosition = start.position(in: bounds, flipped: layer.isGeometryFlipped)
        let endPosition = end.position(in: bounds, flipped: layer.isGeometryFlipped)
        let tile = CALayer()
        let outgoing = CALayer()
        let incoming = CALayer()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(completion)
        tile.position = endPosition
        tile.bounds = final
        tile.cornerRadius = end.radius
        tile.masksToBounds = true
        tile.backgroundColor = NSColor.black.cgColor
        outgoing.contents = start.image
        incoming.contents = end.image
        for image in [outgoing, incoming] {
            image.contentsGravity = .resizeAspectFill
            image.frame = final
            tile.addSublayer(image)
            Self.spring(image, key: "bounds", from: initial, to: final)
            Self.spring(image, key: "position", from: CGPoint(x: initial.midX, y: initial.midY), to: CGPoint(x: final.midX, y: final.midY))
        }
        layer.addSublayer(tile)
        Self.spring(tile, key: "position", from: startPosition, to: endPosition)
        Self.spring(tile, key: "bounds", from: initial, to: final)
        Self.spring(tile, key: "cornerRadius", from: start.radius, to: end.radius)

        let blend = CAKeyframeAnimation(keyPath: "opacity")
        blend.keyTimes = [0, 0.22, 0.84, 1]
        blend.values = [0, 0, 1, 1]
        blend.duration = Self.duration
        incoming.add(blend, forKey: "storyGalleryBlend")
        CATransaction.commit()
    }

    private static func spring(_ layer: CALayer, key: String, from: Any, to: Any) {
        let animation = CASpringAnimation(keyPath: key)
        animation.stiffness = 290
        animation.damping = 30
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        animation.speed = Float(animation.duration / duration)
        layer.add(animation, forKey: key)
    }
}

enum StoryLiveCameraSwapMotion {
    static let expansionDuration: CFTimeInterval = 0.38
    static let surfaceKey = "storyCameraExpansion"
    static let feedKey = "storyCameraExpansionFeed"

    static func expand(surface: CALayer, feed: CALayer, from inset: CGRect, to viewfinder: CGRect, radius: CGFloat) {
        let frames = StoryDualCameraMotion.spring.map { fraction in
            CGRect(x: inset.minX + (viewfinder.minX - inset.minX) * fraction,
                   y: inset.minY + (viewfinder.minY - inset.minY) * fraction,
                   width: inset.width + (viewfinder.width - inset.width) * fraction,
                   height: inset.height + (viewfinder.height - inset.height) * fraction)
        }
        let bounds = frames.map { CGRect(origin: .zero, size: $0.size) }
        let radii = StoryDualCameraMotion.spring.map { inset.width / 2 + (radius - inset.width / 2) * $0 }
        let movement = CAAnimationGroup()
        movement.animations = [
            keyframes("position", frames.map { CGPoint(x: $0.midX, y: $0.midY) }),
            keyframes("bounds", bounds),
            keyframes("cornerRadius", radii),
        ]
        movement.duration = expansionDuration
        surface.add(movement, forKey: surfaceKey)

        let resize = CAAnimationGroup()
        resize.animations = [keyframes("bounds", bounds), keyframes("position", bounds.map { CGPoint(x: $0.midX, y: $0.midY) })]
        resize.duration = expansionDuration
        feed.add(resize, forKey: feedKey)
    }

    static func revealInset(on layer: CALayer) {
        let duration = StoryDualCameraMotion.duration - expansionDuration
        let pop = keyframes("transform.scale", StoryDualCameraMotion.spring.map { max(0.01, $0) })
        pop.duration = duration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        layer.add(pop, forKey: "storyDualCameraSwap")
        layer.add(fade, forKey: "storyDualCameraOpacity")
    }

    private static func keyframes(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.duration = expansionDuration
        animation.calculationMode = .linear
        return animation
    }
}

enum StoryCameraHandoffMotion {
    static func shutter(on layer: CALayer) {
        let blackout = CALayer()
        blackout.frame = layer.bounds
        blackout.backgroundColor = NSColor.black.cgColor
        blackout.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.25
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak blackout] in blackout?.removeFromSuperlayer() }
        layer.addSublayer(blackout)
        blackout.add(fade, forKey: "storyShutter")
        CATransaction.commit()
    }

    static func fadeChrome(_ layer: CALayer, entering: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = entering ? 0 : layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = entering ? layer.opacity : 0
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = entering
        layer.add(fade, forKey: "storyCameraChrome")
    }
}
