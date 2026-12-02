import AppKit
import InputDataUI
import LoomCore
import LoomUI
import PremiumUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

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
        let size = PremiumDemoPhone.size
        return ["phone": .record(["pw": .double(Double(size.width)), "ph": .double(Double(size.height))])]
    }
}

private final class StarGiftPromoHero: LoomNativeControl {
    static let name = "giftPromo:hero"

    private let slide: PremiumFeatureSlideView
    private let disposable = MetaDisposable()

    var view: NSView { slide }

    init(context: (any AccountContextProtocol)?) {
        slide = PremiumFeatureSlideView(position: .top, decoration: "badgeStars", phone: PremiumDemoPhone.size)
        guard let context else { return }
        let promo = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()) |> deliverOnMainQueue
        disposable.set(promo.start(next: { [weak slide] configuration in
            slide?.setup(context: context, video: configuration.videos["gifts"])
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
            update(PremiumDemoPhone.image, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(PremiumDemoPhone.image, false)
            return nil
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}
