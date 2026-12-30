import TelegramMediaImages
import Foundation
import TelegramCore
import InAppSettings
import LockdownMode

public enum LockdownContentPolicy {
    public static let trustChanged = Notification.Name("LockdownContentTrustChanged")

    public static let stillAutoplay: AutoplayMediaPreferences = AutoplayMediaPreferences.defaultSettings
        .with(\.gifs, false)
        .with(\.videos, false)
        .with(\.preloadVideos, false)
        .with(\.loopAnimatedStickers, false)
        .with(\.soundOnHover, false)

    private static let lock = NSLock()
    private static var contacts: [EnginePeer.Id: Set<EnginePeer.Id>] = [:]
    private static var revealed: Set<EngineMessage.Id> = []
    private static var trustGeneration: Int = 0

    public static var isActive: Bool {
        return LockdownMode.isEnabled
    }

    public static var restrictsAutomaticMedia: Bool {
        return restrictsAutomaticMedia(scope: .baseline)
    }

    public static func restrictsAutomaticMedia(scope: LockdownMode.Scope) -> Bool {
        return LockdownMode.effectiveRule(for: .automaticMedia, scope: scope) != .allow
    }

    public static var canRevealMedia: Bool {
        return LockdownMode.effectiveRule(for: .media) != .never
    }

    public static var lockdownChanged: Notification.Name {
        return LockdownMode.changed
    }

    public static var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        let rules: [LockdownMode.Category] = [.media, .automaticMedia, .miniApps]
        return rules.reduce(trustGeneration &* 64 &+ (isActive ? 1 : 0)) { value, category in
            let rule = LockdownMode.effectiveRule(for: category)
            return value &* 3 &+ (rule == .allow ? 0 : rule == .ask ? 1 : 2)
        }
    }

    public static func update(account: EnginePeer.Id, contacts set: Set<EnginePeer.Id>) {
        lock.lock()
        let changed = contacts[account] != set
        if changed {
            contacts[account] = set
            trustGeneration &+= 1
        }
        lock.unlock()
        if changed, isActive {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: trustChanged, object: nil)
            }
        }
    }

    public static func reveal(_ id: EngineMessage.Id) {
        lock.lock()
        let inserted = revealed.insert(id).inserted
        if inserted {
            trustGeneration &+= 1
        }
        lock.unlock()
        if inserted {
            NotificationCenter.default.post(name: trustChanged, object: nil)
        }
    }

    public static func isRevealed(_ id: EngineMessage.Id) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return revealed.contains(id)
    }

    static func isContact(_ peerId: EnginePeer.Id) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return contacts.values.contains(where: { $0.contains(peerId) })
    }

    public static func decide(outgoing: Bool, authorIsUser: Bool, mutualContact: Bool, inContacts: Bool) -> Bool {
        if outgoing {
            return true
        }
        return authorIsUser && (mutualContact || inContacts)
    }

    public static func trusts(outgoing: Bool, author: EngineRawPeer?, isContact: (EnginePeer.Id) -> Bool) -> Bool {
        let user = author as? TelegramUser
        return decide(outgoing: outgoing, authorIsUser: user != nil, mutualContact: user?.flags.contains(.mutualContact) ?? false, inContacts: user.map { isContact($0.id) } ?? false)
    }

    public static func trusts(_ message: EngineRawMessage) -> Bool {
        return trusts(outgoing: !message.flags.contains(.Incoming), author: message.author, isContact: isContact)
    }

    public static func restricts(_ message: EngineRawMessage) -> Bool {
        switch LockdownMode.effectiveRule(for: .media) {
        case .allow:
            return false
        case .ask:
            return !trusts(message) && !isRevealed(message.id)
        case .never:
            return !trusts(message)
        }
    }

    public static func restricts(rule: LockdownMode.Rule, trusted: Bool, revealed: Bool) -> Bool {
        switch rule {
        case .allow:
            return false
        case .ask:
            return !trusted && !revealed
        case .never:
            return !trusted
        }
    }

}
