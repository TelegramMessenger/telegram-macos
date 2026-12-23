import TelegramCore
import TelegramUtils

public enum FolderEmoticon {
    case emoji(String)
    case allChats
    case groups
    case read
    case personal
    case unmuted
    case unread
    case channels
    case bots
    case folder

    public var emoji: String? {
        switch self {
        case let .emoji(emoji):
            return emoji
        case .allChats: return "💬"
        case .personal: return "👤"
        case .groups: return "👥"
        case .read: return "✅"
        case .unmuted: return "🔔"
        case .unread: return "☑️"
        case .channels: return "📢"
        case .bots: return "🤖"
        case .folder: return "🗂"
        }
    }

    public var iconName: String {
        switch self {
        case .personal, .emoji("👤"): return "Icon_Sidebar_Personal"
        case .groups, .emoji("👥"): return "Icon_Sidebar_Group"
        case .channels, .emoji("📢"): return "Icon_Sidebar_Channel"
        case .allChats, .emoji("💬"): return "Icon_Sidebar_AllChats"
        case .read, .emoji("✅"): return "Icon_Sidebar_Read"
        case .unread, .emoji("☑️"): return "Icon_Sidebar_Unread"
        case .unmuted, .emoji("🔔"): return "Icon_Sidebar_Unmuted"
        case .bots, .emoji("🤖"): return "Icon_Sidebar_Bot"
        case .emoji("🐶"), .emoji("🐱"): return "Icon_Sidebar_Animal"
        case .emoji("📕"): return "Icon_Sidebar_Book"
        case .emoji("💰"): return "Icon_Sidebar_Coin"
        case .emoji("📸"): return "Icon_Sidebar_Flash"
        case .emoji("🎮"): return "Icon_Sidebar_Game"
        case .emoji("🏡"): return "Icon_Sidebar_Home"
        case .emoji("💡"): return "Icon_Sidebar_Lamp"
        case .emoji("👍"): return "Icon_Sidebar_Like"
        case .emoji("🔒"): return "Icon_Sidebar_Lock"
        case .emoji("❤️"): return "Icon_Sidebar_Love"
        case .emoji("➕"): return "Icon_Sidebar_Math"
        case .emoji("🎵"): return "Icon_Sidebar_Music"
        case .emoji("🎨"): return "Icon_Sidebar_Paint"
        case .emoji("✈️"): return "Icon_Sidebar_Plane"
        case .emoji("⚽️"): return "Icon_Sidebar_Sport"
        case .emoji("⭐"): return "Icon_Sidebar_Star"
        case .emoji("🎓"): return "Icon_Sidebar_Student"
        case .emoji("🛫"): return "Icon_Sidebar_Telegram"
        case .emoji("👨‍💼"): return "Icon_Sidebar_Work"
        case .emoji("🍷"): return "Icon_Sidebar_Wine"
        case .emoji("🎭"): return "Icon_Sidebar_Mask"
        case .folder, .emoji: return "Icon_Sidebar_Folder"
        }
    }
}

public final class FolderIcon {
    public let emoticon: FolderEmoticon

    public init(emoticon: FolderEmoticon) {
        self.emoticon = emoticon
    }
}

public enum ChatListFilterType {
    case generic
    case unmuted
    case unread
    case channels
    case groups
    case bots
    case contacts
    case nonContacts
}

public func chatListFilterType(_ filter: ChatListFilter) -> ChatListFilterType {
    let filterType: ChatListFilterType
    switch filter {
    case .allChats:
        filterType = .generic
    case let .filter(_, _, _, data):
        if data.includePeers.peers.isEmpty {
            if data.categories == .all {
                if data.excludeRead {
                    filterType = .unread
                } else if data.excludeMuted {
                    filterType = .unmuted
                } else {
                    filterType = .generic
                }
            } else {
                if data.categories == .channels {
                    filterType = .channels
                } else if data.categories == .groups {
                    filterType = .groups
                } else if data.categories == .bots {
                    filterType = .bots
                } else if data.categories == .contacts {
                    filterType = .contacts
                } else if data.categories == .nonContacts {
                    filterType = .nonContacts
                } else {
                    filterType = .generic
                }
            }
        } else {
            filterType = .generic
        }
    }

    return filterType
}

public extension FolderIcon {
    convenience init(_ filter: ChatListFilter) {
        switch filter {
        case .allChats:
            self.init(emoticon: .allChats)
        case .filter:
            if let emoticon = filter.emoticon {
                self.init(emoticon: .emoji(emoticon))
            } else {
                switch chatListFilterType(filter) {
                case .bots:
                    self.init(emoticon: .bots)
                case .channels:
                    self.init(emoticon: .channels)
                case .contacts:
                    self.init(emoticon: .personal)
                case .groups:
                    self.init(emoticon: .groups)
                case .nonContacts:
                    self.init(emoticon: .personal)
                case .unmuted:
                    self.init(emoticon: .unmuted)
                case .unread:
                    self.init(emoticon: .unread)
                case .generic:
                    self.init(emoticon: .folder)
                }
            }
        }
    }
}
