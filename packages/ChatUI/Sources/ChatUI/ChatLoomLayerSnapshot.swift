import Cocoa
import LoomUI

enum ChatLoomLayerSnapshot {
    static func image(of layer: CALayer) -> CGImage? {
        let size = layer.bounds.size
        guard size.width >= 1, size.height >= 1 else { return nil }
        let scale = max(1, layer.contentsScale)
        guard let context = bitmap(size, scale: scale) else { return nil }
        context.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped || layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw(layer, in: context, scale: scale)
        CATransaction.commit()
        return context.makeImage()
    }

    static func frame(of layer: CALayer, relativeTo root: CALayer, presented: Bool = true) -> CGRect {
        if presented, let displayed = layer.presentation(), let displayedRoot = root.presentation() {
            return displayed.convert(displayed.bounds, to: displayedRoot)
        }
        return layer.convert(layer.bounds, to: root)
    }

    static func opacity(of layer: CALayer, relativeTo root: CALayer, presented: Bool = true) -> CGFloat {
        var result: CGFloat = 1
        var ancestor: CALayer? = layer
        while let current = ancestor, current !== root {
            if current.isHidden { return 0 }
            result *= CGFloat((presented ? current.presentation()?.opacity : nil) ?? current.opacity)
            ancestor = current.superlayer
        }
        return result
    }

    static func image(of layers: [CALayer], in rect: CGRect, relativeTo root: CALayer, scale: CGFloat, presented: Bool = true) -> CGImage? {
        guard rect.width >= 1, rect.height >= 1, let context = bitmap(rect.size, scale: scale) else { return nil }
        context.scaleBy(x: scale, y: scale)
        var hasContent = false
        for layer in orderedSiblingLayers(layers) {
            let frame = frame(of: layer, relativeTo: root, presented: presented)
            let opacity = opacity(of: layer, relativeTo: root, presented: presented)
            guard opacity > 0, frame.intersects(rect), let image = image(of: layer) else { continue }
            let drawRect = CGRect(x: frame.minX - rect.minX, y: rect.maxY - frame.maxY, width: frame.width, height: frame.height)
            context.setAlpha(opacity)
            context.draw(image, in: drawRect)
            hasContent = true
        }
        return hasContent ? context.makeImage() : nil
    }

    static func containsMask(_ layer: CALayer) -> Bool {
        if layer.mask != nil { return true }
        return layer.sublayers?.contains(where: containsMask) ?? false
    }

    private static func bitmap(_ size: CGSize, scale: CGFloat) -> CGContext? {
        CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func draw(_ layer: CALayer, in context: CGContext, scale: CGFloat) {
        guard containsMask(layer) else {
            renderAlone(layer, in: context)
            return
        }
        context.saveGState()
        if layer.masksToBounds {
            if layer.cornerRadius > 0 {
                context.addPath(CGPath(roundedRect: layer.bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil))
                context.clip()
            } else {
                context.clip(to: layer.bounds)
            }
        }
        if let mask = layer.mask, let image = maskImage(mask, owner: layer, scale: scale) {
            context.clip(to: layer.bounds, mask: image)
        }
        let shown = (layer.sublayers ?? []).filter { !$0.isHidden }
        shown.forEach { $0.isHidden = true }
        renderAlone(layer, in: context)
        shown.forEach { $0.isHidden = false }
        flipSublayers(of: layer, in: context)
        for sublayer in ordered(shown) {
            place(sublayer, in: context, scale: scale)
        }
        context.restoreGState()
    }

    private static func renderAlone(_ layer: CALayer, in context: CGContext) {
        let opacity = layer.opacity
        if opacity != 1 { layer.opacity = 1 }
        LoomView.renderLayerWithoutMask(layer, in: context)
        if opacity != 1 { layer.opacity = opacity }
    }

    private static func flipSublayers(of layer: CALayer, in context: CGContext) {
        guard layer.isGeometryFlipped else { return }
        context.translateBy(x: 0, y: layer.bounds.minY + layer.bounds.maxY)
        context.scaleBy(x: 1, y: -1)
    }

    private static func orderedSiblingLayers(_ layers: [CALayer]) -> [CALayer] {
        let included = Set(layers.map(ObjectIdentifier.init))
        var visited = Set<ObjectIdentifier>()
        var result: [CALayer] = []
        for layer in layers {
            guard let parent = layer.superlayer, visited.insert(ObjectIdentifier(parent)).inserted else { continue }
            let siblings = (parent.sublayers ?? []).filter { included.contains(ObjectIdentifier($0)) }
            result.append(contentsOf: ordered(siblings))
        }
        return result
    }

    private static func ordered(_ layers: [CALayer]) -> [CALayer] {
        guard layers.contains(where: { $0.zPosition != 0 }) else { return layers }
        return layers.enumerated().sorted { a, b in
            a.element.zPosition == b.element.zPosition ? a.offset < b.offset : a.element.zPosition < b.element.zPosition
        }.map(\.element)
    }

    private static func place(_ layer: CALayer, in context: CGContext, scale: CGFloat) {
        guard !layer.isHidden, layer.opacity > 0 else { return }
        context.saveGState()
        context.translateBy(x: layer.position.x, y: layer.position.y)
        if CATransform3DIsAffine(layer.transform) {
            context.concatenate(CATransform3DGetAffineTransform(layer.transform))
        }
        context.translateBy(x: -layer.bounds.width * layer.anchorPoint.x - layer.bounds.minX, y: -layer.bounds.height * layer.anchorPoint.y - layer.bounds.minY)
        let translucent = layer.opacity < 1
        if translucent {
            context.setAlpha(CGFloat(layer.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        draw(layer, in: context, scale: scale)
        if translucent {
            context.endTransparencyLayer()
        }
        context.restoreGState()
    }

    private static func maskImage(_ mask: CALayer, owner: CALayer, scale: CGFloat) -> CGImage? {
        let bounds = owner.bounds
        guard bounds.width >= 1, bounds.height >= 1 else { return nil }
        guard let context = bitmap(bounds.size, scale: scale) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        flipSublayers(of: owner, in: context)
        place(mask, in: context, scale: scale)
        return alphaImage(context)
    }

    private static func alphaImage(_ context: CGContext) -> CGImage? {
        guard let data = context.data else { return nil }
        let width = context.width, height = context.height, stride = context.bytesPerRow
        let source = data.bindMemory(to: UInt8.self, capacity: stride * height)
        var alpha = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            let row = source + y * stride
            for x in 0 ..< width {
                alpha[y * width + x] = row[x * 4 + 3]
            }
        }
        guard let provider = CGDataProvider(data: Data(alpha) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
