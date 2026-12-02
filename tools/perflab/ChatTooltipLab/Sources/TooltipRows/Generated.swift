import Cocoa
import TGUIKit
import SwiftSignalKit

class ChatRowItem: ItemEnvironment {
    func tooltipCountdownText() -> String? {
        guard let attr = message?.autoremoveAttribute, let begin = attr.countdownBeginTime, let fullDate else {
            return nil
        }
        let left = Int(begin) + Int(attr.timeout) - Int(chatInteraction.interactionContext.timestamp)
        guard left >= 0 else {
            return nil
        }
        return fullDate + "\n\n" + strings().chatContextMenuAutoDelete(smartTimeleftText(left))
    }

}
class CurrentTooltipView: ViewEnvironment {
    private weak var item:ChatRowItem?
    private var tooltipTimer: LabTimer?
    
    func set(_ item: ChatRowItem) { bindTooltip(item) }
    private func bindTooltip(_ item: ChatRowItem) {
        if self.item !== item {
            let wasRunning = tooltipTimer != nil
            cancelTooltipTimer()
            self.item = item
            updateTooltipText(item.fullDate)
            if wasRunning {
                startTooltipTimerIfNeeded()
            }
        } else if tooltipTimer == nil {
            updateTooltipText(item.fullDate)
        }
    }

    private var canUpdateTooltip: Bool {
        return window != nil && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty && mouseInside()
    }

    private func updateTooltipText(_ value: String?) {
        if toolTip != value {
            toolTip = value
        }
    }

    private func refreshTooltipCountdown() -> Bool {
        guard let value = item?.tooltipCountdownText() else {
            updateTooltipText(item?.fullDate)
            return false
        }
        updateTooltipText(value)
        return true
    }

    private func startTooltipTimerIfNeeded() {
        guard tooltipTimer == nil, canUpdateTooltip, refreshTooltipCountdown() else {
            return
        }
        tooltipTimer = LabTimer(timeout: 1.0, repeat: true, completion: { [weak self] in
            guard let self else {
                return
            }
            if !self.canUpdateTooltip || !self.refreshTooltipCountdown() {
                self.cancelTooltipTimer()
            }
        }, queue: .mainQueue())
        tooltipTimer?.start()
    }

    private func cancelTooltipTimer() {
        tooltipTimer?.invalidate()
        tooltipTimer = nil
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cancelTooltipTimer()
    }

    deinit {
        tooltipTimer?.invalidate()
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        startTooltipTimerIfNeeded()
    }
    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        cancelTooltipTimer()
    }
    
    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        startTooltipTimerIfNeeded()
    }
    
    
}
class ReferenceRowItem: ItemEnvironment {
    private var updateCountDownTimer: LabTimer?
    public var updateTooltip: ((String) -> Void)?
    var originalFullDate: String? { initialDate }
    public func runTimerIfNeeded() {
        let context = self.chatInteraction.interactionContext
        if let attr = message?.autoremoveAttribute, let begin = attr.countdownBeginTime, let fullDate = originalFullDate {
            if self.updateCountDownTimer == nil {
                self.updateCountDownTimer = LabTimer(timeout: 1.0, repeat: true, completion: { [weak self] in
                    let left = Int(begin + attr.timeout - context.timestamp)
                    if left >= 0 {
                        let leftText = "\n\n" + strings().chatContextMenuAutoDelete(smartTimeleftText(left))
                        self?.fullDate = fullDate + leftText
                        self?.updateTooltip?(fullDate + leftText)
                    } else {
                        self?.updateCountDownTimer = nil
                    }
                }, queue: .mainQueue())
                self.updateCountDownTimer?.start()
            }
        } else {
            updateCountDownTimer = nil
        }
    }
    public func cancelTimer() {
        self.updateCountDownTimer = nil
    }

    func stop() { cancelTimer() }
}
class ReferenceTooltipView: ViewEnvironment {
    private weak var item: ReferenceRowItem?
    func set(_ item: ReferenceRowItem) {
        self.item = item
        self.toolTip = item.fullDate
        item.updateTooltip = { [weak self] value in
            self?.toolTip = value
        }

    }
    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        self.item?.runTimerIfNeeded()
    }
    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        self.item?.cancelTimer()
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        self.item?.runTimerIfNeeded()
    }


}
