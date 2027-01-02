
public let simpleDif: Int32 = 10 * 60

public enum ForwardItemType: String {
    case FullHeader = "full"
    case ShortHeader = "short"
    case Inside = "inside"
    case Bottom = "bottom"
}

public enum AdminBadgeType: Equatable {
    case none
    case admin
    case owner
}

public enum ChatItemType : Equatable {

    public enum Header {
        case normal
        case short
    }

    case Full(rank: String?, rankType: AdminBadgeType, header: Header)
    case Short(rank: String?, rankType: AdminBadgeType, header: Header)
}
