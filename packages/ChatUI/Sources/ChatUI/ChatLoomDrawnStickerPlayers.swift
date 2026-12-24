import ChatCompactRows
import ChatCore
import ChatDrawnRows
import ChatMessageContent
import CurrencyFormat
import InAppSettings
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import PlatformServices; import FoundationUtils
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InputDataUI

enum ChatLoomDrawnDicePlay: Equatable {
    case idle
    case failed
    case end(animated: Bool)

    init(message: Message, played: Bool) {
        if let dice = message.anyMedia as? TelegramMediaDice, dice.value == 0 {
            self = .idle
        } else if message.forwardInfo != nil {
            self = .end(animated: false)
        } else if message.flags.contains(.Failed) {
            self = .failed
        } else if message.flags.isSending {
            self = .idle
        } else {
            self = .end(animated: !played)
        }
    }

    var isResult: Bool {
        if case .end = self { return true }
        return false
    }

    static let sides = ["1⃣", "2⃣", "3⃣", "4⃣", "5⃣", "6⃣", "7⃣", "8⃣", "9⃣"]

    static func side(_ value: Int32?) -> String {
        guard let value, (1 ... sides.count).contains(Int(value)) else { return diceIdle }
        return sides[Int(value) - 1]
    }
}

final class ChatLoomDrawnStickerPlayer: ChatDrawnStickerPlayer, LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int
    private weak var shown: ChatCompactStickerItem?
    private var shownSize: CGSize = .zero
    private var content: Content?
    private var playable = false
    private weak var view: PlatformHost?

    private enum Content {
        case sticker(Sticker)
        case dice(Dice)
        case slots(Slots)

        var layer: SimpleLayer {
            switch self {
            case let .sticker(sticker): return sticker.layer
            case let .dice(dice): return dice.container
            case let .slots(slots): return slots.container
            }
        }
    }

    enum Kind: Equatable {
        case sticker
        case dice
        case slots
    }

    static func kind(of media: Media?) -> Kind? {
        if media is TelegramMediaFile {
            return .sticker
        } else if let dice = media as? TelegramMediaDice {
            return dice.emoji == slotsEmoji ? .slots : .dice
        }
        return nil
    }

    init(owner: ChatLoomDrawnRows, key: Int) {
        self.owner = owner
        self.key = key
        layer.masksToBounds = false
    }

    var playsMedia: Bool { true }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard let item = owner?.rowItem?(key) as? ChatCompactStickerItem, item !== shown || size != shownSize else { return }
        apply(item, size: size)
    }

    func attached(to host: LoomHost?) {
        view = host as? PlatformHost
        if case let .sticker(sticker) = content { sticker.layer.superview = view }
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        switch content {
        case let .sticker(sticker): sticker.setPlayable(playable)
        case let .dice(dice): dice.setPlayable(playable)
        case .slots, .none: break
        }
    }

    func playAgain() {
        if case let .sticker(sticker) = content { sticker.layer.playAgain() }
    }

    private func apply(_ item: ChatCompactStickerItem, size: CGSize) {
        shown = item
        shownSize = size
        owner?.stickerPlayers.setObject(self, forKey: NSNumber(value: key))
        let synchronous = item.consumeSynchronousValue()
        let bounds = CGRect(origin: .zero, size: size)
        switch Self.kind(of: item.media) {
        case .sticker:
            guard let file = item.media as? TelegramMediaFile else { return }
            if case let .sticker(current) = content, current.matches(file, size: size, item: item) {
                current.layer.frame = current.frame(in: bounds)
                return
            }
            replace(.sticker(Sticker(file: file, item: item, size: size, view: view)))
        case .slots:
            guard let dice = item.media as? TelegramMediaDice else { return }
            let current: Slots
            if case let .slots(existing) = content, existing.messageId == item.parent.id {
                current = existing
            } else {
                current = Slots(messageId: item.parent.id)
                replace(.slots(current))
            }
            current.container.frame = bounds
            current.update(dice, item: item, size: size, synchronous: synchronous)
        case .dice:
            guard let dice = item.media as? TelegramMediaDice else { return }
            let current: Dice
            if case let .dice(existing) = content, existing.messageId == item.parent.id {
                current = existing
            } else {
                current = Dice(messageId: item.parent.id)
                replace(.dice(current))
            }
            current.container.frame = bounds
            current.update(dice, item: item, size: size, synchronous: synchronous)
        case .none:
            replace(nil)
        }
        setPlayable(playable)
    }

    private func replace(_ next: Content?) {
        content?.layer.removeFromSuperlayer()
        content = next
        if let next { layer.addSublayer(next.layer) }
    }
}

