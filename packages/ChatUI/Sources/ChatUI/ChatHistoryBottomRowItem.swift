import Foundation

public enum ChatHistoryBottomRowItem {
    public static let messageInputGap: CGFloat = 8
    public static let compactBottomInset: CGFloat = 12

    public static func bottomInset(showsInput: Bool, inputTop: CGFloat = 52, gap: CGFloat = messageInputGap) -> CGFloat {
        showsInput ? max(0, inputTop + gap) : compactBottomInset
    }
}
