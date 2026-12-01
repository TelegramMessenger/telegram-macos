import Foundation
import CoreGraphics

public enum LocalAgentScreenLock {
    public static func isLocked(session: [String: Any]?) -> Bool {
        guard let session else {
            return true
        }
        return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
    }

    public static var isCurrentSessionLocked: Bool {
        return isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    public static func whenUnlocked(attempts: Int = 30, interval: TimeInterval = 1, queue: DispatchQueue = .main, isLocked: @escaping () -> Bool = { isCurrentSessionLocked }, unlocked: @escaping () -> Void) {
        guard isLocked() else {
            unlocked()
            return
        }
        guard attempts > 1 else {
            return
        }
        queue.asyncAfter(deadline: .now() + interval) {
            whenUnlocked(attempts: attempts - 1, interval: interval, queue: queue, isLocked: isLocked, unlocked: unlocked)
        }
    }
}
