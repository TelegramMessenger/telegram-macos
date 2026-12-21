import AppKit
import Carbon

@objc(TelegramApplication)
final class TelegramApplication: NSApplication {
    override func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        if Self.opensEmojiPicker(target), TSMGetActiveDocument() == nil {
            return false
        }
        return super.sendAction(action, to: target, from: sender)
    }

    private static func opensEmojiPicker(_ target: Any?) -> Bool {
        (target as? NSTouchBarItem)?.identifier == .characterPicker
    }
}
