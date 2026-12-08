struct CollectibleData {
    enum Subject {
        struct Username {
            let username: String
        }

        struct PhoneNumber {
            let phoneNumber: String
        }

        case username(Username)
        case phoneNumber(PhoneNumber)
    }

    struct Info {
        let date: String
        let crypto: String
        let fiat: String
        let url: String
    }

    let peer: EnginePeer?
    let subject: Subject
    let collectibleItemInfo: Info
}

class Peer {}

final class TelegramUser: Peer {
    struct ID {
        let isAnonymousSavedMessages: Bool
    }

    let id: ID
    let firstName: String?
    let lastName: String?
    let phone: String?

    init(_ firstName: String?, _ lastName: String? = nil, phone: String? = nil, anonymous: Bool = false) {
        id = ID(isAnonymousSavedMessages: anonymous)
        self.firstName = firstName
        self.lastName = lastName
        self.phone = phone
    }
}

class TitledPeer: Peer {
    let title: String

    init(_ title: String) { self.title = title }
}

final class TelegramGroup: TitledPeer {}
final class TelegramChannel: TitledPeer {}
final class TelegramCommunity: TitledPeer {}

enum EnginePeer {
    case user(TelegramUser)
    case legacyGroup(TelegramGroup)
    case channel(TelegramChannel)
    case community(TelegramCommunity)
    case secretChat

    func _asPeer() -> Peer {
        switch self {
        case let .user(user): return user
        case let .legacyGroup(group): return group
        case let .channel(channel): return channel
        case let .community(community): return community
        case .secretChat: return Peer()
        }
    }
}

struct CollectibleContext {
    let formattedPhone: String?
}

enum AppActions {
    enum Action {
        case monetizationFormatPhoneNumber
    }

    static func perform(_ action: Action, _ context: CollectibleContext, _ number: String) -> String? {
        context.formattedPhone
    }
}

enum CollectibleImages {
    static let avatarName = "collectible:avatar"
}
