import InlineStickerLayer
import InputDataUI
import InputView
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class DiceStakeImages {
    private var files: [TelegramMediaFile] = []
    private let disposable = MetaDisposable()

    func source(_ context: any AccountContextProtocol) -> LoomChainedImageSource {
        let prefix = "diceStake:file:"
        let account = context.account
        return LoomChainedImageSource(.prefix(prefix), fallback: (context as? LoomUIContextProviding)?.loomImages) { [self] name, size, _, _, update in
            guard let index = Int(name.dropFirst(prefix.count)), index > 0, index < files.count else { return nil }
            let sticker = InlineStickerItemLayer(account: account, file: self.files[index], size: size, playPolicy: .onceEnd, contentDidUpdate: { update($0, false) })
            sticker.isPlayable = true
            return LoomImageRequest { sticker.isPlayable = false }
        }
    }

    deinit {
        disposable.dispose()
    }

    func bind(_ screen: LoomScreenController, context: any AccountContextProtocol, chatInteraction: ChatInteraction) {
        screen.onEvent = { [weak chatInteraction] name, args in
            guard name == "send" else { return }
            let amount = args.first?.asInt.map { Int64($0) }
            chatInteraction?.sendMedias([TelegramMediaDice(emoji: "🎲", tonAmount: amount)], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        }

        disposable.set((context.diceCache.interactiveSymbolData(baseSymbol: "🎲", synchronous: false) |> deliverOnMainQueue).start(next: { [weak self, weak screen] data in
            self?.files = data.map { $0.2 }
            screen?.set("faces", .int(data.count))
            screen?.handle("facesLoaded")
        }))
    }
}