private extension ChatLoomDrawnStickerPlayer {
    final class Sticker {
        let file: TelegramMediaFile
        let layer: InlineStickerItemLayer
        private let mirror: Bool
        private let size: CGSize
        private let messageId: MessageId
        private weak var context: (any AccountContextProtocol)?
        private let fetch = DisposableSet()

        init(file: TelegramMediaFile, item: ChatCompactStickerItem, size: CGSize, view: PlatformHost?) {
            self.file = file
            self.size = size
            self.messageId = item.parent.id
            self.context = item.context
            let parameters = item.parameters
            self.mirror = parameters?.mirror ?? false
            let colors = parameters?.colors ?? []
            let policy: LottiePlayPolicy = LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) ? .onceEnd : .loop
            let fitted = file.dimensions?.size.aspectFitted(size) ?? size
            layer = InlineStickerItemLayer(account: item.context.account, file: file, size: fitted, playPolicy: policy,
                                           getColors: colors.isEmpty ? nil : { _ in colors })
            layer.superview = view
            layer.isPlayable = false
            layer.frame = frame(in: CGRect(origin: .zero, size: size))
            if mirror { layer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
            let reference = FileMediaReference.message(message: MessageReference(item.parent), media: file)
            let mediaBox = item.context.account.postbox.mediaBox
            for resource in [file.resource] + (file.premiumEffect.map { [$0.resource] } ?? []) {
                fetch.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: reference.userLocation, userContentType: reference.userContentType,
                                               reference: reference.resourceReference(resource)).start())
            }
        }

        deinit {
            fetch.dispose()
        }

        func matches(_ file: TelegramMediaFile, size: CGSize, item: ChatCompactStickerItem) -> Bool {
            self.file.fileId == file.fileId && self.size == size && messageId == item.parent.id && mirror == (item.parameters?.mirror ?? false)
        }

        func frame(in bounds: CGRect) -> CGRect {
            let fitted = file.dimensions?.size.aspectFitted(bounds.size) ?? bounds.size
            return CGRect(x: round((bounds.width - fitted.width) / 2), y: round((bounds.height - fitted.height) / 2),
                          width: fitted.width, height: fitted.height)
        }

        func setPlayable(_ playable: Bool) {
            layer.isPlayable = playable && context?.isLite(.stickers) == false
        }
    }

    final class Dice {
        let container = SimpleLayer()
        let messageId: MessageId
        private let still = LoomImageLoad()
        private let player = LottieLayerPlayer(frame: .zero)
        private let load = MetaDisposable()
        private let states = MetaDisposable()
        private var play: ChatLoomDrawnDicePlay?
        private var value: Int32?
        private var size: CGSize = .zero
        private var playable = false
        private var pending: (() -> Void)?

        init(messageId: MessageId) {
            self.messageId = messageId
            container.addSublayer(still.layer)
            container.addSublayer(player.layer)
            player.layer.isHidden = true
        }

        deinit {
            load.dispose()
            states.dispose()
        }

        var isPlaying: Bool { player.currentState == .playing }

        func setPlayable(_ playable: Bool) {
            self.playable = playable
            if playable, let pending {
                self.pending = nil
                pending()
            }
        }

        func update(_ dice: TelegramMediaDice, item: ChatCompactStickerItem, size: CGSize, synchronous: Bool) {
            let parent = item.parent
            let parameters = item.parameters
            let play = ChatLoomDrawnDicePlay(message: parent, played: parameters?.dicePlayed(parent) ?? true)
            guard play != self.play || dice.value != value || size != self.size else { return }
            self.play = play
            self.value = dice.value
            self.size = size
            still.layer.frame = CGRect(origin: .zero, size: size)
            player.layer.frame = CGRect(origin: .zero, size: size)
            let context = item.context
            let baseSymbol = dice.emoji
            let currentValue = dice.value
            let side = ChatLoomDrawnDicePlay.side(currentValue)
            let settings = InteractiveEmojiConfiguration.with(appConfiguration: context.appConfiguration)
            let data: Signal<(Data?, TelegramMediaFile), NoError> = context.diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous)
                |> mapToSignal { values in
                    for value in values where value.0.withoutColorizer == side {
                        return .single((value.1, value.2))
                    }
                    return .never()
                }
            pending = nil
            load.set((data |> deliverOnMainQueue).start(next: { [weak self] data in
                guard let self else { return }
                self.setStill(data.1, baseSymbol: baseSymbol, side: side, context: context)
                guard let bytes = data.0 else {
                    self.player.set(nil, reset: true)
                    return
                }
                let start: () -> Void = { [weak self] in
                    self?.start(bytes, file: data.1, play: play, size: size, parent: parent, parameters: parameters, synchronous: synchronous,
                                confetti: settings.playConfetti(baseSymbol).flatMap { $0.value == currentValue ? $0 : nil }, context: context)
                }
                if case .end(animated: true) = play, !synchronous, !self.playable {
                    self.pending = start
                } else {
                    start()
                }
            }))
        }

        private func setStill(_ file: TelegramMediaFile, baseSymbol: String, side: String, context: any AccountContextProtocol) {
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
            let scale = System.backingScale
            still.display(chatMessageDiceSticker(postbox: context.account.postbox, file: file, emoji: baseSymbol, value: side, scale: scale, size: size), arguments: arguments, cached: cachedMedia(media: file, arguments: arguments, scale: scale), cacheImage: { result in
                cacheMedia(result, media: file, arguments: arguments, scale: scale)
            })
        }

        private func start(_ bytes: Data, file: TelegramMediaFile, play: ChatLoomDrawnDicePlay, size: CGSize, parent: Message,
                           parameters: ChatMediaLayoutParameters?, synchronous: Bool, confetti: InteractiveEmojiConfetti?,
                           context: any AccountContextProtocol) {
            let policy: LottiePlayPolicy
            switch play {
            case .failed:
                policy = .framesCount(1)
            case .idle:
                policy = LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) ? .onceEnd : .loop
            case let .end(animated):
                if animated, !synchronous, playable {
                    policy = .toEnd(from: 0)
                } else {
                    policy = .toEnd(from: .max)
                    parameters?.markDiceAsPlayed(parent)
                }
            }
            let animation = LottieAnimation(compressed: bytes, key: LottieAnimationEntryKey(key: .media(file.id), size: size), cachePurpose: .none,
                                            playPolicy: policy, maximumFps: 60)
            if play.isResult {
                animation.onFinish = {
                    parameters?.markDiceAsPlayed(parent)
                }
            }
            if let confetti, case .toEnd(from: 0) = policy {
                animation.triggerOn = (.custom(confetti.playAt), { [weak self] in
                    guard let self, self.playable else { return }
                    PlayConfetti(for: context.window)
                }, {})
            }
            let replay = { [weak self] in
                guard let self else { return }
                self.player.set(animation, reset: true)
                self.player.layer.isHidden = false
            }
            if play.isResult, let previous = player.animation, isPlaying {
                previous.triggerOn = (.last, replay, replay)
            } else {
                replay()
            }
            states.set(player.state.start(next: { [weak self] state in
                guard let self else { return }
                if case .end(animated: false) = play {
                    self.still.layer.isHidden = state == .playing
                    self.player.layer.isHidden = state != .playing
                } else {
                    self.player.layer.isHidden = false
                    self.still.layer.isHidden = play.isResult || (state != .stoped && state != .finished)
                }
            }))
        }
    }

    final class Slots {
        let container = SimpleLayer()
        let messageId: MessageId
        private let still = LoomImageLoad()
        private let idle = LottieLayerPlayer(frame: .zero)
        private let pull = LottieLayerPlayer(frame: .zero)
        private let spins = [LottieLayerPlayer(frame: .zero), LottieLayerPlayer(frame: .zero), LottieLayerPlayer(frame: .zero)]
        private let load = MetaDisposable()
        private let states = MetaDisposable()
        private var value = SlotMachineValue(rawValue: nil)
        private var played: Bool?
        private var size: CGSize = .zero

        init(messageId: MessageId) {
            self.messageId = messageId
            for player in [idle] + spins + [pull] {
                container.addSublayer(player.layer)
            }
            container.addSublayer(still.layer)
        }

        deinit {
            load.dispose()
            states.dispose()
        }

        func update(_ dice: TelegramMediaDice, item: ChatCompactStickerItem, size: CGSize, synchronous: Bool) {
            let parent = item.parent
            let parameters = item.parameters
            let context = item.context
            let value = SlotMachineValue(rawValue: dice.value)
            let played = parameters?.dicePlayed(parent) ?? true
            guard value != self.value || played != self.played || size != self.size else { return }
            let previous = self.value
            self.value = value
            self.played = played
            self.size = size
            let bounds = CGRect(origin: .zero, size: size)
            still.layer.frame = bounds
            for player in [idle, pull] + spins {
                player.layer.frame = bounds
            }
            if previous != value {
                for layer in [idle, pull] + spins {
                    layer.animation?.triggerOn = nil
                    layer.animation?.onFinish = nil
                }
            }
            let sent = dice.value != nil
            let spinPolicy: LottiePlayPolicy
            if sent {
                spinPolicy = played ? .toEnd(from: .max) : .onceEnd
            } else {
                spinPolicy = LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) ? .onceEnd : .loop
            }
            let spins = self.spins
            load.set((context.diceCache.interactiveSymbolData(baseSymbol: dice.emoji, synchronous: synchronous) |> deliverOnMainQueue).start(next: { [weak self] data in
                guard let self, data.count >= 21 else { return }
                if let bytes = data[1].1 {
                    let policy: LottiePlayPolicy = value.jackpot && !played ? .onceEnd : .onceToFrame(1)
                    self.idle.set(LottieAnimation(compressed: bytes, key: LottieAnimationEntryKey(key: .media(data[1].2.id), size: size),
                                                  cachePurpose: .temporaryLZ4(.chat), playPolicy: policy, maximumFps: 30), reset: true)
                }
                if let bytes = data[2].1 {
                    self.pull.set(LottieAnimation(compressed: bytes, key: LottieAnimationEntryKey(key: .media(data[2].2.id), size: size),
                                                  cachePurpose: .temporaryLZ4(.chat), playPolicy: played ? .toEnd(from: .max) : .onceEnd, maximumFps: 30), reset: true)
                }
                for (i, index) in value.packIndex.enumerated() where i < spins.count && index < data.count {
                    let layer = spins[i]
                    guard let bytes = data[index].1 else { continue }
                    let animation = LottieAnimation(compressed: bytes, key: LottieAnimationEntryKey(key: .media(data[index].2.id), size: size),
                                                    cachePurpose: .temporaryLZ4(.chat), playPolicy: spinPolicy, maximumFps: 30)
                    if sent, let current = layer.animation {
                        current.triggerOn = (.first, { [weak layer] in layer?.set(animation, reset: true) }, {})
                    } else {
                        layer.set(animation, reset: true)
                    }
                    if sent {
                        animation.onFinish = {
                            parameters?.markDiceAsPlayed(parent)
                            if !played, value.is777, !parent.isIncoming(context.account, theme.bubbled) {
                                PlayConfetti(for: context.window)
                            }
                        }
                    }
                }
            }))
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
            let scale = System.backingScale
            still.display(chatMessageSlotSticker(postbox: context.account.postbox, value: value, scale: scale, size: size), arguments: arguments, cached: cachedSlot(value: value, arguments: arguments, scale: scale), cacheImage: { result in
                cacheSlot(result, value: value, arguments: arguments, scale: scale)
            })
            states.set(spins[0].state.start(next: { [weak self] state in
                guard let self else { return }
                switch state {
                case .playing:
                    self.still.layer.isHidden = true
                case .stoped:
                    if case .onceEnd = spinPolicy {
                        self.still.layer.isHidden = true
                    } else {
                        self.still.layer.isHidden = false
                    }
                default:
                    break
                }
            }))
        }
    }
}

