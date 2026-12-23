import PlatformServices
import Foundation
import HostedRows
import LoomCore; import LoomUI; import FoundationUtils
import ChatMessageContent
import Postbox
import TelegramCore
import TelegramTheme
import InputDataUI

extension ChatControllerView {
    func updateEmptyHistory(_ presentation: TelegramPresentationTheme) {
        let size = history.frame.size
        if let paid = ChatEmptyPeerItem.paidMessages(chatInteraction: chatInteraction) {
            history.emptyItem = ChatLoomHistoryPaidEmptyItem(size, peer: paid.peer, stars: paid.stars, interaction: chatInteraction, presentation: presentation)
        } else if let text = ChatEmptyPeerItem.compactText(chatInteraction: chatInteraction, presentation: presentation) {
            history.emptyItem = ChatLoomHistoryEmptyPeerItem(size, text: text, interaction: chatInteraction, presentation: presentation)
        } else {
            history.emptyItem = ChatEmptyPeerItem(size, chatInteraction: chatInteraction, theme: presentation)
        }
    }

    func historySearch(_ presentation: ChatPresentationInterfaceState) -> (available: Bool, closePinned: Bool) {
        let mode = chatInteraction.mode
        let user = presentation.mainPeer as? TelegramUser
        let plan = screenLayout?.request("historySearch", [.record([
            "report": .bool(presentation.reportMode != nil), "preview": .bool(mode == .preview),
            "custom": .bool(presentation.chatMode.customChatContents != nil),
            "botForum": .bool(user?.botInfo?.flags.contains(.hasForum) == true),
            "pinned": .bool(mode == .pinned), "threadId": .bool(presentation.chatLocation.threadId != nil),
            "messages": .int(presentation.historyCount ?? 0), "empty": .bool(history.isEmpty),
            "thread": .bool(mode.isThreadMode), "rows": .int(history.count),
            "bubbles": .bool(theme.bubbled), "scheduled": .bool(mode == .scheduled)
        ])])
        return (plan?["available"]?.isTruthy == true, plan?["closePinned"]?.isTruthy == true)
    }

    @discardableResult
    func updateHistorySearch(_ presentation: ChatPresentationInterfaceState, animated: Bool) -> Bool {
        let action = historySearch(presentation)
        bubblesView.updateSearchButton(hidden: !action.available, animated: animated)
        return action.closePinned
    }

    var scroll: ScrollPosition {
        return self.history.scrollPosition().current
    }

    func updateCopyProtection(_ enabled: Bool) {
        guard isCopyProtectionEnabled != enabled else { return }
        isCopyProtectionEnabled = enabled
        CaptureProtectedMask.update(on: history.view, enabled: enabled)
        for accessory in history.mountedViewportAccessories {
            CaptureProtectedMask.update(on: accessory, enabled: enabled)
        }
        CaptureProtectedMask.update(on: floatingPhotosView, enabled: enabled)
        header.updateCopyProtection(enabled)
    }

    func findItem(by messageId: MessageId) -> HostedRowItem? {
        var found: HostedRowItem? = nil
        self.history.enumerateVisibleItems(with: { item in
            if (item as? ChatHistoryMessageRow)?.message?.id == messageId {
                found = item
            }
            return found == nil
        })
        return found
    }

    func mergeOpeningHistory(_ transition: ChatHistoryTransition, position: ChatHistoryOpeningPosition, appearAnimated: Bool) {
        switch position {
        case let .initial(id, restoredOffset):
            history.mergeOpening(transition, appearAnimated: appearAnimated, id: id, offset: restoredOffset ?? history.contentInsets.top)
        case .remainder:
            history.mergeOpening(transition, appearAnimated: appearAnimated, id: 0, offset: 0, remainder: true)
        }
    }

    func updateHeaderInsets(_ screen: LoomRecord, animated: Bool) {
        history.updateStickInset(screen.number("stick"), animated: animated)
        let content = screen.number("content")
        if history.contentInsets.top != content { history.contentInsets = .init(top: content) }
    }

    func mountHistory(_ screen: LoomRecord, previousHeight: CGFloat?, height: CGFloat, transition: ContainedViewLayoutTransition) {
        updateHeaderInsets(screen, animated: transition.isAnimated)
        guard let historyRect = screen.rect("history") else { return }
        if historyRect != history.frame {
            let contentTopBefore = loomHistoryList.surfaceContentTop
            let accessories = transition.isAnimated ? history.mountedViewportAccessories.map { view in
                (view: view, position: (view.layer?.presentation() ?? view.layer)?.loomPosition)
            } : []
            let origin = screenHost.slots.viewportOrigin
            let previousOrigin = history.view.frame.origin
            transition.updateFrame(view: history.view, frame: historyRect.offsetBy(dx: origin.x, dy: origin.y))
            if history.view.frame.origin != previousOrigin {
                history.updateEmptyFrame()
                loomHistoryList.surfaceDidChange()
            }
            if case let .animated(duration, curve) = transition {
                for accessory in accessories {
                    guard let layer = accessory.view.layer, let from = accessory.position, case let to = layer.loomPosition, accessory.view.superview != nil else { continue }
                    let offset = CGPoint(x: from.x - to.x, y: from.y - to.y)
                    if offset != .zero {
                        LoomHostMotion.host.play("slideFrom", [.double(Double(offset.x)), .double(Double(offset.y)), .double(duration), .string(curve.loomMotionCurve)], [.play("slide", on: layer)])
                    }
                }
            }
            if let previousHeight, previousHeight != height, case let .animated(duration, curve) = transition,
               let contentTopBefore, let contentTopAfter = loomHistoryList.surfaceContentTop {
                let shift = contentTopBefore - contentTopAfter
                loomHistoryList.list.loomView?.followViewportSlides(floatingPhotosView)
                loomHistoryList.slideContent(by: shift, duration: duration, curve: PlatformCurve(curve))
            }
        }
    }

    func mountHistoryAccessories(transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: floatingPhotosView, frame: history.view.frame)
        if isCopyProtectionEnabled {
            CaptureProtectedMask.update(on: history.view, enabled: true)
            for accessory in history.mountedViewportAccessories {
                CaptureProtectedMask.update(on: accessory, enabled: true)
            }
            CaptureProtectedMask.update(on: floatingPhotosView, enabled: true)
        }
    }
}
