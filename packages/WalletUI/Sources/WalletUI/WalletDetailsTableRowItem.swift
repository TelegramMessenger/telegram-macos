import Cocoa

func walletDetailsAddressDisplaysAction(availableWidth: CGFloat, addressLineCount: Int) -> Bool {
    return availableWidth > 0 && addressLineCount <= 3
}

public enum WalletDetailsTableRowItem {
    public static let horizontalPadding: CGFloat = 12
    public static let verticalPadding: CGFloat = 11
    public static let iconSize: CGFloat = 16
    public static let badgeHorizontalInset: CGFloat = 5
    public static let actionHorizontalInset: CGFloat = 6
    public static let actionHeight: CGFloat = 18
    public static let badgeVerticalInset: CGFloat = 2
    public static let badgeSpacing: CGFloat = 6
}
