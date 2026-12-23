import HostedRows
import LoomUI
import SwiftSignalKit
import TelegramCore
import Postbox
import PlatformServices
import TelegramMedia
import TelegramMediaResources
import FoundationUtils
import LocalAnimations
import SceneEffects
import TelegramContext
import Strings
import TelegramTheme

enum ChatScreenEffectMode {
    case effect
    case reaction(MessageReaction.Reaction)
}

private func effectAnimation(_ data: Data, key: String, size: NSSize, mirror: Bool) -> LottieAnimation {
    return LottieAnimation(compressed: data, key: .init(key: .bundle(key), size: size, backingScale: Int(System.backingScale), mirror: mirror), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
}

public final class EmojiScreenEffect {
    fileprivate let context: any AccountContextProtocol
    fileprivate let takeTableItem: (MessageId) -> (any ChatHistoryMessageRow)?
    public fileprivate(set) var scrollUpdater: TableScrollListener!
    var screenEffectRect: ((any ChatHistoryMessageRow, ChatScreenEffectMode) -> NSRect?)?
    var drawnStickerPlayer: ((HostedRowItem) -> (any ChatDrawnStickerPlayer)?)?

    private func drawnEffectRect(_ item: (any ChatHistoryMessageRow)?, mode: ChatScreenEffectMode) -> NSRect? {
        guard let item, item.view == nil else { return nil }
        return screenEffectRect?(item, mode)
    }

    private var dataDisposable: DisposableDict<MessageId> = DisposableDict()
    private var reactionDataDisposable: DisposableDict<MessageId> = DisposableDict()
    private var largeReactionCenterDisposable: DisposableDict<MessageId> = DisposableDict()
    
    private let limit: Int = 5
    
    struct Key : Hashable {
        enum Mode : Equatable, Hashable {
            case effect(Bool)
            case reaction(MessageReaction.Reaction)
            case largeReaction(MessageReaction.Reaction, mirror: Bool, centered: Bool)
            case largeReactionCenter(MessageReaction.Reaction)
            case reactionCenter(MessageReaction.Reaction)
        }
        let messageId: MessageId
        let timestamp: TimeInterval
        let isIncoming: Bool
        let mode: Mode
        
        var screenMode: ChatScreenEffectMode {
            switch self.mode {
            case let .reaction(value), let .largeReaction(value, _, _), let .largeReactionCenter(value), let .reactionCenter(value):
                return .reaction(value)
            case .effect:
                return .effect
            }
        }
    }
    
    struct Value {
        let effect: EmojiAnimationEffect
        let index: Int
        let emoji: String?
        let mirror: Bool
        let key: Key
        var onRemove: (() -> Void)? = nil
        var collapse: (() -> Void)? = nil
    }
    
    private var animations:[Key: Value] = [:]
    
    private var enqueuedToServer:[Value] = []
    private var enqueuedToEnjoy:[Value] = []
    
    private var enjoyTimer: SwiftSignalKit.Timer?

    private var timers:[MessageId : SwiftSignalKit.Timer] = [:]
    
    
    
    public convenience init(context: any AccountContextProtocol, takeTableItem: @escaping (MessageId) -> HostedRowItem?) {
        self.init(context: context, takeHistoryItem: { takeTableItem($0) as? any ChatHistoryMessageRow })
    }

    init(context: any AccountContextProtocol, takeHistoryItem: @escaping (MessageId) -> (any ChatHistoryMessageRow)?) {
        self.context = context
        self.takeTableItem = takeHistoryItem
        self.scrollUpdater = .init(dispatchWhenVisibleRangeUpdated: false, { [weak self] position in
            self?.updateScroll()
        })
    }
    
    private func checkItem(_ item: HostedRowItem, _ messageId: MessageId, with emoji: String) -> Bool {
        if let item = item as? ChatHistoryMessageRow, item.message?.text.withoutColorizer == emoji.withoutColorizer {
            if messageId.peerId.namespace == Namespaces.Peer.CloudUser {
                return context.sharedContext.baseSettings.bigEmoji
            }
        }
        return false
    }
    
    private func updateScroll() {
        var outOfBounds: Set<Key> = Set()
        for (key, animation) in animations {
            let animationView = animation.effect
            guard let rect = drawnEffectRect(takeTableItem(key.messageId), mode: key.screenMode) else {
                outOfBounds.insert(key)
                continue
            }
            var point = animationView.view.convert(NSMakePoint(rect.minX, rect.maxY), from: nil)
            let subSize = animationView.animationSize - rect.size

            switch key.mode {
            case let .effect(isPremium):
                if !animation.mirror {
                    point.x -= subSize.width
                }
                point.y -= subSize.height / 2

                if isPremium {
                    point.x += animation.mirror ? -18 : 18
                    point.y -= 10
                } else {
                    point.x -= 10
                    point.y -= 5
                }
            case .reaction, .largeReactionCenter, .reactionCenter:
                point.x -= subSize.width / 2
                point.y -= subSize.height / 2
            case let .largeReaction(_, mirror, centered):
                point.x -= subSize.width / 2
                point.y -= subSize.height / 2
                if !centered {
                    point.x += (mirror ? 1 : -1) * animationView.animationSize.width * 0.3
                }
            }
            animationView.updatePoint(point)
        }
        for key in outOfBounds {
            self.deinitAnimation(key: key, animated: true)
        }
    }
    
    deinit {
        dataDisposable.dispose()
        reactionDataDisposable.dispose()
        largeReactionCenterDisposable.dispose()
        let animations = self.animations
        for animation in animations {
            deinitAnimation(key: animation.key, animated: false)
        }
    }
    private func isLimitExceed(_ messageId: MessageId) -> Bool {
        let onair = animations.filter { $0.key.messageId == messageId }
        let last = onair.max(by: { $0.key.timestamp < $1.key.timestamp })
        if let last = last {
            if Date().timeIntervalSince1970 - last.key.timestamp < 0.2 {
                return true
            }
        }
        return onair.count >= limit
    }
    
    
    func addAnimation(_ emoji: String, mirror: Bool, isIncoming: Bool, messageId: MessageId, animationSize: NSSize, viewFrame: NSRect, for parentView: PlatformHost) {
        
        if context.isLite(.emoji_effects) {
            return
        }
        
        if !isLimitExceed(messageId), let item = takeTableItem(messageId), checkItem(item, messageId, with: emoji) {
            let signal: Signal<LottieAnimation?, NoError> = context.diceCache.animationEffect(for: emoji.emojiUnmodified)
            |> map { value -> LottieAnimation? in
                guard let random = value.randomElement(), let data = random.1 else { return nil }
                return effectAnimation(data, key: "_effect_\(emoji)_\(random.2.fileId)", size: animationSize, mirror: mirror)
            }
            |> deliverOnMainQueue
            
            dataDisposable.set(signal.start(next: { [weak self, weak parentView] animation in
                if let animation = animation, let parentView = parentView {
                    self?.initAnimation(.builtin(animation), mode: .effect(false), emoji: emoji, mirror: mirror, isIncoming: isIncoming, messageId: messageId, animationSize: animationSize, viewFrame: viewFrame, parentView: parentView)
                }
            }), forKey: messageId)
        } else {
            dataDisposable.set(nil, forKey: messageId)
        }
    }
    
    func addPremiumEffect(mirror: Bool, isIncoming: Bool, messageId: MessageId, viewFrame: NSRect, for parentView: PlatformHost) {
        
        let context = self.context
        let onair = animations.filter { $0.key.messageId == messageId }

        if context.isLite(.emoji_effects) {
            return
        }
        
        if onair.isEmpty, let item = takeTableItem(messageId) {
            let signal: Signal<(LottieAnimation, String)?, NoError>
            let size = item.historyEffectContentSize
            let messageEffect = item.historyMessageEffect
            let animationSize = messageEffect != nil ? NSMakeSize(200, 200) : NSMakeSize(size.width * 1.5, size.height * 1.5)
            let mediaBox = context.account.postbox.mediaBox
            let loadEffect: (TelegramMediaResource, TelegramMediaFile) -> Signal<(LottieAnimation, String)?, NoError> = { resource, file in
                return mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1) |> map { data in
                    return data.read().map { data in
                        (effectAnimation(data, key: "_prem_effect_\(file.fileId.id)", size: animationSize, mirror: mirror), file.stickerText ?? "")
                    }
                }
            }
            if let messageEffect {
                let sticker = messageEffect.effectSticker._parse()
                let animation = messageEffect.effectAnimation?._parse()
                if let resource = animation?.resource ?? sticker.premiumEffect?.resource {
                    signal = loadEffect(resource, animation ?? sticker)
                    let _ = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .file, reference: MediaResourceReference.standalone(resource: resource)).start()
                } else {
                    signal = .single(nil)
                }
            } else {
                signal = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
                |> mapToSignal { message in
                    guard let file = message?._asMessage().anyMedia as? TelegramMediaFile, let effect = file.premiumEffect else { return .single(nil) }
                    return loadEffect(effect.resource, file)
                }
            }

            dataDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self, weak parentView] values in
                if let animation = values?.0, let emoji = values?.1, let parentView = parentView {
                    self?.initAnimation(.builtin(animation), mode: .effect(true), emoji: emoji, mirror: mirror, isIncoming: isIncoming, messageId: messageId, animationSize: animationSize, viewFrame: viewFrame, parentView: parentView)
                }
            }), forKey: messageId)
        } else {
            dataDisposable.set(nil, forKey: messageId)
        }
    }
    
    public func addReactionAnimation(_ value: MessageReaction.Reaction, index _: Int?, messageId: MessageId, animationSize initialAnimationSize: NSSize, isLarge: Bool = false, viewFrame: NSRect, for parentView: PlatformHost) {
        
        let context = self.context
        
        if context.isLite(.emoji_effects) {
            return
        }
        
        let mode: Key.Mode
        let mirror: Bool
        let animationSize: NSSize
        if isLarge, value != .stars {
            let item = takeTableItem(messageId)
            let reactionFrame = drawnEffectRect(item, mode: .reaction(value)).map { parentView.rect($0, fromHost: nil) }
            mirror = (reactionFrame?.midX ?? 0) < parentView.bounds.width / 2
            mode = .largeReaction(value, mirror: mirror, centered: false)
            animationSize = NSMakeSize(initialAnimationSize.width * 4, initialAnimationSize.height * 4)
            addLargeReactionCenter(value, messageId: messageId, animationSize: NSMakeSize(initialAnimationSize.width * 1.5, initialAnimationSize.height * 1.5), viewFrame: viewFrame, for: parentView)
        } else {
            mirror = false
            mode = .reaction(value)
            animationSize = initialAnimationSize
        }

        let play: (EmojiAnimationEffect.Source, Key.Mode, NSSize) -> Void = { [weak self, weak parentView] source, mode, size in
            guard let parentView else { return }
            self?.initAnimation(source, mode: mode, emoji: nil, mirror: false, isIncoming: false, messageId: messageId, animationSize: size, viewFrame: viewFrame, parentView: parentView)
        }

        let signal: Signal<LottieAnimation?, NoError>
        switch value {
        case let .custom(fileId):
            
            signal = combineLatest(context.reactions.stateValue |> take(1), context.inlinePacksContext.load(fileId: fileId)) |> map { state, file in
                return state?.reactions.first(where: {
                    $0.value.string == file?.customEmojiText
                })
            }
             |> mapToSignal { reaction -> Signal<MediaResourceData?, NoError> in
                 if let file = isLarge ? reaction?.effectAnimation._parse() : reaction?.aroundAnimation?._parse() {
                    return context.account.postbox.mediaBox.resourceData(file.resource)
                    |> map { $0.complete ? $0 : nil }
                    |> take(1)
                } else {
                    return .single(nil)
                }
            } |> map { resource in
                return resource?.read().map { effectAnimation($0, key: "_reaction_\(isLarge ? "l" : "e")_\(value)", size: animationSize, mirror: mirror) }
            } |> deliverOnMainQueue
            
        case .builtin:
            signal = context.reactions.stateValue |> take(1)
            |> mapToSignal { state -> Signal<MediaResourceData, NoError> in
                guard let reaction = state?.reactions.first(where: { $0.value == value }),
                      let file = isLarge ? reaction.effectAnimation._parse() : reaction.aroundAnimation?._parse() else { return .complete() }
                return context.account.postbox.mediaBox.resourceData(file.resource)
                |> filter { $0.complete }
                |> take(1)
            } |> map { data in
                return data.read().map { effectAnimation($0, key: "_reaction_\(isLarge ? "l" : "e")_\(value)", size: animationSize, mirror: mirror) }
            } |> deliverOnMainQueue
            
        case .stars:
            let files = [LocalAnimatedSticker.premium_reaction_effect_1.file,
                         LocalAnimatedSticker.premium_reaction_effect_2.file,
                         LocalAnimatedSticker.premium_reaction_effect_3.file,
                         LocalAnimatedSticker.premium_reaction_effect_4.file,
                         LocalAnimatedSticker.premium_reaction_effect_5.file]
            
            signal = .single(files.randomElement()!) |> map { file in
                guard let path = (file.resource as? LocalBundleResource)?.path else { return nil }
                let resource = MediaResourceData(path: path, offset: 0, size: 0, complete: true)
                return resource.read().map { effectAnimation($0, key: "_reaction_e_\(resource.storagePath.hashValue)", size: animationSize, mirror: false) }
            } |> deliverOnMainQueue
            
        }
        reactionDataDisposable.set(signal.start(next: { [weak parentView] animation in
            if let animation {
                play(.builtin(animation), mode, animationSize)
            } else if case let .custom(fileId) = value, let parentView {
                let animationSize = isLarge ? animationSize : NSMakeSize(animationSize.width * 2, animationSize.height * 2)
                if let effect = CustomReactionEffect(frame: animationSize.bounds, context: context, fileId: fileId, style: .inlinePattern(mirrored: viewFrame.midX < parentView.bounds.width / 2)) {
                    play(.custom(effect), isLarge ? .largeReaction(value, mirror: mirror, centered: true) : mode, animationSize)
                }
            }
        }), forKey: messageId)
    }

    func playDrawnReactionCenter(_ reaction: ChatReactionsLayout.Reaction, in parent: PlatformHost, started: (() -> Void)? = nil, finished: (() -> Void)? = nil) {
        guard !context.isLite(.emoji_effects), let file = reaction.effectFile else { return }
        let value = reaction.value.value
        let messageId = reaction.message.id
        let iconWidth = reaction.presentation.reactionSize.width
        let width = value == .stars ? iconWidth + 4 : iconWidth * 2
        let size = CGSize(width: width, height: width)
        let data: Signal<Data?, NoError>
        if let bundle = file.resource as? LocalBundleResource, let path = bundle.path {
            data = .single(try? Data(contentsOf: URL(fileURLWithPath: path)))
        } else {
            data = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: true)
            |> filter { $0.complete }
            |> take(1)
            |> map { $0.read() }
        }
        let frames = data |> map { data in
            data.map { LottieAnimation(compressed: $0, key: .init(key: .bundle("drawn-reaction-center-\(value)"), size: size),
                                       cachePurpose: .none, playPolicy: .once) }
        } |> deliverOnMainQueue
        largeReactionCenterDisposable.set(frames.start(next: { [weak self, weak parent] animation in
            guard let self, let parent, let animation else { return }
            started?()
            self.initAnimation(.builtin(animation), mode: .reactionCenter(value), emoji: nil, mirror: false,
                               isIncoming: false, messageId: messageId, animationSize: size, viewFrame: parent.bounds, parentView: parent, onRemove: finished)
        }), forKey: messageId)
    }

    private func addLargeReactionCenter(_ value: MessageReaction.Reaction, messageId: MessageId, animationSize: NSSize, viewFrame: NSRect, for parentView: PlatformHost) {
        let context = self.context
        let file: Signal<TelegramMediaFile?, NoError>
        switch value {
        case .builtin:
            file = context.reactions.stateValue |> take(1) |> map {
                return $0?.reactions.first(where: { $0.value == value })?.activateAnimation._parse()
            }
        case let .custom(fileId):
            file = context.inlinePacksContext.load(fileId: fileId) |> take(1) |> map { file in
                return file?.isAnimatedSticker == true ? file : nil
            }
        case .stars:
            return
        }
        let signal: Signal<LottieAnimation?, NoError> = file
        |> mapToSignal { file -> Signal<MediaResourceData, NoError> in
            guard let file else { return .complete() }
            return context.account.postbox.mediaBox.resourceData(file.resource)
            |> filter { $0.complete }
            |> take(1)
        } |> map { data in
            return data.read().map { effectAnimation($0, key: "_reaction_c_\(value)", size: animationSize, mirror: false) }
        } |> deliverOnMainQueue

        largeReactionCenterDisposable.set(signal.start(next: { [weak self, weak parentView] animation in
            if let animation, let parentView {
                self?.initAnimation(.builtin(animation), mode: .largeReactionCenter(value), emoji: nil, mirror: false, isIncoming: false, messageId: messageId, animationSize: animationSize, viewFrame: viewFrame, parentView: parentView)
            }
        }), forKey: messageId)
    }

    private func collapseLargeReactionCenter(_ key: Key) {
        guard var value = animations[key], let collapse = value.collapse else {
            return
        }
        value.collapse = nil
        animations[key] = value
        collapse()
    }
    
    private func deinitAnimation(key: Key, animated: Bool) {
        let value = animations.removeValue(forKey: key)
        value?.onRemove?()
        if let view = value?.effect.view {
            performSubviewRemoval(view, animated: animated)
        }
        if case let .largeReaction(reaction, _, _) = key.mode, case .custom = reaction {
            let centers = animations.keys.filter {
                $0.messageId == key.messageId && $0.mode == .largeReactionCenter(reaction)
            }
            for center in centers {
                collapseLargeReactionCenter(center)
            }
        }
        enqueuedToServer.removeAll(where: { $0.key == key })
        enqueuedToEnjoy.removeAll(where: { $0.key == key })
    }
    
    func removeAll() {
        dataDisposable.dispose()
        dataDisposable = DisposableDict()
        reactionDataDisposable.dispose()
        reactionDataDisposable = DisposableDict()
        largeReactionCenterDisposable.dispose()
        largeReactionCenterDisposable = DisposableDict()
        enjoyTimer?.invalidate()
        enjoyTimer = nil
        for timer in timers.values {
            timer.invalidate()
        }
        timers.removeAll()
        enqueuedToServer.removeAll()
        enqueuedToEnjoy.removeAll()
        let animations = self.animations
        for animation in animations {
            deinitAnimation(key: animation.key, animated: false)
        }
    }
    
    private func initAnimation(_ animation: EmojiAnimationEffect.Source, mode: EmojiScreenEffect.Key.Mode, emoji: String?, mirror: Bool, isIncoming: Bool, messageId: MessageId, animationSize: NSSize, viewFrame: NSRect, parentView: PlatformHost, onRemove: (() -> Void)? = nil) {
        
        
        let tableItem = takeTableItem(messageId)
        tableItem.flatMap { drawnStickerPlayer?($0) }?.playAgain()
        
        let key: Key = .init(messageId: messageId, timestamp: Date().timeIntervalSince1970, isIncoming: isIncoming, mode: mode)
        
        switch animation {
        case let .builtin(animation):
            animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak self] in
                self?.deinitAnimation(key: key, animated: true)
            }, {})
        case let .custom(animation):
            animation.triggerOnFinish = { [weak self] in
                self?.deinitAnimation(key: key, animated: true)
            }
        }
       
        
        guard let effect = EmojiAnimationEffect(context: context, animation: animation, animationSize: animationSize, animationPoint: .zero, frameRect: viewFrame) else {
            onRemove?()
            return
        }

        parentView.attachSlot(effect.view, below: nil)
        
        var value: Value = .init(effect: effect, index: 1, emoji: emoji, mirror: mirror, key: key, onRemove: onRemove)

        if case let .largeReactionCenter(reactionValue) = mode, case let .builtin(lottie) = animation, let rect = drawnEffectRect(takeTableItem(messageId), mode: .reaction(reactionValue)) {
            let iconScale = max(rect.width, 1) / animationSize.width
            effect.animateContentScale(from: iconScale, to: 1, duration: 0.35, spring: true)
            value.collapse = { [weak self, weak effect] in
                effect?.animateContentScale(from: 1, to: iconScale, duration: 0.25, completion: { _ in
                    self?.deinitAnimation(key: key, animated: false)
                })
            }
            lottie.triggerOn = (LottiePlayerTriggerFrame.last, { [weak self] in
                self?.collapseLargeReactionCenter(key)
            }, {})
        }
        animations[key] = value
        
        updateScroll()
        if !isIncoming {
            self.enqueuedToServer.append(value)
        } else {
            self.enqueuedToEnjoy.append(value)
        }
        self.enqueueToServer()
        self.enqueueToEnjoy()
    }
    
    private func enqueueToEnjoy() {
        if enjoyTimer == nil, !enqueuedToEnjoy.isEmpty {
            enjoyTimer = .init(timeout: 1.0, repeat: false, completion: { [weak self] in
                self?.performEnjoyAction()
            }, queue: .mainQueue())
            enjoyTimer?.start()
        }
    }
    
    private func performEnjoyAction() {
        self.enjoyTimer = nil
        
        var exists:Set<MessageId> = Set()
        for value in enqueuedToEnjoy {
            if !exists.contains(value.key.messageId), let emoji = value.emoji {
                context.account.updateLocalInputActivity(peerId: PeerActivitySpace(peerId: value.key.messageId.peerId, category: .global), activity: .seeingEmojiInteraction(emoticon: emoji), isPresent: true)
                exists.insert(value.key.messageId)
            }
        }
        self.enqueuedToEnjoy.removeAll()
    }
    
    private func enqueueToServer() {
        let outgoing = self.enqueuedToServer
        let msgIds:[MessageId] = outgoing.map { $0.key.messageId }.uniqueElements
 
        for msgId in msgIds {
            if self.timers[msgId] == nil {
                self.timers[msgId] = .init(timeout: 1, repeat: false, completion: { [weak self] in
                    self?.performServerActions(for: msgId)
                }, queue: .mainQueue())
                self.timers[msgId]?.start()
            }
        }
    }
    
    private func performServerActions(for msgId: MessageId) {
        let values = self.enqueuedToServer.filter { $0.key.messageId == msgId }
        self.enqueuedToServer.removeAll(where: { $0.key.messageId == msgId })
        self.timers.removeValue(forKey: msgId)
        if !values.isEmpty {
            let value = values.min(by: { $0.key.timestamp < $1.key.timestamp })!
            let animations:[EmojiInteraction.Animation] = values.map { current -> EmojiInteraction.Animation in
                .init(index: current.index, timeOffset: Float((current.key.timestamp - value.key.timestamp)))
            }.sorted(by: { $0.timeOffset < $1.timeOffset })
            
            if let emoji = value.emoji {
                context.account.updateLocalInputActivity(peerId: PeerActivitySpace(peerId: msgId.peerId, category: .global), activity: .interactingWithEmoji(emoticon: emoji, messageId: msgId, interaction: EmojiInteraction(animations: animations)), isPresent: true)
            }
        }
    }
}
