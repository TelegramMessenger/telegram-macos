import TelegramMedia
import LockdownDialogs
import InputDataUI
import ChatModeTypes; import CurrencyFormat
import Foundation

func installLockdownChatNavigation() {
    LockdownChatNavigationHooks.isOpen = { context, peerId in context.bindings.rootNavigation().stack.first { ChatController.binding($0)?.chatLocation.peerId == peerId } != nil }
}

func installMessageTextUtilsHooks() {
    presentSlowModeTooltip = { region, text, updateText in LoomTooltip.show(at: region, text: text, updateText: updateText) }
}
