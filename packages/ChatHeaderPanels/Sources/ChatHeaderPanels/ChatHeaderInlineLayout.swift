import Foundation
import LoomCore

struct ChatHeaderInlineLayout {
    let activity: Value
    let activityVisible: Bool
    let spokenActivity: String?
    let avatarSize: CGFloat
    let avatarShown: Bool

    init?(_ plan: LoomRecord) {
        guard plan["status"]?.asFiniteDouble != nil else { return nil }
        activity = plan["act"] ?? ChatHeaderTitleParts.emptyActivity
        if case let .record(act) = activity { activityVisible = act["on"]?.isTruthy == true } else { activityVisible = false }
        spokenActivity = plan["spokenActivity"]?.asString
        avatarSize = CGFloat(plan["avatarSize"]?.asFiniteDouble ?? 0)
        avatarShown = plan["avatarShown"]?.isTruthy != false
    }
}
