import Foundation
import QuartzCore

let qrStudioRevealDiscImage: CGImage? = qrStudioBitmapImage(width: 128, height: 128) { context in
    let white = CGColor(gray: 1.0, alpha: 1.0)
    let clear = CGColor(gray: 1.0, alpha: 0.0)
    guard let gradient = CGGradient(colorsSpace: qrStudioSRGB, colors: [white, white, clear] as CFArray, locations: [0.0, 0.72, 1.0]) else { return }
    let center = CGPoint(x: 64.0, y: 64.0)
    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: 64.0, options: [])
}

final class QrStudioBackgroundStage {
    let layer = qrStudioMakeRootLayer(masksToBounds: true)

    var makeContent: ((QrStudioBackdrop) -> QrStudioBackgroundContent)?
    var updateContent: ((QrStudioBackgroundContent, QrStudioBackdrop) -> Void)?

    private var stack = QrStudioStageStack<QrStudioBackgroundContent>()
    private var currentBackdrop: QrStudioBackdrop?
    private var activeReveals = 0
    private var isVisible = true

    var isRevealing: Bool { self.activeReveals > 0 }
    var wantsFullFrameRate: Bool { self.stack.layers.last?.item.wantsFullFrameRate ?? false }

    func update(backdrop: QrStudioBackdrop, size: CGSize, revealCenter: CGPoint, animated: Bool) {
        let frame = CGRect(origin: .zero, size: size)
        qrStudioNoActions {
            for entry in self.stack.layers { entry.item.layer.frame = frame }
        }
        for entry in self.stack.layers { entry.item.update(size: size, revealCenter: revealCenter) }

        guard let makeContent = self.makeContent else { return }
        if let currentBackdrop = self.currentBackdrop {
            if currentBackdrop.signature == backdrop.signature { return }
            if currentBackdrop.key == backdrop.key, let top = self.stack.layers.last {
                self.currentBackdrop = backdrop
                self.updateContent?(top.item, backdrop)
                return
            }
        }
        let isFirst = self.currentBackdrop == nil
        self.currentBackdrop = backdrop

        let content = makeContent(backdrop)
        qrStudioNoActions {
            content.layer.frame = frame
            self.layer.addSublayer(content.layer)
        }
        content.update(size: size, revealCenter: revealCenter)
        content.setVisible(self.isVisible)
        let id = self.stack.push(content)

        if isFirst || !animated || size.width <= 0.0 || size.height <= 0.0 {
            self.revealCompleted(id: id)
            return
        }
        let reveal = QrStudioAppearanceReveal(center: revealCenter, size: size, startTime: CACurrentMediaTime())
        content.beginReveal(at: QrStudioClock.now)
        self.runReveal(on: content.layer, id: id, reveal: reveal)
    }

    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {
        for entry in self.stack.layers { entry.item.tick(time: time, pan: pan, drift: drift, tilt: tilt) }
    }

    func forEachContent(_ f: (QrStudioBackgroundContent) -> Void) {
        for entry in self.stack.layers { f(entry.item) }
    }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
        for entry in self.stack.layers { entry.item.setVisible(isVisible) }
    }

    private func revealCompleted(id: Int) {
        for content in self.stack.revealCompleted(id: id) {
            content.setVisible(false)
            content.layer.removeFromSuperlayer()
        }
    }

    private func runReveal(on viewLayer: CALayer, id: Int, reveal: QrStudioAppearanceReveal) {
        let ring = CAGradientLayer()
        self.activeReveals += 1
        qrStudioNoActions {
            CATransaction.setCompletionBlock { [weak self, weak viewLayer, weak ring] in
                viewLayer?.mask = nil
                ring?.removeFromSuperlayer()
                guard let self else { return }
                self.activeReveals -= 1
                self.revealCompleted(id: id)
            }
            viewLayer.mask = reveal.install(ring: ring, above: viewLayer, in: self.layer)
        }
    }
}
