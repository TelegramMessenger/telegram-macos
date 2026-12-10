import Cocoa
import InlineStickerLayer
import InlineStickers
import LocalAnimations
import Postbox
import Reactions
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils
import TGUIKit

public enum NewsReactionEffects {
    public static func play(context: any AccountContextProtocol, landing: NewsReactionLanding) {
        guard let window = landing.window as? Window, let from = landing.from, let layer = flightLayer(context: context, reaction: landing.reaction, side: landing.icon.width) else {
            land(context: context, landing: landing, flew: false)
            return
        }
        let source: NSRect
        if window === context.window {
            source = from
        } else {
            source = window.convertFromScreen(context.window.convertToScreen(from))
        }
        landing.conceal(true)
        parabollicReactionAnimation(layer, fromPoint: NSPoint(x: source.midX, y: source.midY), toPoint: NSPoint(x: landing.icon.midX, y: landing.icon.midY), window: window, completion: { _ in
            land(context: context, landing: landing, flew: true)
        }, duration: 0.2)
    }

    private static func flightLayer(context: any AccountContextProtocol, reaction: MessageReaction.Reaction, side: CGFloat) -> InlineStickerItemLayer? {
        switch reaction {
        case .builtin:
            guard let available = context.reactions.available?.reactions.first(where: { $0.value == reaction }) else { return nil }
            let file = (available.centerAnimation ?? available.selectAnimation)._parse()
            return InlineStickerItemLayer(account: context.account, file: file, size: NSMakeSize(side * 2, side * 2), playPolicy: .framesCount(1))
        case let .custom(fileId):
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: NSMakeSize(side + 3, side + 3))
        case .stars:
            return nil
        }
    }

    private static func land(context: any AccountContextProtocol, landing: NewsReactionLanding, flew: Bool) {
        landing.landed()
        guard let content = landing.window.contentView else {
            landing.conceal(false)
            return
        }
        if flew {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        }
        playCenter(context: context, landing: landing, content: content)
        playAround(context: context, landing: landing, content: content)
    }

    private static func place(_ view: EmojiAnimationEffectView, icon: NSRect) {
        var point = view.convert(NSMakePoint(icon.minX, icon.maxY), from: nil)
        point.x -= (view.animationSize.width - icon.width) / 2
        point.y -= (view.animationSize.height - icon.height) / 2
        view.updatePoint(point, transition: .immediate)
    }

    private static func playCenter(context: any AccountContextProtocol, landing: NewsReactionLanding, content: NSView) {
        let value = landing.reaction
        guard case .builtin = value, let file = context.reactions.available?.reactions.first(where: { $0.value == value })?.centerAnimation?._parse() else {
            landing.conceal(false)
            return
        }
        let size = NSMakeSize(landing.icon.width * 2, landing.icon.height * 2)
        let data = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: true)
            |> filter { $0.complete }
            |> take(1)
            |> map { $0.read() }
            |> timeout(1.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue
        _ = data.startStandalone(next: { [weak content] data in
            guard let content, let data, content.window != nil else {
                landing.conceal(false)
                return
            }
            let animation = LottieAnimation(compressed: data, key: .init(key: .bundle("drawn-reaction-center-\(value)"), size: size), cachePurpose: .none, playPolicy: .once, metalSupport: false)
            let view = EmojiAnimationEffectView(animation: .builtin(animation), animationSize: size, animationPoint: .zero, frameRect: content.bounds)
            var finished = false
            let finish: () -> Void = { [weak view] in
                guard !finished else { return }
                finished = true
                view?.removeFromSuperview()
                landing.conceal(false)
            }
            animation.triggerOn = (LottiePlayerTriggerFrame.last, finish, {})
            content.addSubview(view)
            place(view, icon: landing.icon)
            landing.conceal(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: finish)
        })
    }

    private static func playStarsAround(landing: NewsReactionLanding, content: NSView, animationSize: NSSize) {
        let effects: [LocalAnimatedSticker] = [.premium_reaction_effect_1, .premium_reaction_effect_2, .premium_reaction_effect_3, .premium_reaction_effect_4, .premium_reaction_effect_5]
        guard let effect = effects.randomElement() else { return }
        Queue.concurrentDefaultQueue().async {
            guard let data = effect.data else { return }
            Queue.mainQueue().async { [weak content] in
                guard let content, content.window != nil else { return }
                let animation = LottieAnimation(compressed: data, key: .init(key: .bundle("_reaction_e_\(effect.rawValue)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
                let view = EmojiAnimationEffectView(animation: .builtin(animation), animationSize: animationSize, animationPoint: .zero, frameRect: content.bounds)
                animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak view] in view?.removeFromSuperview() }, {})
                content.addSubview(view)
                place(view, icon: landing.icon)
            }
        }
    }

    private static func playAround(context: any AccountContextProtocol, landing: NewsReactionLanding, content: NSView) {
        let value = landing.reaction
        let animationSize = NSMakeSize(80, 80)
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
            playStarsAround(landing: landing, content: content, animationSize: animationSize)
            return
        }
        let animation = reaction |> mapToSignal { reaction -> Signal<LottieAnimation?, NoError> in
            guard let file = reaction?.aroundAnimation?._parse() else { return .single(nil) }
            return context.account.postbox.mediaBox.resourceData(file.resource)
                |> filter { $0.complete }
                |> take(1)
                |> map { data in
                    data.read().map { LottieAnimation(compressed: $0, key: .init(key: .bundle("_reaction_e_\(value)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd) }
                }
        } |> timeout(2.0, queue: .mainQueue(), alternate: .single(nil)) |> deliverOnMainQueue
        _ = animation.startStandalone(next: { [weak content] animation in
            guard let content, content.window != nil else { return }
            if let animation {
                let view = EmojiAnimationEffectView(animation: .builtin(animation), animationSize: animationSize, animationPoint: .zero, frameRect: content.bounds)
                animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak view] in view?.removeFromSuperview() }, {})
                content.addSubview(view)
                place(view, icon: landing.icon)
            } else if case let .custom(fileId) = value {
                let size = NSMakeSize(animationSize.width * 2, animationSize.height * 2)
                let effect = CustomReactionEffectView(frame: size.bounds, context: context, fileId: fileId, style: .inlinePattern(mirrored: mirrored))
                let view = EmojiAnimationEffectView(animation: .custom(effect), animationSize: size, animationPoint: .zero, frameRect: content.bounds)
                effect.triggerOnFinish = { [weak view] in view?.removeFromSuperview() }
                content.addSubview(view)
                place(view, icon: landing.icon)
            }
        })
    }
}
