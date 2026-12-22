import Foundation

public extension CGSize {
    func fitted(_ size: CGSize) -> CGSize {
        var fittedSize = self
        if fittedSize.width > size.width {
            fittedSize = CGSize(width: size.width, height: ceil((fittedSize.height * size.width / max(fittedSize.width, 1.0))))
        }
        if fittedSize.height > size.height {
            fittedSize = CGSize(width: ceil((fittedSize.width * size.height / max(fittedSize.height, 1.0))), height: size.height)
        }
        return fittedSize
    }

    func aspectFilled(_ size: CGSize) -> CGSize {
        let scale = max(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: ceil(self.width * scale), height: ceil(self.height * scale))
    }

    func aspectFitted(_ size: CGSize) -> CGSize {
        let scale = min(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: floor(self.width * scale), height: floor(self.height * scale))
    }

    var bounds: CGRect {
        return CGRect(origin: .zero, size: self)
    }
}

public extension CGRect {
    var center: CGPoint {
        return CGPoint(x: self.midX, y: self.midY)
    }
    func focus(_ size: CGSize) -> CGRect {
        let x = round((width - size.width) / 2)
        let y = round((height - size.height) / 2)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

}

public extension CGPoint {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> CGPoint {
        return CGPoint(x: self.x + dx, y: self.y + dy)
    }
}

public extension CGSize {
    func centered(around position: CGPoint) -> CGRect {
        return CGRect(origin: CGPoint(x: position.x - self.width / 2.0, y: position.y - self.height / 2.0), size: self)
    }

    func centered(in rect: CGRect) -> CGRect {
        let origin = CGPoint(
            x: rect.origin.x + (rect.width - self.width) / 2,
            y: rect.origin.y + (rect.height - self.height) / 2
        )
        return CGRect(origin: origin, size: self)
    }
}

public extension CGRect {
    func apply(multiplier: CGSize) -> CGRect {
        return CGRect(x: round(minX * multiplier.width), y: round(minY * multiplier.height),
                      width: round(width * multiplier.width), height: round(height * multiplier.height))
    }
}

public extension NSEdgeInsets {
    init(left:CGFloat = 0, right:CGFloat = 0, top:CGFloat = 0, bottom:CGFloat = 0) {
        self.init(top: top, left: left, bottom: bottom, right: right)
    }
}

public func - (left: CGSize, right: CGSize) -> CGSize { return CGSize(width: left.width - right.width, height: left.height - right.height) }
public func * (point: CGSize, scalar: CGFloat) -> CGSize { return CGSize(width: point.width * scalar, height: point.height * scalar) }