enum ChatLoomDrawnStickerActions {
    private static let pendingPremiumPacks = NSHashTable<ChatCompactStickerItem>.weakObjects()

    static func activate(_ item: ChatCompactStickerItem) -> Bool {
        let parent = item.parent
        let context = item.context
        if item.isLockdownPlaceholder {
            confirmLockdownMediaReveal(parent, for: context.window, scope: .extended)
            return true
        }
        if let dice = item.media as? TelegramMediaDice {
            return activateDice(dice, item: item)
        }
        guard let file = item.media as? TelegramMediaFile else { return false }
        if pendingPremiumPacks.contains(item), let reference = file.stickerReference {
            pendingPremiumPacks.remove(item)
            let title: String?
            if case let .name(name) = reference { title = name } else { title = nil }
            LoomAppUI.toast(L.sticker.premiumClickInfo, title: title, for: context.window, callback: { _ in
                ChatMediaUIHooks.shared.showStickerPack(context, parent.id.peerId, [.stickers(reference)])
            })
            return true
        }
        if file.isPremiumSticker, !context.premiumIsBlocked {
            pendingPremiumPacks.add(item)
        }
        if file.isPremiumSticker, !file.noPremium, !context.premiumIsBlocked {
            player(for: item)?.playAgain()
            item.parameters?.runPremiumScreenEffect(parent)
            return true
        }
        if let reference = file.stickerReference, file.fileName != "telegram-animoji.tgs" {
            return ChatMediaUIHooks.shared.showStickerPack(context, parent.id.peerId, [.stickers(reference)])
        }
        guard let sticker = file.stickerText, !sticker.isEmpty else { return false }
        _ = (context.diceCache.animationEffect(for: sticker.emojiUnmodified) |> take(1) |> deliverOnMainQueue).start(next: { [weak item] files in
            guard let item else { return }
            if files.isEmpty || file.customEmojiText != nil {
                if let reference = file.emojiReference {
                    ChatMediaUIHooks.shared.showStickerPack(context, parent.id.peerId, [.emoji(reference)])
                }
            } else {
                item.parameters?.runEmojiScreenEffect(sticker)
            }
            player(for: item)?.playAgain()
        })
        return true
    }

