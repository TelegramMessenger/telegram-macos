import TelegramUtils
import InputDataUI

import Foundation; import PlatformServices
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramMedia
import LoomCore
import LoomUI

extension ChatControllerView {
    func updateBackground(_ mode: TableBackgroundMode) {
        if backgroundMode != mode { view.needsLayout = true }
        backgroundMode = mode
        screenHost.updateWallpaper(mode)
    }

    func selectorPlacement(in frame: NSRect, size: NSSize?, animated: Bool) -> (frame: NSRect, transition: ContainedViewLayoutTransition) {
        let dimensions = size.map { Value.list([.double(Double($0.width)), .double(Double($0.height))]) }
        let plan = screenLayout?.request("selector", [
            .double(Double(frame.width)), .double(Double(frame.maxY)), dimensions ?? .null, .bool(animated)
        ])
        let duration = plan?["duration"]?.asFiniteDouble ?? 0
        return (plan?.rect("frame") ?? .zero, duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    func showChatThemeSelector(_ slot: LoomSplitSlot, animated: Bool) {
        themeSelectorSlot?.view.removeFromSuperview()
        themeSelectorSlot = slot
        screenHost.slots.mount(slot, slot: .overlay)
        let view = slot.view
        updateFrame(frame, transition: selectorPlacement(in: frame, size: view.frame.size, animated: animated).transition)
        syncHistoryInset(view.frame.height)
    }

    func hideChatThemeSelector(animated: Bool) {
        guard let view = themeSelectorSlot?.view else { return }
        themeSelectorSlot = nil
        let exit = selectorPlacement(in: frame, size: view.frame.size, animated: animated)
        updateFrame(frame, transition: exit.transition)
        syncHistoryInset(inputView.height(for: frame.width))
        if exit.transition.isAnimated {
            exit.transition.updateFrame(view: view, frame: screenHost.slots.frameInRoot(exit.frame), completion: { [weak view] _ in
                view?.removeFromSuperview()
            })
        } else {
            view.removeFromSuperview()
        }
    }

    func forceCancelPendingStars() {
        screenNavigationChrome?.send("hideStar", [])
    }

    func updateStars(context: any AccountContextProtocol, count: Int32, messageId: MessageId) {
        noticeActions["undoStars"] = { context.engine.messages.cancelPendingSendStarsReaction(id: messageId) }
        screenNavigationChrome?.send("star", [.string("\(messageId)"), .int(Int(count)), .string(TelegramThemeHooks.shared.darkAppearance().colors.accent.loomSRGBHex)])
    }

    func showVideoProccessingTooltip(context: any AccountContextProtocol, message: Message, published: Bool) {
        if published {
            screenNavigationChrome?.setVideoThumbnail(LoomMediaImages.Item.messageThumbnail(account: context.account, message: message))
            noticeActions["viewVideo"] = {
                let navigation = context.bindings.rootNavigation()
                func chat() -> ChatInteraction? { ((navigation.controller as? LoomScreenController)?.pageSession as? ChatInterfaceController)?.chatInteraction }
                if chat()?.mode == .scheduled { navigation.back() }
                chat()?.focusMessageId(message.id, .init(messageId: message.id, string: nil), .CenterEmpty)
            }
        }
        screenNavigationChrome?.send("video", [.bool(published), .bool(message.forwardInfo != nil)])
    }

    func showToaster(text: String) {
        screenNavigationChrome?.send("toast", [.string(text)])
    }

    func removeToaster() {
        screenNavigationChrome?.send("hideToast", [])
    }

    func mountOverlays(_ screen: LoomRecord, transition: ContainedViewLayoutTransition) {
        if let themeSelectorView = themeSelectorSlot?.view, let rect = screen.rect("selector") {
            transition.updateFrame(view: themeSelectorView, frame: screenHost.slots.frameInRoot(rect))
        }
    }
}
