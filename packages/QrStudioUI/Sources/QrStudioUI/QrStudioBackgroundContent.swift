import Foundation
import Cocoa

protocol QrStudioBackgroundContent: AnyObject {
    var layer: CALayer { get }
    var wantsFullFrameRate: Bool { get }

    func update(size: CGSize, revealCenter: CGPoint)
    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>)
    func beginReveal(at time: Double)
    func setVisible(_ isVisible: Bool)
}

func qrStudioMakeRootLayer(masksToBounds: Bool) -> CALayer {
    let root = CALayer()
    root.masksToBounds = masksToBounds
    root.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
    return root
}

func qrStudioEnsureTopDown(_ layer: CALayer) {
    if !layer.contentsAreFlipped() {
        layer.isGeometryFlipped = !layer.isGeometryFlipped
    }
}
