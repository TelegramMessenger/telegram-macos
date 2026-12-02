import Cocoa
import HostedRows
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import Reactions
import SceneEffects
import TelegramCore
import TGUIKit

extension ChatDrawnReactionLanding {
    static func candidates(updated: [(Int, HostedRowItem)], previous: (AnyHashable) -> HostedRowItem?) -> [Candidate] {
        var result: [Candidate] = []
        for (_, item) in updated {
            guard let layout = ChatLoomDrawnReactions.layout(item), let messageId = layout.reactions.first?.message.id,
                  layout.reactions.contains(where: { $0.value.isSelected }) else { continue }
            let before = ChatLoomDrawnReactions.layout(previous(item.stableId))?.reactions
            let values = before.flatMap { $0.first?.message.id == messageId ? $0.map { $0.value } : nil } ?? []
            for value in newlySelected(previous: values, next: layout.reactions.map { $0.value }) {
                result.append(Candidate(key: Key(messageId: messageId, value: value), stableId: item.stableId))
            }
        }
        return result
    }
}

enum ChatDrawnReactionConceal {
    static let key = "drawnReactionLanding.conceal"
    static let safety: CFTimeInterval = 4

    static func hide(_ layers: [CALayer]) {
        for layer in layers {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.toValue = 0
            animation.duration = safety
            animation.isRemovedOnCompletion = true
            layer.add(animation, forKey: key)
        }
    }

    static func show(_ layers: [CALayer]) {
        for layer in layers {
            layer.removeAnimation(forKey: key)
        }
    }
}

enum ChatDrawnReactionFlight {
    static func snapshot(of layers: [CALayer]) -> Any? {
        for layer in layers {
            if let contents = layer.contents {
                return contents
            }
            if let found = snapshot(of: layer.sublayers ?? []) {
                return found
            }
        }
        return nil
    }

    static func start(_ reaction: ChatReactionsLayout.Reaction, from source: NSRect, to target: NSRect, window: Window,
                      concealing icon: [CALayer], snapshot: Any?, isLarge: Bool, completion: @escaping () -> Void) -> () -> Void {
        let layer = reaction.getInlineLayer(reaction.mode)
        if layer.contents == nil, let snapshot {
            layer.contents = snapshot
            layer.contentsGravity = .resizeAspect
        }
        let handoff = icon.isEmpty ? nil : ChatReactionIconHandoff(hide: { ChatDrawnReactionConceal.hide(icon) },
                                                                    show: { ChatDrawnReactionConceal.show(icon) })
        let previousUpdate = layer.contentDidUpdate
        layer.contentDidUpdate = { image in
            previousUpdate?(image)
            DispatchQueue.main.async { handoff?.contentDidDraw() }
        }
        if layer.contents != nil { handoff?.contentDidDraw() }
        var finished = false
        let finish: () -> Bool = {
            guard !finished else { return false }
            finished = true
            handoff?.finish()
            layer.contentDidUpdate = previousUpdate
            return true
        }
        let overlay = parabollicReactionAnimation(layer, fromPoint: NSPoint(x: source.midX, y: source.midY), toPoint: NSPoint(x: target.midX, y: target.midY),
                                                  window: window, completion: { _ in
            if finish() { completion() }
        }, duration: isLarge ? 0.5 : 0.2)
        return {
            guard finish() else { return }
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
            overlay.removeFromSuperview()
        }
    }
}

extension ChatDrawnReactionLanding.Environment {
    static func live(reactions: Reactions, effects: EmojiScreenEffect, item: @escaping (AnyHashable) -> HostedRowItem?,
                     list: @escaping () -> ChatLoomHistoryList?) -> Self {
        func reaction(_ landing: ChatDrawnReactionLanding.Landing) -> ChatReactionsLayout.Reaction? {
            ChatLoomDrawnReactions.layout(item(landing.stableId))?.reactions.first {
                $0.value.value == landing.key.value && $0.message.id == landing.key.messageId
            }
        }
        return .init(
            take: { key in
                reactions.takeInteractive(key.messageId, reaction: key.value).map { ChatDrawnReactionLanding.Interactive(rect: $0.rect, isLarge: $0.isLarge) }
            },
            isSelected: { landing in
                reaction(landing)?.value.isSelected == true
            },
            locate: { landing in
                guard let row = item(landing.stableId), let list = list() else { return .unavailable }
                return list.drawnReactionLocation(for: row, value: landing.key.value)
            },
            fly: { landing, source, target, completion in
                guard let selected = reaction(landing), let row = item(landing.stableId), let list = list(),
                      let window = list.loomView?.window as? Window else { return nil }
                let iconLayers = list.drawnReactionIconLayers(for: row, value: landing.key.value)
                let icon = selected.value.count == 1 ? iconLayers : []
                return ChatDrawnReactionFlight.start(selected, from: source, to: target, window: window, concealing: icon,
                                                     snapshot: ChatDrawnReactionFlight.snapshot(of: iconLayers),
                                                     isLarge: landing.interactive.isLarge, completion: completion)
            },
            land: { landing, flew in
                guard let selected = reaction(landing), let row = item(landing.stableId), let list = list(),
                      let window = list.loomView?.window else { return }
                if !landing.interactive.isLarge, let parent = window.contentView {
                    let icon = list.drawnReactionIconLayers(for: row, value: landing.key.value)
                    effects.playDrawnReactionCenter(selected, in: parent, started: { ChatDrawnReactionConceal.hide(icon) },
                                                    finished: { ChatDrawnReactionConceal.show(icon) })
                }
                selected.runEffect(landing.key.value, landing.interactive.isLarge)
                if flew {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                    if landing.key.value == .stars, let window = window as? Window {
                        PlayConfetti(for: window, stars: true)
                    }
                }
            },
            nextFrame: { body in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0, execute: body)
            }
        )
    }
}

extension ChatLoomHistoryList {
    func drawnReactionLocation(for item: HostedRowItem, value: MessageReaction.Reaction) -> ChatDrawnReactionLanding.Location {
        guard let root = loomView, root.window != nil, let key = drawnKey(for: item) else { return .unavailable }
        if let rect = drawnReactionRect(for: item, value: value) {
            return .ready(rect)
        }
        if let row = drawnRowRect(key: key) {
            return row.intersects(root.visibleRect) ? .waiting : .unavailable
        }
        return root.hasPendingUpdate ? .waiting : .unavailable
    }

    func drawnReactionIconLayers(for item: HostedRowItem, value: MessageReaction.Reaction) -> [CALayer] {
        guard let root = loomView, let key = drawnKey(for: item),
              let element = drawnPressable(key: key, id: ChatLoomDrawnReactions.iconID(value)), element.rendered else { return [] }
        var layers = ChatLoomHistoryRowMotion.renderLayers(in: element)
        if element.kind == .media, let layer = root.nativeView(for: element)?.layer, layer.superlayer != nil, !layers.contains(where: { $0 === layer }) {
            layers.append(layer)
        }
        layers += ChatLoomHistoryRowMotion.nativeLayers(in: element, view: root, rowLayers: layers)
        return layers
    }
}
