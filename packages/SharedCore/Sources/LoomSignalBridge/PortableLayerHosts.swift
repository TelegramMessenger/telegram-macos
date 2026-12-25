#if !os(macOS)
import Foundation
import LoomCore
import LoomUI
import PlatformServices

extension PortableHosts {
    func mountFilling(_ layer: LoomHostLayer, in slot: LoomHostLayer) -> SimpleLayer {
        let container = SimpleLayer()
        guard let layer = layer as? SimpleLayer, let slot = slot as? SimpleLayer else { return container }
        container.frame = slot.bounds
        slot.addSublayer(container)
        container.addSublayer(layer)
        let end = container.bounds, size = layer.bounds.size
        layer.position = CGPoint(x: end.minX + end.width * layer.anchorPoint.x, y: end.minY + end.height * layer.anchorPoint.y)
        if size.width > 0, size.height > 0 { layer.setAffineTransform(LoomTransform(a: end.width / size.width, b: 0, c: 0, d: end.height / size.height, tx: 0, ty: 0)) }
        return container
    }

    func frameOnScreen(_ layer: LoomHostLayer, in host: LoomHost) -> CGRect? {
        guard let window = host.hostView?.window, var top = layer as? SimpleLayer else { return nil }
        var frame = top.shownFrame
        while let parent = top.superlayer {
            let shown = parent.shownFrame, scale = parent.shownScale
            frame = CGRect(x: shown.minX + (frame.minX - parent.bounds.minX) * scale.width, y: shown.minY + (frame.minY - parent.bounds.minY) * scale.height,
                           width: frame.width * scale.width, height: frame.height * scale.height)
            top = parent
        }
        guard let view = top.hostView, view.window === window else { return nil }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    func picture(_ image: LoomImage) -> PlatformImage {
        guard image.size.width > 0, let pixels = image.cgImage(scale: SimpleLayer.screenScale) else { return .empty }
        let picture = PlatformImage(pixels)
        return PlatformImage(width: picture.width, height: picture.height, scale: CGFloat(picture.width) / image.size.width, storage: picture.storage)
    }

    func openMenuFrames(in window: PlatformWindow) -> [CGRect] {
        let hosts = window.contentHost?.subhosts ?? []
        return (hosts + hosts.flatMap(\.subhosts)).filter { $0.subhosts.first is LoomMenuPanel }.map { window.convertToScreen($0.rect($0.bounds, toHost: nil)) }
    }
}
#endif
