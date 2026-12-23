import AppKit
import PlatformMacSystem
import PlatformServices

final class MacGlassLens: PlatformGlassLens {
    private static let mapName = "platformGlassLensMap"
    private let plane = CALayer()
    private let capture = CALayer()
    private let backdrop: CALayer
    private let displacement: NSObject
    private var amount: CGFloat?
    private var scale: CGFloat?
    var layer: AnyObject { plane }

    init?(map: CALayer, mask: CALayer, blur: CGFloat) {
        guard let displacement = MacSystem.layerFilter("displacementMap"), let backdrop = MacSystem.backdropLayer() else { return nil }
        (self.displacement, self.backdrop) = (displacement, backdrop)
        if let filter = MacSystem.layerFilter("gaussianBlur") {
            filter.setValue(blur, forKey: "inputRadius")
            backdrop.filters = [filter]
        }
        for layer in [plane, capture, backdrop] {
            layer.actions = Dictionary(uniqueKeysWithValues: ["bounds", "position", "sublayers", "filters", "mask", "onOrderIn", "onOrderOut"].map { ($0, NSNull()) })
        }
        capture.addSublayer(backdrop)
        map.name = Self.mapName
        map.zPosition = -1
        map.magnificationFilter = .linear
        capture.addSublayer(map)
        displacement.setValue(Self.mapName, forKey: "inputSourceSublayerName")
        displacement.setValue(NSValue(point: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        plane.mask = mask
        plane.addSublayer(capture)
    }

    func update(frame: CGRect, amount: CGFloat, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if self.amount != amount {
            self.amount = amount
            displacement.setValue(-amount, forKey: "inputAmount")
            capture.filters = [displacement]
        }
        plane.frame = frame
        capture.frame = plane.bounds
        backdrop.frame = capture.bounds
        guard self.scale != scale else { return }
        self.scale = scale
        backdrop.setValue(scale, forKey: "scale")
        backdrop.rasterizationScale = scale
    }
}
