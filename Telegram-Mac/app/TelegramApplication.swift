import AppKit
import Carbon
import Quartz

@objc(TelegramApplication)
final class TelegramApplication: NSApplication {
    override func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        if Self.opensEmojiPicker(target), TSMGetActiveDocument() == nil {
            return false
        }
        if Self.quickLookDragRaises, target is QLPreviewView, sender is NSPanGestureRecognizer, currentEvent?.type != .directTouch {
            return false
        }
        return super.sendAction(action, to: target, from: sender)
    }

    private static func opensEmojiPicker(_ target: Any?) -> Bool {
        (target as? NSTouchBarItem)?.identifier == .characterPicker
    }

    private static let quickLookDragRaises: Bool = {
        guard #available(macOS 27.0, *) else { return false }
        if #available(macOS 27.2, *) { return false }
        return true
    }()
}
