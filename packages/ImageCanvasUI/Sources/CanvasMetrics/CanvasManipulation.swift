import Foundation

public struct CanvasPlacement {
    public var origin: CGPoint
    public var viewScale: CGFloat
    public var position: CGPoint
    public var rotation: CGFloat
    public var scale: CGFloat

    public init(origin: CGPoint, viewScale: CGFloat, position: CGPoint, rotation: CGFloat, scale: CGFloat) {
        self.origin = origin
        self.viewScale = viewScale
        self.position = position
        self.rotation = rotation
        self.scale = scale
    }

    public func apply(_ point: CGPoint) -> CGPoint {
        let turned = CanvasManipulation.rotated(CGPoint(x: point.x * scale, y: point.y * scale), by: rotation)
        return canvas(CGPoint(x: position.x + turned.x, y: position.y + turned.y))
    }

    public func canvas(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * viewScale, y: origin.y + point.y * viewScale)
    }

    public func edgeHandles(_ size: CGSize, inset: CGFloat) -> [CGPoint] {
        let reach = size.width / 2 + inset / max(0.001, viewScale * scale)
        return [apply(CGPoint(x: -reach, y: 0)), apply(CGPoint(x: reach, y: 0))]
    }

    public func resizeHandles(_ size: CGSize) -> [(dx: Int, dy: Int, point: CGPoint)] {
        [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)].map { dx, dy in
            (dx, dy, apply(CGPoint(x: CGFloat(dx) * size.width / 2, y: CGFloat(dy) * size.height / 2)))
        }
    }

    public func tailHandle(_ size: CGSize, tail: CGPoint, mirrored: Bool) -> CGPoint {
        apply(CGPoint(x: (mirrored ? 0.5 - tail.x : tail.x - 0.5) * size.width, y: size.height / 2 + tail.y))
    }

    public func outline(_ size: CGSize, inset: CGFloat) -> CGSize {
        CGSize(width: size.width * viewScale * scale + inset * 2, height: size.height * viewScale * scale + inset * 2)
    }
}

public enum CanvasManipulation {
    static func rotated(_ point: CGPoint, by angle: CGFloat) -> CGPoint {
        let sine = sin(Double(angle)), cosine = cos(Double(angle)), x = Double(point.x), y = Double(point.y)
        return CGPoint(x: x * cosine - y * sine, y: x * sine + y * cosine)
    }

    public static func minimumSide(_ image: CGSize) -> CGFloat { min(image.width, image.height) * 0.05 }

    public static func moved(_ position: CGPoint, by offset: CGPoint, in viewport: CanvasViewport) -> (position: CGPoint, snapsX: Bool, snapsY: Bool) {
        let middle = CGPoint(x: viewport.imageSize.width / 2, y: viewport.imageSize.height / 2)
        let range = 0.02 * viewport.size.width / viewport.scale
        let x = position.x + offset.x, y = position.y + offset.y
        let snapsX = abs(x - middle.x) < range, snapsY = abs(y - middle.y) < range
        return (CGPoint(x: snapsX ? middle.x : x, y: snapsY ? middle.y : y), snapsX, snapsY)
    }

    public static func turned(scale: CGFloat, rotation: CGFloat, around center: CGPoint, from start: CGPoint, to point: CGPoint) -> (scale: CGFloat, rotation: CGFloat, snaps: Bool) {
        let from = (x: Double(start.x - center.x), y: Double(start.y - center.y)), to = (x: Double(point.x - center.x), y: Double(point.y - center.y))
        let scale = max(0.05, Double(scale) * hypot(to.x, to.y) / max(1, hypot(from.x, from.y)))
        let angle = Double(rotation) + atan2(to.y, to.x) - atan2(from.y, from.x)
        let step = Double.pi / 4, nearest = (angle / step).rounded() * step
        let snaps = abs(angle - nearest) < 0.06
        return (CGFloat(scale), CGFloat(snaps ? nearest : angle), snaps)
    }

    public static func resized(_ size: CGSize, dx: Int, dy: Int, by delta: CGPoint, scale: CGFloat, rotation: CGFloat, minimum: CGFloat, keepsAspect: Bool) -> (size: CGSize, shift: CGPoint) {
        let local = rotated(delta, by: -rotation), dx = CGFloat(dx), dy = CGFloat(dy)
        var width = dx == 0 ? size.width : max(minimum, size.width + dx * local.x / scale)
        var height = dy == 0 ? size.height : max(minimum, size.height + dy * local.y / scale)
        if keepsAspect {
            let side = dy == 0 ? width : dx == 0 ? height : max(width, height)
            (width, height) = (side, side)
        }
        let shift = CGPoint(x: dx * (width - size.width) / 2 * scale, y: dy * (height - size.height) / 2 * scale)
        return (CGSize(width: width, height: height), rotated(shift, by: rotation))
    }

    public static func magnified(_ size: CGSize, by factor: CGFloat, minimum: CGFloat) -> CGSize {
        CGSize(width: max(minimum, size.width * factor), height: max(minimum, size.height * factor))
    }

    public static func tail(at local: CGPoint, of size: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(1, (local.x + size.width / 2) / max(1, size.width))), y: max(0, min(size.height, local.y - size.height / 2)))
    }
}
