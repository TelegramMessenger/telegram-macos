import Cocoa
import LoomAppKit

private enum Corner {
    case TopLeft(Int), TopRight(Int), BottomLeft(Int), BottomRight(Int)

    var radius: Int {
        switch self {
        case let .TopLeft(radius), let .TopRight(radius), let .BottomLeft(radius), let .BottomRight(radius):
            return radius
        }
    }
}

private struct CornerMaskKey: Hashable {
    let kind: Int
    let radius: Int
    let scale: CGFloat
}

private let cornerMaskLock = NSLock()
private var cornerMasks: [CornerMaskKey: CGImage] = [:]

private func cachedCornerMask(_ key: CornerMaskKey, _ make: () -> CGImage) -> CGImage {
    cornerMaskLock.lock()
    if let mask = cornerMasks[key] {
        cornerMaskLock.unlock()
        return mask
    }
    cornerMaskLock.unlock()
    let mask = make()
    cornerMaskLock.lock()
    if cornerMasks.count >= 64 {
        cornerMasks.removeAll()
    }
    let stored = cornerMasks[key] ?? mask
    cornerMasks[key] = stored
    cornerMaskLock.unlock()
    return stored
}

private func cornerContext(_ corner: Corner, scale:CGFloat) -> CGImage {
    let kind: Int
    switch corner {
    case .TopLeft: kind = 0
    case .TopRight: kind = 1
    case .BottomLeft: kind = 2
    case .BottomRight: kind = 3
    }
    return cachedCornerMask(CornerMaskKey(kind: kind, radius: corner.radius, scale: scale)) {
        makeCornerContext(corner, scale: scale)
    }
}

private func makeCornerContext(_ corner: Corner, scale:CGFloat) -> CGImage {
    
    let context = CGContext.bitmap(size: CGSize(width: CGFloat(corner.radius), height: CGFloat(corner.radius)), scale: scale, clear: true)
    
    context.withContext { c in
        c.setBlendMode(.copy)
        c.setFillColor(NSColor.black.cgColor)
        let rect: CGRect
        switch corner {
        case let .TopLeft(radius):
            rect = CGRect(origin: CGPoint(x: 0.0, y: -CGFloat(radius)), size: CGSize(width: CGFloat(radius << 1), height: CGFloat(radius << 1)))
        case let .TopRight(radius):
            rect = CGRect(origin: CGPoint(x: -CGFloat(radius), y: -CGFloat(radius)), size: CGSize(width: CGFloat(radius << 1), height: CGFloat(radius << 1)))
        case let .BottomLeft(radius):
            rect = CGRect(origin: CGPoint(), size: CGSize(width: CGFloat(radius << 1), height: CGFloat(radius << 1)))
        case let .BottomRight(radius):
            rect = CGRect(origin: CGPoint(x: -CGFloat(radius), y: 0.0), size: CGSize(width: CGFloat(radius << 1), height: CGFloat(radius << 1)))
        }
        c.fillEllipse(in: rect)
    }
    return context.makeImage()!
}

public func addCorners(_ context: CGContext, arguments: TransformImageArguments, scale:CGFloat) {
    func applyMask(_ image: CGImage, at point: CGPoint) {
        let width = CGFloat(image.width) / context.scale
        let height = CGFloat(image.height) / context.scale
        let rect = CGRect(x: point.x, y: context.size.height - point.y - height, width: width, height: height)
        context.saveGState()
        context.clip(to: rect)
        context.setBlendMode(.destinationIn)
        context.draw(image, in: rect)
        context.restoreGState()
    }

    let corners = arguments.corners
    let drawingRect = arguments.drawingRect
    
    if corners.topLeft > CGFloat.ulpOfOne {
        applyMask(cornerContext(.TopLeft(Int(corners.topLeft)), scale: scale), at: drawingRect.origin)
    }
    if corners.topRight > CGFloat.ulpOfOne {
        applyMask(cornerContext(.TopRight(Int(corners.topRight)), scale: scale), at: CGPoint(x: drawingRect.maxX - corners.topRight, y: drawingRect.minY))
    }
    if corners.bottomLeft > CGFloat.ulpOfOne {
        applyMask(cornerContext(.BottomLeft(Int(corners.bottomLeft)), scale: scale), at: CGPoint(x: drawingRect.minX, y: drawingRect.maxY - corners.bottomLeft))
    }
    if corners.bottomRight > CGFloat.ulpOfOne {
        applyMask(cornerContext(.BottomRight(Int(corners.bottomRight)), scale: scale), at: CGPoint(x: drawingRect.maxX - corners.bottomRight, y: drawingRect.maxY - corners.bottomRight))
    }
}
