import Foundation

public enum ChatHistoryBottomRowItem {
    public static let minimumInputOverlayHeight: CGFloat = 40
    public static let messageInputGap: CGFloat = 20

    public static let compactBottomInset: CGFloat = 12

    public static func bottomInset(showsInput: Bool, inputOverlayHeight: CGFloat) -> CGFloat {
        guard showsInput else {
            return compactBottomInset
        }
        return max(minimumInputOverlayHeight, max(0, inputOverlayHeight)) + messageInputGap
    }
}
