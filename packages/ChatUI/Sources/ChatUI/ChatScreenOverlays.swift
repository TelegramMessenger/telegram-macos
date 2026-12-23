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

    func setThemeSelector(_ slot: LoomViewSlot?) {
        let previous = themeSelectorSlot
        themeSelectorSlot = slot
        updateLayout(transition: panelTransition(animated: true))
        syncHistoryInset(inputView.height(for: frame.width))
        if let previous { screenHost.slots.unmount(previous, animated: slot == nil) }
        if let slot { screenHost.slots.mount(slot, slot: .overlay, placement: .selector) }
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
}
