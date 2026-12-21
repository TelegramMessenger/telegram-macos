import TelegramCore
import TelegramUtils

public let allSidebarFolderIcons: [FolderIcon] = [
    "🐱", "📕", "💰", "📸", "🎮",
    "🏡", "💡", "👍", "🔒", "❤️",
    "➕", "🎵", "🎨", "✈️", "⚽️",
    "⭐", "🎓", "🛫", "👨‍💼", "👤",
    "👥", "💬", "✅", "☑️", "🤖",
    "🗂"
].map { FolderIcon(emoticon: .emoji($0)) }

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
        artwork.iconName
    }

    public var drawable: MenuAnimation {
        artwork.drawable
    }

    private var artwork: (iconName: String, drawable: MenuAnimation) {
        switch self {
        case .personal, .emoji("👤"):
            return ("Icon_Sidebar_Personal", .menu_folder_personal)
        case .groups, .emoji("👥"):
            return ("Icon_Sidebar_Group", .menu_folder_group)
        case .channels, .emoji("📢"):
            return ("Icon_Sidebar_Channel", .menu_channel)
        case .allChats, .emoji("💬"):
            return ("Icon_Sidebar_AllChats", .menu_folder_all_chats)
        case .read, .emoji("✅"):
            return ("Icon_Sidebar_Read", .menu_folder_read)
        case .unread, .emoji("☑️"):
            return ("Icon_Sidebar_Unread", .menu_folder_unread)
        case .unmuted, .emoji("🔔"):
            return ("Icon_Sidebar_Unmuted", .menu_unmuted)
        case .bots, .emoji("🤖"):
            return ("Icon_Sidebar_Bot", .menu_folder_bot)
        case .emoji("🐶"), .emoji("🐱"):
            return ("Icon_Sidebar_Animal", .menu_folder_animal)
        case .emoji("📕"):
            return ("Icon_Sidebar_Book", .menu_folder_book)
        case .emoji("💰"):
            return ("Icon_Sidebar_Coin", .menu_folder_coin)
        case .emoji("📸"):
            return ("Icon_Sidebar_Flash", .menu_folder_flash)
        case .emoji("🎮"):
            return ("Icon_Sidebar_Game", .menu_folder_game)
        case .emoji("🏡"):
            return ("Icon_Sidebar_Home", .menu_folder_home)
        case .emoji("💡"):
            return ("Icon_Sidebar_Lamp", .menu_folder_lamp)
        case .emoji("👍"):
            return ("Icon_Sidebar_Like", .menu_folder_like)
        case .emoji("🔒"):
            return ("Icon_Sidebar_Lock", .menu_folder_lock)
        case .emoji("❤️"):
            return ("Icon_Sidebar_Love", .menu_folder_love)
        case .emoji("➕"):
            return ("Icon_Sidebar_Math", .menu_folder_math)
        case .emoji("🎵"):
            return ("Icon_Sidebar_Music", .menu_folder_music)
        case .emoji("🎨"):
            return ("Icon_Sidebar_Paint", .menu_folder_paint)
        case .emoji("✈️"):
            return ("Icon_Sidebar_Plane", .menu_folder_plane)
        case .emoji("⚽️"):
            return ("Icon_Sidebar_Sport", .menu_folder_sport)
        case .emoji("⭐"):
            return ("Icon_Sidebar_Star", .menu_folder_star)
        case .emoji("🎓"):
            return ("Icon_Sidebar_Student", .menu_folder_student)
        case .emoji("🛫"):
            return ("Icon_Sidebar_Telegram", .menu_folder_telegram)
        case .emoji("👨‍💼"):
            return ("Icon_Sidebar_Work", .menu_folder_work)
        case .emoji("🍷"):
            return ("Icon_Sidebar_Wine", .menu_folder_folder)
        case .emoji("🎭"):
            return ("Icon_Sidebar_Mask", .menu_folder_folder)
        case .folder, .emoji:
            return ("Icon_Sidebar_Folder", .menu_folder_folder)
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
