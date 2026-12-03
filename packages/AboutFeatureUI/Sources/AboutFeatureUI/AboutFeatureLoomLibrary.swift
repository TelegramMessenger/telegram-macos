import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme
import TGUIKit

public enum AboutFeatureLoomLibrary {
    public struct Screen {
        public let libraries: LoomLibraries
        public let state: [String: Value]
        public let images: LoomImageSource
    }

    public static func make(configuration: AboutFeatureConfiguration, buttonImage: String? = nil, origin: AnalyticsContext? = nil) -> Screen {
        let libraries = LoomLibraries([LoomTelegramLibraries.aboutFeature])
        func presenting<T>(_ body: () -> T) -> T {
            guard let origin else { return body() }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            return body()
        }
        libraries.implementAction("aboutFeature.link") { args, call in
            guard args.count == 3 else { return }
            let url = args[2].asString ?? ""
            let close: Bool = presenting {
                switch args[0].asString {
                case "description":
                    configuration.descriptionLinkCallback?(url)
                    return false
                case "footer":
                    return configuration.footerLinkCallback?(url) == true
                case "feature":
                    guard let index = args[1].asInt, configuration.features.indices.contains(index) else { return false }
                    return configuration.features[index].linkCallback?(url) == true
                default:
                    return false
                }
            }
            call.send("linked", [.bool(close)])
        }
        libraries.implementAction("aboutFeature.accept") { _, _ in
            presenting { configuration.buttonCallback?() }
        }
        libraries.implementAction("aboutFeature.confirm") { args, _ in
            guard let confirm = configuration.confirmCallback else { return }
            let on = args.first?.isTruthy ?? false
            presenting { confirm(on) }
        }
        var images: [String: CGImage] = [:]
        func image(_ name: String, _ image: CGImage?) -> Value {
            guard let image else { return .record(["name": .string(""), "width": .int(0), "height": .int(0)]) }
            images[name] = image
            let size = image.backingSize
            return .record(["name": .string(name), "width": .double(Double(size.width)), "height": .double(Double(size.height))])
        }
        let headerColor = configuration.headerBackgroundColor
        let tinted = headerColor.alphaComponent != 0
        var about: [String: Value] = [
            "header": image("about:header", configuration.headerSticker == nil ? configuration.headerImage : nil),
            "sticker": .string(configuration.headerSticker.map { "lottie:" + $0.rawValue } ?? ""),
            "headerColor": .string(tinted ? hex(headerColor) : ""),
            "headerLight": .bool(tinted && headerColor.lightness > 0.8),
            "title": .string(configuration.title),
            "description": .string(configuration.description),
            "footer": .string(configuration.footerText ?? ""),
            "features": .list(configuration.features.enumerated().map { index, feature in
                .record([
                    "index": .int(index),
                    "icon": image("about:feature:\(index)", feature.icon),
                    "title": .string(feature.title),
                    "text": .string(feature.description),
                ])
            }),
            "toggle": configuration.toggle.map { toggle in
                .record([
                    "icon": image("about:toggle", toggle.icon),
                    "title": .string(toggle.title),
                    "text": .string(toggle.description ?? ""),
                ])
            } ?? .null,
        ]
        let state: [String: Value] = [
            "about": .record(about),
            "toggleOn": .bool(configuration.toggle?.isOn ?? false),
            "button": .record(["image": .string(buttonImage ?? ""), "imageInset": .int(buttonImage == nil ? 0 : -5)]),
        ]
        return Screen(libraries: libraries, state: state, images: AboutFeatureImages(images))
    }

    public static func makeModal(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, images: LoomImageSource, origin: AnalyticsContext?) -> LoomModalController {
        screen.images = images
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        if let origin {
            screen.analyticsContext = origin
            modal.analyticsContext = origin
        }
        return modal
    }

    private static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        let parts = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
        return "#" + parts.map { String(format: "%02x", max(0, min(255, $0))) }.joined()
    }
}

private final class AboutFeatureImages: LoomImageSource {
    private let images: [String: CGImage]

    init(_ images: [String: CGImage]) {
        self.images = images
    }

    func handles(_ name: String) -> Bool {
        images[name] != nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}
