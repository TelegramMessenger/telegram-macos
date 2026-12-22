import Foundation
import LoomUI; import FoundationUtils
import SwiftSignalKit
import TelegramUtils
public var presentSlowModeTooltip: ((InteractionContentAnchor.Region, String, @escaping (@escaping (String) -> Bool) -> Void) -> Void)?

public func showSlowModeTimeoutTooltip(_ slowMode: SlowMode, at region: InteractionContentAnchor.Region) {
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
    presentSlowModeTooltip?(region, errorText, updateText)
}
