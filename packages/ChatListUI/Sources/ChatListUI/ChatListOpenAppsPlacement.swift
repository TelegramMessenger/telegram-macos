import CoreGraphics

struct ChatListOpenAppsPlacement: Equatable {
    static let side: CGFloat = 30
    static let titleRowLeadingEdge: CGFloat = 10
    static let titleRowTrailingEdge: CGFloat = 14
    static let searchRowGap: CGFloat = 10
    static let titleLeadingReserve: CGFloat = titleRowLeadingEdge + side + 8

    let inTitleRow: Bool
    let frame: CGRect
    let titleLeadingReserve: CGFloat
    let searchTrailingReserve: CGFloat?

    init(containerWidth: CGFloat, windowButtonsInset: CGFloat, titleRowHeight: CGFloat, searchRowY: CGFloat, searchHeight: CGFloat) {
        let side = ChatListOpenAppsPlacement.side
        if windowButtonsInset > 0 {
            inTitleRow = false
            frame = CGRect(x: containerWidth - ChatListOpenAppsPlacement.titleRowTrailingEdge - side,
                           y: searchRowY + (searchHeight - side) / 2,
                           width: side, height: side)
            titleLeadingReserve = 0
            searchTrailingReserve = ChatListOpenAppsPlacement.titleRowTrailingEdge + side + ChatListOpenAppsPlacement.searchRowGap
        } else {
            inTitleRow = true
            frame = CGRect(x: ChatListOpenAppsPlacement.titleRowLeadingEdge,
                           y: (titleRowHeight - side) / 2,
                           width: side, height: side)
            titleLeadingReserve = ChatListOpenAppsPlacement.titleLeadingReserve
            searchTrailingReserve = nil
        }
    }
}
