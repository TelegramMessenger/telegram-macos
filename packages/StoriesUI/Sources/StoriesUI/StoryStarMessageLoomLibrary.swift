import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import StarsUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum StoryStarMessageLoomLibrary {
    static let maxValue = 10000

    struct Configuration {
        let state: [String: Value]
        let libraries: LoomLibraries
        let images: LoomImageSource
        let layers: LoomHostedLayerFactory
        let buttonTheme: () -> ModalViewController.Theme
        let hostTextRegistry: LoomHostText
    }

    static func make(context: any AccountContextProtocol, storyPeer: EnginePeer?, currentValue: Int64?, minValue: Int64?, text: String, entities: [MessageTextEntity], presentation: TelegramPresentationTheme, callback: @escaping (Int64) -> Void) -> Configuration? {
        guard let myPeer = context.myPeer.map(EnginePeer.init) else { return nil }
        let initial = Star_SliderAmount(realValue: Int(currentValue ?? 10), maxRealValue: maxValue, maxSliderValue: maxValue, isLogarithmic: true, minValue: Int(minValue ?? 0) + 1)

        let libraries = LoomLibraries([LoomTelegramLibraries.storyStarMessage])
        libraries.implementSource("storyStarMessage.balance") { _, _, update in
            context.starsContext.load(force: true)
            let disposable = (context.starsContext.state |> deliverOnMainQueue).start(next: { state in
                update(.int(Int(state?.balance.value ?? 0)))
            })
            return { disposable.dispose() }
        }
        libraries.implement("storyStarMessage.position") { args in
            .int(initial.withRealValue(args[0].asInt ?? initial.minValue).sliderValue)
        }
        libraries.implement("storyStarMessage.clampPosition") { args in
            .int(initial.withSliderValue(args[0].asInt ?? 0).sliderValue)
        }
        libraries.implement("storyStarMessage.amountAt") { args in
            .int(initial.withSliderValue(args[0].asInt ?? 0).realValue)
        }
        libraries.implement("storyStarMessage.config") { args in
            let config = getEffectiveStarConfig(for: Int64(args[0].asInt ?? 0))
            return .record(["minutes": .int(config.period / 60), "length": .int(config.length), "emojis": .int(config.emojis)])
        }
        libraries.implement("storyStarMessage.colors") { args in
            let color = String(format: "#%06x", getStarAmountColorMapping(value: Int64(args[0].asInt ?? 0)).rgb)
            return .list([.string(color), .string(color)])
        }
        let preview = StoryStreamPreview(context: context, myPeer: myPeer, text: text, entities: entities)
        let badgeText = StarsAmountBadgeText(registry: preview.registry)
        libraries.implement("storyStarMessage.badgeLayout") { args in
            badgeText.record(args[0].text)
        }
        libraries.implement("storyStarMessage.preview") { args in
            preview.record(stars: Int64(args[0].asInt ?? 0))
        }
        libraries.implementAction("storyStarMessage.haptic") { _, _ in
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        }
        libraries.implementAction("storyStarMessage.submit") { args, _ in
            let value = Int64(args[0].asInt ?? 0)
            let balance = Int64(args[1].asInt ?? 0)
            if value > balance {
                showStarsTopup(context: context, source: .purchase(myPeer, value), for: context.window)
            } else {
                callback(value)
            }
        }

        let state: [String: Value] = [
            "amount": .int(initial.realValue),
            "position": .int(initial.sliderValue),
            "peerTitle": .string(storyPeer?._asPeer().displayTitle ?? ""),
        ]
        let buttonTheme: () -> ModalViewController.Theme = {
            .init(text: presentation.colors.text, background: presentation.colors.background, grayForeground: presentation.colors.background, activeBackground: presentation.colors.background, listBackground: presentation.colors.background)
        }
        return Configuration(state: state, libraries: libraries, images: preview.images.source, layers: StarReactionsLoomLibrary.liveLayers, buttonTheme: buttonTheme, hostTextRegistry: preview.registry)
    }
}
