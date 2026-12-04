import AppKit

public protocol ChatInputTextLabel: AnyObject {
    func update(_ text: NSAttributedString, width: CGFloat, lineLimit: Int)
    func resize(_ width: CGFloat)
}

public enum ChatInputTextLabels {
    public static var make: () -> NSView & ChatInputTextLabel = { ChatInputEmptyTextLabel(frame: .zero) }
}

private final class ChatInputEmptyTextLabel: NSView, ChatInputTextLabel {
    func update(_ text: NSAttributedString, width: CGFloat, lineLimit: Int) {
    }

    func resize(_ width: CGFloat) {
    }
}
