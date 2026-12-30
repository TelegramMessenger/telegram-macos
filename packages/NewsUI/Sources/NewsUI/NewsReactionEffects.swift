import Foundation
import LoomUI
import PlatformServices
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils
import FoundationUtils

enum NewsReactionEffects {
    static func play(context: any AccountContextProtocol, landing: NewsReactionLanding) {
        guard !context.isLite(.emoji_effects) else { return landing.landed() }
        guard let window = landing.window as? HandlerWindow,
              let flight = NewsReactionGeometry.flight(from: landing.from, to: landing.icon, reduced: NewsMorphMotion.reducesMotion,
                                                        sameWindow: window === context.hostWindow, convert: { window.convertFromScreen(context.hostWindow.convertToScreen($0)) }),
              let layer = flightLayer(context: context, reaction: landing.reaction, side: landing.icon.width) else {
            land(context: context, landing: landing, flew: false)
            return
        }
        landing.conceal(true)
        _ = window.fly(layer, from: flight.start, to: flight.end) { _ in
            land(context: context, landing: landing, flew: true)
        }
    }

    private static func flightLayer(context: any AccountContextProtocol, reaction: MessageReaction.Reaction, side: CGFloat) -> InlineStickerItemLayer? {
        switch reaction {
        case .builtin:
            guard let available = context.reactions.available?.reactions.first(where: { $0.value == reaction }) else { return nil }
            let file = (available.centerAnimation ?? available.selectAnimation)._parse()
            return InlineStickerItemLayer(account: context.account, file: file, size: CGSize(width: side * 2, height: side * 2), playPolicy: .framesCount(1))
        case let .custom(fileId):
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: CGSize(width: side + 3, height: side + 3))
        case .stars:
            return nil
        }
    }

    private static func land(context: any AccountContextProtocol, landing: NewsReactionLanding, flew: Bool) {
        landing.landed()
        guard !NewsMorphMotion.reducesMotion, let content = landing.window.contentHost else {
            landing.conceal(false)
            return
        }
        if flew {
            Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        }
        playCenter(context: context, landing: landing, content: content)
        playAround(context: context, landing: landing, content: content)
    }

    private static func place(_ effect: EmojiAnimationEffect, icon: CGRect) {
        effect.updatePoint(NewsReactionGeometry.origin(icon: icon, animation: effect.animationSize) {
            effect.view.point($0, fromHost: nil)
        })
    }

    private static func playCenter(context: any AccountContextProtocol, landing: NewsReactionLanding, content: PlatformHost) {
        let value = landing.reaction
        guard case .builtin = value, let file = context.reactions.available?.reactions.first(where: { $0.value == value })?.centerAnimation?._parse() else {
            landing.conceal(false)
            return
        }
        let size = CGSize(width: landing.icon.width * 2, height: landing.icon.height * 2)
        let data = context.engine.resources.data(resource: EngineMediaResource(file.resource), attemptSynchronously: true)
            |> filter { $0.isComplete }
            |> take(1)
            |> map { $0.read() }
            |> timeout(1.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue
        _ = data.startStandalone(next: { [weak content] data in
            guard let content, let data, content.hostWindow != nil, !NewsMorphMotion.reducesMotion else {
                landing.conceal(false)
                return
            }
            let animation = LottieAnimation(compressed: data, key: .init(key: .bundle("drawn-reaction-center-\(value)"), size: size), cachePurpose: .none, playPolicy: .once)
            guard let effect = EmojiAnimationEffect(context: context, animation: .builtin(animation), animationSize: size, animationPoint: .zero, frameRect: content.bounds) else {
                landing.conceal(false)
                return
            }
            let view = effect.view
            var finished = false
            let finish: () -> Void = { [weak view] in
                guard !finished else { return }
                finished = true
                view?.removeFromSuperview()
                landing.conceal(false)
            }
            animation.triggerOn = (LottiePlayerTriggerFrame.last, finish, {})
            content.attachSlot(view, below: nil)
            place(effect, icon: landing.icon)
            landing.conceal(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: finish)
        })
    }

    private static func playStarsAround(context: any AccountContextProtocol, landing: NewsReactionLanding, content: PlatformHost, animationSize: CGSize) {
        let effects: [LocalAnimatedSticker] = [.premium_reaction_effect_1, .premium_reaction_effect_2, .premium_reaction_effect_3, .premium_reaction_effect_4, .premium_reaction_effect_5]
        guard let effect = effects.randomElement() else { return }
        Queue.concurrentDefaultQueue().async {
            guard let data = effect.data else { return }
            Queue.mainQueue().async { [weak content] in
                guard let content, content.hostWindow != nil, !NewsMorphMotion.reducesMotion else { return }
                let animation = LottieAnimation(compressed: data, key: .init(key: .bundle("_reaction_e_\(effect.rawValue)"), size: animationSize, backingScale: System.backingScale.animationScale, mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
                playOnce(context: context, animation, size: animationSize, icon: landing.icon, content: content)
            }
        }
    }

    private static func playOnce(context: any AccountContextProtocol, _ animation: LottieAnimation, size: CGSize, icon: CGRect, content: PlatformHost) {
        guard let effect = EmojiAnimationEffect(context: context, animation: .builtin(animation), animationSize: size, animationPoint: .zero, frameRect: content.bounds) else {
            return
        }
        let view = effect.view
        animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak view] in view?.removeFromSuperview() }, {})
        content.attachSlot(view, below: nil)
        place(effect, icon: icon)
    }

    private static func playAround(context: any AccountContextProtocol, landing: NewsReactionLanding, content: PlatformHost) {
        let value = landing.reaction
        let animationSize = CGSize(width: 80, height: 80)
        let mirrored = landing.icon.midX < content.bounds.width / 2
        let reaction: Signal<AvailableReactions.Reaction?, NoError>
        switch value {
        case .builtin:
            reaction = context.reactions.stateValue |> take(1) |> map { $0?.reactions.first(where: { $0.value == value }) }
        case let .custom(fileId):
            reaction = combineLatest(context.reactions.stateValue |> take(1), context.inlinePacksContext.load(fileId: fileId) |> take(1)) |> map { state, file in
                state?.reactions.first(where: { $0.value.string == file?.customEmojiText })
            }
        case .stars:
            playStarsAround(context: context, landing: landing, content: content, animationSize: animationSize)
            return
        }
        let animation = reaction |> mapToSignal { reaction -> Signal<LottieAnimation?, NoError> in
            guard let file = reaction?.aroundAnimation?._parse() else { return .single(nil) }
            return context.engine.resources.data(resource: EngineMediaResource(file.resource))
                |> filter { $0.isComplete }
                |> take(1)
                |> map { data in
                    data.read().map { LottieAnimation(compressed: $0, key: .init(key: .bundle("_reaction_e_\(value)"), size: animationSize, backingScale: System.backingScale.animationScale, mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd) }
                }
        } |> timeout(2.0, queue: .mainQueue(), alternate: .single(nil)) |> deliverOnMainQueue
        _ = animation.startStandalone(next: { [weak content] animation in
            guard let content, content.hostWindow != nil, !NewsMorphMotion.reducesMotion else { return }
            if let animation {
                playOnce(context: context, animation, size: animationSize, icon: landing.icon, content: content)
            } else if case let .custom(fileId) = value {
                let size = CGSize(width: animationSize.width * 2, height: animationSize.height * 2)
                guard let effect = CustomReactionEffect(frame: size.bounds, context: context, fileId: fileId, style: .inlinePattern(mirrored: mirrored)) else {
                    return
                }
                guard let emoji = EmojiAnimationEffect(context: context, animation: .custom(effect), animationSize: size, animationPoint: .zero, frameRect: content.bounds) else {
                    return
                }
                let view = emoji.view
                effect.triggerOnFinish = { [weak view] in view?.removeFromSuperview() }
                content.attachSlot(view, below: nil)
                place(emoji, icon: landing.icon)
            }
        })
    }
}
