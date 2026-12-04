import LoomCore
import SwiftSignalKit

public struct ForumChannelFlags: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let isForum = Self(rawValue: 1)
    public static let displayForumAsTabs = Self(rawValue: 2)
    public static let displayForumAsSidebar = Self(rawValue: 4)
    public static let unknown = Self(rawValue: 8)
}

public struct ForumChannel {
    let flags: ForumChannelFlags
}

public enum EnginePeer {
    case channel(ForumChannel)
    case legacyGroup
    case user

    public static func channel(flags: ForumChannelFlags) -> Self {
        .channel(ForumChannel(flags: flags))
    }
}

public func forumSettingsFixture(peer: EnginePeer?, awaiting: Bool = false) -> LoomLibraries {
    ForumSettingsLoomLibrary.fixture(peer: awaiting ? .never() : .single(peer))
}
