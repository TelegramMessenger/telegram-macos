import Foundation
import TelegramCore
import LoomAppKit; import Colors
import Postbox

extension PixelDimensions {
    public var size: CGSize {
        return CGSize(width: CGFloat(self.width), height: CGFloat(self.height))
    }
    public init(_ size: CGSize) {
        self.init(width: Int32(abs(size.width)), height: Int32(abs(size.height)))
    }
    public init(_ width: Int32, _ height: Int32) {
        self.init(width: width, height: height)
    }
}
extension CGSize {
    public var pixel: PixelDimensions {
        return PixelDimensions(self)
    }
}

extension Peer {
    /// Effective `displayForumAsTabs` for UI decisions: forces `true` when
    /// the chat-list column is in `.minimisize`, because the narrow layout
    /// can't render the forum subview hierarchy and tabs are the only way
    /// to navigate threads.
    public func displayForumAsTabs(splitState: SplitViewState) -> Bool {
        return splitState == .minimisize || self.displayForumAsTabs
    }

    public var isUser:Bool {
        return self is TelegramUser
    }
    public var isSecretChat:Bool {
        return self is TelegramSecretChat
    }
    public var isGroup:Bool {
        return self is TelegramGroup
    }
    public var canManageDestructTimer: Bool {
        if isSecretChat || (isUser && !isBot) {
            return true
        }
        guard !isMonoForum else { return false }
        guard let channel = self as? TelegramChannel else { return isGroup }
        return channel.adminRights?.rights.contains(.canDeleteMessages) == true || channel.groupAccess.isCreator
    }

    public var storyArchived: Bool {
        switch self {
        case let user as TelegramUser: return user.storiesHidden ?? false
        case let channel as TelegramChannel: return channel.storiesHidden ?? false
        default: return false
        }
    }

    public var canClearHistory: Bool {
        if isGroup || isUser || (isSupergroup && addressName == nil) {
            return (self as? TelegramChannel)?.flags.contains(.hasGeo) != true
        }
        return isSecretChat
    }

    public var restrictionInfo: PeerAccessRestrictionInfo? {
        switch self {
        case let channel as TelegramChannel: return channel.restrictionInfo
        case let user as TelegramUser: return user.restrictionInfo
        default: return nil
        }
    }

    public func isRestrictedChannel(_ contentSettings: ContentSettings) -> Bool {
        if let restrictionInfo = self.restrictionInfo {
            for rule in restrictionInfo.rules {
                #if APP_STORE || STABLE || BETA
                if rule.appliesTo(platform: "ios", contentSettings: contentSettings), rule.reason != "sensitive", !contentSettings.ignoreContentRestrictionReasons.contains(rule.reason) {
                    return true
                }
                #endif
            }
        }
        return false
    }
    
    
    public func restrictionText(_ contentSettings: ContentSettings?) -> String? {
        guard let restrictionInfo = self.restrictionInfo, self.isRestrictedChannel(contentSettings ?? .default) else { return nil }
        for rule in restrictionInfo.rules {
            if rule.appliesTo(platform: "ios", contentSettings: contentSettings ?? .default),
               rule.reason != "sensitive",
               contentSettings?.ignoreContentRestrictionReasons.contains(rule.reason) != true {
                return rule.text
            }
        }
        return nil
    }
    
    public var botInfo: BotUserInfo? {
        return (self as? TelegramUser)?.botInfo
    }

    public var isSupergroup: Bool {
        guard let channel = self as? TelegramChannel, case .group = channel.info else { return false }
        return true
    }

    public var isBot: Bool {
        return botInfo != nil
    }

    public var canCall: Bool {
        guard let user = self as? TelegramUser, user.botInfo == nil else { return false }
        switch user.phone {
        case "42777", "42470", "4240004": return false
        default: return true
        }
    }

    public var isChannel: Bool {
        guard let channel = self as? TelegramChannel, case .broadcast = channel.info else { return false }
        return true
    }

    public var isAdmin: Bool {
        guard let channel = self as? TelegramChannel else { return false }
        return channel.adminRights != nil || channel.flags.contains(.isCreator)
    }

    public var isGigagroup: Bool {
        return (self as? TelegramChannel)?.flags.contains(.isGigagroup) ?? false
    }
}
