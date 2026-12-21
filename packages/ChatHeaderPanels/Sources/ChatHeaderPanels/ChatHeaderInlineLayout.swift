import Foundation
import LoomCore

public struct ChatHeaderInlineLayout {
    public static let minimumSearchAccessoryWidth: CGFloat = 480

    let accessory: CGRect?
    let pinned: CGRect?
    let plugin: CGRect?
    let activity: Value
    let activityVisible: Bool
    let spokenActivity: String?
    let avatarSize: CGFloat
    let avatarShown: Bool
    let bar: LoomRecord

    init?(_ plan: LoomRecord) {
        guard case let .record(bar)? = plan["bar"], plan["status"]?.asFiniteDouble != nil else { return nil }
        self.bar = bar
        activity = plan["act"] ?? ChatHeaderTitleParts.emptyActivity
        if case let .record(act) = activity { activityVisible = act["on"]?.isTruthy == true } else { activityVisible = false }
        spokenActivity = plan["spokenActivity"]?.asString
        avatarSize = CGFloat(plan["avatarSize"]?.asFiniteDouble ?? 0)
        avatarShown = plan["avatarShown"]?.isTruthy != false
        accessory = Self.rect(plan["accessory"])
        pinned = Self.rect(plan["pinned"])
        plugin = Self.bubble(bar["plugin"])
    }

    private static func rect(_ value: Value?) -> CGRect? {
        guard let v = value?.asList?.compactMap(\.asFiniteDouble), v.count == 4 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    static func bubble(_ value: Value?) -> CGRect? {
        guard case let .record(bubble)? = value, bubble["shown"]?.isTruthy == true,
              let x = bubble["x"]?.asFiniteDouble, let y = bubble["y"]?.asFiniteDouble,
              let w = bubble["w"]?.asFiniteDouble, let h = bubble["h"]?.asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func hasSameFrames(as other: Self?) -> Bool {
        accessory == other?.accessory && pinned == other?.pinned
    }
}
