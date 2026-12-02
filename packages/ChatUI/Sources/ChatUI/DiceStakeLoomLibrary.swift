import AppKit
import CurrencyFormat
import InlineStickerLayer
import InputDataUI
import InputView
import Localization
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import DiceCache
import TelegramCore
import TelegramUtils

struct EmojiGameStakeConfiguration: Equatable {
    static var defaultValue: EmojiGameStakeConfiguration {
        return EmojiGameStakeConfiguration(
            tonUsdRate: nil,
            minStakeAmount: nil,
            maxStakeAmount: nil,
            suggestedAmounts: [
                100000000,
                1000000000,
                2000000000,
                5000000000,
                10000000000,
                20000000000
            ]
        )
    }

    let tonUsdRate: Double?
    let minStakeAmount: Int64?
    let maxStakeAmount: Int64?
    let suggestedAmounts: [Int64]

    init(
        tonUsdRate: Double?,
        minStakeAmount: Int64?,
        maxStakeAmount: Int64?,
        suggestedAmounts: [Int64]
    ) {
        self.tonUsdRate = tonUsdRate
        self.minStakeAmount = minStakeAmount
        self.maxStakeAmount = maxStakeAmount
        self.suggestedAmounts = suggestedAmounts
    }

    static func with(appConfiguration: AppConfiguration) -> EmojiGameStakeConfiguration {
        if let data = appConfiguration.data {
            var tonUsdRate: Double?
            if let value = data["ton_usd_rate"] as? Double {
                tonUsdRate = value
            }

            var minStakeAmount: Int64?
            if let value = data["ton_stakedice_stake_amount_min"] as? Double {
                minStakeAmount = Int64(value)
            }

            var maxStakeAmount: Int64?
            if let value = data["ton_stakedice_stake_amount_max"] as? Double {
                maxStakeAmount = Int64(value)
            }

            var suggestedAmounts: [Int64] = []
            if let value = data["ton_stakedice_stake_suggested_amounts"] as? [Double] {
                suggestedAmounts = value.map { Int64($0) }
            } else {
                suggestedAmounts = EmojiGameStakeConfiguration.defaultValue.suggestedAmounts
            }

            return EmojiGameStakeConfiguration(
                tonUsdRate: tonUsdRate,
                minStakeAmount: minStakeAmount,
                maxStakeAmount: maxStakeAmount,
                suggestedAmounts: suggestedAmounts
            )
        } else {
            return .defaultValue
        }
    }
}

struct DiceStakeRoll: Equatable {
    let side: Int  // 1-6
    let outcome: Double  // multiplier like 0.3, 1.3, etc.
    let isJackpot: Bool  // for the triple-dice jackpot

    static let defaultRolls: [DiceStakeRoll] = [
        DiceStakeRoll(side: 1, outcome: 0.0, isJackpot: false),
        DiceStakeRoll(side: 2, outcome: 0.3, isJackpot: false),
        DiceStakeRoll(side: 3, outcome: 0.6, isJackpot: false),
        DiceStakeRoll(side: 4, outcome: 1.3, isJackpot: false),
        DiceStakeRoll(side: 5, outcome: 1.6, isJackpot: false),
        DiceStakeRoll(side: 6, outcome: 2.0, isJackpot: false),
        DiceStakeRoll(side: 6, outcome: 20.0, isJackpot: true)
    ]

