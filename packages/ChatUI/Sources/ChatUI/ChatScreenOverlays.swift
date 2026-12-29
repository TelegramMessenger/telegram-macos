import TelegramUtils
import InputDataUI

import Foundation; import PlatformServices
import TelegramCore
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
        screenHost.slots.show(slot, slot: .overlay, as: .selector)
        movePanels(animated: true)
        syncHistoryInset(inputView.height(for: frame.width), animated: true)
    }

    func forceCancelPendingStars() {
        screenHost.send("hideStar")
    }

    func updateStars(context: any AccountContextProtocol, count: Int32, messageId: EngineMessage.Id) {
        noticeActions["undoStars"] = { context.engine.messages.cancelPendingSendStarsReaction(id: messageId) }
        screenHost.send("star", .string("\(messageId)"), .int(Int(count)), .string(darkAppearance.colors.accent.loomSRGBHex))
    }

    func showVideoProccessingTooltip(context: any AccountContextProtocol, message: EngineMessage, published: Bool) {
        let raw = message._asMessage()
        if published {
            if let item = LoomMediaImages.Item.messageThumbnail(account: context.account, message: raw, isCovered: context.coversMedia(of: raw)) { screenHost.images.update(["videoThumb": item]) }
            noticeActions["viewVideo"] = {
                let navigation = context.bindings.rootNavigation()
                func chat() -> ChatInteraction? { ((navigation.controller as? LoomScreenController)?.pageSession as? ChatInterfaceController)?.chatInteraction }
                if chat()?.mode == .scheduled { navigation.back() }
                chat()?.focusMessageId(message.id, .init(messageId: message.id, string: nil), .CenterEmpty)
            }
        }
        screenHost.send("video", .bool(published), .bool(raw.forwardInfo != nil))
    }

    func showToaster(text: String) {
        screenHost.send("toast", .string(text))
    }

    func removeToaster() {
        screenHost.send("hideToast")
    }
}
