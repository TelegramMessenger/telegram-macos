import Foundation
import ImageDecodeXPC
import PlatformServices
import LoomApp
import LoomUI
import Colors
import InputDataUI
import LoomCore
import TelegramTheme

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

    func loadImage(_ _: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let data, size.width > 0, size.height > 0 else { return nil }
        let side = min(imageSize.width, imageSize.height) > 0 ? max(imageSize.width, imageSize.height) : 512
        let task = ImageDecodeClient.shared.stickerThumbnail(data, size: size, scale: scale, side: side) { update($0, false) }
        return LoomImageRequest(cancel: task.cancel)
    }
}

public final class StickerShimmer {
    let silhouette: Bool
    private let images = StickerSilhouetteSource()
    public private(set) lazy var host = bundledStatusDocument(silhouette ? "inline.sticker.silhouette" : "inline.sticker.shimmer").map {
        LoomLayerHost(document: $0, theme: loomAppTheme(), images: images, trust: .app, startsSources: false, rendersInitially: false)
    }
    private var area: (CGRect, CGSize)?
    private var spec: [String: Value] = [:]

    public convenience init() { self.init(silhouette: false) }
    init(silhouette: Bool) { self.silhouette = silhouette }

    public func place(in parent: SimpleLayer, at origin: CGPoint) {
        guard let layer = host?.layer else { return }
        withoutLayerActions {
            if layer.superlayer !== parent { parent.addSublayer(layer) }
            layer.position = origin
        }
    }

    public func fadeOut() {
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

    public func remove() {
        host?.layer.removeFromSuperlayer()
    }

    public func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
        guard area?.0 != rect || area?.1 != containerSize else { return }
        area = (rect, containerSize)
        spec["area"] = .list([.double(Double(containerSize.width)), .double(Double(containerSize.height))])
        spec["at"] = .list([.double(Double(rect.minX)), .double(Double(rect.minY))])
        publish()
    }

    public func update(backgroundColor: PlatformColor? = nil, foregroundColor: PlatformColor = PlatformColor(rgb: 0x748391, alpha: 0.2), shimmeringColor: PlatformColor = PlatformColor(rgb: 0x748391, alpha: 0.35), data: Data?, size: CGSize, imageSize: CGSize, cornerRadius: CGFloat? = nil, gift: Bool = false) {
        spec["width"] = .double(Double(size.width))
        spec["height"] = .double(Double(size.height))
        spec["radius"] = cornerRadius.map { .double(Double($0)) } ?? .null
        spec[silhouette ? "image" : "silhouette"] = .string(images.name(data: data, imageSize: imageSize))
        if silhouette {
            spec["foreground"] = .string(foregroundColor.withAlphaComponent(1).loomSRGBHex(uppercase: true))
            spec["baseAlpha"] = .double(Double(foregroundColor.alphaComponent))
            spec["shineAlpha"] = .double(Double(shimmeringColor.alphaComponent))
        } else {
            spec["gift"] = .bool(gift)
            spec["foreground"] = .string(foregroundColor.loomSRGBHex(uppercase: true))
            spec["shine"] = .string(shimmeringColor.loomSRGBHex(uppercase: true))
            spec["background"] = .string(backgroundColor?.loomSRGBHex(uppercase: true) ?? "")
            if area == nil { spec["area"] = .null; spec["at"] = .null }
        }
        host?.size = size
        publish()
    }

    private func publish() {
        guard let host, spec["width"] != nil else { return }
        host.theme = loomAppTheme()
        host.set(silhouette ? "silhouette" : "shimmer", .record(LoomRecord(spec)))
        host.updateNow()
    }
}

private func loomAppTheme() -> LoomTheme {
    InputDataUIHooks.loomEnvironment(theme)?.context.theme ?? .light
}

private func bundledStatusDocument(_ name: String) -> Document? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? Document(data: data, limits: .bundled)
}
