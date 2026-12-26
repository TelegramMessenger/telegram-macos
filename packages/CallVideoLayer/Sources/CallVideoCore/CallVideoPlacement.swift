import Foundation

public struct CallVideoPlacement {
    public let frame: CGRect
    public let rotation: CGFloat
    public let scaleX: CGFloat

    public init(area: CGRect, turns: Int, isMirrored: Bool) {
        let turned = CGSize(width: area.size.height, height: area.size.width)
        frame = turns % 2 == 0 ? area : CallWindowGeometry.centred(turned, in: area) { $0 }
        rotation = .pi / 2 * CGFloat(turns)
        scaleX = isMirrored ? -1 : 1
    }
}

public enum CallVideoBackdropLayout {
    public static func area(in bounds: CGSize, display: CGSize, fills: Bool) -> CGRect? {
        guard display.width > 0, display.height > 0, bounds.width > 0, bounds.height > 0, !fills else { return nil }
        let fit = min(bounds.width / max(1, display.width), bounds.height / max(1, display.height))
        let fitted = CGSize(width: (display.width * fit).rounded(.down), height: (display.height * fit).rounded(.down))
        guard !CallVideoRenderLayout.covers(bounds, fitted: fitted) else { return nil }
        let fill = max(bounds.width / display.width, bounds.height / display.height)
        let size = CGSize(width: display.width * fill, height: display.height * fill)
        return CallWindowGeometry.centred(size, in: CGRect(origin: CGPoint(), size: bounds)) { $0 }
    }
}