    static func player(for item: ChatCompactStickerItem) -> (any ChatDrawnStickerPlayer)? {
        list(for: item)?.drawnStickerPlayer(for: item)
    }

    private static func list(for item: ChatCompactStickerItem) -> ChatLoomHistoryList? {
        ((item.owner as? ChatLoomHistoryModel)?.surface as? ChatLoomHistoryListHost)?.list
    }

    private static func activateDice(_ dice: TelegramMediaDice, item: ChatCompactStickerItem) -> Bool {
        let context = item.context
        guard let peer = item.peer, peer.canSendMessage(item.chatInteraction.mode.isThreadMode, media: item.parent.media.first),
              let anchor = list(for: item)?.drawnMediaAnchor(for: item) else { return false }
        let interaction = item.chatInteraction
        if dice.emoji == diceSymbol, case let .available(info) = context.emojiGameInfo {
            let text = L.diceRoll.yourStake(formatCurrencyAmount(info.previousStake, currency: TON).prettyCurrencyNumber)
            LoomTooltip.show(at: .init(view: anchor.view, rect: anchor.rect), text: text, markdown: true, openLink: { [weak interaction] _ in interaction?.diceRoll() },
                    button: (L.chat.emojiSend, { [weak interaction] in
                        if info.previousStake > 0 {
                            interaction?.sendDiceWithStake(info.previousStake)
                        } else {
                            interaction?.sendPlainText(dice.emoji)
                        }
                    }), offset: NSMakePoint(0, -30))
        } else {
            let text: String
            switch dice.emoji {
            case diceSymbol: text = L.chat.emojiDiceResultNew
            case dartSymbol: text = L.chat.emojiDartResultNew
            default: text = L.chat.emojiDefResultNew(dice.emoji)
            }
            LoomTooltip.show(at: .init(view: anchor.view, rect: anchor.rect), text: text, openLink: LinkHooks.shared.globalLinkExecutor().processURL,
                    button: (L.chat.emojiSend, { [weak interaction] in interaction?.sendPlainText(dice.emoji) }),
                    offset: NSMakePoint(0, -30))
        }
        return true
    }
}
