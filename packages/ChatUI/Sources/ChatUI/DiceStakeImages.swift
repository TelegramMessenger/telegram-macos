import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class DiceStakeImages: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private weak var chatInteraction: ChatInteraction?
    private var files: [TelegramMediaFile] = []
    private let disposable = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let chatInteraction: ChatInteraction = arguments.native("chatInteraction") else { return nil }
        (self.context, self.chatInteraction) = (context, chatInteraction)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let prefix = "diceStake:file:"
        let account = context.account
        screen.images = LoomChainedImageSource(.prefix(prefix), fallback: (context as? LoomUIContextProviding)?.loomImages) { [self] name, size, _, _, update in
            guard let index = Int(name.dropFirst(prefix.count)), index > 0, index < files.count else { return nil }
            let sticker = InlineStickerItemLayer(account: account, file: self.files[index], size: size, playPolicy: .onceEnd, contentDidUpdate: { update($0, false) })
            sticker.isPlayable = true
            return LoomImageRequest { sticker.isPlayable = false }
        }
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
            self?.files = data.map { $0.2 }
            screen?.set("faces", .int(data.count))
            screen?.handle("facesLoaded")
        }))
    }
}
