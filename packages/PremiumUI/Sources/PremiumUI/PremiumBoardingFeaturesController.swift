import Foundation
import InAppSettings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import LoomUI
import PlatformServices
import SceneEffects
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class PremiumFeaturePages: LoomBoundLibrary {
    private let context: any AccountContextProtocol, configuration: PremiumPromoConfiguration, size: CGSize, back: () -> Void
    private let presentation: TelegramPresentationTheme, stickers: [TelegramMediaFile], accept: ((Window?, LoomCall) -> Void)?
    private lazy var rain = LoomTextureEffectLayer(vertex: "matrixVertex", fragment: "matrixFragment",
        images: ["chars.png", "random.jpg"], opacity: 0.6) { width, height, scale, elapsed in
        DataRain.frame(width: width, height: height, scale: scale, elapsed: elapsed,
                       reduceMotion: Platform.current.accessibility.reduceMotion)
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let configuration: PremiumPromoConfiguration = arguments.native("configuration"),
              let size: CGSize = arguments.native("size"), let back: () -> Void = arguments.native("back") else { return nil }
        (self.context, self.configuration, self.size, self.back) = (context, configuration, size, back)
        presentation = arguments.native("theme") ?? theme
        stickers = arguments.native("stickers") ?? []
        accept = arguments.native("accept")
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge([
            "stickerCount": .int(stickers.count), "viewportWidth": .int(Int(size.width)), "viewportHeight": .int(Int(size.height)),
            "textInk": .string(LoomColorHex.clampedSRGB(presentation.colors.text)),
            "iconInk": .string(LoomColorHex.clampedSRGB(presentation.colors.grayIcon))
        ]) { $1 }
        screen.libraries = LoomTelegramLibraries.requests { [back, accept] command, _, call in
            if command == "accept", let accept { return accept(call.ownerScreen?.window, call) }
            if command == "back" { back() }
            call.reply(.null)
        }
        screen.media = { [context, configuration] element, changed in
            let name = element.style.image
            if name == "premiumScene:dataRain" { return nil }
            guard name.hasPrefix("premiumVideo:") else { return PremiumFeatureSlideView.decoration(name) }
            guard case let .record(options) = element.style.playback else { return nil }
            let control = PremiumFeatureSlideView().video(timestamp: options["clock"]?.isTruthy == true ? changed : nil)
            control.play(context: context, file: configuration.videos[String(name.dropFirst("premiumVideo:".count))])
            return control
        }
        screen.layers = { [weak self] in self?.layer($0) }
    }

    public func attach(_ screen: LoomScreenController) {
        screen._frameRect = NSRect(origin: .zero, size: size)
        screen.isEmbeddedPage = true
    }

    private func layer(_ element: Element) -> LoomHostedLayer? {
        if element.style.image == "premiumScene:dataRain" { return rain }
        let parts = element.style.image.split(separator: ":")
        guard element.kind == .media, parts.count == 3, parts[0] == "premiumFeatures", let i = Int(parts[2]), stickers.indices.contains(i) else { return nil }
        switch parts[1] {
        case "sticker":
            let sticker = InlineStickerItemLayer(account: context.account, file: stickers[i], size: element.frame.size, playPolicy: .loop, shimmerColor: .init(color: .clear, circle: false))
            return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
        case "effect": return LoomStickerEffectLayer(engine: context.engine, file: stickers[i])
        default: return nil
        }
    }
}
