@_exported import struct LoomUI.InteractionContentAnchor
import TelegramUtils

public func showSlowModeTimeoutTooltip(_ slowMode: SlowMode, at region: InteractionContentAnchor.Region) {
    guard let errorText = slowMode.errorText else { return }
    LoomTooltip.show(at: region, text: errorText, secondsLeft: slowMode.timeout ?? 0)
}
