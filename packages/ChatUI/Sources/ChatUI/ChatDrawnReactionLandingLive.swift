import Foundation
import PlatformServices
import HostedRows
import LoomUI; import InputDataUI
import ChatModeTypes
import SceneEffects
import TelegramCore
import LoomCore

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

enum ChatDrawnReactionFlight {
    static let iconSafety: TimeInterval = 4

    static func start(_ reaction: ChatReactionsLayout.Reaction, from source: NSRect, to target: NSRect, view: LoomView,
                      icon: LoomElementBacking?, conceals: Bool, isLarge: Bool, completion: @escaping () -> Void) -> (() -> Void)? {
        guard let window = view.window else { return nil }
        let layer = reaction.getInlineLayer()
        if layer.contents == nil, let snapshot = icon?.picture() {
            layer.contents = snapshot
            layer.contentsGravity = .resizeAspect
        }
        let handoff = conceals ? icon.map { icon in ChatReactionIconHandoff(hide: { icon.hide(for: iconSafety) }, show: { icon.show() }) } : nil
        if let handoff, layer.contents == nil {
            layer.contentDidUpdate = { _ in
                DispatchQueue.main.async { handoff.contentDidDraw() }
            }
        } else {
            handoff?.contentDidDraw()
        }
        var finished = false
        let finish: () -> Bool = {
            guard !finished else { return false }
            finished = true
            handoff?.finish()
            layer.contentDidUpdate = nil
            return true
        }
        let overlay = LoomParabola.animate(layer, fromPoint: NSPoint(x: source.midX, y: source.midY), toPoint: NSPoint(x: target.midX, y: target.midY),
                                           in: window, completion: { _ in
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
                      let view = list.loomView, view.window != nil else { return nil }
                return ChatDrawnReactionFlight.start(selected, from: source, to: target, view: view, icon: list.drawnReactionIcon(for: row, value: landing.key.value),
                                                     conceals: selected.value.count == 1, isLarge: landing.interactive.isLarge, completion: completion)
            },
            land: { landing, flew in
                guard let selected = reaction(landing), let row = item(landing.stableId), let list = list(),
                      let window = list.loomView?.hostWindow else { return }
                if !landing.interactive.isLarge, let parent = list.loomView?.window?.contentView {
                    let icon = list.drawnReactionIcon(for: row, value: landing.key.value)
                    effects.playDrawnReactionCenter(selected, in: parent, started: { icon?.hide(for: ChatDrawnReactionFlight.iconSafety) }, finished: { icon?.show() })
                }
                selected.runEffect(landing.key.value, landing.interactive.isLarge)
                if flew {
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                    if landing.key.value == .stars { PlayConfetti(for: window, stars: true) }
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

    func drawnReactionIcon(for item: HostedRowItem, value: MessageReaction.Reaction) -> LoomElementBacking? {
        guard let root = loomView, let key = drawnKey(for: item),
              let element = drawnPressable(key: key, id: ChatLoomDrawnReactions.iconID(value)), root.isRendered(element) else { return nil }
        return LoomElementBacking(element, in: root, withHosted: true)
    }
}
