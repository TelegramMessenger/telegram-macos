import Foundation
import Postbox
import TelegramCore
import InAppSettings
import LockdownMode

public enum LockdownContentPolicy {
    public static let trustChanged = Notification.Name("LockdownContentTrustChanged")

    public static let stillAutoplay: AutoplayMediaPreferences = AutoplayMediaPreferences.defaultSettings
        .withUpdatedAutoplayGifs(false)
        .withUpdatedAutoplayVideos(false)
        .withUpdatedAutoplayPreloadVideos(false)
        .withUpdatedLoopAnimatedStickers(false)
        .withUpdatedAutoplaySoundOnHover(false)

    private static let lock = NSLock()
    private static var contacts: [PeerId: Set<PeerId>] = [:]
    private static var revealed: Set<MessageId> = []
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

    public static var widgetRule: LockdownMode.Rule {
        return widgetRule(scope: .baseline)
    }

    public static func widgetRule(scope: LockdownMode.Scope) -> LockdownMode.Rule {
        return LockdownMode.effectiveRule(for: .miniApps, scope: scope)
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

    public static func update(account: PeerId, contacts set: Set<PeerId>) {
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

    public static func reveal(_ id: MessageId) {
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

    public static func isRevealed(_ id: MessageId) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return revealed.contains(id)
    }

    static func isContact(_ peerId: PeerId) -> Bool {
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

    public static func trusts(outgoing: Bool, author: Peer?, isContact: (PeerId) -> Bool) -> Bool {
        let user = author as? TelegramUser
        return decide(outgoing: outgoing, authorIsUser: user != nil, mutualContact: user?.flags.contains(.mutualContact) ?? false, inContacts: user.map { isContact($0.id) } ?? false)
    }

    public static func trusts(_ message: Message) -> Bool {
        return trusts(outgoing: !message.flags.contains(.Incoming), author: message.author, isContact: isContact)
    }

    public static func restricts(_ message: Message) -> Bool {
        return restricts(rule: LockdownMode.effectiveRule(for: .media), trusted: trusts(message), revealed: isRevealed(message.id))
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

    public static func restrictsWidget(_ message: Message, scope: LockdownMode.Scope = .baseline) -> Bool {
        return restricts(rule: widgetRule(scope: scope), trusted: false, revealed: isRevealed(message.id))
    }
}
