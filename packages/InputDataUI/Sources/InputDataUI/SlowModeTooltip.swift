import Foundation
@_exported import struct LoomUI.InteractionContentAnchor
import SwiftSignalKit
import TelegramUtils

public func showSlowModeTimeoutTooltip(_ slowMode: SlowMode, at region: InteractionContentAnchor.Region) {
    guard let errorText = slowMode.errorText else { return }
    LoomTooltip.show(at: region, text: errorText, updateText: { update in
        let shown = ProcessInfo.processInfo.systemUptime
        var timer: SwiftSignalKit.Timer?
        timer = SwiftSignalKit.Timer(timeout: 0.1, repeat: true, completion: {
            guard let timeout = slowMode.timeLeft(afterSeconds: ProcessInfo.processInfo.systemUptime - shown), update(slowModeTooltipText(timeout)) else {
                timer?.invalidate()
                timer = nil
                return
            }
        }, queue: .mainQueue())
        timer?.start()
    })
}
