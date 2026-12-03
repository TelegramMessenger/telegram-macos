import Cocoa
import HostedRows
import TGUIKit

class PeerInfoRowContainerView : Control, MorphCornerProviding {

    override func isAccessibilityElement() -> Bool {
        var current = superview
        while let view = current {
            if let row = view as? HostedRowView {
                return row.isAccessibilityElement() ? false : super.isAccessibilityElement()
            }
            current = view.superview
        }
        return super.isAccessibilityElement()
    }


    var cornerRadius: CGFloat = 20
    var customCornerRadius: CGFloat?
    var morphCornerRadius: CGFloat { return customCornerRadius ?? cornerRadius }
    var morphCorners: CACornerMask {
        guard let corners = self.corners else {
            return [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        var mask: CACornerMask = []
        if corners.contains(.topLeft) { mask.insert(.layerMinXMinYCorner) }
        if corners.contains(.topRight) { mask.insert(.layerMaxXMinYCorner) }
        if corners.contains(.bottomLeft) { mask.insert(.layerMinXMaxYCorner) }
        if corners.contains(.bottomRight) { mask.insert(.layerMaxXMaxYCorner) }
        return mask
    }

    private let maskLayer = CAShapeLayer()
    private var newPath: CGPath?

    private static let updatesLayer: Bool = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))

    override var wantsUpdateLayer: Bool {
        if PeerInfoRowContainerView.updatesLayer, displayDelegate == nil, border == nil {
            return true
        }
        return super.wantsUpdateLayer
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.mask = maskLayer
        self.maskLayer.disableActions()
    }
    
    private var corners: PeerInfoRowCorners? = nil
    func setCorners(_ corners: PeerInfoRowCorners, animated: Bool = false, frame: NSRect? = nil) {
        if animated && self.corners != nil {
            let newPath = self.createMask(for: corners, frame: frame ?? self.frame)
            
            var oldPath: CGPath = self.maskLayer.path ?? CGMutablePath()
            
            if let presentation = self.maskLayer.presentation(), let _ = self.maskLayer.animation(forKey:"path") {
                oldPath = presentation.path ?? oldPath
                if newPath == self.newPath {
                    self.corners = corners
                    return
                }
            }
            self.newPath = newPath
            
            self.maskLayer.animate(from: oldPath, to: newPath, keyPath: "path", timingFunction: .easeOut, duration: 0.18, removeOnCompletion: false, additive: false, completion: { [weak self] _ in
                guard let self, self.newPath == newPath else {
                    return
                }
                self.maskLayer.removeAllAnimations()
                self.maskLayer.path = newPath
            })
            
        } else {
            self.newPath = nil
            self.maskLayer.removeAllAnimations()
            self.maskLayer.path = createMask(for: corners, frame: frame ?? self.bounds)
        }
        self.corners = corners
    }
    private func createMask(for corners: PeerInfoRowCorners, frame: NSRect) -> CGPath {

        if corners.contains(.topLeft) && corners.contains(.topRight) && corners.contains(.bottomLeft) && corners.contains(.bottomRight) {
            let radius = min(frame.height / 2, morphCornerRadius)
            return CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        let path = CGMutablePath()

        let minx:CGFloat = 0, midx = frame.width/2.0, maxx = frame.width
        let miny:CGFloat = 0, midy = frame.height/2.0, maxy = frame.height

        path.move(to: NSMakePoint(minx, midy))

        var topLeftRadius: CGFloat = 0
        var bottomLeftRadius: CGFloat = 0
        var topRightRadius: CGFloat = 0
        var bottomRightRadius: CGFloat = 0


        if corners.contains(.topLeft)  {
            bottomLeftRadius = morphCornerRadius
        }
        if corners.contains(.topRight) {
            bottomRightRadius = morphCornerRadius
        }
        if corners.contains(.bottomLeft) {
            topLeftRadius = morphCornerRadius
        }
        if corners.contains(.bottomRight) {
            topRightRadius = morphCornerRadius
        }

        path.addArc(tangent1End: NSMakePoint(minx, miny), tangent2End: NSMakePoint(midx, miny), radius: bottomLeftRadius)
        path.addArc(tangent1End: NSMakePoint(maxx, miny), tangent2End: NSMakePoint(maxx, midy), radius: bottomRightRadius)
        path.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: topRightRadius)
        path.addArc(tangent1End: NSMakePoint(minx, maxy), tangent2End: NSMakePoint(minx, midy), radius: topLeftRadius)


        return path
    }
    
    override func scrollWheel(with event: NSEvent) {
        superview?.scrollWheel(with: event)
    }
    
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
