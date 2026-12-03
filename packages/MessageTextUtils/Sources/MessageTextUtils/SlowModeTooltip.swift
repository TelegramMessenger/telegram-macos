import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

public func showSlowModeTimeoutTooltip(_ slowMode: SlowMode, for view: NSView, rect: NSRect? = nil, updateBody: ((NSView?, NSAttributedString, CGFloat) -> NSView?)? = nil) {
    guard let errorText = slowMode.errorText else { return }
    let updateText: (@escaping (String) -> Bool) -> Void = { update in
        guard let validUntil = slowMode.validUntil else { return }
        var timer: SwiftSignalKit.Timer?
        timer = SwiftSignalKit.Timer(timeout: 0.1, repeat: true, completion: {
            let timeout = validUntil - Int32(Date().timeIntervalSince1970)
            if timeout <= 0 || !update(slowModeTooltipText(timeout)) {
                timer?.invalidate()
                timer = nil
            }
        }, queue: .mainQueue())
        timer?.start()
    }
    if let updateBody {
        tooltip(for: view, text: errorText, rect: rect, updateText: updateText, updateBody: updateBody)
    } else {
        tooltip(for: view, text: errorText, updateText: updateText, rect: rect)
    }
}