    static func fromParameters(_ parameters: [Int32]) -> [DiceStakeRoll] {
        guard parameters.count >= 7 else {
            return defaultRolls
        }
        return [
            DiceStakeRoll(side: 1, outcome: Double(parameters[0]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 2, outcome: Double(parameters[1]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 3, outcome: Double(parameters[2]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 4, outcome: Double(parameters[3]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 5, outcome: Double(parameters[4]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 6, outcome: Double(parameters[5]) / 1000.0, isJackpot: false),
            DiceStakeRoll(side: 6, outcome: Double(parameters[6]) / 1000.0, isJackpot: true)
        ]
    }
}

enum DiceStakeLoomLibrary {
    static let filePrefix = "diceStake:file:"
    static let sidePrefix = "diceStake:side:"

    private final class Store {
        var files: [TelegramMediaFile] = []
    }

    static func make(context: any AccountContextProtocol, chatInteraction: ChatInteraction) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.diceStake])
        let store = Store()
        let stakeConfig = EmojiGameStakeConfiguration.with(appConfiguration: context.appConfiguration)
        let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)

        let artwork = LoomImagePipeline()
        let account = context.account
        artwork.register(sidePrefix) { name, _, _, update in
            let side = name.dropFirst(sidePrefix.count)
            update(NSImage(named: "dice_\(side)")?.precomposed(), true)
            return nil
        }
        artwork.register(filePrefix) { name, size, _, update in
            guard let index = Int(name.dropFirst(filePrefix.count)), index > 0, index < store.files.count else { return nil }
            let sticker = InlineStickerItemLayer(account: account, file: store.files[index], size: size, playPolicy: .onceEnd, contentDidUpdate: { update($0, false) })
            sticker.isPlayable = true
            return { sticker.isPlayable = false }
        }
        let images = DiceStakeImages(artwork: artwork, fallback: (context as? LoomUIContextProviding)?.loomImages)

        libraries.implementSource("diceStake.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let game = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame())
            let disposable = (combineLatest(queue: .mainQueue(), context.tonContext.state, game)).start(next: { tonState, game in
                var rolls = DiceStakeRoll.defaultRolls
                if case let .available(info) = game {
                    rolls = DiceStakeRoll.fromParameters(info.parameters)
                }
                let balance = tonState?.balance.value
                var presets: [Value] = []
                var row: [Value] = []
                for amount in stakeConfig.suggestedAmounts {
                    row.append(.record(["label": .string(label(amount))]))
                    if row.count == 3 {
                        presets.append(.record(["id": .int(presets.count), "items": .list(row)]))
                        row = []
                    }
                }
                if !row.isEmpty {
                    presets.append(.record(["id": .int(presets.count), "items": .list(row)]))
                }
                update(.record([
                    "balance": balance.map { .int(Int($0)) } ?? .null,
                    "balanceLabel": .string(balance.map(label) ?? ""),
                    "rolls": .list(rolls.enumerated().map { index, roll in
                        .record(["id": .int(index), "side": .int(roll.side), "jackpot": .bool(roll.isJackpot), "text": .string(outcome(roll.outcome))])
                    }),
                    "presets": .list(presets),
                    "minStake": stakeConfig.minStakeAmount.map { .int(Int($0)) } ?? .null,
                    "maxStake": stakeConfig.maxStakeAmount.map { .int(Int($0)) } ?? .null,
                    "minLabel": .string(stakeConfig.minStakeAmount.map(label) ?? ""),
                    "maxLabel": .string(stakeConfig.maxStakeAmount.map(label) ?? ""),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("diceStake.previousStake") { _, _, update in
            let game = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame()) |> deliverOnMainQueue
            let disposable = game.start(next: { game in
                if case let .available(info) = game {
                    update(.string(label(info.previousStake)))
                }
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("diceStake.sticker") { _, call, update in
            var current = 0
            let pick: () -> Void = {
                guard store.files.count > 1 else { return }
                var next = Int.random(in: 1..<store.files.count)
                while next == current && store.files.count > 2 {
                    next = Int.random(in: 1..<store.files.count)
                }
                current = next
                update(.string(filePrefix + "\(next)"))
            }
            let disposable = (context.diceCache.interactiveSymbolData(baseSymbol: "🎲", synchronous: false) |> deliverOnMainQueue).start(next: { data in
                store.files = data.map { $0.2 }
                pick()
            })
            let timer = SwiftSignalKit.Timer(timeout: 6, repeat: true, completion: pick, queue: .mainQueue())
            timer.start()
            return {
                disposable.dispose()
                timer.invalidate()
            }
        }
        libraries.implement("diceStake.parse") { args in
            guard let value = Double(args[0].text), value != 0 else { return .null }
            return .int(Int(Int64(value * 1_000_000_000)))
        }
        libraries.implement("diceStake.usd") { args in
            let value = Double(args[0].text) ?? 0
            return .string("~\("\(value * usdRate)".prettyCurrencyNumberUsd)")
        }
        libraries.implement("diceStake.streakSpans") { args in
            let text = args[0].text
            guard let marker = text.range(of: clown) else { return .list([.record(["text": .string(text)])]) }
            return .list([
                .record(["text": .string(String(text[..<marker.lowerBound]))]),
                .record(["text": .string(clown), "emoji": .string(sidePrefix + "6")]),
                .record(["text": .string(String(text[marker.upperBound...]))]),
            ])
        }
        libraries.implementAction("diceStake.topUp") { args, _ in
            guard let missing = args[0].asInt, missing > 0 else { return }
            LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(missing)], presentation: .modal)
        }
        libraries.implementAction("diceStake.send") { [weak chatInteraction] args, _ in
            let amount = args.first?.asInt.map { Int64($0) }
            chatInteraction?.sendMedias([TelegramMediaDice(emoji: "🎲", tonAmount: amount)], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        }

        return libraries
    }

    private static func label(_ amount: Int64) -> String {
        formatCurrencyAmount(amount, currency: TON).prettyCurrencyNumberUsd
    }

    private static func outcome(_ value: Double) -> String {
        if value == 0.0 {
            return "x0"
        } else if value == floor(value) {
            return "x\(Int(value))"
        } else {
            return "x\(String(format: "%.1f", value))"
        }
    }
}

private final class DiceStakeImages: LoomImageSource {
    private let artwork: LoomImagePipeline
    private let fallback: LoomImageSource?

    init(artwork: LoomImagePipeline, fallback: LoomImageSource?) {
        self.artwork = artwork
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        artwork.handles(name) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        artwork.handles(name) ? artwork.loadImage(name, size: size, scale: scale, update: update) : fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if id.hasPrefix(DiceStakeLoomLibrary.sidePrefix), let image = NSImage(named: "dice_" + id.dropFirst(DiceStakeLoomLibrary.sidePrefix.count))?.precomposed() {
            return DiceStakeInlineImage(image)
        }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

private final class DiceStakeInlineImage: LoomInlineMedia {
    let layer = CALayer()

    init(_ image: CGImage) {
        layer.contents = image
        layer.contentsGravity = .resizeAspect
    }

    func setPlayable(_ playable: Bool) {}
}
