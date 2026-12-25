import TelegramMedia
import InputDataUI
import ChatModeTypes; import CurrencyFormat
import Foundation

func installMessageTextUtilsHooks() {
    presentSlowModeTooltip = { region, text, updateText in LoomTooltip.show(at: region, text: text, updateText: updateText) }
}
