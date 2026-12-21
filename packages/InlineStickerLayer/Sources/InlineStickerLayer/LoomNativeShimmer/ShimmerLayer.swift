import Cocoa
import ImageDecodeXPC
import LoomCore
import LoomUI
import LoomAppKit; import Colors

func resolvedShimmerColor(_ color: NSColor) -> NSColor {
    if color.type == .componentBased {
        return color
    }
    return NSColor(cgColor: color.cgColor) ?? color
}

private final class StickerSilhouetteSource: LoomImageSource {
    private var data: Data?
    private var imageSize = CGSize()

    func name(data: Data?, imageSize: CGSize) -> String {
        self.data = data
        self.imageSize = imageSize
        guard let data else { return "" }
        return "silhouette:\(data.hashValue):\(data.count):\(Int(imageSize.width))x\(Int(imageSize.height))"
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("silhouette:")
    }

    func loadImage(_ _: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let data, size.width > 0, size.height > 0 else { return nil }
        let side = min(imageSize.width, imageSize.height) > 0 ? max(imageSize.width, imageSize.height) : 512
        let task = ImageDecodeClient.shared.stickerThumbnail(data, size: size, scale: scale, side: side) { update($0, false) }
        return LoomImageRequest(cancel: task.cancel)
    }
}

private func shimmerHost(_ id: String, images: LoomImageSource) -> LoomLayerHost? {
    guard let url = Bundle.module.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"),
          let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else { return nil }
    return LoomLayerHost(document: document, theme: InlineStickerLayerHooks.shared.loomTheme(), images: images, trust: .app, startsSources: false, rendersInitially: false)
}

private func shimmerColor(_ color: NSColor) -> String {
    loomHexColor(resolvedShimmerColor(color))
}

public protocol StickerPlaceholder: AnyObject {
    var host: LoomLayerHost? { get }
}

public extension StickerPlaceholder {
    var layer: CALayer? { host?.layer }

    func place(in parent: CALayer, at origin: CGPoint) {
        guard let layer = host?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.superlayer !== parent { parent.addSublayer(layer) }
        layer.position = origin
        CATransaction.commit()
    }

    func fadeOut() {
        guard let host else { return }
        host.onEmit = { [self] name, _ in
            guard name == "gone" else { return }
            self.remove()
            self.host?.onEmit = nil
        }
        guard host.handle("leave") else {
            host.onEmit = nil
            return remove()
        }
        host.updateNow()
    }

    func remove() {
        host?.layer.removeFromSuperlayer()
    }
}

public final class StickerShimmer: StickerPlaceholder {
    private let images = StickerSilhouetteSource()
    public private(set) lazy var host: LoomLayerHost? = shimmerHost("inline.sticker.shimmer", images: images)
    private var area: (CGRect, CGSize)?
    private var spec: [String: Value] = [:]

    public init() {}

    public func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
        guard area?.0 != rect || area?.1 != containerSize else { return }
        area = (rect, containerSize)
        spec["area"] = .list([.double(Double(containerSize.width)), .double(Double(containerSize.height))])
        spec["at"] = .list([.double(Double(rect.minX)), .double(Double(rect.minY))])
        publish()
    }

    public func update(backgroundColor: NSColor?, foregroundColor: NSColor = NSColor(rgb: 0x748391, alpha: 0.2), shimmeringColor: NSColor = NSColor(rgb: 0x748391, alpha: 0.35), data: Data?, size: CGSize, imageSize: NSSize, cornerRadius: CGFloat? = nil, gift: Bool = false) {
        spec["gift"] = .bool(gift)
        spec["width"] = .double(Double(size.width))
        spec["height"] = .double(Double(size.height))
        spec["foreground"] = .string(shimmerColor(foregroundColor))
        spec["shine"] = .string(shimmerColor(shimmeringColor))
        spec["background"] = .string(backgroundColor.map(shimmerColor) ?? "")
        spec["silhouette"] = .string(images.name(data: data, imageSize: imageSize))
        spec["radius"] = cornerRadius.map { .double(Double($0)) } ?? .null
        if spec["area"] == nil {
            spec["area"] = .null
            spec["at"] = .null
        }
        host?.size = size
        publish()
    }

    private func publish() {
        guard let host, spec["width"] != nil else { return }
        host.theme = InlineStickerLayerHooks.shared.loomTheme()
        host.set("shimmer", .record(LoomRecord(spec)))
        host.updateNow()
    }
}

final class StickerSilhouetteShimmer: StickerPlaceholder {
    static let maxWidth: CGFloat = 48

    private let images = StickerSilhouetteSource()
    private(set) lazy var host: LoomLayerHost? = shimmerHost("inline.sticker.silhouette", images: images)

    init() {}

    func update(foregroundColor: NSColor, shimmeringColor: NSColor, data: Data?, size: CGSize, imageSize: NSSize, blankCornerRadius: CGFloat? = nil) {
        guard let host else { return }
        let foreground = resolvedShimmerColor(foregroundColor)
        let shine = resolvedShimmerColor(shimmeringColor)
        host.theme = InlineStickerLayerHooks.shared.loomTheme()
        host.size = size
        host.set("silhouette", .record(LoomRecord([
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "foreground": .string(loomHexColor(foreground.withAlphaComponent(1))),
            "baseAlpha": .double(Double(foreground.alphaComponent)),
            "shineAlpha": .double(Double(shine.alphaComponent)),
            "image": .string(images.name(data: data, imageSize: imageSize)),
            "radius": blankCornerRadius.map { .double(Double($0)) } ?? .null,
        ])))
        host.updateNow()
    }
}
