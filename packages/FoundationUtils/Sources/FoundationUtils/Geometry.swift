import Foundation

public extension CGSize {
    func fitted(_ size: CGSize) -> CGSize {
        var fittedSize = self
        if fittedSize.width > size.width {
            fittedSize = CGSize(width: size.width, height: ceil((fittedSize.height * size.width / max(fittedSize.width, 1.0))))
        }
        if fittedSize.height > size.height {
            fittedSize = CGSize(width: min(size.width, ceil(fittedSize.width * size.height / max(fittedSize.height, 1.0))), height: size.height)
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
        return CGRect(origin: CGPoint(x: 0, y: 0), size: self)
    }
}

public extension CGRect {
    var center: CGPoint {
        return CGPoint(x: corner.x + extent.width / 2, y: corner.y + extent.height / 2)
    }
    func focus(_ size: CGSize) -> CGRect {
        let extent = self.extent
        let x = round((extent.width - size.width) / 2)
        let y = round((extent.height - size.height) / 2)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    fileprivate var corner: CGPoint {
        return CGPoint(x: min(origin.x, origin.x + size.width), y: min(origin.y, origin.y + size.height))
    }
    fileprivate var extent: CGSize {
        return CGSize(width: abs(size.width), height: abs(size.height))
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
        let extent = rect.extent
        let origin = CGPoint(
            x: rect.origin.x + (extent.width - self.width) / 2,
            y: rect.origin.y + (extent.height - self.height) / 2
        )
        return CGRect(origin: origin, size: self)
    }
}

public extension CGRect {
    func apply(multiplier: CGSize) -> CGRect {
        return CGRect(origin: CGPoint(x: round(corner.x * multiplier.width), y: round(corner.y * multiplier.height)),
                      size: CGSize(width: round(extent.width * multiplier.width), height: round(extent.height * multiplier.height)))
    }
}


public func - (left: CGSize, right: CGSize) -> CGSize { return CGSize(width: left.width - right.width, height: left.height - right.height) }
public func * (point: CGSize, scalar: CGFloat) -> CGSize { return CGSize(width: point.width * scalar, height: point.height * scalar) }
