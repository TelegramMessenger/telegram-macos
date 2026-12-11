import CoreGraphics

struct ChatListOpenAppsPlacement: Equatable {
    let inTitleRow: Bool
    let frame: CGRect
    let titleLeadingReserve: CGFloat
    let searchTrailingReserve: CGFloat?

    init(containerWidth: CGFloat, windowButtonsInset: CGFloat, titleRowHeight: CGFloat, searchRowY: CGFloat, searchHeight: CGFloat, side: CGFloat = 30, trailing: CGFloat = 14) {
        if windowButtonsInset > 0 {
            inTitleRow = false
            frame = CGRect(x: containerWidth - trailing - side,
                           y: searchRowY + (searchHeight - side) / 2,
                           width: side, height: side)
            titleLeadingReserve = 0
            searchTrailingReserve = trailing + side + 10
        } else {
            inTitleRow = true
            frame = CGRect(x: 10,
                           y: (titleRowHeight - side) / 2,
                           width: side, height: side)
            titleLeadingReserve = 10 + side + 8
            searchTrailingReserve = nil
        }
    }
}
