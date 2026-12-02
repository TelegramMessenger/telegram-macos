import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import LoomCore
import LoomUI

public final class GiftButtonTwinkleLayer: LoomHostedLayer {
    private static let starImage: CGImage = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)
    private static let starSize = CGSize(width: 6, height: 8)
    private static let starsCount = 9

    public let layer = CALayer()
    private var stars: [CALayer] = []
    private var timer: SwiftSignalKit.Timer?
    private var size: CGSize = .zero
    private var playable = false

    public var playsMedia: Bool { true }

    public init() {
        layer.masksToBounds = true
        for _ in 0 ..< Self.starsCount {
            let star = SimpleLayer()
            star.contents = Self.starImage
            star.contentsGravity = .resizeAspect
            star.anchorPoint = .zero
            star.bounds = CGRect(origin: .zero, size: Self.starSize)
            star.opacity = 0
            layer.addSublayer(star)
            stars.append(star)
        }
    }

    deinit {
        timer?.invalidate()
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        self.size = size
        if layer.contentsScale != scale {
            layer.contentsScale = scale
            for star in stars { star.contentsScale = scale }
        }
    }

    public func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        if playable {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard timer == nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
            self?.seed()
        }, queue: Queue.mainQueue())
        self.timer = timer
        seed()
        timer.start()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        for star in stars {
            star.removeAllAnimations()
            star.opacity = 0
        }
    }

    private func seed() {
        guard timer != nil, playable else { return }
        let bounds = size.width > 0 && size.height > 0 ? size : CGSize(width: 72, height: 34)
        for star in stars {
            guard star.animation(forKey: "transform") == nil, star.animation(forKey: "opacity") == nil else { continue }
            star.position = CGPoint(x: CGFloat.random(in: 0 ..< bounds.width) - Self.starSize.width / 2,
                                    y: CGFloat.random(in: 0 ..< bounds.height) - Self.starSize.height / 2)
            star.opacity = 1

            let growth = CABasicAnimation(keyPath: "transform")
            growth.fromValue = NSValue(caTransform3D: centeredScale(0.001))
            growth.toValue = NSValue(caTransform3D: centeredScale(CGFloat.random(in: 0.8 ..< 1)))
            growth.duration = TimeInterval(CGFloat.random(in: 0.4 ..< 0.65))
            growth.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            growth.fillMode = .forwards
            growth.isRemovedOnCompletion = false
            growth.delegate = CALayerAnimationDelegate(completion: { [weak self, weak star] finished in
                guard finished, let self, let star, self.timer != nil, self.playable else { return }
                star.opacity = 0
                star.animateAlpha(from: 1, to: 0, duration: TimeInterval(CGFloat.random(in: 0.3 ..< 0.35)), removeOnCompletion: false, completion: { [weak self, weak star] finished in
                    guard finished else { return }
                    star?.removeAllAnimations()
                    self?.seed()
                })
            })
            star.add(growth, forKey: "transform")
        }
    }

    private func centeredScale(_ scale: CGFloat) -> CATransform3D {
        let x = Self.starSize.width / 2
        let y = Self.starSize.height / 2
        var transform = CATransform3DMakeTranslation(x, y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -x, -y, 0)
    }
}
