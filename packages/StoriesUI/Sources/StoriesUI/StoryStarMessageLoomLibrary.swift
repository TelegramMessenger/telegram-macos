import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum StoryStarMessageLoomLibrary {
    static let maxValue = 10000
    private static let colorTierMinimums: [Int64] = [10_000, 2_000, 500, 250, 100, 50, Int64.min]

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
        let initial = StoriesHooks.shared.makeStarSliderMapper(Int(currentValue ?? 10), maxValue, maxValue, true, Int(minValue ?? 0) + 1)

        let libraries = LoomLibraries([LoomTelegramLibraries.storyStarMessage])
        libraries.implementSource("storyStarMessage.balance") { _, _, update in
            context.starsContext.load(force: true)
            let disposable = (context.starsContext.state |> deliverOnMainQueue).start(next: { state in
                update(.int(Int(state?.balance.value ?? 0)))
            })
            return { disposable.dispose() }
        }
        libraries.implement("storyStarMessage.position") { args in
            .int(initial.sliderValueForReal(args[0].asInt ?? initial.minValue))
        }
        libraries.implement("storyStarMessage.amountAt") { args in
            .int(initial.realValueForSlider(args[0].asInt ?? 0))
        }
        let preview = StoryStreamPreview(context: context, myPeer: myPeer, text: text, entities: entities)
        let badgeLayout = StoriesHooks.shared.makeStarAmountBadgeLayout(preview.registry)
        libraries.implement("storyStarMessage.badgeLayout") { args in
            badgeLayout(args[0].text)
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
                StoriesHooks.shared.showStarsTopupPurchase(context, myPeer, value, context.window)
            } else {
                callback(value)
            }
        }

        let perkTiers = StoryLiveStreamStarConfig.tiers + [(Int64.min, StoryLiveStreamStarConfig.fallback)]
        let colorTiers = colorTierMinimums.map { minimum in (minimum, getStarAmountColorMapping(value: minimum).rgb) }
        let state: [String: Value] = [
            "amount": .int(initial.initialRealValue),
            "position": .int(initial.initialSliderValue),
            "sliderMinimum": .int(initial.minValue),
            "perkTiers": .list(perkTiers.map { minimum, config in
                .record(["minimum": .int(Int(minimum)), "period": .int(config.period), "length": .int(config.length), "emojis": .int(config.emojis)])
            }),
            "colorTiers": .list(colorTiers.map { minimum, rgb in
                .record(["minimum": .int(Int(minimum)), "rgb": .int(Int(rgb))])
            }),
            "peerTitle": .string(storyPeer?._asPeer().displayTitle ?? ""),
        ]
        let buttonTheme: () -> ModalViewController.Theme = {
            .init(text: presentation.colors.text, background: presentation.colors.background, grayForeground: presentation.colors.background, activeBackground: presentation.colors.background, listBackground: presentation.colors.background)
        }
        return Configuration(state: state, libraries: libraries, images: preview.images.source, layers: StoriesHooks.shared.starReactionLiveLayers, buttonTheme: buttonTheme, hostTextRegistry: preview.registry)
    }
}
