import Foundation
import LoomCore

struct PeerId: Hashable {
    let raw: Int64
    func toInt64() -> Int64 { raw }
}

class Peer {
    let id: PeerId
    let displayTitle: String

    init(_ raw: Int64, _ title: String) {
        id = PeerId(raw: raw)
        displayTitle = title
    }
}

final class TelegramFilterCategory: Peer {
    let category: ChatListFilterPeerCategories

    init(_ category: ChatListFilterPeerCategories) {
        self.category = category
        super.init(-Int64(category.rawValue), "Category")
    }
}

struct ChatListFilterData {
    struct Included { var peers: [PeerId] = [] }
    struct Color { let rawValue: Int32 }
    var isShared = false
    var categories: ChatListFilterPeerCategories = []
    var excludeMuted = false
    var excludeRead = false
    var excludeArchived = false
    var includePeers = Included()
    var excludePeers: [PeerId] = []
    var color: Color?
}

struct ChatFolderTitle {
    let text: String
    var entities: [MessageTextEntity] = []
}

struct MessageTextEntity {
    enum Kind { case CustomEmoji(Int64?, Int64) }
    let range: Range<Int>
    let type: Kind
}

enum ChatListFilter {
    case allChats
    case filter(Int32, ChatFolderTitle, String?, ChatListFilterData)
}

struct HiddenChatsVisibility {
    var hidden: Set<PeerId> = []
    func allowsActivity(from id: PeerId) -> Bool { !hidden.contains(id) }
}

struct SidebarUIEnvironment {
    struct Limits {
        let dialog_filters_chats_limit_premium = 12
        let dialog_filters_chats_limit_default = 3
    }
    let limits = Limits()
    func categoryPeer(_ category: ChatListFilterPeerCategories) -> Peer { TelegramFilterCategory(category) }
}

struct Palette {
    struct Color { let hexString: String }
    struct Pair { let bottom: Color }
    func peerColors(_ index: Int) -> Pair {
        Pair(bottom: Color(hexString: ["#ff0000", "#ff8800", "#9900ff", "#00ff00", "#00ffff", "#0000ff", "#ff0088"][index]))
    }
}

struct Theme { let colors = Palette() }
let theme = Theme()

struct FolderIcon {
    init(_ filter: ChatListFilter) {}
}

struct LoomPeerAvatars {
    func update(_ peers: [Peer]) {}
}

struct ChatListFilterImages {
    let avatars = LoomPeerAvatars()
    func icon(_ icon: FolderIcon) -> String { "folderEditor:icon:0:Icon_Sidebar_Folder" }
    func colorSwatch(_ index: Int) -> (fill: String, ring: String) {
        ("folderEditor:fill:0:\(index)", "folderEditor:ring:0:\(index)")
    }
}

enum LoomRichText {
    static func records(_ entities: [MessageTextEntity]) -> Value {
        .list(entities.map { entity in
            switch entity.type {
            case let .CustomEmoji(_, id):
                return .record(["type": "customEmoji", "offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "fileId": .string(String(id)), "text": ""])
            }
        })
    }
}
