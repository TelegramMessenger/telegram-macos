
package enum SettingsSearchableItemId: Hashable {
    case profile(Int32)
    case proxy(Int32)
    case savedMessages(Int32)
    case calls(Int32)
    case stickers(Int32)
    case notifications(Int32)
    case privacy(Int32)
    case data(Int32)
    case appearance(Int32)
    case general(Int32)
    case language(Int32)
    case watch(Int32)
    case passport(Int32)
    case wallet(Int32)
    case support(Int32)
    case faq(Int32)
    
    package var index: Int64 {
        let parts: (namespace: Int64, id: Int32) = switch self {
        case let .profile(id): (1, id)
        case let .proxy(id): (2, id)
        case let .savedMessages(id): (3, id)
        case let .calls(id): (4, id)
        case let .stickers(id): (5, id)
        case let .notifications(id): (6, id)
        case let .privacy(id): (7, id)
        case let .data(id): (8, id)
        case let .appearance(id): (9, id)
        case let .language(id): (10, id)
        case let .watch(id): (11, id)
        case let .passport(id): (12, id)
        case let .wallet(id): (13, id)
        case let .support(id): (14, id)
        case let .faq(id): (15, id)
        case let .general(id): (16, id)
        }
        return (parts.namespace << 32) | Int64(parts.id)
    }

    private static let constructors: [(Int32) -> SettingsSearchableItemId] = [
        Self.profile, Self.proxy, Self.savedMessages, Self.calls, Self.stickers, Self.notifications, Self.privacy, Self.data,
        Self.appearance, Self.language, Self.watch, Self.passport, Self.wallet, Self.support, Self.faq, Self.general,
    ]

    package init?(index: Int64) {
        let offset = Int((index >> 32) & 0x7fffffff) - 1
        guard Self.constructors.indices.contains(offset) else { return nil }
        self = Self.constructors[offset](Int32(truncatingIfNeeded: index))
    }
}
