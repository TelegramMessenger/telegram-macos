import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class DiceStakeImages: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private weak var chatInteraction: ChatInteraction?
    private var frames: [EmojiFrameRegistration?] = []
    private let disposable = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let chatInteraction: ChatInteraction = arguments.native("chatInteraction") else { return nil }
        (self.context, self.chatInteraction) = (context, chatInteraction)
    }

    deinit {
        disposable.dispose()
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .emojiGame = read.fields else { return nil }
        return (backend.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame()) |> deliverOnMainQueue).start(next: { game in
            guard case let .available(info) = game else { return emit(LoomAppDataUpdate(["parameters": [], "previousStake": .null])) }
            emit(LoomAppDataUpdate(["parameters": .list(info.parameters.map(Value.integer)), "previousStake": .integer(info.previousStake)]))
        }).dispose
    }

    func attach(_ screen: LoomScreenController) {
        screen.onEvent = { [weak chatInteraction] name, args in
            guard name == "send" else { return }
            chatInteraction?.sendPaidMedias([TelegramMediaDice(emoji: "🎲", tonAmount: args.first?.asInt.map { Int64($0) })])
        }

        disposable.set((context.diceCache.interactiveSymbolData(baseSymbol: "🎲", synchronous: false) |> deliverOnMainQueue).start(next: { [weak self, weak screen] data in
            guard let self else { return }
            self.frames = data.map { EmojiFrames.register(file: $0.2, context: self.context) }
            screen?.set("faceKeys", .list(self.frames.map { $0.map { .string($0.key) } ?? .null }))
            screen?.set("faces", .int(data.count))
            screen?.handle("facesLoaded")
        }))
    }
}
