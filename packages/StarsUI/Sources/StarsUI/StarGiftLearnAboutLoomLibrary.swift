import AppKit
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

private enum StarGiftPromoPhone {
    static var image: CGImage {
        return TelegramThemeHooks.shared.image(.iconPremiumIphone).precomposed()
    }

    static let imageMetrics: (pixelWidth: Int, pixelHeight: Int, scale: CGFloat) = {
        let image = StarGiftPromoPhone.image
        return (image.width, image.height, image.scale)
    }()

    static let size = NSSize(width: CGFloat(imageMetrics.pixelWidth) / imageMetrics.scale,
                             height: CGFloat(imageMetrics.pixelHeight) / imageMetrics.scale)
}

public enum StarGiftLearnAboutLoomLibrary {
    static let phoneImage = "giftPromo:phone"

    public static func media(context: (any AccountContextProtocol)?) -> LoomNativeControlFactory {
        { element, _ in
            guard element.style.image == StarGiftPromoHero.name else { return nil }
            return StarGiftPromoHero(context: context)
        }
    }

    static func images(context: any AccountContextProtocol) -> LoomImageSource {
        StarGiftPromoImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    static var state: [String: Value] {
        let metrics = StarGiftPromoPhone.imageMetrics
        return ["phone": .record([
            "pixelWidth": .int(metrics.pixelWidth),
            "pixelHeight": .int(metrics.pixelHeight),
            "scale": .double(Double(metrics.scale)),
        ])]
    }
}

private final class StarGiftPromoHero: LoomNativeControl {
    static let name = "giftPromo:hero"

    private let slide: NSView
    private let disposable = MetaDisposable()

    var view: NSView { slide }

    init(context: (any AccountContextProtocol)?) {
        let built = StarsHooks.installed?.makeGiftPromoSlideView(StarGiftPromoPhone.size)
        slide = built?.view ?? NSView(frame: .zero)
        let setup = built?.setup
        guard let context, let setup else { return }
        let promo = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()) |> deliverOnMainQueue
        disposable.set(promo.start(next: { configuration in
            setup(context, configuration.videos["gifts"])
        }))
    }

    deinit {
        disposable.dispose()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class StarGiftPromoImages: LoomImageSource {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name == StarGiftLearnAboutLoomLibrary.phoneImage
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(StarGiftPromoPhone.image, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(StarGiftPromoPhone.image, false)
            return nil
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}
