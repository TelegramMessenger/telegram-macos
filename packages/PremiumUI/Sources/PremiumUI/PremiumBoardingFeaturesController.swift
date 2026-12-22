import Foundation
import Colors
import InAppSettings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import LoomUI
import SceneEffects
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func PremiumBoardingFeaturesController(_ context: any AccountContextProtocol, presentation: TelegramPresentationTheme, value: PremiumValue, stickers: [TelegramMediaFile], configuration: PremiumPromoConfiguration, frame: NSRect, back: @escaping () -> Void, makeAcceptView: () -> (state: Value, perform: (Window?, LoomCall) -> Void)?) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    var rain: DataRainLayer?
    let accept = makeAcceptView()
    let libraries = LoomTelegramLibraries.requests { command, _, call in
        if command == "back" {
            back()
            call.reply(.null)
        } else if command == "accept" {
            guard let accept else { return call.reply(.null) }
            accept.perform(call.ownerScreen?.window, call)
        } else {
            call.reply(.null)
        }
    }
    let colors = presentation.colors
    let state: [String: Value] = [
        "stickerCount": .int(stickers.count),
        "data": .record([
            "width": .int(Int(frame.size.width)), "height": .int(Int(frame.size.height)), "initial": .string(value.rawValue),
            "accept": accept?.state ?? .null,
            "text": .string(LoomColorHex.clampedSRGB(colors.text.srgba)),
            "dots": .string(LoomColorHex.clampedSRGB(colors.grayIcon.withAlphaComponent(0.8).srgba)),
        ]),
    ]
    let controller = LoomScreens.make(
        .bundled(id: "premium.features", bundle: .module),
        environment: environment,
        account: context,
        state: state,
        libraries: libraries,
        media: { element, changed in
            let name = element.style.image
            if name == "premiumScene:dataRain" { return nil }
            guard name.hasPrefix("premiumVideo:") else { return PremiumFeatureSlideView.decoration(name) }
            guard case let .record(options) = element.style.playback else { return nil }
            let control = PremiumFeatureSlideView().video(timestamp: options["clock"]?.isTruthy == true ? changed : nil)
            control.play(context: context, file: configuration.videos[String(name.dropFirst("premiumVideo:".count))])
            return control
        },
        layers: { element in
            if element.style.image == "premiumScene:dataRain" { rain = rain ?? DataRainLayer(); return rain }
            let parts = element.style.image.split(separator: ":")
            guard element.kind == .media, parts.count == 3, parts[0] == "premiumFeatures", let i = Int(parts[2]), stickers.indices.contains(i) else { return nil }
            switch parts[1] {
            case "sticker":
                let sticker = InlineStickerItemLayer(account: context.account, file: stickers[i], size: element.frame.size, playPolicy: .loop, shimmerColor: .init(color: .clear, circle: false))
                return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
            case "effect": return LoomStickerEffectLayer(engine: context.engine, file: stickers[i])
            default: return nil
            }
        },
        images: (context as? LoomUIContextProviding)?.loomImages
    ) as? LoomScreenHost
    controller?._frameRect = frame
    (controller as? LoomScreenController)?.isEmbeddedPage = true
    return controller
}
